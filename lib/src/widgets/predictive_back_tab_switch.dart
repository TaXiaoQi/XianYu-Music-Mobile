import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/settings.dart';
import '../navigation/landscape_tab_switcher.dart';
import '../navigation/page_switch_tab_view.dart';
import '../navigation/routes.dart' show navItemsById;
import '../navigation/shell.dart'
    show
        isLandscapeProvider,
        landscapePaneOpenProvider,
        landscapeLibraryProvider;
import '../ui/predictive_back_transitions.dart';
import '../ui/predictive_back_claims.dart';

class PredictiveBackTabContainer extends ConsumerStatefulWidget {
  const PredictiveBackTabContainer({
    super.key,
    required this.navigationShell,
    required this.currentIndex,
    required this.children,
    required this.branchIndices,
  });

  final StatefulNavigationShell navigationShell;
  final int currentIndex;
  final List<Widget> children;

  /// children[i] 对应的 shell 分支索引（分支注册序，恒为 0..n-1）；
  /// 容器内按导航栏管理的显示顺序重排，滑动/返回手势经此换算 goBranch
  final List<int> branchIndices;

  @override
  ConsumerState<PredictiveBackTabContainer> createState() =>
      _PredictiveBackTabContainerState();
}

class _PredictiveBackTabContainerState
    extends ConsumerState<PredictiveBackTabContainer>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final AnimationController _ctrl;
  PredictiveBackPhase _phase = PredictiveBackPhase.idle;

  final BackGestureProgressSynth _synth = BackGestureProgressSynth();

  static const _commitDuration = Duration(milliseconds: 400);
  static const _cancelDuration = Duration(milliseconds: 200);

  bool get _inTransition => _phase != PredictiveBackPhase.idle;

  Timer? _ownerCleanupTimer;
  int _ownerToken = 0;

  /// 显示序的分支索引（导航栏管理排序过滤 optIn 未开启页签后的结果）。
  /// PageView/返回手势的页位置都是显示序，goBranch 前经此换算。
  /// build 期传 select 到的两字段，排序变化即时重排。
  /// id→分支映射取 navItemsById 单一数据源，新增分支自动跟随
  List<int> _computeDisplayedBranchesFrom((bool, List<String>?) fields) {
    final (showPlugins, order) = fields;
    final effectiveOrder = order ?? kDefaultNavOrder;
    final byBranch = <int, Widget>{
      for (var i = 0; i < widget.children.length; i++)
        widget.branchIndices[i]: widget.children[i],
    };
    final out = <int>[];
    for (final id in effectiveOrder) {
      final item = navItemsById[id];
      if (item == null || !byBranch.containsKey(item.branchIndex)) continue;
      if (item.optIn && !showPlugins) continue;
      out.add(item.branchIndex);
    }
    if (out.isEmpty) out.addAll(byBranch.keys);
    return out;
  }

  List<int> _dispBranches = const [0, 1];

  int _dispPosOf(int branchIndex) {
    final i = _dispBranches.indexOf(branchIndex);
    return i < 0 ? 0 : i;
  }

  void _onPageSettled(int page) {
    if (page < 0 || page >= _dispBranches.length) return;
    final bi = _dispBranches[page];
    if (bi == widget.currentIndex) return;
    widget.navigationShell.goBranch(
      bi,
      initialLocation: bi == widget.currentIndex,
    );
  }

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, value: 1.0);
    _claimCandidate = (PredictiveBackEvent e) => mounted && _shouldClaim(e);
    PredictiveBackClaims.addCandidate(_claimCandidate);
    WidgetsBinding.instance.addObserver(this);
  }

  late final bool Function(PredictiveBackEvent) _claimCandidate;

  @override
  void dispose() {
    _ownerCleanupTimer?.cancel();
    _ownerCleanupTimer = null;
    PredictiveBackClaims.removeCandidate(_claimCandidate);
    PredictiveBackClaims.removeOwner(this);
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  bool _shouldClaim(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent) return false;
    if (ref.read(isLandscapeProvider)) return false;
    if (_dispBranches.length < 2) return false;
    // 仅在最左页禁用返回手势（显示序语义，首页不一定排第一）
    if (_dispPosOf(widget.currentIndex) == 0) return false;
    if (GoRouter.of(context).canPop()) return false;
    return ref.read(settingsProvider).valueOrNull?.enablePredictiveBack ??
        false;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    _ownerCleanupTimer?.cancel();
    _ownerCleanupTimer = null;
    if (_phase == PredictiveBackPhase.start ||
        _phase == PredictiveBackPhase.update) {
      return true;
    }
    if (!_shouldClaim(backEvent)) return false;
    _ownerToken = PredictiveBackClaims.addOwner(this);
    _ctrl.stop();
    _synth.reset();
    _ctrl.value = 1 - _synth.progressOf(backEvent);
    setState(() => _phase = PredictiveBackPhase.start);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    // 系统会把更新事件广播给所有 observer（只有 start 才有认领权），
    // 本容器若已闲置（例如下层路由的手势正在被其他 detector 认领），
    // 这里必须直接返回，否则会误触发壳层页签切换
    if (!_inTransition) return;
    // ROM 门控时系统 progress 恒 0（见 BackGestureProgressSynth），tab 返回
    // 同样需要触点合成进度，否则手势全程冻结、松手直接跳 commit
    final effective = _synth.progressOf(backEvent);
    _ctrl.value = 1 - effective;
    setState(() => _phase = PredictiveBackPhase.update);
  }

  @override
  void handleCommitBackGesture() {
    if (!_inTransition) return;
    setState(() => _phase = PredictiveBackPhase.commit);
    // 回到显示序最左页（排序后不一定是首页分支 0）
    widget.navigationShell.goBranch(
      _dispBranches[0],
      initialLocation: _dispBranches[0] == widget.currentIndex,
    );
    _ownerCleanupTimer?.cancel();
    _ctrl
        .animateTo(0.0, duration: _commitDuration, curve: Curves.easeOutCubic)
        .whenComplete(() {
          if (mounted) setState(() => _phase = PredictiveBackPhase.idle);
        });
    final token = _ownerToken;
    _ownerCleanupTimer = Timer(
      _commitDuration + const Duration(milliseconds: 50),
      () {
        _ownerCleanupTimer = null;
        PredictiveBackClaims.removeOwnerToken(this, token);
      },
    );
  }

  @override
  void handleCancelBackGesture() {
    if (!_inTransition) return;
    setState(() => _phase = PredictiveBackPhase.cancel);
    _ownerCleanupTimer?.cancel();
    _ctrl
        .animateTo(1.0, duration: _cancelDuration, curve: Curves.easeOutCubic)
        .whenComplete(() {
          if (mounted) setState(() => _phase = PredictiveBackPhase.idle);
        });
    final token = _ownerToken;
    _ownerCleanupTimer = Timer(
      _cancelDuration + const Duration(milliseconds: 50),
      () {
        _ownerCleanupTimer = null;
        PredictiveBackClaims.removeOwnerToken(this, token);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(isLandscapeProvider)) {
      // 横屏 Stack 按 branchIndices 直取页，顺序无关，rail 已按显示序
      return LandscapeTabSwitcher(
        currentIndex: widget.currentIndex,
        enabled: ref.watch(
          settingsProvider.select(
            (s) => s.valueOrNull?.landscapeTransitionEnabled ?? true,
          ),
        ),
        suppress:
            ref.watch(landscapePaneOpenProvider) ||
            ref.watch(landscapeLibraryProvider) != null,
        children: widget.children,
      );
    }
    // 竖屏：按导航栏管理排序重排 children（带 key 保证 keepalive 状态跟随分支）
    // select 两字段：任一无关设置 setter 不再触发分支重排
    _dispBranches = _computeDisplayedBranchesFrom(
      ref.watch(
        settingsProvider.select(
          (s) => (
            s.valueOrNull?.navShowPlugins ?? false,
            s.valueOrNull?.navOrderPortrait,
          ),
        ),
      ),
    );
    final dispChildren = [
      for (final bi in _dispBranches)
        widget.children[widget.branchIndices.indexOf(bi)],
    ];
    final dispPos = _dispPosOf(widget.currentIndex);
    if (!_inTransition) {
      return PageSwitchTabView(
        currentIndex: dispPos,
        onPageSettled: _onPageSettled,
        children: [
          for (var i = 0; i < dispChildren.length; i++)
            KeyedSubtree(
              key: ValueKey('branch-${_dispBranches[i]}'),
              child: dispChildren[i],
            ),
        ],
      );
    }
    final exit = dispPos < dispChildren.length
        ? dispChildren[dispPos]
        : (dispChildren.isEmpty ? const SizedBox.shrink() : dispChildren.last);
    final home = dispChildren.isEmpty ? null : dispChildren[0];
    return Stack(
      children: [
        if (home != null) Positioned.fill(child: IgnorePointer(child: home)),
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) => FractionalTranslation(
              // 平移返回：当前 tab 页随手势整体右移、下层首页静止透出；
              // commit 时滑出屏幕，cancel 时滑回原位。
              // 此前用的是整页缩小卡片（shared element），与二级页返回
              // 动画同形，tab 切换语义下应为平移
              translation: Offset(1 - _ctrl.value, 0),
              child: exit,
            ),
          ),
        ),
      ],
    );
  }
}
