import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/settings.dart';
import '../core/application_logger.dart';
import '../widgets/predictive_back_transitions.dart';
import '../widgets/ios_edge_back_driver.dart';
import '../widgets/predictive_cover_return.dart';
import '../widgets/custom_background.dart';
import '../widgets/route_static_snapshot.dart';
import 'routes_cover.zoom.dart';
import 'routes_shell.dart';

Page<void> coverBackPage(
  BuildContext context,
  WidgetBuilder builder, {
  LocalKey? key,
  String? location,
}) {
  final predictiveBack =
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
      true;
  return _CoverBackPage(
    key: key,
    builder: builder,
    predictiveBack: predictiveBack,
    location: location,
  );
}

Page<void> coverPage(
  BuildContext context,
  WidgetBuilder builder, {
  LocalKey? key,
  String? location,
}) {
  return _CoverPage(
    key: key,
    builder: builder,
    predictiveBack: enablePredictiveBack(context),
    location: location,
  );
}

class _CoverPage extends Page<void> {
  const _CoverPage({
    super.key,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  @override
  Route<void> createRoute(BuildContext context) {
    return CoverRoute(
      settings: this,
      builder: builder,
      predictiveBack: predictiveBack,
      location: location,
    );
  }
}

mixin CoverGestureCommit<T> on PageRoute<T> {
  @override
  void handleCommitBackGesture() {
    final AnimationController? ctrl = controller;
    navigator?.pop();
    if (ctrl != null && ctrl.isAnimating) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        navigator?.didStopUserGesture();
        ctrl.removeStatusListener(listener);
      };
      ctrl.addStatusListener(listener);
    } else {
      navigator?.didStopUserGesture();
    }
  }
}

class CoverRoute<T> extends PageRoute<T> with CoverGestureCommit<T> {
  CoverRoute({
    required super.settings,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  /// 缩放展开原点（push 时刻冻结）：install 即入栈沿，读全局采集器当下
  /// 的值存进实例——pop 收回用同一原点，不受新页内后续点击污染
  Offset? zoomOrigin;

  /// 缩放展开起点矩形（push 时刻冻结）：被点中控件的包围盒，见
  /// [zoomTransitionRect]
  Rect? zoomBounds;

  /// 缩放样式标记（install 时刻按全局样式冻结）：true 时转场进行中下层
  /// 路由保持可见（App 打开分层观感的必要条件），落定后恢复 opaque 省掉
  /// 下层持续绘制
  bool _zoomStyle = false;

  @override
  bool get popGestureEnabled =>
      isCurrent &&
      (edgeBackAlwaysOn ||
          livePredictiveBack(navigator?.context, predictiveBack));

  // 时间戳打点：didPush（动画 forward 起点）与 defer init（buildPage
  // 首帧）的时间差与各自状态。实测 gap≈9ms 且 init 已 completed
  // value=1.00——非首帧阻塞，而是 ModalRoute 入场首帧 offstage 代理
  // 指向 kAlwaysCompleteAnimation（详见 buildPage 注释）
  @override
  TickerFuture didPush() {
    final c = controller;
    AppLog.debug(
      'nav',
      'cover didPush t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${c?.status} v=${c?.value.toStringAsFixed(2)}',
    );
    return super.didPush();
  }

  @override
  void install() {
    zoomOrigin = zoomTransitionOrigin.value;
    zoomBounds = zoomTransitionRect.value;
    super.install();
    final ctx = navigator?.context;
    _zoomStyle =
        ctx != null && pageTransitionStyle(ctx) == PageTransitionStyle.zoom;
    // 缩放样式入场即非 opaque（下层可见）；其余样式维持原全 opaque。
    // 落定/退出后由 _onZoomTick 按动画值同步，保证静止态下层零绘制开销
    overlayEntries.first.opaque = !_zoomStyle;
    if (_zoomStyle) {
      controller?.addListener(_onZoomTick);
      _onZoomTick();
    }
  }

  /// 缩放样式 opaque 同步：动画值 >=0.999（完全落定）才恢复不透明；
  /// 转场中/返回手势拖拽中（值 <1）下层持续可见。控制器在此路由 dispose
  /// 前随路由销毁，无需显式移除监听
  void _onZoomTick() {
    final c = controller;
    final want = (c?.value ?? 1.0) >= 0.999;
    final entry = overlayEntries.first;
    if (entry.opaque != want) entry.opaque = want;
  }

  @override
  void dispose() {
    if (_zoomStyle) controller?.removeListener(_onZoomTick);
    super.dispose();
  }

  @override
  bool get opaque => true;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PageRoute && nextRoute.opaque;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _zoomStyle
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 250);

  // 缩放展开的「完整动画」时长：入场 340ms 给足容器变换观感；
  // cover/smooth 保持原 250ms 不变
  @override
  Duration get reverseTransitionDuration => _zoomStyle
      ? const Duration(milliseconds: 300)
      : const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // 转场期间维持内容渲染（用户否决空壳方案：离屏缓存+渲显分离架构下
    // 页面观感完整，性能由 stagger 推迟/液态垫降级/信号静默承担）。
    // _RouteDeferredBody 恒即时落定，仅保留时间戳打点作诊断。
    return AppPageBackground(
      child: _RouteDeferredBody(builder: builder, animation: animation),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (kFrameworkPredictiveCompare) {
      return const PredictiveBackPageTransitionsBuilder(
        fallbackColor: Colors.transparent,
      ).buildTransitions(this, context, animation, secondaryAnimation, child);
    }
    // iOS 左缘返回手势覆盖条：包在转场层外侧，成为 hit-test 最内层
    // （先于页面内识别器收事件与 sweep，见 EdgeBackGestureScope）
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          // 缩放展开样式：新页从最近一次点击处放大铺满，pop 反向收回。
          // 纯值驱动（AnimatedBuilder 直读 animation），预测返回手势期
          // 控制器直接改 value 同样跟手，无需 DualTransitionBuilder。
          if (isZoom(context)) {
            return ZoomExpandForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              bounds: zoomBounds,
              child: RoutePageBackdrop(
                completion: animation,
                location: location,
                child: child,
              ),
            );
          }
          if (isSmooth(context)) {
            final smooth = SmoothFadeForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: child,
            );
            if (phase == PredictiveBackPhase.idle) return smooth;
            // 手势期不能用 smooth：DualTransitionBuilder 按 animation.status
            // 切换正反向，预测返回期间控制器直接改 value、status 停在
            // completed，正向分支一动不动（松手 pop 才开始动画）。
            // 手势期直接用值驱动反向退出（平移+淡出）：_fadeOut/
            // _backwardTranslation 的曲线以「pop 开始 t=0」为基准，须套
            // ReverseAnimation 翻转时间轴——直喂原始 animation 会在拖拽
            // 起手就算出 opacity=0（页面瞬间消失，看似丢上一页）。
            // 内容与 cover 同款走离屏快照：实时渲染会让液态玻璃逐帧
            // 重抓背板与平移竞速产生抽搐。不套 TransitionBackdrop：cover
            // 样式下层页被转场隐藏需实底兜底，平移样式下层页真实渲染。
            final rev = ReverseAnimation(animation);
            return FadeTransition(
              opacity: SmoothFadeForwards.gestureFadeOut.animate(rev),
              child: SlideTransition(
                position: SmoothFadeForwards.backwardTranslation.animate(rev),
                // 页面底色/壁纸（RoutePageBackdrop）在统一包装段，提前
                // return 会绕过它——手势期页面变透明直接透下层。包在
                // 平移/淡出内侧，底色随页面一起位移淡出。
                child: RoutePageBackdrop(
                  completion: animation,
                  location: location,
                  child: RouteStaticSnapshot(
                    animation: animation,
                    child: child,
                  ),
                ),
              ),
            );
          }
          final isPortrait =
              MediaQuery.orientationOf(context) == Orientation.portrait;
          final page = isPortrait
              ? RouteStaticSnapshot(animation: animation, child: child)
              : CurvedCache(
                  parent: animation,
                  curve: const Interval(0, 0.45, curve: Curves.easeOutCubic),
                  reverseCurve: const Interval(
                    0,
                    0.45,
                    curve: Curves.easeOutCubic,
                  ),
                  builder: (context, curved) =>
                      FadeTransition(opacity: curved, child: child),
                );
          final content = RoutePageBackdrop(
            completion: animation,
            location: location,
            child: page,
          );
          if (isPortrait &&
              phase != PredictiveBackPhase.idle &&
              !edgeBackAlwaysOn) {
            // 预测返回手势期（含 commit/cancel 收尾）：Android 16 同款整页
            // 缩小卡片（缩放+贴边位移+圆角+纵向跟随），下层页面从缩小露出
            // 的区域透出。此前手势期沿用平移基线，观感是「整页盖走」而非
            // 官方缩小返回。
            // iOS 例外：触摸驱动的边缘返回（ios_edge_back_driver）按 iOS
            // 原生习惯走基线滑动——整页 1:1 跟手平移、下层透出，缩卡是
            // Android 转场语言，iOS 用户从未见过、手感怪异。
            return PredictiveBackSharedElementPageTransition(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              phase: phase,
              startBackEvent: startBackEvent,
              currentBackEvent: currentBackEvent,
              child: content,
            );
          }
          final begin = isPortrait ? const Offset(1, 0) : const Offset(0.25, 0);
          final iosGestureSlide =
              isPortrait &&
              edgeBackAlwaysOn &&
              phase != PredictiveBackPhase.idle;
          return CurvedCache(
            parent: animation,
            curve: isPortrait ? Curves.linear : Curves.easeOut,
            reverseCurve: isPortrait ? Curves.linear : Curves.easeOut.flipped,
            builder: (context, curved) => SlideTransition(
              position: Tween<Offset>(
                begin: begin,
                end: Offset.zero,
              ).animate(curved),
              child: iosGestureSlide
                  // iOS 手势期左缘动态阴影：强化两页叠放的层次（原生观感）
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 12,
                            spreadRadius: -2,
                            offset: const Offset(-5, 0),
                          ),
                        ],
                      ),
                      child: content,
                    )
                  : content,
            ),
          );
        },
      ),
    );
  }
}

class _CoverBackPage extends Page<void> {
  const _CoverBackPage({
    super.key,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  @override
  Route<void> createRoute(BuildContext context) {
    return _CoverBackRoute(
      settings: this,
      builder: builder,
      predictiveBack: predictiveBack,
      location: location,
    );
  }
}

class _CoverBackRoute extends PageRoute<void> with CoverGestureCommit<void> {
  _CoverBackRoute({
    required super.settings,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  /// 缩放展开原点（push 时刻冻结，同 _CoverRoute.zoomOrigin）
  Offset? zoomOrigin;

  /// 缩放展开起点矩形（push 时刻冻结）：被点中控件的包围盒，见
  /// [zoomTransitionRect]
  Rect? zoomBounds;

  /// 缩放样式标记（同 _CoverRoute._zoomStyle）：转场进行中下层可见，
  /// 落定后由 _onZoomTick 恢复 overlay 不透明
  bool _zoomStyle = false;

  @override
  bool get popGestureEnabled =>
      isCurrent &&
      (edgeBackAlwaysOn ||
          livePredictiveBack(navigator?.context, predictiveBack));

  // 时间戳打点（同 _CoverRoute）：实测确认 offstage 代理机制，非首帧阻塞
  @override
  TickerFuture didPush() {
    final c = controller;
    AppLog.debug(
      'nav',
      'coverBack didPush t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${c?.status} v=${c?.value.toStringAsFixed(2)}',
    );
    return super.didPush();
  }

  @override
  void install() {
    zoomOrigin = zoomTransitionOrigin.value;
    zoomBounds = zoomTransitionRect.value;
    super.install();
    final ctx = navigator?.context;
    _zoomStyle =
        ctx != null && pageTransitionStyle(ctx) == PageTransitionStyle.zoom;
    overlayEntries.first.opaque = !_zoomStyle;
    if (_zoomStyle) {
      controller?.addListener(_onZoomTick);
      _onZoomTick();
    }
  }

  void _onZoomTick() {
    final c = controller;
    final want = (c?.value ?? 1.0) >= 0.999;
    final entry = overlayEntries.first;
    if (entry.opaque != want) entry.opaque = want;
  }

  @override
  void dispose() {
    if (_zoomStyle) controller?.removeListener(_onZoomTick);
    super.dispose();
  }

  // 缩放样式全程非 opaque（同 _CoverRoute：下层转场中可见）
  @override
  bool get opaque => !_zoomStyle;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PageRoute && nextRoute.opaque;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _zoomStyle
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => _zoomStyle
      ? const Duration(milliseconds: 300)
      : const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // 同 _CoverRoute：转场期间维持内容渲染，_RouteDeferredBody 仅作诊断
    return AppPageBackground(
      child: _RouteDeferredBody(builder: builder, animation: animation),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (kFrameworkPredictiveCompare) {
      return const PredictiveBackPageTransitionsBuilder(
        fallbackColor: Colors.transparent,
      ).buildTransitions(this, context, animation, secondaryAnimation, child);
    }
    // iOS 左缘返回手势覆盖条：同 _CoverRoute（hit-test 最内层先认领）
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          // 缩放展开样式：同 _CoverRoute（点击处展开/收回）；返回手势
          // 收尾仍叠 PredictiveCoverReturnView（飞回封面独立于样式）
          if (isZoom(context)) {
            final zoom = ZoomExpandForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              bounds: zoomBounds,
              child: RoutePageBackdrop(
                completion: animation,
                location: location,
                child: child,
              ),
            );
            if (phase != PredictiveBackPhase.idle) {
              return Stack(
                children: [
                  zoom,
                  PredictiveCoverReturnView(animation: animation),
                ],
              );
            }
            return zoom;
          }
          if (isSmooth(context)) {
            final smooth = SmoothFadeForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: child,
            );
            if (phase == PredictiveBackPhase.idle) return smooth;
            // 手势期不能用 smooth：DualTransitionBuilder 按 status 切换
            // 正反向，预测返回期间 status 停在 completed 不跟手；直接用
            // 值驱动反向退出（同 _CoverRoute：ReverseAnimation 翻转时间
            // 轴 + 离屏快照防玻璃抽搐，不套 TransitionBackdrop 以免盖住
            // 真实渲染的下层页）
            final rev = ReverseAnimation(animation);
            return FadeTransition(
              opacity: SmoothFadeForwards.gestureFadeOut.animate(rev),
              child: SlideTransition(
                position: SmoothFadeForwards.backwardTranslation.animate(rev),
                // 同 _CoverRoute：提前 return 绕过了统一包装段的底色
                child: RoutePageBackdrop(
                  completion: animation,
                  location: location,
                  child: RouteStaticSnapshot(
                    animation: animation,
                    child: child,
                  ),
                ),
              ),
            );
          }
          final isPortrait =
              MediaQuery.orientationOf(context) == Orientation.portrait;
          final page = isPortrait
              ? RouteStaticSnapshot(animation: animation, child: child)
              : CurvedCache(
                  parent: animation,
                  curve: const Interval(0, 0.45, curve: Curves.easeOutCubic),
                  reverseCurve: const Interval(
                    0,
                    0.45,
                    curve: Curves.easeOutCubic,
                  ),
                  builder: (context, curved) =>
                      FadeTransition(opacity: curved, child: child),
                );
          final content = RoutePageBackdrop(
            completion: animation,
            location: location,
            child: page,
          );
          final Widget transition;
          if (isPortrait &&
              phase != PredictiveBackPhase.idle &&
              !edgeBackAlwaysOn) {
            // 手势期（含 commit/cancel 收尾）：整页缩小卡片，同 _CoverRoute；
            // 飞回封面（PredictiveCoverReturnView）继续叠加在其上。
            // iOS 例外走基线滑动（缩卡是 Android 转场语言）
            transition = PredictiveBackSharedElementPageTransition(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              phase: phase,
              startBackEvent: startBackEvent,
              currentBackEvent: currentBackEvent,
              child: content,
            );
          } else {
            final begin = isPortrait
                ? const Offset(1, 0)
                : const Offset(0.25, 0);
            final iosGestureSlide =
                isPortrait &&
                edgeBackAlwaysOn &&
                phase != PredictiveBackPhase.idle;
            transition = CurvedCache(
              parent: animation,
              curve: isPortrait ? Curves.linear : Curves.easeOut,
              reverseCurve: isPortrait ? Curves.linear : Curves.easeOut.flipped,
              builder: (context, curved) => SlideTransition(
                position: Tween<Offset>(
                  begin: begin,
                  end: Offset.zero,
                ).animate(curved),
                child: iosGestureSlide
                    // iOS 手势期左缘动态阴影：同 _CoverRoute
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 12,
                              spreadRadius: -2,
                              offset: const Offset(-5, 0),
                            ),
                          ],
                        ),
                        child: content,
                      )
                    : content,
              ),
            );
          }
          if (phase != PredictiveBackPhase.idle) {
            return Stack(
              children: [
                transition,
                PredictiveCoverReturnView(animation: animation),
              ],
            );
          }
          return transition;
        },
      ),
    );
  }
}

/// cover 覆盖路由页体诊断壳：入转场时打 defer init/settled 时间戳。
/// 空壳延迟构建方案已否决（转场中纯背景滑入，下一页内容缺失）——页面
/// 性能由离屏缓存+渲显分离架构承担（RepaintBoundary retained 帧、
/// StaggerIn 转场后错峰、液态垫/信号静默）。buildPage 传入的 animation
/// 是 ModalRoute 的 offstage 代理（入场首帧指向 kAlwaysCompleteAnimation），
/// initState 恒读到 completed value=1.00 即时落定，内容恒直接构建渲染。
class _RouteDeferredBody extends StatefulWidget {
  const _RouteDeferredBody({required this.builder, required this.animation});

  final WidgetBuilder builder;

  final Animation<double> animation;

  @override
  State<_RouteDeferredBody> createState() => _RouteDeferredBodyState();
}

class _RouteDeferredBodyState extends State<_RouteDeferredBody> {
  late bool _settled = widget.animation.value >= 1.0;
  // 勿改回 late：late 字段首次访问才初始化，唯一访问点在 settled 打点处，
  // 那时才 start() 导致 elapsed 恒 0ms，日志会误导为「转场瞬跳 1.0」
  final Stopwatch _sinceInit = Stopwatch()..start();
  VoidCallback? _listener;

  @override
  void initState() {
    super.initState();
    AppLog.debug(
      'nav',
      'defer init t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${widget.animation.status} '
          'value=${widget.animation.value.toStringAsFixed(2)}',
    );
    if (_settled) return;
    _listener = _onTick;
    widget.animation.addListener(_listener!);
  }

  // 值监听即落定真值，不依赖 status 语义边角；逐帧比较只是一次 double 判断
  void _onTick() {
    if (widget.animation.value < 1.0) return;
    _cleanup();
    AppLog.debug('nav', 'defer settled +${_sinceInit.elapsedMilliseconds}ms');
    if (mounted) setState(() => _settled = true);
  }

  void _cleanup() {
    final listener = _listener;
    if (listener != null) widget.animation.removeListener(listener);
    _listener = null;
  }

  @override
  void dispose() {
    _cleanup();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_settled) return widget.builder(context);
    return const SizedBox.expand();
  }
}
