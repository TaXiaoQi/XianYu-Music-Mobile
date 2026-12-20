import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';

/// 空间音频状态（Android 标准 Spatializer，API 32+）：
/// 荣耀耳机空间音频经此标准接口开放，任何 Android 12L+ 设备通用。
///
/// 三个状态语义不同（见原生 SpatialAudioWatcher 注释）：
/// · supported = 设备支持空间化；
/// · available = 当前输出路由兼容（扬声器 false、耳机 true）；
/// · enabled   = 用户已在系统设置开启。
class SpatialAudioState {
  const SpatialAudioState({
    this.supported = false,
    this.available = false,
    this.enabled = false,
    this.headTracker = false,
  });

  final bool supported;
  final bool available;
  final bool enabled;

  /// 头部追踪：设备具备头追传感器且系统已开启（API 33+，原生 Spatializer 查询）。
  final bool headTracker;

  /// 徽标展示条件：空间音效切实作用于当前输出（开启且路由兼容）。
  bool get active => supported && available && enabled;

  SpatialAudioState fromMap(Map<dynamic, dynamic> m) => SpatialAudioState(
    supported: m['supported'] == true,
    available: m['available'] == true,
    enabled: m['enabled'] == true,
    headTracker: m['headTracker'] == true,
  );
}

class SpatialAudioNotifier extends StateNotifier<SpatialAudioState> {
  SpatialAudioNotifier() : super(const SpatialAudioState()) {
    _init();
  }

  static const MethodChannel _channel = MethodChannel('xianyu/spatial_audio');
  static const EventChannel _events = EventChannel(
    'xianyu/spatial_audio_events',
  );

  StreamSubscription<dynamic>? _sub;

  Future<void> _init() async {
    try {
      final snapshot = await _channel.invokeMethod<dynamic>('getState');
      if (snapshot is Map) state = state.fromMap(snapshot);
    } on PlatformException {
      return;
    } catch (e) {
      // MissingPluginException 等：留痕便于诊断通道注册时序问题
      AppLog.warn('spatial', '[spatial] 状态获取失败: $e');
      return;
    }
    // 订阅放在快照之后：原生 onListen 也会立即推当前状态，兜底覆盖竞态
    _sub = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object e) {},
    );
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    state = state.fromMap(event);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sub = null;
    super.dispose();
  }
}

final spatialAudioProvider =
    StateNotifierProvider<SpatialAudioNotifier, SpatialAudioState>((ref) {
      return SpatialAudioNotifier();
    });
