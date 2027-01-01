import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 三键区底色通道。
///
/// 三键区底色随底栏色块下发等效不透明色（null=透明，横屏沉浸/壁纸模式
/// 用），与底栏连成一体；原生收到即重申系统栏——旧安卓重申 edge-to-edge
/// 布局 flag，新安卓（API ≥ 33）关对比度 scrim 并涂色（35+ 涂色被系统
/// 忽略，底色由 Flutter 侧实色垫呈现，本次调用仅余图标亮度依据）。玻璃
/// 磨砂由 Flutter 侧底栏玻璃/三键区磨砂垫呈现，原生无需复刻。
class SystemUiChannel {
  static const MethodChannel _channel = MethodChannel('xianyu/system_ui');

  static Future<void> setNavigationBarColor(Color? color) async {
    try {
      await _channel.invokeMethod<void>('setNavigationBarColor', {
        'color': color?.toARGB32(),
      });
    } on PlatformException {
      // 涂色失败仅影响三键区观感
    } on MissingPluginException {
      // 无对应原生实现的平台（鸿蒙等）
    }
  }

  /// Android API level（非 Android/无原生实现返回 0），进程内缓存。
  /// 新安卓（API 35+）原生涂色被系统忽略，Dart 侧据此启用实色垫。
  static int? _sdkInt;

  static Future<int> androidSdkInt() async {
    final cached = _sdkInt;
    if (cached != null) return cached;
    int value = 0;
    try {
      value = await _channel.invokeMethod<int>('getSdkInt') ?? 0;
    } on PlatformException {
      // 保底 0：实色垫不启用，仅影响三键区观感
    } on MissingPluginException {
      // 无对应原生实现的平台（鸿蒙等）
    }
    return _sdkInt = value;
  }
}

/// Android API level（非 Android 为 0）
final androidSdkIntProvider = FutureProvider<int>(
  (ref) => SystemUiChannel.androidSdkInt(),
);

/// 底部 chrome（悬浮底栏/固定底栏胶囊/mini 条/播放页控制区）相对屏幕底缘
/// 的基准边距（原函数名沿用「下沉量」口径，返回值即基准边距本身）。
/// 安卓手势条（inset <40dp）与三键导航条（inset ≥40dp）均返回 safeBottom
/// 整条让出（2026-11-26 定稿：小白条直接压在页面内容上、chrome 抬到手势带
/// 上方完全避让，三键同样整条避让不叠胶囊）；非安卓（iOS/Web）手势横条
/// <40dp 按 30% 折扣下沉、≥40dp 仍整条让出。模式切换时 inset 变化经
/// MediaQuery 自然驱动重建。
double chromeBottomSink(double safeBottom) {
  if (kIsWeb || !Platform.isAndroid) {
    return safeBottom >= 40 ? safeBottom : safeBottom * 0.3;
  }
  return safeBottom;
}

/// 相对 30% 折扣基线的抬升差：以 [chromeBottomSink] 实际返回值减去
/// 30% 基线，页面底部预留（navBarInsetProvider）据此补差，避免内容钻进
/// 抬升后的 chrome 底下（安卓各档返回值等于 safeBottom，无死分支差异）。
double chromeBottomSinkExtra(double safeBottom) =>
    chromeBottomSink(safeBottom) - safeBottom * 0.3;

/// 悬浮底栏基线边距的额外抬升（2026-12-03 用户反馈：iOS 小白条 30% 折
/// 后底栏与小白条视觉贴住，4px→8px→10px 逐步调）。安卓手势条整条
/// 让出、间距已足，不抬。
double floatingNavBarBaseLift() => kIsWeb || !Platform.isIOS ? 0 : 10;

/// 悬浮底栏基础底边距（shell Positioned bottom 首项，2026-11-27 定稿
/// 8→2「挪下来一点」）。mini 播放条高位停靠档/拖拽下限的让位间距必须
/// 引用同一常量——此前 mini 侧硬编码 8，底栏边距改成 2 后两处口径漂移，
/// 停靠档比底栏顶缘凭空高 6px，条「贴不住」底栏（拖到下限仍留缝）。
const double kFloatingNavBarBottomMargin = 2.0;
