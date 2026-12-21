import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/async_guard.dart';

/// 荣耀高清音频播放（AudioKit 私有 SDK，96~192kHz 无损）控制器。
///
/// 仅荣耀设备可用（原生 isDeviceSupported 探测；非荣耀/鸿蒙/iOS 上通道
/// 异常时状态恒为不支持，设置开关随之隐藏）。开关状态持久化在
/// AppSettings.honorHiResEnabled，应用启动与用户切换时经原生下发
/// enable/disable（原生负责整条 HnAudioClient 连接链与断连重试）。
class HonorHiResState {
  const HonorHiResState({
    this.deviceSupported = false,
    this.serviceSupported = false,
    this.playConnected = false,
    this.enabled = false,
  });

  final bool deviceSupported;
  final bool serviceSupported;
  final bool playConnected;
  final bool enabled;

  /// 设置开关是否可见：设备支持即展示（能力服务是否可用要到真正连接才知道，
  /// 提前连接仅为探测代价过大；开启后不支持会在原生侧保持 enabled=false）。
  bool get available => deviceSupported;

  HonorHiResState fromMap(Map<dynamic, dynamic> m) => HonorHiResState(
    deviceSupported: m['deviceSupported'] == true,
    serviceSupported: m['serviceSupported'] == true,
    playConnected: m['playConnected'] == true,
    enabled: m['enabled'] == true,
  );
}

class HonorHiResController extends StateNotifier<HonorHiResState> {
  HonorHiResController(this._container) : super(const HonorHiResState());

  final ProviderContainer _container;

  static const MethodChannel _channel = MethodChannel('xianyu/hires_audio');

  ProviderSubscription<bool?>? _settingsSub;
  bool? _applied;

  /// 订阅设置流做对账：设置异步加载完成（冷启动时序上晚于 init）或被
  /// 备份恢复/云端同步改写时，原生状态自动跟上；用户切换也走同一通路。
  void init() {
    _settingsSub?.close();
    _applied = null;
    _settingsSub = _container.listen<bool?>(
      settingsProvider.select((s) => s.valueOrNull?.honorHiResEnabled),
      (prev, next) {
        _reconcile(next);
        if (next == null) _probe();
      },
      fireImmediately: true,
    );
  }

  void _reconcile(bool? want) {
    if (want == null || want == _applied) return;
    _applied = want;
    unawaited(
      guardFuture(
        setEnabled(want),
        tag: 'lib/src/player/honor_hires_audio.dart:67',
      ),
    );
  }

  /// 设置开关切换：先下发原生（返回最新状态快照），再落盘设置项
  /// （落盘触发上面的对账监听，重复下发被 _applied 去重）。
  Future<void> setEnabledFromUi(bool v) async {
    _applied = v;
    await setEnabled(v);
    await _container.read(settingsProvider.notifier).setHonorHiResEnabled(v);
  }

  Future<void> setEnabled(bool v) async {
    try {
      final r = await _channel.invokeMethod<dynamic>(
        'setEnabled',
        <String, dynamic>{'value': v},
      );
      if (r is Map) state = state.fromMap(r);
    } on PlatformException {
      // 通道缺失（非 Android 平台）/原生报错：状态保持，UI 由 available 门控
    }
  }

  Future<void> _probe() async {
    try {
      final r = await _channel.invokeMethod<dynamic>('getStatus');
      if (r is Map) state = state.fromMap(r);
    } on PlatformException {
      return;
    }
  }

  @override
  void dispose() {
    _settingsSub?.close();
    _settingsSub = null;
    super.dispose();
  }
}

final honorHiResProvider =
    StateNotifierProvider<HonorHiResController, HonorHiResState>((ref) {
      final controller = HonorHiResController(ref.container);
      ref.onDispose(controller.dispose);
      return controller;
    });
