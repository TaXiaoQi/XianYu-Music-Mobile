import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;

import 'package:flutter/material.dart';

/// 手动拖拽换页的连续页位置（分支索引单位，小数部分=页间进度）；
/// -1 = 非拖拽态。底栏水滴指示器（_SlidingNavBottom）据此在相邻页签间
/// 等比插值+放大水滴，随页面实时跟手，而非半程才瞬跳
final ValueNotifier<double> tabSwipePageFraction = ValueNotifier<double>(-1);

/// 拖拽松手（弹滚边界）预测的落定页（分支索引）。水滴脱钩弹簧的靶心用
/// 它而非当前 index：快速轻甩常在弹滚过半程前松手，onPageChanged（过半
/// 才触发）尚未变更 index，按旧 index 收敛会先反向飞再被 redirect 纠正。
/// 松手时先写本值再置 tabSwipePageFraction = -1，保证水滴侧读到
final ValueNotifier<int?> tabSwipeReleasePage = ValueNotifier<int?>(null);

class PageSwitchTabView extends StatefulWidget {
  const PageSwitchTabView({
    super.key,
    required this.currentIndex,
    required this.children,
    this.onPageSettled,
    this.duration = const Duration(milliseconds: 320),
  });

  final int currentIndex;
  final List<Widget> children;
  final ValueChanged<int>? onPageSettled;
  final Duration duration;

  @override
  State<PageSwitchTabView> createState() => _PageSwitchTabViewState();
}

class _PageSwitchTabViewState extends State<PageSwitchTabView> {
  late final PageController _controller;

  // 用户手指拖拽换页中：只用于驱动指示器跟手（tabSwipePageFraction），
  // 不触碰 tabSwitching 玻璃信号（那套已按用户决策移除，见下方注释）。
  // 入口条件 ScrollStart.dragDetails != null 区分手指拖拽与程序式动画
  bool _pageDrag = false;

  // 拖拽帧速度（页/秒）：松手落定页预测的方向票（与 PageScrollPhysics
  // 的 vote 同量纲）
  int _dragPageUs = 0;
  double _dragPagePos = 0;
  double _dragPageVel = 0;

  void _onControllerMoved() {
    if (!_pageDrag || !_controller.hasClients) return;
    final p = _controller.page;
    if (p == null) return;
    final now = DateTime.now().microsecondsSinceEpoch;
    if (_dragPageUs > 0) {
      final dt = (now - _dragPageUs) / 1e6;
      if (dt > 0.001) _dragPageVel = (p - _dragPagePos) / dt;
    }
    _dragPageUs = now;
    _dragPagePos = p;
    tabSwipePageFraction.value = p;
  }

  bool _handlePageDragNotification(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      if (n.dragDetails != null) {
        _pageDrag = true;
        _dragPageUs = 0;
        _dragPageVel = 0;
        final p = _controller.hasClients ? _controller.page : null;
        tabSwipePageFraction.value = p ?? widget.currentIndex.toDouble();
      }
    } else if (_pageDrag) {
      if (n is ScrollUpdateNotification) {
        // 弹滚首帧即松手：DragScrollActivity（手指拖拽）派发的
        // ScrollUpdate 才带 dragDetails，拖拽中首个 null 帧即弹滚起步。
        // 不能等 ScrollEnd——它要延迟到弹滚模拟跑完才派发（SDK 文档
        // 明确），届时水滴已跟页面爬到停稳，只能原地后补回弹（观感脱节）
        if (n.dragDetails == null) _releasePageDrag();
      } else if (n is ScrollEndNotification) {
        // 慢速松手无弹滚（残余速度不足直接 idle）的兜底
        _releasePageDrag();
      }
    }
    return false;
  }

  /// 松手：水滴即刻脱钩页面、换页弹簧接管（带过冲回弹），与页面弹滚
  /// 并行收敛。落定页按 PageScrollPhysics 预测（round(page ± 0.5 方向
  /// 票)，票阈值 tolerance.velocity 默认 50px/s 换算成页单位）——弹滚
  /// 未过半程时 index 尚未变更，按 index 收敛会先反向飞再被纠正
  void _releasePageDrag() {
    if (!_pageDrag) return;
    _pageDrag = false;
    _dragPageUs = 0;
    var page = _controller.hasClients
        ? (_controller.page ?? widget.currentIndex.toDouble())
        : widget.currentIndex.toDouble();
    if (_controller.hasClients) {
      final vp = _controller.position.viewportDimension;
      final vote = 50.0 / math.max(vp, 1.0);
      if (_dragPageVel < -vote) {
        page -= 0.5;
      } else if (_dragPageVel > vote) {
        page += 0.5;
      }
    }
    tabSwipeReleasePage.value = math
        .min(math.max(page.round(), 0), widget.children.length - 1);
    tabSwipePageFraction.value = -1;
  }

  // 手势拖拽换页不做任何特别处理（用户决策 2026-11，与安卓对齐）：
  // 曾试过 ScrollStart/End 置位 tabSwitching（拖拽进换页窗口），但
  // didUpdateWidget 会在拖过半程时被 currentIndex 中途变更再入，
  // whenComplete 在页面仍在平移时清零信号 → 抓帧门控失守，非静止屏
  // 全屏抓帧+原点登记被污染 → 顶栏/底栏玻璃裁剪错位（裸 tab/双底栏
  // 残影，iOS 26 模拟器实测）。拖拽期间卡片降载由既有滚动信号
  // （globalIsScrolling）兜住，条带维持普通滚动的玻璃口径
  // （didUpdateWidget 只覆盖底部点按的程序式切换）

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: widget.currentIndex);
    _controller.addListener(_onControllerMoved);
    _tabVisible = _buildTabVisible();
    _syncVisibleNotifier();
  }

  @override
  void didUpdateWidget(covariant PageSwitchTabView old) {
    super.didUpdateWidget(old);
    if (_tabVisible.length != widget.children.length) {
      _tabVisible = _buildTabVisible();
    }
    _syncVisibleNotifier();
    if (widget.currentIndex == old.currentIndex) return;
    if (_controller.hasClients &&
        _controller.page?.round() != widget.currentIndex) {
      // 点击换页与手动滑动统一玻璃口径（用户要求去掉 tabSwitching 静默
      // 机制）：此前程序式 animateToPage 期间广播 tabSwitching，玻璃侧
      // 整段静默（缓存帧停抓、bar 玻璃冻结在切页前那一帧、backing 不
      // 重绘），落定才恢复——观感即「液态玻璃卸载再恢复」；手动滑动走
      // 普通滚动口径（50ms 节流滚动补帧、retained 层持续采样）连贯无
      // 断裂。滚动补帧已改 chrome 区域裁剪（_captureSync region push，
      // 不再全场景重渲染），点击换页的抓帧成本与手动滑动同量级
      _controller.animateToPage(
        widget.currentIndex,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    if (_pageDrag) {
      // dispose 可能在 finalizeTree 锁定窗口（旋转/预测返回整树卸载），
      // 同步写全局 ValueNotifier 会在锁定树里通知底栏 setState 抛异常，
      // 与 shell_sliding_nav 的 clearSnapshotDeferred 同口径：推迟到帧末
      final releasedPage = widget.currentIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        tabSwipeReleasePage.value = releasedPage;
        tabSwipePageFraction.value = -1;
      });
    }
    _controller.removeListener(_onControllerMoved);
    _controller.dispose();
    super.dispose();
  }

  // 页签可见性广播：keepAlive 隐藏页的 vsync tickers（跑马灯/入场动画/
  // 卡片动效）必须暂停——否则每访问一个页签就多一页常驻逐帧重建，
  // 左右滑动帧成本随访问页签数线性累积（与液态玻璃隐藏实例同类问题）。
  // 门控点 = 页签落定 index（拖拽中两页均可见，保持运行；落定即静默）
  // 注意：children 长度是动态的（如插件页签开关过滤），didUpdateWidget
  // 里长度变化时必须重建，否则索引越界或残留旧可见态。
  late List<ValueNotifier<bool>> _tabVisible;

  List<ValueNotifier<bool>> _buildTabVisible() => List.generate(
        widget.children.length,
        (i) => ValueNotifier<bool>(i == widget.currentIndex),
      );

  void _syncVisibleNotifier() {
    for (var i = 0; i < _tabVisible.length; i++) {
      final visible = i == widget.currentIndex;
      if (_tabVisible[i].value != visible) _tabVisible[i].value = visible;
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _handlePageDragNotification,
      child: PageView(
        controller: _controller,
        physics: const _TabPageScrollPhysics(),
        onPageChanged: (page) {
          _syncVisibleNotifier();
          if (page != widget.currentIndex) {
            widget.onPageSettled?.call(page);
          }
        },
        children: [
          for (var i = 0; i < widget.children.length; i++)
            TabKeepAlivePage(
              visible: _tabVisible[i],
              child: widget.children[i],
            ),
        ],
      ),
    );
  }
}

class TabKeepAlivePage extends StatefulWidget {
  const TabKeepAlivePage({
    super.key,
    required this.child,
    this.visible,
  });

  final Widget child;

  /// 本页签是否为当前落定页；null = 无门控（恒可见）
  final ValueListenable<bool>? visible;

  @override
  State<TabKeepAlivePage> createState() => _TabKeepAlivePageState();
}

class _TabKeepAlivePageState extends State<TabKeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final visible = widget.visible;
    if (visible == null) return widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      child: widget.child,
      builder: (context, on, child) => TickerMode(enabled: on, child: child!),
    );
  }
}

class _TabPageScrollPhysics extends PageScrollPhysics {
  const _TabPageScrollPhysics({super.parent});

  @override
  _TabPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _TabPageScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring =>
      const SpringDescription(mass: 1.0, stiffness: 150.0, damping: 22.0);
}
