import 'package:flutter/material.dart';

// 顶栏 tab 水滴指示器已整体下沉液态水滴效果库
// （LiquidDropletTabIndicator 全功能版）：树内静息透镜/按压拖拽液态
// 顶层化/孔门控/纹理就绪门控/拖动换页/形变弹簧全部库内同一管线，
// 液态胀大增益与底栏同款（kDropletPressGain/kDropletBulge）。本文件
// 只剩应用侧装配：绑定全局顶栏通道 topTabDropletChannel（app.dart 顶层
// DropletOverlayHost 消费渲染），并转发库内公共符号给旧引用方
// （shell.dart 的 DropletEdgePainter、liquid_droplet_lens.dart 同名导入）。
export 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletEdgePainter, LiquidDropletTabIndicator;

import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletOverlayChannel, LiquidDropletTabIndicator, topTabDropletChannel;

/// 顶栏液态玻璃 tab 水滴指示器（旧名薄壳）：参数与库内全功能版一致，
/// 仅代传 [topTabDropletChannel]——FloatingTabPill/_TabDropletStack 等
/// 现有调用点不改一行即走库内实现（按压/拖拽液态顶层化放大鼓出 pill 缘，
/// 落定交还树内静息水滴；shader 不支持环境树内磨砂兜底）
class LiquidGlassTabIndicator extends StatelessWidget {
  const LiquidGlassTabIndicator({
    super.key,
    required this.controller,
    required this.barHeight,
    this.contentCaptureKey,
    this.dropletRectOut,
    this.channel,
    this.standaloneOverlay = false,
  });

  final TabController controller;

  final double barHeight;

  /// 包住 TabBar 内容的 RepaintBoundary 键：提供时做内容捕获（标签
  /// 纹理 1:1 合成进透镜），null 则透镜只折射玻璃面
  final GlobalKey? contentCaptureKey;

  /// 水滴胶囊矩形逐帧输出（本地坐标，宿主侧消费做孔裁剪——真实标签在
  /// 水滴内让位捕获纹理，防按压放大时双影）
  final ValueNotifier<Rect?>? dropletRectOut;

  /// 自定义水滴通道（standaloneOverlay 多分段互不抢占时由宿主逐实例传入）
  final DropletOverlayChannel? channel;

  /// 是否使用指示器自带的独立顶层 Overlay 水滴宿主（与悬浮底栏同管线）
  final bool standaloneOverlay;

  @override
  Widget build(BuildContext context) {
    return LiquidDropletTabIndicator(
      controller: controller,
      barHeight: barHeight,
      channel: channel ?? topTabDropletChannel,
      contentCaptureKey: contentCaptureKey,
      dropletRectOut: dropletRectOut,
      standaloneOverlay: standaloneOverlay,
    );
  }
}
