import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'shell_sliding_nav.dart';
import 'shell_sliding_nav.ext1.dart';

extension SlidingNavBottomStatePart2 on SlidingNavBottomState {
  /// 顶层水滴快照同步：帧末实测底栏几何写快照；rect 未稳定时逐帧重写
  /// 直至收敛。仅靠 build 触发的单次写入会把显隐动画起步帧的几何烙进
  /// 快照（AnimatedScale 0.92→1.0 的 paint 变换参与 localToGlobal）——
  /// 静息态不再 rebuild，动画结束后顶层水滴停在错位处，直到下一次交互
  /// 逐帧跳回（二级页返回时指示器「乱飞」的根因）
  void syncSnapshot({
    required double cx,
    required double w,
    required double h,
    required double maxH,
    required bool liquid,
    required double radius,
    required double refract,
    required double band,
    required double chroma,
    required double shear,
    required double depth,
    required double press,
    required bool isDark,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // push 覆盖转场中静默：底栏正让位淡出、顶层水滴不渲染快照
      //（chromeHidden），追帧链每帧 localToGlobal+写快照+通知 overlay
      // rebuild 是纯开销（root→sub 转场掉帧源之一）；pop（reverse）的
      // 视差追帧保留
      if (coverAnim?.status == AnimationStatus.forward) return;
      final b = barKey.currentContext?.findRenderObject() as RenderBox?;
      if (b == null || !b.attached || !b.hasSize) return;
      // 垂直锚定实测内容组中心（图标+文字整组）：视觉居中以整组为准，
      // 锚图标中心会把文字压在圆的下缘。取第一把可用的组 key（同排等高）
      final cy = anchorGroupCyLocal(b, fallback: maxH / 2);
      // 逻辑中心点过同一 paint 变换（显隐动画 scale 参与矩阵），
      // 避免未缩放逻辑 cx 与缩放后 origin 混算产生错位。
      // 对角两点都过变换：样式大小档把路由子树按 FittedBox 等比
      // 放大，若只变换 topLeft 而宽高保持未缩放逻辑值，rect 中心会
      // 整体向左上偏 (1-s)×(w/2, h/2)——大/特大档水滴明显偏左上
      final topLeft = b.localToGlobal(Offset(cx - w / 2, cy - h / 2));
      final bottomRight = b.localToGlobal(Offset(cx + w / 2, cy + h / 2));
      final rect = Rect.fromPoints(topLeft, bottomRight);
      // 玻璃面顶缘全局 Y：顶层水滴折射层的上/栏内分界（见 snapshot.barTop）
      final barTop = b.localToGlobal(Offset.zero).dy;
      // 玻璃面视觉高度（逻辑口径）：色散外溢带 = 水滴半径 − 栏轨半高
      final barHeight = (b.localToGlobal(Offset(0, b.size.height)).dy - barTop)
          .abs();
      // 变换后 rect 的视觉尺寸随底栏同步放大，作用半径取短边一半
      // 保持全局像素口径一致（overlay 的 liquid shader/胶囊圆角按
      // rect 实际尺寸取形）
      radius = rect.shortestSide / 2;
      // 色散边带/折射量原本按 FittedBox 内的设计字号算（设计逻辑 px），
      // overlay 在 FittedBox 外按外层逻辑 px 使用——必须乘上样式大小档的
      // 实际视觉缩放（rect.height / 设计高度）口径才一致；默认 0.9 档、
      // 大 1.035、特大 1.17 档均归一。
      final visualScale = h > 0.5 ? (rect.height / h) : 1.0;
      final scaledRefract = refract * visualScale;
      final scaledBand = band * visualScale;
      final prev = navDropletSnapshot.value;
      final rectStable = prev != null && prev.rect == rect;
      // 交互中 press/refract 等随 rebuild 逐帧渐变，有变必须写快照；
      // rect 稳定（且无 rebuild 驱动）后循环自然终止，静息零开销
      final changed =
          prev == null ||
          prev.rect != rect ||
          prev.liquid != liquid ||
          prev.press != press ||
          prev.radius != radius ||
          prev.refract != scaledRefract ||
          prev.band != scaledBand ||
          prev.depth != depth ||
          prev.shear != shear ||
          prev.barTop != barTop ||
          prev.barHeight != barHeight;
      if (changed) {
        navDropletSnapshot.value = NavDropletSnapshot(
          rect: rect,
          shear: shear,
          liquid: liquid,
          radius: radius,
          refract: scaledRefract,
          band: scaledBand,
          chroma: chroma,
          depth: depth,
          press: press,
          isDark: isDark,
          barTop: barTop,
          barHeight: barHeight,
        );
      }
      if (!rectStable) {
        // 几何仍在过渡（显隐动画/布局变化）：下一帧继续同步
        syncSnapshot(
          cx: cx,
          w: w,
          h: h,
          maxH: maxH,
          liquid: liquid,
          radius: radius,
          refract: refract,
          band: band,
          chroma: chroma,
          shear: shear,
          depth: depth,
          press: press,
          isDark: isDark,
        );
      }
    });
  }

  void onPointerDown(PointerDownEvent e, double tabW, int count) {
    setPressed(true);
  }

  void onPressCancel() {
    if (navDragging || flight) return;
    pressController.reverse();
    move.stop();
    // 回弹落点必须换算显示序：widget.index 是分支索引，导航栏管理
    // 重排后两者不等，裸用会把水珠弹到错误页签
    move.value = dispIndexOf(widget.index).toDouble();
  }

  void onDragStart(DragStartDetails d, double tabW, int count) {
    navDragging = true;
    dragVel = 0;
    lastDragTime = d.sourceTimeStamp;
    dragPos = ((d.localPosition.dx - 10) / tabW - 0.5).clamp(0.0, count - 1.0);
    move.stop();
    move.value = dragPos;
    pressController.forward(from: 0);
    ensureTicker();
    setPageState(() {});
  }

  void onDragUpdate(DragUpdateDetails d, double tabW, int count) {
    final prev = dragPos;
    dragPos = ((d.localPosition.dx - 10) / tabW - 0.5).clamp(0.0, count - 1.0);
    move.stop();
    move.value = dragPos;
    final ts = d.sourceTimeStamp;
    final prevTs = lastDragTime;
    lastDragTime = ts;
    if (ts != null && prevTs != null) {
      final dt = (ts - prevTs).inMicroseconds / 1e6;
      if (dt > 0.004) dragVel = (dragPos - prev) / dt;
    }
    setPageState(() {});
  }

  void onDragEnd(DragEndDetails d, double tabW, int maxIndex) {
    final vTab = d.velocity.pixelsPerSecond.dx / tabW;
    final projected = (dragPos + vTab * 0.12).clamp(0.0, maxIndex.toDouble());
    _commitDragTarget(
      projected.roundToDouble().clamp(0.0, maxIndex.toDouble()),
    );
  }

  void onDragCancel(int maxIndex) {
    _commitDragTarget(dispIndexOf(widget.index).toDouble());
  }

  void _commitDragTarget(double target) {
    navDragging = false;
    // 与横滑松手同语言：保持按压放大随弹簧飞行回弹，落定统一收缩
    flight = true;
    move.animateWith(
      SpringSimulation(
        flightSpringFor(target - move.value),
        move.value,
        target,
        dragVel,
        tolerance: kNavDropletTolerance,
      ),
    );
    final idx = target.round();
    // 拖拽目标是显示序下标，回调换算成 shell 分支索引
    if (idx != dispIndexOf(widget.index)) {
      if (idx >= 0 && idx < widget.items.length) {
        widget.onSelect(widget.items[idx].branchIndex);
      } else {
        setPageState(() {});
      }
    } else {
      setPageState(() {});
    }
  }
}
