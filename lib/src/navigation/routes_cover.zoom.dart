import 'dart:math' as math;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show BoxHitTestResult;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/settings.dart';

bool enablePredictiveBack(BuildContext context) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
    true;

bool livePredictiveBack(BuildContext? context, bool fallback) {
  if (context == null) return fallback;
  return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
      true;
}

/// iOS 无系统预测返回事件源，左边缘滑动由应用内触摸驱动合成事件
/// （ios_edge_back_driver）。「预测返回」设置约束的是 Android 系统手势
/// 入口，iOS 边缘返回不应被它连坐禁用（否则默认关闭时全线失效）。
bool get edgeBackAlwaysOn =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

PageTransitionStyle pageTransitionStyle(BuildContext context) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(settingsProvider).valueOrNull?.pageTransitionStyle ??
    PageTransitionStyle.cover;

bool isSmooth(BuildContext context) =>
    pageTransitionStyle(context) == PageTransitionStyle.smooth;

bool isZoom(BuildContext context) =>
    pageTransitionStyle(context) == PageTransitionStyle.zoom;

/// 缩放展开动画的点击原点：全局最近一次指针按下/抬起位置（屏幕全局坐标）。
/// 由 [ZoomOriginRecorder] 在 MaterialApp builder 层采集——按下时机恒早于
/// 任何 onTap 回调（抬起帧才触发），push 时刻读到的必是触发这次导航的那
/// 次点击。路由在 install 时把该值冻结进实例（zoomOrigin），pop 收回用的
/// 是打开时的原点，与用户在新页里的后续点击无关。
final ValueNotifier<Offset?> zoomTransitionOrigin = ValueNotifier(null);

/// 缩放展开动画的点击目标控件矩形（屏幕全局坐标）：按下时对整树 hit-test，
/// 取最深一层「合理大小」的 RenderBox——即用户实际点中的那个控件（设置行
/// 卡片、按钮、图标），展开起点 = 控件真实包围盒（App 打开观感），缺失
/// （键盘/系统导航触发）时由转场回落点击点小方块。
final ValueNotifier<Rect?> zoomTransitionRect = ValueNotifier(null);

/// 全局点击原点采集器：挂在 MaterialApp builder 最外层（translucent 不
/// 参与命中消费，纯旁路观察）。缩放展开样式专用，其他样式零开销（仅
/// 一次回调写 ValueNotifier）。按下与抬起都写：按下保证 tap 回调前就绪，
/// 抬起兼容滚动结束后程序化导航的场景（二者对 tap 同坐标）。
class ZoomOriginRecorder extends StatefulWidget {
  const ZoomOriginRecorder({super.key, required this.child});

  final Widget child;

  @override
  State<ZoomOriginRecorder> createState() => _ZoomOriginRecorderState();
}

class _ZoomOriginRecorderState extends State<ZoomOriginRecorder> {
  final GlobalKey _rootKey = GlobalKey();

  void _capture(PointerEvent event) {
    zoomTransitionOrigin.value = event.position;
    // 目标控件矩形：以采集层自身 RenderBox 为根做命中测试，路径最深处
    // （hitTest 默认子先于自身入列）即被点中的最内层控件。阈值过滤极小
    // 叶子（文字 span 等），取第一个宽≥48 且高≥32 的盒子——行卡片/按钮
    // 尺寸量级；全命中都过小则保留上次矩形（点击目标通常不变）
    final box = _rootKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final result = BoxHitTestResult();
    if (!box.hitTest(result, position: box.globalToLocal(event.position))) {
      return;
    }
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderBox && target.hasSize) {
        final size = target.size;
        if (size.width >= 48 && size.height >= 32) {
          zoomTransitionRect.value = target.localToGlobal(Offset.zero) & size;
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      key: _rootKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: _capture,
      onPointerUp: _capture,
      child: widget.child,
    );
  }
}

/// 缩放展开入场（BiliPai SettingsContainerTransition 同款容器变换）：
/// 页面**始终按最终全屏尺寸渲染**，容器边界从点击控件矩形移动到全屏——
/// 内容不缩放形变，只有视口裁剪 + 平移（BiliPai「页面按原始大小渲染，
/// 容器边界移动而不是反复测量页面」）。pop 沿同一几何路径收回控件原位；
/// 预测返回手势期控制器直改 value，几何逐帧跟手（单一时钟）。
/// 下层页面由 [_ZoomRecede] 缩退让位。
/// 通用 CurvedAnimation 缓存：buildTransitions 在手势期会高频重建，
/// 每次 build 都新建 CurvedAnimation 会向路由动画挂累积监听器。
/// 这类动画只与 parent/curve 相关，因此在 State 里按动画实例缓存。
class CurvedCache extends StatefulWidget {
  const CurvedCache({
    super.key,
    required this.parent,
    required this.curve,
    required this.reverseCurve,
    required this.builder,
  });

  final Animation<double> parent;
  final Curve curve;
  final Curve? reverseCurve;
  final Widget Function(BuildContext context, CurvedAnimation curved) builder;

  @override
  State<CurvedCache> createState() => _CurvedCacheState();
}

class _CurvedCacheState extends State<CurvedCache> {
  late CurvedAnimation _curved;

  CurvedAnimation _buildCurved() => CurvedAnimation(
    parent: widget.parent,
    curve: widget.curve,
    reverseCurve: widget.reverseCurve,
  );

  @override
  void initState() {
    super.initState();
    _curved = _buildCurved();
  }

  @override
  void didUpdateWidget(covariant CurvedCache old) {
    super.didUpdateWidget(old);
    if (old.parent != widget.parent ||
        old.curve != widget.curve ||
        old.reverseCurve != widget.reverseCurve) {
      _curved.dispose();
      _curved = _buildCurved();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _curved);
}

class ZoomExpandForwards extends StatelessWidget {
  const ZoomExpandForwards({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    required this.bounds,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;

  /// 打开本路由时被点中控件的包围盒（push 时刻冻结）：入场从该控件矩形
  /// 放大铺满（App 打开观感——从所在位置展开），pop 收回同一矩形——返回
  /// 缩回的必须是出发点而非返回那一下的点击位置。
  final Rect? bounds;

  final Widget child;

  // BiliPai resolveSettingsContainerContentAlpha：入场 0.22 起 0.28 跨度、
  // 返回 0.45 起 0.30 跨度的 smoothstep——容器早期先露出卡片底色，
  // 内容在小视口阶段不挤压可见，中段开始浮现。
  static double _contentAlpha(double open, bool returning) {
    final start = returning ? 0.45 : 0.22;
    final span = returning ? 0.30 : 0.28;
    final u = ((open - start) / span).clamp(0.0, 1.0);
    return u * u * (3 - 2 * u);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 目标矩形缺失（键盘/系统触发导航等）回退屏幕中心 56dp 小方块
    const fallbackEdge = 56.0;
    final raw =
        bounds ??
        Rect.fromCenter(
          center: screen.center(Offset.zero),
          width: fallbackEdge,
          height: fallbackEdge * 1.4,
        );
    // 钳制进屏幕并轻微外扩 6px（控件紧贴内容时展开更从容）
    final source = Rect.fromLTWH(
      (raw.left - 6).clamp(0.0, screen.width),
      (raw.top - 6).clamp(0.0, screen.height),
      math.min(raw.width + 12, screen.width),
      math.min(raw.height + 12, screen.height),
    );
    // 源卡片圆角：设置行卡片 ~16dp，钳到短边一半
    final sourceRadius = math
        .min(source.shortestSide / 2, 20.0)
        .clamp(4.0, 24.0);
    return CurvedCache(
      parent: animation,
      curve: Curves.easeInOutCubicEmphasized,
      reverseCurve: Curves.easeInOutCubicEmphasized.flipped,
      builder: (context, curved) => AnimatedBuilder(
        animation: Listenable.merge([animation, secondaryAnimation]),
        builder: (context, child) {
          final open = curved.value.clamp(0.0, 1.0);
          // 返回方向（pop/手势收回）：alpha 窗口与底色节奏换返回档
          final returning =
              animation.status == AnimationStatus.reverse ||
              animation.value > open + 0.001;
          final radius = (sourceRadius * (1 - open)).clamp(0.0, 44.0);
          final contentAlpha = _contentAlpha(open, returning).clamp(0.0, 1.0);
          // 容器几何插值（BiliPai resolveSettingsContainerFrame 同构）：
          // 被点控件矩形 → 全屏；页面恒按最终尺寸布局，随容器左上角平移，
          // 只动视口不做形变。此前漏掉位移——裁剪恒全屏只剩圆角+淡入，
          // 观感即「闪一下切换」
          final frame = Rect.lerp(source, Offset.zero & screen, open)!;
          return _ZoomRecede(
            secondaryAnimation: secondaryAnimation,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: frame,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 容器底色：卡片色 → 页面色（BiliPai lerp(source.color,
                        // pageColor) 同构）——小视口阶段是卡片延续而非黑洞
                        ColoredBox(
                          color: Color.lerp(
                            isDark
                                ? const Color(0xFF2A2A2E)
                                : const Color(0xFFF6F6F8),
                            isDark
                                ? const Color(0xFF121212)
                                : const Color(0xFFFAFAFA),
                            open,
                          )!,
                        ),
                        // 页面按全屏原始尺寸渲染，左上角对齐当前视口（平移进裁剪，
                        // 无缩放形变）；内容 alpha 与容器共用一个透明度时钟
                        if (contentAlpha > 0)
                          IgnorePointer(
                            ignoring: contentAlpha < 1,
                            child: Opacity(
                              opacity: contentAlpha,
                              child: OverflowBox(
                                alignment: Alignment.topLeft,
                                minWidth: screen.width,
                                maxWidth: screen.width,
                                minHeight: screen.height,
                                maxHeight: screen.height,
                                child: SizedBox(
                                  width: screen.width,
                                  height: screen.height,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
        child: child,
      ),
    );
  }
}

/// 缩放样式的「被覆盖」次级过渡：本页被新路由盖上时缩小退后（iOS 分层
/// 纵深感），pop 回来自动还原。cover/smooth 不套此层，行为零变化。
class _ZoomRecede extends StatelessWidget {
  const _ZoomRecede({required this.secondaryAnimation, required this.child});

  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CurvedCache(
      parent: secondaryAnimation,
      curve: Curves.easeInOutCubicEmphasized,
      reverseCurve: Curves.easeInOutCubicEmphasized.flipped,
      builder: (context, curved) => AnimatedBuilder(
        animation: curved,
        builder: (context, child) {
          final t = curved.value.clamp(0.0, 1.0);
          final scale = 1.0 - 0.10 * t;
          return Opacity(
            // 下限 0.45：转场完成即由上层 opaque 路由接管，半程内保持可辨
            opacity: 1.0 - 0.55 * t,
            child: Transform.scale(scale: scale, child: child),
          );
        },
        child: child,
      ),
    );
  }
}
