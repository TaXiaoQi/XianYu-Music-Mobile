import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;

/// 释放安全的纹理存活判定：[ui.Image.debugDisposed] 仅在 asserts 开启时
/// 可用，release/profile 下调用会抛
/// `StateError('Image.debugDisposed is only available when asserts are enabled.')`。
/// 采样器绑定守卫须走本函数：仅 debug 校验已释放，其余模式直接按非空判活。
bool imageAlive(ui.Image? image) =>
    image != null && (!kDebugMode || !image.debugDisposed);

/// 幂等释放 [ui.Image]。
///
/// dart:ui 的 Image.dispose() 在二次调用时抛
/// `StateError('Image has been disposed')`——在 postFrameCallback 里抛出
/// 即 fatal（2026-12-12 真机日志：一次拖拽/返回手势触发转场，多条延迟
/// 释放路径对同一张共享纹理（页面纹理同时发布到 bottom/top 两个通道、
/// chromeGlassFrame 的 stale 释放与抓帧路径的 old 释放竞态）各排一次
/// dispose，连报 298 条 FATAL）。
///
/// 所有延迟释放（addPostFrameCallback 内）一律走本函数：异常吞掉不中断
/// 帧回调链，二次释放静默为 no-op，单次释放行为不变。
void disposeImageSafe(ui.Image? image) {
  if (image == null) return;
  try {
    image.dispose();
  } catch (_) {
    // 已被其他所有者释放：no-op
  }
}
