import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';

/// 输出设备（Android 标准 AudioManager.getDevices，API 23+）：
/// 经原生 AudioDeviceWatcher 枚举并在插拔/连接变化时推送。
/// LE Audio/LC3 输出即 TYPE_BLE_HEADSET(26)/TYPE_BLE_SPEAKER(27)（API 31+）。
class AudioDeviceInfoX {
  const AudioDeviceInfoX({
    required this.id,
    required this.type,
    this.name = '',
    this.isLeAudio = false,
    this.isBt = false,
  });

  final int id;
  final int type;
  final String name;
  final bool isLeAudio;
  final bool isBt;

  static AudioDeviceInfoX fromMap(Map<dynamic, dynamic> m) => AudioDeviceInfoX(
        id: (m['id'] as num?)?.toInt() ?? 0,
        type: (m['type'] as num?)?.toInt() ?? 0,
        name: (m['name'] as String?) ?? '',
        isLeAudio: m['isLeAudio'] == true,
        isBt: m['isBt'] == true,
      );
}

class AudioDevicesState {
  const AudioDevicesState({
    this.outputs = const [],
    this.codecName,
    this.codecSampleRate,
  });

  final List<AudioDeviceInfoX> outputs;

  /// 当前蓝牙（A2DP）输出的 codec 名与采样率：原生反射隐藏 API 查询，
  /// 无蓝牙输出 / 无 BLUETOOTH_CONNECT 权限 / 查询失败时均为 null。
  final String? codecName;
  final int? codecSampleRate;

  AudioDevicesState fromList(List<dynamic> list) => AudioDevicesState(
        outputs: list
            .whereType<Map>()
            .map(AudioDeviceInfoX.fromMap)
            .toList(),
        codecName: codecName,
        codecSampleRate: codecSampleRate,
      );

  /// codec 事件合并：只更新 codec 字段，保留设备列表快照。
  AudioDevicesState withCodec(Map<dynamic, dynamic> m) => AudioDevicesState(
        outputs: outputs,
        codecName: m['codecName'] as String?,
        codecSampleRate: (m['codecSampleRate'] as num?)?.toInt(),
      );

  AudioDeviceInfoX? _firstWhere(bool Function(AudioDeviceInfoX) test) {
    for (final d in outputs) {
      if (test(d)) return d;
    }
    return null;
  }

  /// 当前输出路由（按系统路由优先级推断）：
  /// LE Audio > 蓝牙 > USB > 有线 > HDMI > 底座 > 扬声器。
  AudioDeviceInfoX? get active {
    final le = _firstWhere((d) => d.isLeAudio);
    if (le != null) return le;
    final bt = _firstWhere((d) => d.isBt);
    if (bt != null) return bt;
    for (final t in const [11, 22, 12]) {
      // USB_DEVICE / USB_HEADSET / USB_ACCESSORY
      final d = _firstWhere((d) => d.type == t);
      if (d != null) return d;
    }
    for (final t in const [3, 4, 5]) {
      // WIRED_HEADSET / WIRED_HEADPHONES / LINE_ANALOG
      final d = _firstWhere((d) => d.type == t);
      if (d != null) return d;
    }
    for (final t in const [9, 10]) {
      // HDMI / HDMI_ARC
      final d = _firstWhere((d) => d.type == t);
      if (d != null) return d;
    }
    final dock = _firstWhere((d) => d.type == 13);
    if (dock != null) return dock;
    final speaker = _firstWhere((d) => d.type == 2);
    if (speaker != null) return speaker;
    return outputs.isEmpty ? null : outputs.first;
  }

  /// 外接输出（非内置扬声器/听筒）：徽标展示条件。
  bool get hasExternalOutput {
    final d = active;
    if (d == null) return false;
    // 2 = BUILTIN_SPEAKER，21 = BUILTIN_EARPIECE
    return d.type != 2 && d.type != 21;
  }
}

class AudioDevicesNotifier extends StateNotifier<AudioDevicesState> {
  AudioDevicesNotifier() : super(const AudioDevicesState()) {
    _init();
  }

  static const MethodChannel _channel = MethodChannel('xianyu/audio_devices');
  static const EventChannel _events =
      EventChannel('xianyu/audio_devices_events');

  StreamSubscription<dynamic>? _sub;

  Future<void> _init() async {
    try {
      final snapshot = await _channel.invokeMethod<dynamic>('getDevices');
      if (snapshot is List) state = state.fromList(snapshot);
    } catch (e) {
      // MissingPluginException（通道未注册）与 PlatformException 都要留痕，
      // 否则 UI 上只会看到一片「未知」无从排查
      AppLog.warn('audio-dev', '[audio-dev] 输出设备枚举失败: $e');
      return;
    }
    // 订阅放在快照之后：原生 onListen 也会立即推当前状态，兜底覆盖竞态
    _sub = _events.receiveBroadcastStream().listen(_onEvent,
        onError: (Object e) {});
  }

  void _onEvent(dynamic event) {
    if (event is List) {
      state = state.fromList(event);
      return;
    }
    if (event is Map) {
      // codec 事件（蓝牙 codec 查询结果 / permissionDenied 标记）
      state = state.withCodec(event);
    }
  }

  /// 蓝牙连接运行时权限（Android 12+ BLUETOOTH_CONNECT）：已授予或 API<31
  /// 返回 true；发起申请返回 false，授权结果经事件流异步回推（codec 或
  /// permissionDenied），此处无需等待。
  Future<bool> ensureBtPermission() async {
    try {
      return await _channel.invokeMethod<bool>('ensureBtPermission') ?? false;
    } catch (e) {
      AppLog.warn('audio-dev', '[audio-dev] 蓝牙权限申请失败: $e');
      return false;
    }
  }

  /// 直通（direct）播放支持检测：encoding ∈ pcm16/pcm24/pcm32/float；
  /// API<29 或查询失败返回 null（无法检测，UI 不展示）。
  Future<bool?> directSupport({
    required String encoding,
    required int sampleRate,
    required int channels,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('directSupport', <String, Object?>{
        'encoding': encoding,
        'sampleRate': sampleRate,
        'channels': channels,
      });
    } catch (e) {
      AppLog.warn('audio-dev', '[audio-dev] 直通支持查询失败: $e');
      return null;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sub = null;
    super.dispose();
  }
}

final audioDevicesProvider =
    StateNotifierProvider<AudioDevicesNotifier, AudioDevicesState>((ref) {
  return AudioDevicesNotifier();
});
