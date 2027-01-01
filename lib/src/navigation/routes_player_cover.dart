import 'dart:async';
import 'package:flutter/material.dart';
import '../core/application_logger.dart';
import '../ui/predictive_back_transitions.dart';
import '../widgets/ios_edge_back_driver.dart';
import '../widgets/flying_cover.dart';
import '../widgets/predictive_cover_return.dart';
import '../widgets/custom_background.dart';
import '../widgets/route_static_snapshot.dart';
import 'routes_cover.cover.dart';
import 'routes_cover.zoom.dart';

class PlayerCoverPage extends Page<void> {
  const PlayerCoverPage({
    super.key,
    required this.builder,
    required this.predictiveBack,
    required this.flyingCover,
    required this.predictiveCoverReturn,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;
  final FlyingCover flyingCover;
  final PredictiveCoverReturn predictiveCoverReturn;

  @override
  Route<void> createRoute(BuildContext context) {
    final flyingCover = this.flyingCover;
    final predictiveCoverReturn = this.predictiveCoverReturn;
    late final _PlayerCoverRoute route;
    route = _PlayerCoverRoute(
      settings: this,
      flyingCover: flyingCover,
      predictiveCoverReturn: predictiveCoverReturn,
      builder: (context) => PopScope<void>(
        canPop: true,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) return;
          // 转场打断：进入动画未完成就返回（快速开合）。此刻出向封面
          // 飞行仍在途中（真封面被藏、锚点矩形随页面滑动不在最终位），
          // 再启动返程飞行会从错位起飞且强杀出向副本，两副本叠加
          // 反向转场直接一团糟。打断路径：取消出向副本即止——页面沿
          // 反向转场滑回底部，播放条在拔页后淡入，封面天然归位，
          // 无需第二次飞行
          //
          // 注意：pop 时 framework 先启动反向转场再回调本钩子，正常
          // 关闭时 status 已是 reverse——区分正常关闭与「未开完被掐断」
          // 看开页是否曾到达 completed（见 _openedCompleted）
          final animStatus = route.animation?.status;
          final interrupted =
              animStatus == null ||
              (animStatus == AnimationStatus.reverse &&
                  !route._openedCompleted) ||
              (animStatus != AnimationStatus.completed &&
                  animStatus != AnimationStatus.reverse);
          if (interrupted) {
            flyingCover.cancel();
            return;
          }
          // 预测返回手势全程已有封面回拨动画，跳过避免叠加
          if (predictiveCoverReturn.returning.value) return;
          // 歌词页关闭一律不飞封面（封面源在屏幕外，飞入很奇怪），
          // 顺手复位歌词态，下次打开从封面页起步
          final lyricsOn = predictiveCoverReturn.lyricsActive.value;
          predictiveCoverReturn.lyricsActive.value = false;
          if (lyricsOn) return;
          final src = predictiveCoverReturn.sourceRect;
          if (src.isEmpty) return;
          final (sp, nu, tp) = predictiveCoverReturn.coverSource;
          // 沉浸式源为全宽直角整块图（radiusHint=0）：副本以直角全矩
          // 形起飞（与真封面同位同形），落到迷你条圆形封面；传统源
          // 维持卡片圆角估算与默认圆形落点
          final srcRadius = predictiveCoverReturn.sourceRadius;
          final dstRect =
              flyingCover.targetRect ?? predictiveCoverReturn.targetRect;
          // 普通返回：飞行期间同样隐藏播放页真封面（避免双封面），
          // flight 在落地瞬间完成，真封面恢复、副本淡出叠回
          final flight = flyingCover.launch(
            fromRect: src,
            songPath: sp,
            networkUrl: nu,
            thumbPath: tp,
            radius: srcRadius ?? (src.width * 0.08).clamp(6.0, 32.0).toDouble(),
            targetRadius: srcRadius == null
                ? null
                : (dstRect != null && dstRect.width > 0
                      ? dstRect.width / 2
                      : null),
            targetProvider: () =>
                flyingCover.targetRect ?? predictiveCoverReturn.targetRect,
          );
          predictiveCoverReturn.returning.value = true;
          unawaited(
            guardFuture(
              flight.whenComplete(() {
                predictiveCoverReturn.returning.value = false;
              }),
              tag: 'lib/src/navigation/routes_player_cover.dart:95',
            ),
          );
        },
        child: builder(context),
      ),
      predictiveBack: predictiveBack,
    );
    return route;
  }
}

class _PlayerCoverRoute extends PageRoute<void> with CoverGestureCommit<void> {
  _PlayerCoverRoute({
    required super.settings,
    required this.builder,
    required this.predictiveBack,
    required this.flyingCover,
    required this.predictiveCoverReturn,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;
  final FlyingCover flyingCover;
  final PredictiveCoverReturn predictiveCoverReturn;

  // 开页转场是否曾到达 completed：pop 回调时 framework 已启动反向
  // 转场（didPop 先 reverse 再回调 PopScope，status 已是 reverse），
  // 无法凭 status 区分「正常关闭」与「开页未完成被掐断」——用该标记
  // 记录开页是否完成过，供 PopScope 打断判定
  bool _openedCompleted = false;

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _openedCompleted = true;
  }

  @override
  void install() {
    super.install();
    animation?.addStatusListener(_onAnimationStatus);
  }

  @override
  void dispose() {
    animation?.removeStatusListener(_onAnimationStatus);
    super.dispose();
  }

  @override
  // 与普通 CoverRoute 一致尊重「预测返回」设置（iOS 边缘返回恒开）；
  // 关闭预测开关时路由 detector decline，由 PredictiveBackOffFallback
  // 在 commit 阶段走经典返回链路关闭播放页。
  bool get popGestureEnabled =>
      isCurrent &&
      (edgeBackAlwaysOn ||
          livePredictiveBack(navigator?.context, predictiveBack));

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 450);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // 播放页不走 go_router（无 matchedLocation），按当前方向映射页面 id
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return PageWallpaperScope(
      pageId: landscape ? 'ls-player' : 'player',
      child: builder(context),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // iOS 左缘返回手势覆盖条：同 cover 路由（hit-test 最内层先认领）
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          return CurvedCache(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
            builder: (context, curved) => CurvedCache(
              parent: animation,
              curve: const Interval(0, 0.45, curve: Curves.easeOut),
              reverseCurve: const Interval(0, 0.45, curve: Curves.easeIn),
              builder: (context, fade) {
                final exit = SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).animate(curved),
                  child: AnimatedBuilder(
                    animation: curved,
                    builder: (context, child) {
                      // 整页滑动期间顶部圆角随进度长出再收平（中段峰值 24），
                      // 与下滑退出拖动卡片的圆角观感一致；静止时归零不留圆角
                      final t = curved.value;
                      final radius = 96.0 * t * (1 - t);
                      return ClipRRect(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(radius),
                        ),
                        clipBehavior: radius > 0.5 ? Clip.antiAlias : Clip.none,
                        child: child,
                      );
                    },
                    child: FadeTransition(
                      opacity: fade,
                      child: RouteStaticSnapshot(
                        animation: animation,
                        child: child,
                      ),
                    ),
                  ),
                );
                if (phase == PredictiveBackPhase.idle ||
                    // 歌词页关闭：封面源在屏幕外，手势回拨同样跳过
                    predictiveCoverReturn.lyricsActive.value) {
                  return exit;
                }
                return Stack(
                  children: [
                    exit,
                    PredictiveCoverReturnView(animation: animation),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
