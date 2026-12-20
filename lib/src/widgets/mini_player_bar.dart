import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageFilter, PictureRecorder;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/settings.dart';
import '../core/application_logger.dart';
import '../player/player_provider.dart';
import '../theme/theme_icon.dart';
import '../theme/theme_store.dart' show themeLibraryProvider;
import '../theme/theme_tint.dart';
import 'xianyu_glass.dart';
import 'blur_budget.dart';
import 'chrome_glass_frame.dart';
import 'ui_image_safe_dispose.dart';
import '../navigation/routes.dart'
    show appRouter, openPlayer, playerOpenNotifier;
import 'cover_hero.dart';
import 'cover_image.dart';
import 'flying_cover.dart';
import 'predictive_cover_return.dart';
import 'play_pause_icon.dart';
import 'press_scale.dart';
import 'glass_settings.dart';
import 'liquid_droplet_lens.dart' show LiveLiquidSurface;
export 'liquid_droplet_lens.dart' show LiveLiquidSurface;

final batchBarLiftProvider = StateProvider<double>((ref) => 0.0);

/// 播放槽是否配置了自定义主题图（配置了就走平滑切换，未配置走形变）
bool _hasCustomPlayIcon(WidgetRef ref) =>
    ref.watch(themeLibraryProvider).themeIcon('player.play') != null;

Widget playbarGlassSurface(
  BuildContext context,
  WidgetRef ref, {
  required Widget child,
  double radius = 999,
}) {
  final lowPerf = ref.watch(
    settingsProvider.select(
      (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
    ),
  );
  final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);
  final wallpaper = wallpaperGlassActive(ref);
  // 壁纸模式与悬浮顶栏同轨：液态开即上液态（顶栏液态判断无壁纸排除）
  final liquid =
      (ref.watch(settingsProvider.select((s) => s.valueOrNull?.liquidGlass)) ??
          true) &&
      !lowPerf;

  if (liquid) {
    final quality = liquidGlassQualitySetting(ref);
    final glass = XianyuGlass(
      radius: radius,
      // chrome 缓存帧：mini 条是 shell 常驻 chrome 条之一，与底栏/悬浮
      // 顶栏同轨。push 二级页（如设置）时条在跑隐藏动画，逐帧 opacity
      // 变化会让液态 shader backdrop 层每帧重采样（我的⇄设置转场 raster
      // 三连卡主源）；缓存帧裁剪无采样，落定后交叉淡回实时渲染
      useChromeFrame: true,
      refract: xianyuRefractOf(quality),
      chroma: xianyuChromaOf(quality),
      blurSigma: surfaceBlurSigma(
        base: xianyuBackdropBlurOf(quality),
        budget: budget,
        type: BlurSurfaceType.bottomBar,
        crispAtRest: true,
      ),
      backgroundColor: themeTint(
        ref,
        'mini.bar',
        xianyuSurfaceTint(context, ref, quality),
      ),
      specular: xianyuSpecularOf(quality),
      edgeAmount: xianyuEdgeOf(quality),
      saturation: xianyuSaturationOf(quality),
      // 不用 alwaysLive：恒每帧重建 shader backdrop 层在新安卓真机
      // （Impeller）上采样读暗（均匀发灰）；idle 静帧、滚动/拖拽恢复
      // 波动，与底栏/条带垫同构（彼等保留层复用采样正常，互为对照）
      child: child,
    );
    // 不画悬浮投影：投影在 shader backdrop 采样范围内，新安卓真机
    // （Impeller）折射把投影环拉进采样区整条读暗（拖到屏幕顶部依旧黑，
    // 位置无关=自含型采样；旧设备无此现象）；液态底栏/条带垫均无投影
    // 且正常，互为对照
    return liquidGlassShell(context, child: glass, radius: radius);
  }

  final isDark = Theme.of(context).brightness == Brightness.dark;
  // 壁纸模式同步顶栏材质：不实底，恒走组件色块
  final solid = !wallpaper && glassShouldUseSolid(ref, lowPerf: lowPerf);
  final bg = solid
      ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
      : (wallpaper
            ? wallpaperGlassFill(context, ref)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.white.withValues(alpha: 0.52)));
  final fill = (solid || wallpaper) ? bg : surfaceFillWithBudget(bg, budget);
  final border = isDark
      ? Colors.white.withValues(alpha: 0.12)
      : Colors.white.withValues(alpha: 0.40);
  final navFloating =
      (ref.watch(
            settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
          ) ??
          false) ||
      (ref.watch(
            settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar),
          ) ??
          false);
  final sigma = navFloating ? frostedBlurSigma(ref) : navSurfaceBlurSigma(ref);
  final surface = Container(
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      // 壁纸模式同步顶栏材质：顶栏无描边
      border: wallpaper ? null : Border.all(color: border),
      // 投影按材质区分：液态分支保留（见 liquid 分支）；毛玻璃/液态降级
      // 材质不画——影子带会落进底栏玻璃采样区被玻璃化成灰黑横带（顶栏
      // 上方无投影所以干净，唯独底栏背锅）；实底（玻璃全关）无 backdrop
      // 采样，保留投影做与页面内容的层级分离
      boxShadow: solid ? navFloatShadows(context, ref) : const [],
    ),
    child: child,
  );
  if (solid) return surface;
  // 静态帧方案：显隐/转场动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
  // （同 glass_appbar 顶栏）
  return RepaintBoundary(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        // 不并入 navGlassKey 共享回读组：新安卓真机（Impeller）组捕获
        // 对紧邻堆叠的成员行为异常（悬浮底栏整条读黑）；独立回读
        // 换取正确性
        child: surface,
      ),
    ),
  );
}

/// mini 播放条拖放位置存储：横竖屏各自记忆并持久化（SharedPreferences），
/// 重启保留；「位置固定」开启后按当前方向恢复记忆位置并锁死
class MiniBarPositionStore {
  MiniBarPositionStore._();

  static Offset? _portrait;
  static Offset? _landscape;
  static Future<void>? _hydration;
  static const _kPortrait = 'miniBarPosPortrait';
  static const _kLandscape = 'miniBarPosLandscape';

  /// 首次访问时从磁盘水合（幂等）
  static Future<void> hydrate() {
    return _hydration ??= () async {
      final prefs = await SharedPreferences.getInstance();
      _portrait = _parse(prefs.getString(_kPortrait));
      _landscape = _parse(prefs.getString(_kLandscape));
    }();
  }

  static Offset? get(bool landscape) => landscape ? _landscape : _portrait;

  static void set(bool landscape, Offset? pos) {
    if (landscape) {
      _landscape = pos;
    } else {
      _portrait = pos;
    }
    unawaited(_write(landscape ? _kLandscape : _kPortrait, pos));
  }

  static Future<void> _write(String key, Offset? pos) async {
    final prefs = await SharedPreferences.getInstance();
    if (pos == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(
        key,
        '${pos.dx.toStringAsFixed(1)},${pos.dy.toStringAsFixed(1)}',
      );
    }
  }

  static Offset? _parse(String? raw) {
    if (raw == null) return null;
    final parts = raw.split(',');
    if (parts.length != 2) return null;
    final dx = double.tryParse(parts[0]);
    final dy = double.tryParse(parts[1]);
    if (dx == null || dy == null) return null;
    return Offset(dx, dy);
  }
}

class MiniPlayerBar extends ConsumerStatefulWidget {
  const MiniPlayerBar({
    super.key,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
    this.registerTarget = true,
    this.heroTag = 'player-cover',
    this.degraded = false,
  });

  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final VoidCallback? onPanCancel;

  final bool registerTarget;

  final String? heroTag;

  /// 磨砂降级：透明度<1 的淡入淡出窗口内产生 saveLayer，ImageFilter.shader
  /// 在其中采样图层自身内容（空）会渲染出黑底；普通 blur 不受 saveLayer
  /// 影响，故该窗口降级磨砂卡，其余时刻（含普通页面转场）保持实时液态
  final bool degraded;

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  String? _lastSpinPath;

  final GlobalKey _coverKey = GlobalKey();

  /// 玻璃面测量键：供 chrome 帧裁剪条定位本面屏幕矩形（mini 条在 UI 缩放
  /// 子树外，localToGlobal 即外层逻辑屏幕坐标，与帧区域同口径）
  final GlobalKey _glassMeasureKey = GlobalKey();

  // ── chrome 帧快照背板（嵌套 backdrop 读黑免疫）────────────────────
  // 本面是 blur+shader 双 BackdropFilter 嵌套结构，shader 对嵌套 backdrop
  // 的实时采样在本机 Impeller 上静息读黑（四轮真机实证）；chrome 缓存帧
  // 裁剪条（预模糊）走 shader uSnapOn 快照分支——合成期零 backdrop 依赖，
  // 与顶层水滴透镜同一免疫路径。帧更新沿低频跟随（滚动 50ms 节流/落定
  // 补抓），帧置空保旧条（冻结好过回退实时采样读黑）
  ui.Image? _snapTex;
  Rect _snapRect = Rect.zero;
  double _snapDpr = 0;
  int _dbgSnaps = 0;
  // 上次快照对应的本面屏幕矩形/模糊档位：位置、尺寸、材质档位变化时
  // 触发重裁（否则裁剪条仍按旧位置/旧 sigma 采样，条移动后错位）
  Rect _snapGlobal = Rect.zero;
  double _snapSigma = -1;
  bool _snapCheckScheduled = false;

  Rect _coverRect = Rect.zero;
  Rect Function()? _targetProvider;

  Rect Function()? _returnSourceProvider;
  Rect Function()? _returnTargetProvider;

  Offset? _pos;

  GoRouter? _router;

  bool get _isLandscape =>
      MediaQuery.of(context).size.width >=
      MediaQuery.of(context).size.height * 1.05;

  /// 位置固定（外观设置「mini播放条」分组）：开启后不可拖拽、固定在该
  /// 方向记忆的拖放位置（无记忆则默认位）。仅宿主 mini 条生效；播放页
  /// 内嵌条（onPanUpdate 外接）有自己的拖拽展开语义，不受此开关约束
  bool get _posLocked {
    if (widget.onPanUpdate != null) return false;
    final s = ref.read(settingsProvider).valueOrNull;
    return (_isLandscape
        ? (s?.miniBarLockLandscape ?? false)
        : (s?.miniBarLockPortrait ?? false));
  }

  /// 横屏播放条档位高度：0 小 / 1 标准 / 2 大 / 3 更大；竖屏恒为标准
  static const List<double> _barHeights = [46.0, 58.0, 72.0, 88.0];

  double get _barH {
    final v = ref.read(settingsProvider).valueOrNull?.landscapeBarSize ?? 1;
    return _isLandscape ? _barHeights[v.clamp(0, 3)] : 58.0;
  }

  double get _barWidth {
    final w = MediaQuery.of(context).size.width;
    if (!_isLandscape) return w - 36.0;
    // 档位宽度倍率比高度略陡：换档横向长度变化更可感
    final v = ref.read(settingsProvider).valueOrNull?.landscapeBarSize ?? 1;
    const widthFactors = [0.85, 1.0, 1.28, 1.62];
    final scaled = math.min(w * 0.55, 520.0) * widthFactors[v.clamp(0, 3)];
    return math.min(scaled, w - 12.0);
  }

  double get _defaultLeft {
    final w = MediaQuery.of(context).size.width;
    if (!_isLandscape) return 18.0;
    final barW = _barWidth;
    return ((w - barW) / 2.0).clamp(6.0, math.max(6.0, w - barW - 6.0));
  }

  double get _defaultTop {
    final size = MediaQuery.of(context).size;
    final padding = MediaQuery.of(context).padding;
    final batchLift = ref.read(batchBarLiftProvider);
    return size.height - padding.bottom - _barH - 12.0 - batchLift;
  }

  bool? _lastLandscape;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.onPanUpdate == null && _router == null) {
      _router = appRouter;
      _router!.routerDelegate.addListener(_onRouteChanged);
    }
    final landscape = _isLandscape;
    if (_lastLandscape == null) {
      // 首次进入：异步水合磁盘记忆位并恢复；锁定时由 build 走锁定位置路径
      unawaited(
        MiniBarPositionStore.hydrate().then((_) {
          if (!mounted) return;
          setState(() {
            final p = MiniBarPositionStore.get(_isLandscape);
            if (p != null && !_posLocked) {
              _pos = _clampToPageGeometry(p);
            }
          });
        }),
      );
    } else if (_lastLandscape != landscape) {
      // 方向切换：横竖屏位置独立，恢复另一方向各自的记忆位置
      final p = MiniBarPositionStore.get(landscape);
      _pos = (p == null || _posLocked) ? null : _clampToPageGeometry(p);
    }
    _lastLandscape = landscape;
  }

  Offset _clampToPageGeometry(Offset p) {
    final size = MediaQuery.of(context).size;
    final padding = MediaQuery.of(context).padding;
    final barW = _barWidth;
    final barH = _barH;
    const minLeft = 6.0;
    final maxLeft = size.width - barW - 6.0;
    final minTop = padding.top + 6.0;
    const bottomInset = 12.0;
    final batchLift = ref.read(batchBarLiftProvider);
    final maxTop =
        size.height - padding.bottom - barH - bottomInset - batchLift;
    return Offset(
      p.dx.clamp(minLeft, maxLeft > minLeft ? maxLeft : minLeft),
      p.dy.clamp(minTop, maxTop > minTop ? maxTop : minTop),
    );
  }

  void _onRouteChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    if (ref.read(playerProvider).isPlaying) _spin.repeat();
    // chrome 帧快照背板接线：首查（帧可能先于挂载就绪）+ 更新沿跟随
    chromeGlassFrame.addListener(_onChromeFrameChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateSnapBackdrop();
    });
  }

  @override
  void dispose() {
    chromeGlassFrame.removeListener(_onChromeFrameChanged);
    final old = _snapTex;
    _snapTex = null;
    if (old != null) {
      // 两帧延迟释放（口径同更新路径与 chrome 帧链：paint/raster 可能仍
      // 持旧引用）
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(old);
        });
      });
    }
    _spin.dispose();
    _router?.routerDelegate.removeListener(_onRouteChanged);
    final p = _targetProvider;
    if (p != null) FlyingCover.instance.unregisterTarget(p);
    final rs = _returnSourceProvider;
    if (rs != null) PredictiveCoverReturn.instance.unregisterSource(rs);
    final rt = _returnTargetProvider;
    if (rt != null) PredictiveCoverReturn.instance.unregisterTarget(rt);
    super.dispose();
  }

  void _syncSpin({
    required bool isPlaying,
    required bool resolving,
    required String path,
  }) {
    if (path != _lastSpinPath) {
      _spin.stop();
      _spin.value = 0;
      _lastSpinPath = path;
      if (isPlaying && !resolving) _spin.repeat();
      return;
    }
    if (isPlaying && !resolving && !_spin.isAnimating) {
      _spin.repeat();
    } else if ((!isPlaying || resolving) && _spin.isAnimating) {
      _spin.stop();
    }
  }

  void _updateCoverTarget() {
    final ctx = _coverKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _coverRect = box.localToGlobal(Offset.zero) & box.size;

    final fp = _targetProvider;
    if (widget.registerTarget) {
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      if (!isCurrent) {
        if (fp != null) {
          FlyingCover.instance.unregisterTarget(fp);
          _targetProvider = null;
        }
      } else {
        _targetProvider ??= () {
          final c = _coverKey.currentContext;
          final b = c?.findRenderObject() as RenderBox?;
          if (b == null || !b.hasSize || !b.attached) return _coverRect;
          return b.localToGlobal(Offset.zero) & b.size;
        };
        FlyingCover.instance.registerTarget(_targetProvider!);
      }
    } else if (fp != null) {
      FlyingCover.instance.unregisterTarget(fp);
      _targetProvider = null;
    }

    _syncReturnRegistration();
  }

  void _syncReturnRegistration() {
    // 返回目标（PredictiveCoverReturn.targetRect）由 MiniPlayerOverlay 宿主
    // 常驻注册（跟手拖拽位置）：条子树在播放页打开期间会被整树卸载
    // （_barGone），注册挂在子树里会在手势飞回时全部清空、落进左下兜底
    final internal = widget.onPanUpdate == null;
    if (!internal) return;
    if (playerOpenNotifier.value) {
      final s = _returnSourceProvider;
      if (s != null) {
        PredictiveCoverReturn.instance.unregisterSource(s);
        _returnSourceProvider = null;
      }
      return;
    }
    final provider = _returnSourceProvider ??= () => _coverRect;
    final c = ref.read(playerProvider).current;
    PredictiveCoverReturn.instance.registerSource(
      songPath: c?.path,
      networkUrl: c?.coverUrl,
      rectProvider: provider,
    );
  }

  void _defaultPanUpdate(DragUpdateDetails d) {
    final size = MediaQuery.of(context).size;
    final padding = MediaQuery.of(context).padding;
    final barW = _barWidth;
    final barH = _barH;
    const minLeft = 6.0;
    final maxLeft = size.width - barW - 6.0;
    final minTop = padding.top + 6.0;
    const bottomInset = 12.0;
    final batchLift = ref.read(batchBarLiftProvider);
    final maxTop =
        size.height - padding.bottom - barH - bottomInset - batchLift;
    final current = _pos ?? Offset(_defaultLeft, _defaultTop);
    setState(() {
      _pos = Offset(
        (current.dx + d.delta.dx).clamp(minLeft, maxLeft),
        (current.dy + d.delta.dy).clamp(minTop, maxTop),
      );
    });
  }

  void _defaultPanEnd(DragEndDetails d) {
    final current = _pos ?? Offset(_defaultLeft, _defaultTop);
    final defaultPos = Offset(_defaultLeft, _defaultTop);
    if ((current - defaultPos).distance < 60.0) {
      setState(() => _pos = null);
    }
    // 记忆（含持久化）当前方向拖放位；贴近默认位时记 null 回默认
    MiniBarPositionStore.set(_isLandscape, _pos);
  }

  void _handlePanStart(DragStartDetails d) {
    setGlobalDragging(true);
    widget.onPanStart?.call(d);
  }

  void _handlePanUpdate(DragUpdateDetails d) {
    if (widget.onPanUpdate != null) {
      widget.onPanUpdate!(d);
    } else {
      _defaultPanUpdate(d);
    }
  }

  void _handlePanEnd(DragEndDetails d) {
    releaseGlobalDragging();
    if (widget.onPanEnd != null) {
      widget.onPanEnd!(d);
    } else {
      _defaultPanEnd(d);
    }
    // 拖拽期间 chrome 抓帧被门控拦截，松手后补抓一帧让滚动条带覆盖
    // mini 条新位置（裁剪条随位置重裁，帧区域须同步跟上）
    schedule();
  }

  void _handlePanCancel() {
    releaseGlobalDragging();
    widget.onPanCancel?.call();
    schedule();
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(
      playerProvider.select(
        (s) => (
          current: s.current,
          playing: s.isPlaying,
          duration: s.duration,
          resolving: s.resolving,
        ),
      ),
    );
    ref.watch(batchBarLiftProvider);
    final current = p.current;
    if (current == null) return const SizedBox.shrink();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateCoverTarget();
    });

    _syncSpin(isPlaying: p.playing, resolving: p.resolving, path: current.path);

    final scheme = Theme.of(context).colorScheme;
    final isPlaying = p.playing;

    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    // 壁纸模式与悬浮顶栏同轨：液态开即上液态（顶栏液态判断无壁纸排除）
    final liquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.liquidGlass),
            ) ??
            true) &&
        !lowPerf;
    if (liquid) _scheduleSnapCheck();
    final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);

    // 横屏播放条档位（竖屏恒标准）：watch 触发换档重建，几何回调经 _barH 读取
    final barSize = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.landscapeBarSize ?? 1),
    );
    // 位置固定开关：watch 触发即时上锁/解锁重建（上锁时条动画弹回默认位）
    final posLocked =
        ref.watch(
          settingsProvider.select((s) {
            final v = s.valueOrNull;
            return _isLandscape
                ? (v?.miniBarLockLandscape ?? false)
                : (v?.miniBarLockPortrait ?? false);
          }),
        ) &&
        widget.onPanUpdate == null;
    final barH = _isLandscape ? _barHeights[barSize.clamp(0, 3)] : 58.0;
    final k = barH / 58.0;
    final coverSize = barH - 12.0;

    final cover = _RotatingDisc(
      key: _coverKey,
      current: current,
      duration: p.duration,
      spin: _spin,
      size: coverSize,
    );
    final coverWidget = (widget.heroTag == null)
        ? cover
        : Hero(
            tag: widget.heroTag!,
            flightShuttleBuilder: (ctx, animation, direction, fromCtx, toCtx) {
              return PlayerCoverShuttle(
                animation: animation,
                songPath: current.path,
                networkUrl: current.coverUrl,
                fromRadius: coverSize / 2,
                toRadius: 28,
                borderColor: Colors.white.withValues(alpha: 0.18),
                shadow: BoxShadow(
                  color: Theme.of(
                    ctx,
                  ).colorScheme.primary.withValues(alpha: 0.28),
                  blurRadius: 36,
                  spreadRadius: 2,
                ),
              );
            },
            child: cover,
          );

    // 顶层宿主模式（MaterialApp.builder）下无 Material 祖先，
    // Text 会落入 Flutter 的 _errorTextStyle（红字+黄色双下划线），
    // 显式提供与 Material 环境一致的默认文字样式
    final content = DefaultTextStyle(
      style: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
        child: Row(
          children: [
            coverWidget,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    current.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14 * k,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11 * k,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: themeSlotIcon(
                  ref,
                  'player.prev',
                  fallback: Icons.skip_previous,
                  size: 22 * k,
                ),
                iconSize: 22 * k,
                // 档位条高可低至 46：放宽默认 48 最小约束防溢出
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () => ref.read(playerProvider.notifier).previous(),
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                // 播放/暂停切换：无自定义主题图走形变过渡；有自定义图
                // 无法形变，退回缩小淡入的平滑切换
                icon: _hasCustomPlayIcon(ref)
                    ? AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: animation,
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(isPlaying),
                          child: themeSlotIcon(
                            ref,
                            'player.play',
                            fallback: isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                            size: 26 * k,
                            color: scheme.primary,
                          ),
                        ),
                      )
                    : PlayPauseMorphIcon(
                        playing: isPlaying,
                        size: 26 * k,
                        color: scheme.primary,
                      ),
                iconSize: 26 * k,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () =>
                    ref.read(playerProvider.notifier).toggle(origin: 'miniBar'),
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: themeSlotIcon(
                  ref,
                  'player.next',
                  fallback: Icons.skip_next,
                  size: 22 * k,
                ),
                iconSize: 22 * k,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () => ref.read(playerProvider.notifier).next(),
              ),
            ),
          ],
        ),
      ),
    );

    // 淡入/还原首帧的采样黑闪由 overlay 层 0.01 保底持续绘制 +
    // XianyuGlass 预烘焙图续展兜住，液态面保持实时玻璃不切实底
    final bar = PressableScale(
      pressScale: 0.92,
      child: GestureDetector(
        // 位置固定：不挂 pan 手势，条恒在默认位置（点击进播放页不受影响）
        onPanStart: posLocked ? null : _handlePanStart,
        onPanUpdate: posLocked ? null : _handlePanUpdate,
        onPanEnd: posLocked ? null : _handlePanEnd,
        onPanCancel: posLocked ? null : _handlePanCancel,
        onTap: () {
          final ro = _coverKey.currentContext?.findRenderObject();
          if (ro is RenderBox && ro.hasSize) {
            final from = ro.localToGlobal(Offset.zero) & ro.size;
            unawaited(
              FlyingCover.instance.launch(
                fromRect: from,
                songPath: current.path,
                networkUrl: current.coverUrl,
                // 网盘条目无 URL 封面：预探/兜底命中的内嵌封面
                // 本地路径作为飞行源，否则飞行副本只能用占位块
                thumbPath: current.coverPath,
                radius: coverSize / 2,
                // 飞入播放页期间隐藏目的地真封面，落地才露出
                hideTarget: true,
                targetProvider: () =>
                    FlyingCover.instance.outboundTargetProvider?.call() ?? from,
              ),
            );
          }
          openPlayer();
        },
        behavior: HitTestBehavior.opaque,
        child: liquid
            ? _liquidSurface(context, content)
            : _frostedSurface(
                context,
                content,
                lowPerf: lowPerf,
                budget: budget,
              ),
      ),
    );

    if (widget.onPanUpdate == null) {
      if (playerOpenNotifier.value) {
        final p = _targetProvider;
        if (p != null) {
          FlyingCover.instance.unregisterTarget(p);
          _targetProvider = null;
        }
        return const SizedBox.shrink();
      }
      // 锁定＝固定在该方向记忆的拖放位置（无记忆则默认位）；解锁恢复
      // 可拖拽，拖放位置实时记忆并持久化
      final lockedPos = posLocked
          ? _clampToPageGeometry(
              MiniBarPositionStore.get(_isLandscape) ??
                  Offset(_defaultLeft, _defaultTop),
            )
          : Offset(_defaultLeft, _defaultTop);
      return Stack(
        children: [
          AnimatedPositioned(
            duration: (posLocked || _pos == null)
                ? const Duration(milliseconds: 320)
                : Duration.zero,
            curve: Curves.easeOutCubic,
            left: posLocked ? lockedPos.dx : (_pos?.dx ?? _defaultLeft),
            top: posLocked ? lockedPos.dy : (_pos?.dy ?? _defaultTop),
            width: _barWidth,
            child: bar,
          ),
        ],
      );
    }

    return bar;
  }

  void _onChromeFrameChanged() {
    if (!mounted) return;
    _updateSnapBackdrop();
  }

  LiquidGlassQuality _readQuality() =>
      ref.read(settingsProvider).valueOrNull?.liquidGlassQuality ??
      LiquidGlassQuality.medium;

  void _scheduleSnapCheck() {
    if (_snapCheckScheduled) return;
    _snapCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _snapCheckScheduled = false;
      if (!mounted) return;
      _syncSnapGeometry();
    });
  }

  /// 位置/尺寸/旋转/材质档位变化后按当前几何重裁快照条带，并安排 chrome
  /// 补抓——滚动补帧区域由 mini 条当前位置决定，帧本身也须跟上
  void _syncSnapGeometry() {
    final ro = _glassMeasureKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      return;
    }
    final global = ro.localToGlobal(Offset.zero) & ro.size;
    if (global.isEmpty) return;
    final sigma = xianyuBackdropBlurOf(_readQuality());
    if (global == _snapGlobal && sigma == _snapSigma) return;
    _updateSnapBackdrop();
    // 隐式位移动画/拖动中几何逐帧变化：继续在每帧后复核直到稳定
    _scheduleSnapCheck();
    schedule();
  }

  void _dropSnapBackdrop() {
    final old = _snapTex;
    final hadSnap = old != null || !_snapRect.isEmpty;
    _snapTex = null;
    _snapRect = Rect.zero;
    _snapDpr = 0;
    if (hadSnap && mounted) setState(() {});
    if (old != null) {
      // 两帧延迟释放（口径同更新路径与 chrome 帧链：paint/raster 可能
      // 仍持旧引用）
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(old);
        });
      });
    }
  }

  /// chrome 帧常驻 backdrop 裁剪条生产：从最新缓存帧裁出本面屏幕区域
  /// （外扩模糊采样余量）预模糊成小图。调用沿 = 帧更新沿（帧侧 50ms 滚动
  /// 节流/落定补抓/冷启动首抓）+ 本面位置/尺寸/档位变化沿。mini 条在 UI
  /// 缩放子树外，屏幕矩形与帧区域同口径（外层逻辑坐标）
  void _updateSnapBackdrop() {
    final ro = _glassMeasureKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      return;
    }
    final global = ro.localToGlobal(Offset.zero) & ro.size;
    if (global.isEmpty) return;
    // 本面 blur sigma 与 LiquidGlassSurface 同源（液态材质档位）；非 build
    // 路径用 read，避免在监听/帧回调中 watch 依赖
    final sigma = xianyuBackdropBlurOf(_readQuality());
    final geomSame = global == _snapGlobal && sigma == _snapSigma;
    _snapGlobal = global;
    _snapSigma = sigma;
    final frame = chromeGlassFrame.value;
    final frameRegion = frame?.region;
    if (frame == null ||
        !imageAlive(frame.image) ||
        (frameRegion != null && frameRegion.isEmpty)) {
      // 帧失效（换页签清帧/尚未抓到）：旧条带是上一稳态内容，宁缺勿错，
      // 清空走实时/兜底路径，待新帧到达再恢复
      _dropSnapBackdrop();
      return;
    }
    final frameBounds = frameRegion != null
        ? frameRegion.intersect(Offset.zero & frame.logicalSize)
        : Offset.zero & frame.logicalSize;
    if (frameBounds.isEmpty) {
      _dropSnapBackdrop();
      return;
    }
    final frameOrigin = frameRegion?.topLeft ?? Offset.zero;
    // 外扩余量：blur 在裁剪边缘向外读透明产生暗边——外扩带把伪影推出
    // 玻璃矩形（shader 折射向内采样，玻璃矩形内读不到外扩带）
    final pad = sigma * 2 + 12.0;
    // 与帧有效范围求交（整屏帧边界 = logicalSize；区域帧 = frameRegion），
    // 防止贴边 mini 条外扩带越出源图产生透明/暗边
    final clipped = global.inflate(pad).intersect(frameBounds);
    if (clipped.isEmpty || clipped.width < 4 || clipped.height < 4) {
      _dropSnapBackdrop();
      return;
    }
    final dpr = frame.dpr;
    final w = (clipped.width * dpr).round();
    final h = (clipped.height * dpr).round();
    if (w <= 0 || h <= 0) return;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        frame.image,
        Rect.fromLTWH(
          (clipped.left - frameOrigin.dx) * dpr,
          (clipped.top - frameOrigin.dy) * dpr,
          clipped.width * dpr,
          clipped.height * dpr,
        ),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()
          ..filterQuality = FilterQuality.medium
          // 裁剪条为物理分辨率画布（无变换），sigma 须乘 dpr 才与 live
          // 路径 BackdropFilterLayer 的逻辑 sigma 观感一致
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma * dpr,
            sigmaY: sigma * dpr,
          ),
      );
      // Picture 用完即弃（toImageSync 产物已驻留 GPU，光栅不依赖录制
      // 记录）：不 dispose 会在滚动 50ms 高频生产下堆积原生资源
      final picture = recorder.endRecording();
      final ui.Image img;
      try {
        img = picture.toImageSync(w, h);
      } finally {
        picture.dispose();
      }
      assert(() {
        _dbgSnaps++;
        if (_dbgSnaps <= 3 || _dbgSnaps % 30 == 0) {
          AppLog.debug(
            'glass-diag',
            '[mini-bar-snap] strip#$_dbgSnaps clipped=$clipped dpr=$dpr '
                'frame=${frame.image.width}x${frame.image.height} '
                'frameRegion=${frame.region} global=$global sigma=$sigma',
          );
        }
        return true;
      }());
      final old = _snapTex;
      setState(() {
        _snapTex = img;
        _snapRect = clipped;
        _snapDpr = dpr;
      });
      if (old != null) {
        // 两帧延迟释放（口径同 chrome 帧链：paint 可能仍持旧引用）
        SchedulerBinding.instance.addPostFrameCallback((_) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            disposeImageSafe(old);
          });
        });
      }
    } catch (_) {
      // 同几何下生产失败保留旧条，无条时 surface 回退实时路径；
      // 位置/档位已变时旧条已错位，必须清掉等下一帧
      if (!geomSame) _dropSnapBackdrop();
    }
  }

  Widget _liquidSurface(BuildContext context, Widget content) {
    final quality = liquidGlassQualitySetting(ref);
    return SizedBox(
      key: _glassMeasureKey,
      height: _barH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: globalIsDragging,
            builder: (context, dragging, _) => dragging
                ? const Positioned(
                    left: 2,
                    top: 2,
                    width: 1,
                    height: 1,
                    child: ColoredBox(color: Color(0x02000000)),
                  )
                : const SizedBox.shrink(),
          ),
          // 不画悬浮投影：黑影子直接垫在 shader backdrop 采样区背后，新
          // 安卓真机（Impeller）把影子读进采样整条均匀发灰（比无投影的
          // 液态顶栏/底栏都黑一点；拖到屏幕顶部依旧黑=影子随条走，位置
          // 无关）；描边由 liquidGlassShell 的 rim 承担，与顶栏/底栏同源
          liquidGlassShell(
            context,
            radius: 999,
            child: LiveLiquidSurface(
              radius: _barH / 2,
              refract: xianyuRefractOf(quality),
              chroma: xianyuChromaOf(quality),
              blurSigma: xianyuBackdropBlurOf(quality),
              // chrome 帧快照背板：本面嵌套 backdrop 实时采样本机静息读黑
              // （见 _updateSnapBackdrop 注），走 shader uSnapOn 免疫路径；
              // null（帧未就绪）时 shader 回退实时采样
              snapshotImage: _snapTex,
              snapshotOriginPx: Offset(
                _snapRect.left * _snapDpr,
                _snapRect.top * _snapDpr,
              ),
              snapshotExtentPx: Size(
                _snapRect.width * _snapDpr,
                _snapRect.height * _snapDpr,
              ),
              backgroundColor: themeTint(
                ref,
                'mini.bar',
                xianyuSurfaceTint(context, ref, quality),
              ),
              specular: xianyuSpecularOf(quality),
              edgeAmount: xianyuEdgeOf(quality),
              saturation: xianyuSaturationOf(quality),
              degraded: widget.degraded,
              child: content,
            ),
          ),
        ],
      ),
    );
  }

  Widget _frostedSurface(
    BuildContext context,
    Widget content, {
    bool lowPerf = false,
    BlurBudget? budget,
    bool forceSolid = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wallpaper = wallpaperGlassActive(ref);
    // 壁纸模式同步顶栏材质：不实底，恒走组件色块
    final solid =
        !wallpaper &&
        (forceSolid || glassShouldUseSolid(ref, lowPerf: lowPerf));
    final bg = solid
        ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
        : (wallpaper
              ? wallpaperGlassFill(context, ref)
              : (isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.52)));
    final border = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.40);
    // 壁纸模式同步顶栏材质：顶栏无主题槽位，组件色块不被主题覆盖
    final fill = wallpaper
        ? bg
        : themeTint(
            ref,
            'mini.bar',
            (budget == null || solid || wallpaper)
                ? bg
                : surfaceFillWithBudget(bg, budget),
          );
    final navFloating =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
            ) ??
            false) ||
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar),
            ) ??
            false);
    final sigma = navFloating
        ? frostedBlurSigma(ref)
        : navSurfaceBlurSigma(ref);
    final surface = Container(
      height: _barH,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        // 壁纸模式同步顶栏材质：顶栏无描边
        border: wallpaper ? null : Border.all(color: border),
        // 投影按材质区分（同主 mini）：毛玻璃/降级材质不画，防灰黑横带；
        // 实底（玻璃全关）无 backdrop 采样，保留投影
        boxShadow: solid ? navFloatShadows(context, ref) : const [],
      ),
      child: content,
    );
    if (solid) return surface;
    // 静态帧方案：显隐/转场动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
    // （同 glass_appbar 顶栏）
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          // 与顶栏/底栏共享一次 backdrop 回读（同 sigma、区域不重叠）
          backdropGroupKey: navGlassKey,
          child: surface,
        ),
      ),
    );
  }
}

class _RotatingDisc extends ConsumerWidget {
  const _RotatingDisc({
    super.key,
    required this.current,
    required this.duration,
    required this.spin,
    this.size = 46.0,
  });

  final QueueItem current;
  final double duration;
  final AnimationController spin;

  /// 外径（含进度环）；内封面 = size - 2×环距
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final progress = duration <= 0
        ? 0.0
        : (position / duration).clamp(0.0, 1.0);
    final inset = 3.0 * size / 46.0;

    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(
            progress: progress,
            color: Theme.of(context).colorScheme.primary,
            stroke: inset,
          ),
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: ClipOval(
              // RenderObject 级旋转：每帧只更新 transform 矩阵，不重建
              // CoverImage 子树（AnimatedBuilder 每帧重建会让 CachedNetworkImage
              // 等 image 组件跟着跑 build，低端机 UI 线程吃紧导致旋转掉帧）
              child: RotationTransition(
                turns: spin,
                child: CoverImage(
                  songPath: current.path,
                  networkUrl: current.coverUrl,
                  width: size - inset * 2,
                  height: size - inset * 2,
                  radius: 0,
                  icon: Icons.music_note,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    this.stroke = 3.0,
  });
  final double progress;
  final Color color;

  /// 环宽随碟面外径等比缩放（标准档 46 时为 3）
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = this.stroke;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - stroke / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white.withValues(alpha: 0.12);
    canvas.drawCircle(center, radius, track);
    if (progress > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress.clamp(0.0, 1.0),
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.stroke != stroke;
}
