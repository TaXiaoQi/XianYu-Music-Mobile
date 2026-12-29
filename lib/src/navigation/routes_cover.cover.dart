import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/settings.dart';
import '../core/application_logger.dart';
import '../ui/predictive_back_transitions.dart';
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
  return _CoverPage(
    key: key,
    builder: builder,
    predictiveBack: predictiveBack,
    location: location,
    coverBack: true,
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
    this.coverBack = false,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;
  final String? location;
  final bool coverBack;

  @override
  Route<void> createRoute(BuildContext context) {
    return CoverRoute<void>(
      settings: this,
      builder: builder,
      predictiveBack: predictiveBack,
      location: location,
      coverBack: coverBack,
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
    this.coverBack = false,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;
  final String? location;
  final bool coverBack;

  Offset? zoomOrigin;
  Rect? zoomBounds;
  bool _zoomStyle = false;

  // —— 预测返回手势中断恢复兜底 ——
  bool _backGestureTracking = false;
  final List<Timer> _resumeTimers = <Timer>[];

  void _resumeStrandedController() {
    final c = controller;
    if (c == null || !isCurrent) return;
    if (!c.isAnimating &&
        c.status != AnimationStatus.reverse &&
        c.status != AnimationStatus.dismissed &&
        c.value > 0.0005 &&
        c.value < 0.9995) {
      c.forward();
    }
  }

  void _scheduleStrandedResumeChecks() {
    if (_resumeTimers.length > 6) {
      _resumeTimers.removeWhere((t) => !t.isActive);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_backGestureTracking) _resumeStrandedController();
    });
    _resumeTimers.add(
      Timer(const Duration(milliseconds: 400), () {
        if (!_backGestureTracking) _resumeStrandedController();
      }),
    );
    _resumeTimers.add(
      Timer(const Duration(milliseconds: 1200), () {
        if (!_backGestureTracking) _resumeStrandedController();
      }),
    );
  }

  @override
  void handleStartBackGesture({double progress = 0.0}) {
    _backGestureTracking = true;
    super.handleStartBackGesture(progress: progress);
  }

  @override
  void handleCancelBackGesture() {
    _backGestureTracking = false;
    super.handleCancelBackGesture();
    // SDK _handleDragEnd 在 isCurrent=false（手势途中被 push 覆盖）时跳过
    // forward() 回弹；TransitionRoute 在 !isCurrent 时也忽略 update，于是
    // 控制器停在半路值（status 留 forward，isAnimating=false）再无驱动源，
    // 页面永久右移卡死。cancel 后已无手指驱动，延迟补回弹到 1.0。
    _scheduleStrandedResumeChecks();
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    super.didPopNext(nextRoute);
    _scheduleStrandedResumeChecks();
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute != null) {
      // 上方压入新路由后本路由 isCurrent=false，SDK 不再接受 update，
      // 该手势对本路由的驱动链路已中断。
      _backGestureTracking = false;
      _scheduleStrandedResumeChecks();
    }
  }

  @override
  bool get popGestureEnabled =>
      isCurrent &&
      (edgeBackAlwaysOn ||
          livePredictiveBack(navigator?.context, predictiveBack));

  @override
  TickerFuture didPush() {
    final c = controller;
    AppLog.debug(
      'nav',
      '${coverBack ? 'coverBack' : 'cover'} didPush '
          't=${DateTime.now().millisecondsSinceEpoch % 1000000} '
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
    for (final t in _resumeTimers) {
      t.cancel();
    }
    _resumeTimers.clear();
    if (_zoomStyle) controller?.removeListener(_onZoomTick);
    super.dispose();
  }

  @override
  bool get opaque => coverBack ? !_zoomStyle : true;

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
    return AppPageBackground(
      child: _RouteDeferredBody(builder: builder, animation: animation),
    );
  }

  Widget _withCoverReturn(
    Widget child,
    Animation<double> animation,
    PredictiveBackPhase phase,
  ) {
    if (!coverBack || phase == PredictiveBackPhase.idle) return child;
    return Stack(
      children: [
        child,
        PredictiveCoverReturnView(animation: animation),
      ],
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
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          if (isZoom(context)) {
            return _withCoverReturn(
              ZoomExpandForwards(
                animation: animation,
                secondaryAnimation: secondaryAnimation,
                bounds: zoomBounds,
                child: RoutePageBackdrop(
                  completion: animation,
                  location: location,
                  child: child,
                ),
              ),
              animation,
              phase,
            );
          }
          if (isSmooth(context)) {
            final smooth = SmoothFadeForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: child,
            );
            if (phase == PredictiveBackPhase.idle) return smooth;
            final rev = ReverseAnimation(animation);
            return FadeTransition(
              opacity: SmoothFadeForwards.gestureFadeOut.animate(rev),
              child: SlideTransition(
                position: SmoothFadeForwards.backwardTranslation.animate(rev),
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
          return _withCoverReturn(transition, animation, phase);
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
