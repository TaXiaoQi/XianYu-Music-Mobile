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
      false;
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
    // 仅接受本次点击（1s 内）采集到的来源矩形；深链/键盘等程序化导航
    // 不沿用很久以前某次点击的旧控件位置，让转场回落为干净淡入缩放。
    final capturedAt = zoomTransitionAtMs;
    zoomBounds = DateTime.now().millisecondsSinceEpoch - capturedAt <= 1000
        ? zoomTransitionRect.value
        : null;
    // 必须先于 super.install() 求值：TransitionRoute.install() 会在其中
    // createAnimationController() 并读取 transitionDuration /
    // reverseTransitionDuration。若此时 _zoomStyle 仍为初值 false，控制器
    // 会按 cover 样式的 250ms 创建，之后即使 _zoomStyle=true 也改不回来，
    // zoom 的 340/300ms 时长永远不生效。
    final ctx = navigator?.context;
    _zoomStyle =
        ctx != null && pageTransitionStyle(ctx) == PageTransitionStyle.zoom;
    super.install();
    overlayEntries.first.opaque = !_zoomStyle;
    if (_zoomStyle) {
      controller?.addListener(_onZoomTick);
      _onZoomTick();
    }
  }

  void _onZoomTick() {
    final c = controller;
    // 只在完全落定 completed 时置 opaque。pop 刚起步时 value 仍≈1，
    // 若按 value>=0.999 判会在反向首帧把 overlay 设回 opaque 闪遮下页。
    final want = c?.status == AnimationStatus.completed;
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
      ? const Duration(milliseconds: 320)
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
    // 页面内容必须从入场第一帧起就随转场渲染。历史上这里包过一层
    // “动画未结束先渲染 SizedBox.expand() 空壳”的诊断门控：入转场首帧
    // 因 ModalRoute.offstage 代理读到 completed(1.0) 而误判已落定，随后
    // Navigator.didUpdateWidget → route.changedExternalState() → 重建
    // buildPage 时又读到 forward(0.3) 的新空壳，导致整个 push 转场只剩
    // 容器底色、结束瞬间内容才出现（空壳延迟构建方案已否决）。
    return AppPageBackground(child: builder(context));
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
