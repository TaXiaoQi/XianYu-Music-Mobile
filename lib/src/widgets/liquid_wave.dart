import 'package:flutter/material.dart';

import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletAmbience;

import '../ui/blur_budget.dart';

final ValueNotifier<double> globalScrollOffset = ValueNotifier<double>(0);

/// 宿主滚动偏移捕获（纯通知转发，不含任何自绘玻璃/水波纹 shader）：
/// 把页面竖向滚动进度同步给公开库 DropletAmbience 与本机滚动偏移信号。
class ScrollOffsetCapture extends StatelessWidget {
  const ScrollOffsetCapture({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        final metrics = notification.metrics;
        if (metrics.axis == Axis.vertical) {
          markScrollActivity();
          globalScrollOffset.value = metrics.pixels;
          DropletAmbience.scrollOffset.value = metrics.pixels;
        }
        return false;
      },
      child: child,
    );
  }
}
