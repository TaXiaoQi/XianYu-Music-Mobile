import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletAmbience;

final ValueNotifier<bool> globalIsScrolling = ValueNotifier(false);
final ValueNotifier<int> globalScrollTick = ValueNotifier(0);
Timer? _scrollTimer;

void markScrollActivity() {
  globalIsScrolling.value = true;
  globalScrollTick.value++;
  // 液态玻璃水滴库的空闲冻结/滚动唤醒信号（独立包注入点）
  DropletAmbience.scrollTick.value++;
  _scrollTimer?.cancel();
  _scrollTimer = Timer(const Duration(milliseconds: 200), () {
    globalIsScrolling.value = false;
  });
}

final ValueNotifier<bool> globalIsTabSwitching = ValueNotifier(false);

void setTabSwitching(bool value) {
  globalIsTabSwitching.value = value;
  DropletAmbience.isTransitioning.value = value;
}

final ValueNotifier<bool> globalIsDragging = ValueNotifier(false);

Timer? _dragReleaseTimer;

void setGlobalDragging(bool value) {
  if (value) _dragReleaseTimer?.cancel();
  globalIsDragging.value = value;
  DropletAmbience.isDragging.value = value;
}

void releaseGlobalDragging() {
  _dragReleaseTimer?.cancel();
  _dragReleaseTimer = Timer(const Duration(milliseconds: 400), () {
    globalIsDragging.value = false;
    DropletAmbience.isDragging.value = false;
  });
}

final ValueNotifier<bool> globalIsTransitioning = ValueNotifier(false);
Timer? _transitionTimer;

/// 模态弹窗路由（PredictiveBackDialogRoute）打开中。弹窗不是页面转场：
/// 曾被 TransitionTracker 误标成转场 → chrome 冻结 600ms 改画缓存帧，
/// 帧里烘的旧 chrome 文字与实时文字叠加成约 1s 的重影乱码（开+关两侧
/// 都触发）；且弹窗停留期间的 350ms 补抓会把弹窗/scrim 烘进缓存帧，
/// 关闭时裁到脏帧。抓帧与帧绘制路径据此退避
final ValueNotifier<bool> globalModalOpen = ValueNotifier(false);
var _modalDepth = 0;

void _enterModal() {
  _modalDepth++;
  globalModalOpen.value = true;
}

void _leaveModal() {
  _modalDepth = math.max(0, _modalDepth - 1);
  if (_modalDepth == 0) globalModalOpen.value = false;
}

void markTransitionActivity() {
  globalIsTransitioning.value = true;
  _transitionTimer?.cancel();
  _transitionTimer = Timer(const Duration(milliseconds: 600), () {
    globalIsTransitioning.value = false;
  });
}

/// 模态弹窗路由标记：由 PredictiveBackDialogRoute 实现，避免 blur_budget 反向依赖路由实现。
abstract interface class ModalDialogRouteMarker {}

class TransitionTracker extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is ModalDialogRouteMarker) {
      _enterModal();
      return;
    }
    markTransitionActivity();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is ModalDialogRouteMarker) {
      _leaveModal();
      return;
    }
    markTransitionActivity();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is ModalDialogRouteMarker) {
      _leaveModal();
      return;
    }
    markTransitionActivity();
  }
}

class _ValueNotifierState extends Notifier<bool> {
  _ValueNotifierState(this._source);

  final ValueNotifier<bool> _source;
  late final VoidCallback _listener;
  var _disposed = false;

  @override
  bool build() {
    _listener = () {
      final value = _source.value;
      scheduleMicrotask(() {
        if (_disposed) return;
        state = value;
      });
    };
    _source.addListener(_listener);
    ref.onDispose(() {
      _disposed = true;
      _source.removeListener(_listener);
    });
    return _source.value;
  }
}

final isScrollingProvider = NotifierProvider<_ValueNotifierState, bool>(
  () => _ValueNotifierState(globalIsScrolling),
);
final isTransitioningProvider = NotifierProvider<_ValueNotifierState, bool>(
  () => _ValueNotifierState(globalIsTransitioning),
);
final isTabSwitchingProvider = NotifierProvider<_ValueNotifierState, bool>(
  () => _ValueNotifierState(globalIsTabSwitching),
);

enum BlurSurfaceType { header, bottomBar, drawerOrSheet, overlay, generic }

enum MotionTier { reduced, normal, enhanced }

class BlurBudget {
  const BlurBudget({
    required this.maxBlurLevel,
    required this.backgroundAlphaMultiplier,
    required this.allowRealtime,
  });

  final int maxBlurLevel;

  final double backgroundAlphaMultiplier;

  final bool allowRealtime;
}

BlurBudget resolveBlurBudget({
  required BlurSurfaceType type,
  required MotionTier motionTier,
  required bool isScrolling,
  required bool isTransitionRunning,
  bool isTabSwitching = false,
  bool forceLowBudget = false,
}) {
  var maxBlurLevel = switch (type) {
    BlurSurfaceType.header => 2,
    BlurSurfaceType.drawerOrSheet => 2,
    BlurSurfaceType.bottomBar => 1,
    BlurSurfaceType.overlay => 1,
    BlurSurfaceType.generic => 1,
  };
  var alphaMul = switch (type) {
    BlurSurfaceType.header => 1.0,
    BlurSurfaceType.drawerOrSheet => 1.0,
    BlurSurfaceType.bottomBar => 0.95,
    BlurSurfaceType.overlay => 0.92,
    BlurSurfaceType.generic => 0.95,
  };
  var allowRealtime = true;

  if (motionTier == MotionTier.reduced) {
    maxBlurLevel = 0;
    alphaMul *= 0.9;
    allowRealtime = false;
  }

  if (isScrolling || isTransitionRunning) {
    if (type != BlurSurfaceType.header && type != BlurSurfaceType.bottomBar) {
      maxBlurLevel = math.min(maxBlurLevel, 0);
      alphaMul *= 0.92;
    }
    allowRealtime = false;
  }

  if (isTabSwitching && type == BlurSurfaceType.generic) {
    // 换页横移窗口（仅 iOS 激活，见 blurBudgetProvider）：页内毛玻璃卡片
    // 的 backdrop 输入随整屏平移逐帧变化、全量重采样，是 iOS 横移掉帧
    // 主源之一。窗口仅数百 ms，卡片退实色不可感（安卓先例 ab2c7104）。
    // 仅限 generic：顶栏/底栏/mini 条带不做横移优化、与安卓完全对齐
    // （条带全屏可控，横移开销由液态玻璃缓存帧/静态帧机制承担；sigma
    // 归 0 摘层会令条带中途树结构突变，与 chrome 缓存帧裁剪叠加实测
    // 撕出双底栏残影）。路由转场不走此路（isTransition 由快照/液态
    // 降级机制承担，转场期卡片材质突变观感风险高）
    maxBlurLevel = math.min(maxBlurLevel, 0);
    alphaMul *= 0.92;
    allowRealtime = false;
  }

  if (forceLowBudget) {
    maxBlurLevel = 0;
    alphaMul *= 0.9;
    allowRealtime = false;
  }

  return BlurBudget(
    maxBlurLevel: maxBlurLevel.clamp(0, 2),
    backgroundAlphaMultiplier: alphaMul.clamp(0.70, 1.10),
    allowRealtime: allowRealtime,
  );
}

double surfaceBlurSigma({
  required double base,
  required BlurBudget budget,
  required BlurSurfaceType type,
  bool crispAtRest = false,
}) {
  // 预算接真（消费方据 sigma<=0 整层摘除 BackdropFilter）：level 0 的面
  // sigma 归 0——σ=0 仍走 saveLayer+backdrop 制备，不摘层没有降载收益。
  // 仅 generic 卡片接真：条带面（header/bottomBar）与安卓完全对齐，恒回
  // base（lowPerf 档条带的实色降级走 glassShouldUseSolid，不在此叠加，
  // 否则安卓条带也会因 level 0 被摘层、观感变化）
  if (type == BlurSurfaceType.generic && budget.maxBlurLevel <= 0) {
    return 0;
  }
  return base;
}

Color surfaceFillWithBudget(Color baseFill, BlurBudget budget) => baseFill;

/// 消费端直接 watch flags 并本地计算预算（勿改回派生 Provider）。
///
/// 曾经的 `blurBudgetProvider`（Provider.family 派生自 flags）存在
/// 「setState during build」崩溃：派生 Provider 的 flush 是懒的——上游
/// flags 变更只打 `_dependencyMayHaveChanged` 懒标记，直到某消费者读时
/// 才 flush 重算。若该次读取发生在某 widget 的 build 期（该消费者因
/// 其它原因当帧重建），重算后的 notify 会 markNeedsBuild 其它已构建/
/// 未调度的同型消费者（header 的 FloatingGlassSurface 与 XianyuPill
/// 互为 Row 兄弟）→ Flutter 仅允许标记当前构建目标的后代 → throw
/// （riverpod element.dart setState 对 Notifier 是同步 notify，而
/// Provider 依赖 _performBuild，时序不同）。改为消费端直接 watch
/// flags 的 NotifierProvider：flags 变更在 microtask 里同步 notify，
/// 消费者标记发生在 build 期之外，结构上消除中途 flush。
BlurBudget watchBlurBudget(WidgetRef ref, BlurSurfaceType type) {
  final lowPerf = ref.watch(
    settingsProvider.select(
      (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
    ),
  );
  // 动态场景降载（滚动/路由转场/换页横移）仅 iOS 激活（用户决策 2026-11）：
  // generic 卡片预算接真后 maxBlurLevel==0 会直接摘除 BackdropFilter
  // （surfaceBlurSigma 归 0）。安卓/鸿蒙若跟随 isScrolling / isTransitioning
  // 信号，每次起滚与停手、每次 push/pop 转场的 600ms 窗口都会摘层再挂回，
  // 毛玻璃呈现「忽模糊忽清晰」的来回闪烁——动效降载只留给 iOS，安卓/鸿蒙
  // 保持静置同档模糊；性能档（forceLowBudget）仍全平台生效
  final iosMotion = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  return resolveBlurBudget(
    type: type,
    motionTier: lowPerf ? MotionTier.reduced : MotionTier.normal,
    isScrolling: iosMotion && ref.watch(isScrollingProvider),
    isTransitionRunning: iosMotion && ref.watch(isTransitioningProvider),
    isTabSwitching: iosMotion && ref.watch(isTabSwitchingProvider),
    forceLowBudget: lowPerf,
  );
}
