import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../core/json_safe.dart';
import '../i18n/i18n.dart';

class AudioOutputDevice {
  final int id;
  final String name;
  final String type;
  final List<int> sampleRates;
  final List<int> channelCounts;

  const AudioOutputDevice({
    required this.id,
    required this.name,
    required this.type,
    required this.sampleRates,
    required this.channelCounts,
  });

  factory AudioOutputDevice.fromJson(Map<String, dynamic> j) =>
      AudioOutputDevice(
        id: jsonInt(j['id']),
        name: jsonNullableString(j['name']) ?? tr('未知设备'),
        type: jsonNullableString(j['type']) ?? tr('其他'),
        sampleRates: jsonList(
          j['sampleRates'],
        ).whereType<num>().map((e) => e.toInt()).toList(),
        channelCounts: jsonList(
          j['channelCounts'],
        ).whereType<num>().map((e) => e.toInt()).toList(),
      );

  String get displayName => '$type · $name';
}

Future<List<AudioOutputDevice>> listOutputDevices() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      const channel = MethodChannel('xianyu/audio_devices');
      final raw = await channel.invokeMethod<String>('listOutputDevices');
      if (raw == null || raw.isEmpty) return const [];
      return jsonMapList(
        jsonDecode(raw),
      ).map(AudioOutputDevice.fromJson).toList();
    } catch (_) {
      return const [];
    }
  }
  return const [];
}
