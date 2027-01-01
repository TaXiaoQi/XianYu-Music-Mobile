import 'dart:async';
import 'package:flutter/services.dart';

/// 原生独立注册的 ACTION_AUDIO_BECOMING_NOISY 广播流（xianyu/noisy_events）。
/// 不依赖音频焦点申请成功：「同时播放」共存模式释放焦点后 audio_session 的
/// noisy receiver 已注销，改由本通道持续监听拔耳机/断蓝牙事件。
Stream<void> androidBecomingNoisyStream() {
  return const EventChannel('xianyu/noisy_events')
      .receiveBroadcastStream()
      .map<void>((_) {})
      .handleError((Object error, StackTrace stackTrace) {});
}
