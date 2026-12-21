library;

import '../core/json_safe.dart';

class MvQuality {
  final String key;
  final String label;
  final int? width;
  final int? height;
  final int? bitrate;
  final int? size;
  final String? codec;
  final String? mimeType;

  const MvQuality({
    required this.key,
    required this.label,
    this.width,
    this.height,
    this.bitrate,
    this.size,
    this.codec,
    this.mimeType,
  });

  factory MvQuality.fromJson(Map<String, dynamic> j) => MvQuality(
    key: (j['key'] ?? j['quality'] ?? '').toString(),
    label: (j['label'] ?? j['quality'] ?? '').toString(),
    width: (jsonNullableInt(j['width'])),
    height: (jsonNullableInt(j['height'])),
    bitrate: (jsonNullableInt(j['bitrate'])),
    size: (jsonNullableInt(j['size'])),
    codec: j['codec']?.toString(),
    mimeType: j['mimeType']?.toString(),
  );
}

class MvSource {
  final String url;

  final Map<String, String> headers;

  final String videoQuality;

  final String mimeType;
  final int? width;
  final int? height;
  final int? bitrate;

  final int? size;

  final List<MvQuality> availableVideoQualities;

  final List<String> backupUrls;

  /// 合流 MP4（durl/html5/酷狗 downurl）自带音轨为 true；B站 DASH 视频流
  /// 等无声源为 false——provider 据此跳过接管（歌曲继续出声，画面对齐）
  final bool hasAudioTrack;

  final DateTime? expiresAt;

  const MvSource({
    required this.url,
    this.headers = const {},
    required this.videoQuality,
    this.mimeType = 'video/mp4',
    this.width,
    this.height,
    this.bitrate,
    this.size,
    this.availableVideoQualities = const [],
    this.backupUrls = const [],
    this.hasAudioTrack = true,
    this.expiresAt,
  });

  factory MvSource.fromJson(Map<String, dynamic> j) {
    final url = jsonString(j['url']);

    final rawHeaders = j['headers'];
    final headers = rawHeaders is Map
        ? rawHeaders.map((k, v) => MapEntry(k.toString(), v.toString()))
        : <String, String>{};

    final ua = jsonString(j['userAgent']);
    if (ua.isNotEmpty &&
        !headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = ua;
    }

    final rawQualities = j['availableVideoQualities'];
    final qualities = rawQualities is List
        ? jsonMapList(rawQualities).map(MvQuality.fromJson).toList()
        : <MvQuality>[];

    final rawBackups = j['backupUrls'];
    final backups = rawBackups is List
        ? rawBackups
              .whereType<String>()
              .where((u) => u.startsWith('http://') || u.startsWith('https://'))
              .take(4)
              .toList()
        : <String>[];

    final expiresAtMs = j['expiresAt'] is num
        ? (jsonInt(j['expiresAt']))
        : null;
    final expiresAt = expiresAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            expiresAtMs >= 1000000000000 ? expiresAtMs : expiresAtMs * 1000,
          );

    return MvSource(
      url: url,
      headers: headers,
      videoQuality: jsonString(j['videoQuality']),
      mimeType: jsonString(j['mimeType'], 'video/mp4'),
      width: j['width'] is num ? (jsonInt(j['width'])) : null,
      height: j['height'] is num ? (jsonInt(j['height'])) : null,
      bitrate: j['bitrate'] is num ? (jsonInt(j['bitrate'])) : null,
      size: j['size'] is num ? (jsonInt(j['size'])) : null,
      availableVideoQualities: qualities,
      backupUrls: backups,
      hasAudioTrack: jsonBool(j['hasAudioTrack'], true),
      expiresAt: expiresAt,
    );
  }

  bool get isExpired =>
      expiresAt != null &&
      expiresAt!.isBefore(DateTime.now().subtract(const Duration(seconds: 30)));
}
