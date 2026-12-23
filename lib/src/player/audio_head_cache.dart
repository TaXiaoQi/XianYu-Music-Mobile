import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as frb;

/// 音频头缓存条目（Core `player::audio_head_cache` 的单点实现）。
class AudioHeadEntry {
  const AudioHeadEntry({
    required this.bytes,
    required this.rangeOk,
    required this.totalLength,
    this.contentType,
    required this.storedAt,
  });

  final Uint8List bytes;
  final bool rangeOk;
  final int totalLength;
  final String? contentType;
  final DateTime storedAt;
}

AudioHeadEntry? _entryFromDto(frb.AudioHeadEntryDto? dto) {
  if (dto == null) return null;
  return AudioHeadEntry(
    bytes: dto.bytes,
    rangeOk: dto.rangeOk,
    totalLength: dto.totalLength.toInt(),
    contentType: dto.contentType,
    storedAt: DateTime.fromMillisecondsSinceEpoch(dto.storedAtMs.toInt()),
  );
}

/// 音频头缓存薄封装：预取/淘汰/请求头映射统一在 Core Rust，移动端通过 FRB 调用。
class AudioHeadCache {
  AudioHeadCache();

  void registerHeaders(String url, Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return;
    frb.audioHeadRegisterHeaders(url: url, headers: headers);
  }

  Map<String, String>? headersFor(String url) =>
      frb.audioHeadHeadersFor(url: url);

  AudioHeadEntry? lookup(String url) => _entryFromDto(frb.audioHeadLookup(url: url));

  AudioHeadEntry? lookupForPlay(String url) =>
      _entryFromDto(frb.audioHeadLookupForPlay(url: url));

  Future<bool> prefetch({
    required String url,
    Map<String, String>? headers,
    required int maxBytes,
  }) =>
      frb.audioHeadPrefetch(url: url, headers: headers, maxBytes: maxBytes);

  void clear() => frb.audioHeadClear();
}

final audioHeadCacheProvider = Provider<AudioHeadCache>(
  (ref) => AudioHeadCache(),
);
