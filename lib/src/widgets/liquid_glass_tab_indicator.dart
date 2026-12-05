import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import 'liquid_droplet_lens.dart';

/// 液态玻璃 tab 水滴指示器（公共类）：从 floating_search_bar._TabDroplet
/// 抽出，供所有顶部分段 tab 栏（FloatingTabPill 内 TabBar）与后续底栏共
/// 用——Xianyu 分层同构：顶栏胶囊用液态玻璃材质，渲染走公共
/// LiquidDropletLens（底栏静息/按压水滴同一管线）：droplet 分支全表面
/// 放大 + 边带折射 + 色散 + 捕获标签纹理 1:1 合成 + tint 动态反色 +
/// rim 高光（此前非 droplet 模式只有 tint 色块无透镜效果，用户报障
/// 「顶栏水滴没效果」即此）。
///
/// 观感与弹簧参数均取自底栏 _SlidingNavBottom——位置由 TabController 动画
/// 驱动（点按/TabBarView 滑动均连续跟随），动画速度驱动横向拉伸+纵向压扁
/// （水滴拖拽形变），静止后弹簧回弹。位置弹簧 420/25.4（底栏 _move 的
/// SpringSimulation 同参），形变弹簧 620/22.9、拉伸 0.40、纵向补偿 0.54
/// （底栏拖拽同参）。拖动换页：按下后位置直跟手指，松手吸附最近档并回弹。
class LiquidGlassTabIndicator extends StatefulWidget {
  const LiquidGlassTabIndicator({
    super.key,
    required this.controller,
    required this.barHeight,
    this.contentCaptureKey,
    this.dropletRectOut,
  });

  final TabController controller;

  final double barHeight;

  /// 包住 TabBar 内容的 RepaintBoundary 键（FloatingTabPill 侧包裹）：
  /// 提供时做底栏同款内容捕获（标签纹理 1:1 合成进透镜），null 则透镜
  /// 只折射玻璃面
  final GlobalKey? contentCaptureKey;

  /// 水滴胶囊矩形逐帧输出（本地坐标，FloatingTabPill 侧消费做孔裁剪
  /// ——真实标签在水滴内让位捕获纹理，防按压放大时双影）
  final ValueNotifier<Rect?>? dropletRectOut;

  @override
  State<LiquidGlassTabIndicator> createState() =>
      _LiquidGlassTabIndicatorState();
}

class _LiquidGlassTabIndicatorState extends State<LiquidGlassTabIndicator>
    with SingleTickerProviderStateMixin {
  Ticker? _tickerC;
  Ticker get _ticker => _tickerC ??= createTicker(_onTick);
  Duration _lastFrame = Duration.zero;

  // 渲染位置/速度:弹簧追 controller 动画值
  double _pos = 0;
  double _posSpd = 0;
  // 形变量与速度:横向拉伸 _sx,纵向压扁 _sy(负值)
  double _sx = 0, _sxSpd = 0;
  double _sy = 0, _sySpd = 0;
  // controller 动画值与帧间速度差分
  double _animV = 0;
  double _animVel = 0;
  double? _lastAnimT;
  double? _lastAnimV;
  // 距上次 controller 动画回调的帧数(>2 视为停帧,速度清零)
  int _framesSinceAnim = 0;
  // 拖动换页(底栏同款):按下后位置直跟手指,松手吸附最近档并回弹
  bool _dragActive = false;
  double _dragBase = 0;
  double _dragPos = 0;
  double _dragVel = 0;
  int? _lastDragMs;
  double _tabW = 1;

  // 按压胀大（底栏水滴同款）：按下渐强、松手弹回，指数逼近
  // ease-out 手感；驱动胶囊横向胀大 + 纵向鼓出 + 边带折射增强
  bool _pressTarget = false;
  double _press = 0;

  /// 栏内容捕获（DropletContentCapture 公共类，底栏同构）：标签纹理
  /// 1:1 合成进透镜
  DropletContentCapture? _cap;
  GlobalKey? _capKey;

  @override
  void initState() {
    super.initState();
    _animV = widget.controller.animation!.value;
    _pos = _animV;
    widget.controller.animation!.addListener(_onAnim);
  }

  @override
  void didUpdateWidget(covariant LiquidGlassTabIndicator old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.animation!.removeListener(_onAnim);
      _animV = widget.controller.animation!.value;
      _pos = _animV;
      _posSpd = _animVel = 0;
      _lastAnimT = _lastAnimV = null;
      widget.controller.animation!.addListener(_onAnim);
    }
  }

  @override
  void dispose() {
    widget.controller.animation!.removeListener(_onAnim);
    _tickerC?.dispose();
    _cap?.dispose();
    super.dispose();
  }

  void _onAnim() {
    final v = widget.controller.animation!.value;
    final now = DateTime.now().microsecondsSinceEpoch / 1e6;
    if (_lastAnimT != null && _lastAnimV != null) {
      final dt = (now - _lastAnimT!).clamp(0.001, 0.05);
      _animVel = (v - _lastAnimV!) / dt;
    }
    _lastAnimT = now;
    _lastAnimV = v;
    _animV = v;
    _framesSinceAnim = 0;
    if (!_ticker.isActive) {
      _lastFrame = Duration.zero;
      _ticker.start();
    }
  }

  void _onDragStart(DragStartDetails d) {
    if (widget.controller.length < 2) return;
    _dragActive = true;
    _dragBase = widget.controller.index.toDouble();
    _dragPos = _dragBase;
    _dragVel = 0;
    _posSpd = 0;
    _lastDragMs = DateTime.now().millisecondsSinceEpoch;
    if (!_ticker.isActive) {
      _lastFrame = Duration.zero;
      _ticker.start();
    }
    setState(() {});
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_dragActive || d.primaryDelta == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final dt = ((now - (_lastDragMs ?? now - 16)) / 1000.0).clamp(0.004, 0.05);
    _lastDragMs = now;
    final n = widget.controller.length;
    final next = (_dragPos + d.primaryDelta! / _tabW).clamp(
      0.0,
      (n - 1).toDouble(),
    );
    _dragVel = _dragVel * 0.6 + ((next - _dragPos) / dt) * 0.4;
    _dragPos = next;
    setState(() {});
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragActive) return;
    _dragActive = false;
    final n = widget.controller.length;
    var target = _dragPos.round();
    // 甩动换页:速度方向上取下一个整档(底栏同款语义)
    if (_dragVel.abs() > 0.5) {
      target = _dragVel > 0 ? _dragPos.ceil() : _dragPos.floor();
    }
    target = target.clamp(0, n - 1);
    _animVel = _dragVel.clamp(-4.0, 4.0);
    _dragVel = 0;
    _lastDragMs = null;
    widget.controller.animateTo(target);
    if (!_ticker.isActive) {
      _lastFrame = Duration.zero;
      _ticker.start();
    }
    setState(() {});
  }

  void _onTick(Duration elapsed) {
    final rawDt = (elapsed - _lastFrame).inMicroseconds / 1e6;
    _lastFrame = elapsed;
    final dt = (rawDt <= 0 || rawDt > 0.05) ? 0.016 : rawDt;

    // 动画停帧后速度清零(controller 停止时不再回调,避免拉伸冻结)
    _framesSinceAnim++;
    if (_framesSinceAnim > 2) _animVel = 0;

    // 按压胀大:指数逼近目标(ease-out 手感,底栏 Curves.easeOut 等效)
    final pt = _pressTarget ? 1.0 : 0.0;
    _press += (pt - _press) * (1.0 - math.exp(-dt * 14));

    final vel = _dragActive ? _dragVel : _animVel;
    if (_dragActive) {
      // 拖拽中位置直跟手指,位置弹簧停用
      _pos = _dragPos;
      _posSpd = 0;
    } else {
      // 位置弹簧:追 controller 动画值(底栏 _move 同参)
      _posSpd += ((_animV - _pos) * 420 - _posSpd * 25.4) * dt;
      _pos += _posSpd * dt;
    }

    // 形变弹簧:速度归一(vn=|vel|/4)→ 横向拉伸 0.40、纵向压扁补偿 0.54,
    // 静止时弹簧回零(底栏拖拽同参)
    const defX = 0.40, compY = 0.54;
    final vn = (vel.abs() / 4.0).clamp(0.0, 1.0);
    _sxSpd += ((vn * defX - _sx) * 620 - _sxSpd * 22.9) * dt;
    _sx += _sxSpd * dt;
    _sySpd += ((-vn * defX * compY - _sy) * 620 - _sySpd * 22.9) * dt;
    _sy += _sySpd * dt;

    final settled = !_dragActive &&
        _animVel == 0 &&
        (_animV - _pos).abs() < 0.002 &&
        _posSpd.abs() < 0.001 &&
        _sx.abs() < 0.002 &&
        _sxSpd.abs() < 0.001 &&
        _sy.abs() < 0.002 &&
        _sySpd.abs() < 0.001 &&
        (_pressTarget ? _press > 0.985 : _press < 0.015);
    if (settled) {
      _pos = _animV;
      _posSpd = _sx = _sxSpd = _sy = _sySpd = 0;
      _press = pt;
      _ticker.stop();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // translucent:水滴层在最上,命中同时放行底层 TabBar——点击归 TabBar,
    // 横向拖动归水滴(底栏同款拖动换页手势)。Listener 抓按压胀大
    return Listener(
      onPointerDown: (_) {
        _pressTarget = true;
        if (!_ticker.isActive) {
          _lastFrame = Duration.zero;
          _ticker.start();
        }
        setState(() {});
      },
      onPointerUp: (_) {
        _pressTarget = false;
        if (!_ticker.isActive) {
          _lastFrame = Duration.zero;
          _ticker.start();
        }
        setState(() {});
      },
      onPointerCancel: (_) {
        _pressTarget = false;
        if (!_ticker.isActive) {
          _lastFrame = Duration.zero;
          _ticker.start();
        }
        setState(() {});
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        child: LayoutBuilder(builder: (context, constraints) {
          final tabCount = widget.controller.length.clamp(1, 999);
          final tabW = constraints.maxWidth / tabCount;
          _tabW = tabW;
          final dropH = (widget.barHeight * 0.8).clamp(28.0, 44.0);
          final sx = 1 + _sx;
          final sy = 1 + _sy;
          // 按压胀大（底栏 k 公式同构 2026-11-26 用户定稿）：横向
          // ×(1+0.39p)、纵向鼓出补偿 ×1.35——顶栏胶囊嵌在 pill 内，
          // 纵向钳到 pill 高防硬裁边
          final k = 1 + _press * 0.39;
          final hFactor = math.min(
            1 + _press * 0.39 * 1.35,
            widget.barHeight / dropH,
          );
          final w = (tabW - 8) * k;
          final h = dropH * hFactor;
          // 边带折射随按压 10→30dp（底栏 band 公式同构）：Xianyu 按压
          // 态 refractionHeight 接近水滴半径，镜缘弯折明显
          final isDark = Theme.of(context).brightness == Brightness.dark;
          // 液态透镜参数（底栏 _SlidingNavBottom 同配方）：depth=按压+速度
          // 分量（mf），band 10→30dp 随按压、refract 14/56×1.25 恒定全强度
          final velPx = (_dragActive ? _dragVel : _animVel).abs() * tabW;
          final dragMf =
              velPx > 45 ? ((velPx - 45) / 1400).clamp(0.0, 1.0) : 0.0;
          final mf = math.max(_press, dragMf);
          final tex = _cap?.texture;
          final barRect = tex?.rect;
          // 内容捕获（公共类）：按压/拖拽变形中跳过（歪纹理防烘焙）
          final capKey = widget.contentCaptureKey;
          if (capKey != null) {
            if (!identical(_capKey, capKey)) {
              _capKey = capKey;
              _cap?.dispose();
              _cap = DropletContentCapture(captureKey: capKey);
            }
            _cap!.schedule(context: context, busy: _pressTarget || _dragActive);
          }
          // 水滴胶囊矩形逐帧输出（孔裁剪消费）：本地坐标与 Positioned 同源
          final out = widget.dropletRectOut;
          if (out != null) {
            final left = _pos * tabW + 4 - (w - (tabW - 8)) / 2;
            final top = (constraints.maxHeight - h) / 2;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              final r = Rect.fromLTWH(left, top, w, h);
              if (out.value != r) out.value = r;
            });
          }
          return Stack(
            // 按压胀大允许越出槽位（Stack 默认 hardEdge 会裁掉 Bloom）
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: _pos * tabW + 4 - (w - (tabW - 8)) / 2,
                top: (constraints.maxHeight - h) / 2,
                width: w,
                height: h,
                child: IgnorePointer(
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(sx, sy, 1)
                      ..setEntry(0, 1,
                          (_dragActive ? _dragVel : _animVel).sign * _sx * 0.15),
                    // 液态水滴透镜（公共类 LiquidDropletLens，底栏静息/
                    // 按压水滴同一管线）：droplet 分支全表面放大+边带折射
                    //+色散+捕获标签纹理 1:1 合成+tint 动态反色+rim 高光
                    child: LiquidDropletLens(
                      radius: h / 2,
                      press: _press.clamp(0.0, 1.0),
                      depth: mf,
                      band: dropH * (10.0 + 20.0 * mf) / 56.0,
                      refract: dropH * 14.0 / 56.0 * 1.25,
                      chroma: 0.5,
                      isDark: isDark,
                      iconImage: tex?.image,
                      iconOrigin: tex?.rect.topLeft ?? Offset.zero,
                      iconSize: tex?.rect.size ?? Size.zero,
                      iconAccent: Theme.of(context).colorScheme.primary,
                      barTop: barRect == null ? 0 : barRect.top + 4,
                      barBottom: barRect == null ? 0 : barRect.bottom - 4,
                      gapBand: barRect == null
                          ? 0
                          : math.max(0.0, h / 2 - barRect.height / 2),
                    ),
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

/// 水滴玻璃面 rim 高光描边（公共类，底栏 _SlidingNavBottom 与顶栏
/// LiquidGlassTabIndicator 共用）：中央径向辉光 + 纵向透光/厚度阴影 +
/// 按压内阴影环。配方见各参数注释（2026-11-26 用户定稿）
class DropletEdgePainter extends CustomPainter {
  const DropletEdgePainter(this.progress, this.isDark,
      {this.thicknessShadow = true});

  final double progress;
  final bool isDark;

  /// 底部「厚度阴影」渐变开关：放大水滴（顶层 overlay/树内放大态）关闭——
  /// 用户反馈放大的水滴带阴影像烟熏圆；静息深色底座水滴保留
  final bool thicknessShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0) return;
    if (size.width <= 0 || size.height <= 0) return;
    final outer = Offset.zero & size;
    const white = Colors.white;

    // ② 中央径向高光：中心亮→外缘消失（Xianyu centerGlow radial）。
    // 白量 0.06-0.16：上轮 0.14-0.30 白膜把镜内折射糊成奶白平面
    final glow = 0.06 + 0.10 * p;
    canvas.drawRect(
      outer,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.08),
          radius: 0.9,
          colors: [
            white.withValues(alpha: glow),
            white.withValues(alpha: glow * 0.35),
            white.withValues(alpha: 0),
          ],
        ).createShader(outer),
    );

    // ③ 纵向渐变：顶部透光 → 底部厚度阴影（Xianyu verticalGradient）。
    // thicknessShadow=false（放大水滴）时底部黑量归零，只留顶部透光
    canvas.drawRect(
      outer,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            white.withValues(alpha: (isDark ? 0.04 : 0.05) + 0.02 * p),
            white.withValues(alpha: 0),
            Colors.black.withValues(
              alpha: thicknessShadow
                  ? (isDark ? 0.10 : 0.08) * (0.5 + 0.5 * p)
                  : 0,
            ),
          ],
        ).createShader(outer),
    );

    // ⑤ 内阴影（Xianyu floatingDockIndicatorOptics 同构）：radius =
    // 8dp·progress、黑 15%、整体 alpha = progress——玻璃厚度的贴边暗带
    // 随按压渐强。实现为外扩环模糊：环体在边界外侧 shadowR 带，模糊后
    // 内半跨进边界形成向内衰减的暗带，外半被外层 ClipRRect/ClipOval 裁
    // 掉。静息 p=0 不绘制（静息观感保持）
    final shadowR = 8.0 * p;
    if (shadowR > 0.5) {
      final ring = Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(
          RRect.fromRectAndRadius(outer, Radius.circular(size.height / 2)),
        )
        ..addRRect(
          RRect.fromRectAndRadius(
            outer.inflate(shadowR),
            Radius.circular(size.height / 2 + shadowR),
          ),
        );
      canvas.drawPath(
        ring,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.15 * p)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowR * 0.5),
      );
    }

    // ④ 环形 rim 已删除（用户否决）：暗色描边叠在 tint 上读成"一圈更黑
    // 的边"。圆界由 tint 对比自然显形，立体感只靠中心微亮+底部厚度
    // ⑥ 左上镜面反光弧已删除（用户否决）：小圆上读成左侧一道怪弧线
  }

  @override
  bool shouldRepaint(DropletEdgePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.isDark != isDark;
}
