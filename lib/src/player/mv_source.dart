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
    width: (j['width'] as num?)?.toInt(),
    height: (j['height'] as num?)?.toInt(),
    bitrate: (j['bitrate'] as num?)?.toInt(),
    size: (j['size'] as num?)?.toInt(),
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
        ? rawQualities
              .whereType<Map>()
              .map(
                (e) => MvQuality.fromJson(
                  e.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .toList()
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
        ? (j['expiresAt'] as num).toInt()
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
      width: j['width'] is num ? (j['width'] as num).toInt() : null,
      height: j['height'] is num ? (j['height'] as num).toInt() : null,
      bitrate: j['bitrate'] is num ? (j['bitrate'] as num).toInt() : null,
      size: j['size'] is num ? (j['size'] as num).toInt() : null,
      availableVideoQualities: qualities,
      backupUrls: backups,
      hasAudioTrack: j['hasAudioTrack'] is bool
          ? j['hasAudioTrack'] as bool
          : true,
      expiresAt: expiresAt,
    );
  }

  bool get isExpired =>
      expiresAt != null &&
      expiresAt!.isBefore(DateTime.now().subtract(const Duration(seconds: 30)));
}
