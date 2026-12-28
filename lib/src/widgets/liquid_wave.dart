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
    // 注意 ScrollMetricsNotification 继承自 Notification 而非 ScrollNotification，
    // 故外层用 NotificationListener<Notification> 内部按类型筛选，两类都不漏。
    return NotificationListener<Notification>(
      onNotification: (notification) {
        // 纯手指拖动/惯性滚动每帧发的是 ScrollUpdateNotification（不是只报
        // 视口尺寸变化的 ScrollMetricsNotification）。只监听后者会让滚动信号
        // 断断续续，玻璃隔很久才跳一帧；改为按真实像素变化逐帧同步偏移并触发
        // 滚动活动 tick，玻璃内采样随手指连续平移。
        final n = notification;
        if (n is! ScrollUpdateNotification &&
            n is! ScrollMetricsNotification &&
            n is! OverscrollNotification) {
          return false;
        }
        final metrics = switch (n) {
          ScrollUpdateNotification s => s.metrics,
          ScrollMetricsNotification s => s.metrics,
          OverscrollNotification s => s.metrics,
          _ => null,
        };
        if (metrics == null) return false;
        if (metrics.axis != Axis.vertical) return false;
        final px = metrics.pixels;
        // ScrollUpdateNotification 对相同像素去重避免重复 markScrollActivity；
        // ScrollMetricsNotification / OverscrollNotification 按契约恒广播（测试
        // 与外部指标同步也依赖这一点）。
        if (n is ScrollUpdateNotification &&
            (globalScrollOffset.value - px).abs() < 0.01) {
          return false;
        }
        markScrollActivity();
        globalScrollOffset.value = px;
        DropletAmbience.scrollOffset.value = px;
        return false;
      },
      child: child,
    );
  }
}
