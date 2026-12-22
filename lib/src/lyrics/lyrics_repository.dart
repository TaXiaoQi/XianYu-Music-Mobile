import '../core/json_safe.dart';
import 'dart:convert';
import 'dart:io' show HttpStatus;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../core/app_http.dart';
import '../core/db_path.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_play_context.dart';
import '../cloud/cloud_filename.dart';
import '../cloud/cloud_head_meta.dart';
import '../cloud/cloud_registry.dart';
import '../cloud/cloud_types.dart';
import '../i18n/i18n.dart';
import '../core/queue_item.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/fallback_modules/registry.dart';
import '../plugin/fallback_modules/types.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../rust/api.dart';
import '../core/lyric_model.dart';
import 'lyric_parser.dart';
import '../core/network_policy.dart';
part 'lyrics_repository.ext1.dart';

final Map<String, (I18nMode, List<LyricLine>)> _lyricsCache = {};
const int _lyricsCacheMax = 24;

final Map<String, String> _payloadCache = {};

void _cacheLyrics(String path, List<LyricLine> lines) {
  if (path.isEmpty || lines.isEmpty) return;
  _lyricsCache[path] = (I18n.mode, lines);
  if (_lyricsCache.length > _lyricsCacheMax) {
    _lyricsCache.remove(_lyricsCache.keys.first);
  }
}

class LyricsRepository {
  LyricsRepository(this._ref);

  final Ref _ref;

  static const _nativeLyricSources = {'tx', 'wy', 'kw', 'kg', 'mg'};

  /// 解析原始歌词文本为歌词 JSON（页面不直接调用 Rust FFI）。
  Future<String> parseRawLyricsJson(String rawLyrics) =>
      parseLyrics(rawLyrics: rawLyrics);

  /// 读取本地歌曲歌词载荷 JSON（页面不直接调用 Rust FFI）。
  Future<String> lyricsPayloadJsonForPath(String path) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    return getSongLyricsPayload(dbPath: dbPath, path: path);
  }
}

String pickPluginMainText(Map<String, dynamic> res) {
  return jsonString(
    res['lxlyric'] ??
        res['yrc'] ??
        res['qrc'] ??
        res['eslrc'] ??
        res['lyric'] ??
        res['rawLrc'],
  );
}

bool pluginLyricLooksEncrypted(String text) {
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.length < 48) return false;
  final nonHex = t.replaceAll(RegExp(r'[0-9A-Fa-f]'), '').length;
  return nonHex <= t.length * 0.05 &&
      !RegExp(r'\[\d{1,3}:\d{2}').hasMatch(text);
}

/// 行首 LRC 时间戳（`[mm:ss]` / `[mm:ss.ms]`），词级内联的 `<mm:ss>` 不算。
final _lrcLineStampPattern = RegExp(r'^\[(\d+):(\d{2})(?:[.:](\d{1,3}))?]');

/// 单个主行能吸附多远的下限/上限（相邻行距的一半会被夹在这个区间里）。
const _minAlignWindowMs = 150;
const _maxAlignWindowMs = 5000;

/// 行首 QRC/KRC/YRC 时间戳：`[起始毫秒,持续毫秒]`（插件主文常是这种，无 `mm:ss`）。
final _qrcLineStampPattern = RegExp(r'^\[(\d+),(\d+)]');

int? _lrcLineStampMs(String line) {
  final qrc = _qrcLineStampPattern.firstMatch(line);
  if (qrc != null) {
    final startMs = int.tryParse(qrc.group(1)!);
    if (startMs != null) return startMs;
  }
  final match = _lrcLineStampPattern.firstMatch(line);
  if (match == null) return null;
  final minutes = int.tryParse(match.group(1)!);
  final seconds = int.tryParse(match.group(2)!);
  if (minutes == null || seconds == null || seconds >= 60) return null;
  final fraction = match.group(3);
  final millis = fraction == null
      ? 0
      : int.tryParse(fraction.padRight(3, '0').substring(0, 3)) ?? 0;
  return minutes * 60000 + seconds * 1000 + millis;
}

String _msToLrcStamp(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final totalSeconds = safe ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  final millis = safe % 1000;
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${millis.toString().padLeft(3, '0')}';
}

/// 译文行前缀，取值须在 Rust detect_explicit_role 的前缀表内，否则进不了翻译轨。
const _translationMarker = '【翻译】';

/// 主文是否为 QRC 内层逐字行（行首「整数,整数」，同 Rust parse_line_header）。
bool _looksLikeQrcBody(String text) {
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    return RegExp(r'^\[\d+,\d+]').hasMatch(trimmed);
  }
  return false;
}

/// 组装插件歌词 raw：主文 + 已对齐的译文。
/// QRC 主文必须补文档外壳：Rust 只在该文本含 `</QrcInfos>` 时才挂载尾部译文 LRC。
String composePluginLyricsRaw(String mainBody, String translationLrc) {
  if (mainBody.isEmpty || translationLrc.isEmpty) {
    return '$mainBody\n$translationLrc';
  }
  if (!_looksLikeQrcBody(mainBody)) return '$mainBody\n$translationLrc';
  return '<?xml version="1.0" encoding="utf-8"?>\n'
      '<QrcInfos>\n'
      '<QrcHeadInfo Version="100"/>\n'
      '<LyricInfo LyricCount="1">\n'
      '<Lyric_1 LyricType="1">\n'
      '$mainBody\n'
      '</Lyric_1>\n'
      '</LyricInfo>\n'
      '</QrcInfos>\n'
      '$translationLrc';
}

/// 主歌词里按出现顺序取出的行级时间戳（毫秒）。
List<int> _mainLineStamps(String mainContent) {
  final stamps = <int>[];
  for (final line in mainContent.split('\n')) {
    final ms = _lrcLineStampMs(line.trim());
    if (ms != null) stamps.add(ms);
  }
  return stamps;
}

int _alignWindowMs(List<int> stamps, int index) {
  final gaps = <int>[];
  if (index > 0) gaps.add(stamps[index] - stamps[index - 1]);
  if (index + 1 < stamps.length) gaps.add(stamps[index + 1] - stamps[index]);
  if (gaps.isEmpty) return _maxAlignWindowMs;
  final half = gaps.reduce((a, b) => a < b ? a : b) ~/ 2;
  return half.clamp(_minAlignWindowMs, _maxAlignWindowMs);
}

/// 把插件返回的翻译行对齐到主歌词时间轴。
/// 有时间戳的吸附到最近主行（半行窗口内），其余按剩余行序补，多出的挂最后一行。
String alignTranslationToMainLyric(String mainContent, String translation) {
  final stamps = _mainLineStamps(mainContent);
  final bodies = <String>[];
  final times = <int?>[];
  for (final raw in translation.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final lrcMatch = _lrcLineStampPattern.firstMatch(line);
    final qrcMatch = _qrcLineStampPattern.firstMatch(line);
    final stripped = qrcMatch != null
        ? line.substring(qrcMatch.end)
        : (lrcMatch == null ? line : line.substring(lrcMatch.end));
    final body = stripped.trim();
    if (body.isEmpty) continue;
    bodies.add(body);
    times.add(_lrcLineStampMs(line));
  }
  if (stamps.isEmpty || bodies.isEmpty) return translation;

  final taken = <int>{};
  final target = List<int?>.filled(bodies.length, null);

  // 第 1 轮：有时间戳的优先吸附到最近且未被占用的主行。
  for (var i = 0; i < bodies.length; i++) {
    final ms = times[i];
    if (ms == null) continue;
    var bestIndex = -1;
    var bestDiff = 1 << 62;
    for (var s = 0; s < stamps.length; s++) {
      if (taken.contains(s)) continue;
      final diff = (stamps[s] - ms).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIndex = s;
      }
    }
    if (bestIndex >= 0 && bestDiff <= _alignWindowMs(stamps, bestIndex)) {
      taken.add(bestIndex);
      target[i] = bestIndex;
    }
  }

  // 第 2 轮：剩下的按顺序填进尚未占用的主行。
  var cursor = 0;
  for (var i = 0; i < bodies.length; i++) {
    if (target[i] != null) continue;
    while (cursor < stamps.length && taken.contains(cursor)) {
      cursor++;
    }
    if (cursor < stamps.length) {
      taken.add(cursor);
      target[i] = cursor;
      cursor++;
    }
  }

  // 第 3 轮：主行不够用时挂到最后一行。
  final fallback = stamps.length - 1;
  final out = <String>[];
  for (var i = 0; i < bodies.length; i++) {
    final index = target[i] ?? fallback;
    final stamp = stamps[index];
    // 译文保持行级 LRC + 角色前缀，与 Rust 侧挂载分支的期望一致。
    out.add('[${_msToLrcStamp(stamp)}]$_translationMarker${bodies[i]}');
  }
  return out.join('\n');
}

final lyricsRepositoryProvider = Provider<LyricsRepository>(
  (ref) => LyricsRepository(ref),
);

List<LyricLine> localizeLyricLines(List<LyricLine> lines) {
  if (I18n.mode != I18nMode.zhTw) return lines;
  return [
    for (final l in lines)
      l.copyWith(
        text: localizeLyricText(l.text),
        translation: l.translation == null
            ? null
            : localizeLyricText(l.translation!),
        secondary: [for (final s in l.secondary) localizeLyricText(s)],
        words: [
          for (final w in l.words)
            LyricWord(
              text: localizeLyricText(w.text),
              start: w.start,
              end: w.end,
              romaji: w.romaji,
            ),
        ],
      ),
  ];
}

extension LyricsRepositoryPart2 on LyricsRepository {
  Future<Map<String, String>?> fetchNativeLyricResult(QueueItem item) async {
    Map<String, dynamic>? songInfo;
    String? pluginId;
    final online = item.onlineSongJson;
    if (online != null && online.isNotEmpty) {
      try {
        final parsed =
            (jsonMap(jsonDecode(online)) ?? const <String, dynamic>{});
        final musicInfo = parsed['musicInfo'];
        if (musicInfo is Map<String, dynamic>) songInfo = musicInfo;
        final pid = jsonNullableString(parsed['pluginId']);
        if (pid != null && pid.isNotEmpty) pluginId = pid;
      } catch (_) {
        /* 解析失败按默认值处理 */
      }
    }
    if (songInfo == null && item.onlineInfoJson != null) {
      try {
        songInfo =
            (jsonMap(jsonDecode(item.onlineInfoJson!)) ??
            const <String, dynamic>{});
      } catch (_) {
        /* 解析失败按默认值处理 */
      }
    }
    if (songInfo == null || songInfo.isEmpty) {
      AppLog.warn('lyric', '原生歌词兜底: 无 songInfo');
      return null;
    }
    var sourceKey =
        jsonNullableString(songInfo['source'] ?? songInfo['platform']) ??
        item.source ??
        '';
    if (!LyricsRepository._nativeLyricSources.contains(sourceKey)) {
      var mapped = lxSourceKeyForPlatform(sourceKey);
      if (!LyricsRepository._nativeLyricSources.contains(mapped) &&
          pluginId != null &&
          pluginId.isNotEmpty) {
        try {
          final engine = await _ref.read(pluginEngineProvider.future);
          final sources = await engine.store.loadSources();
          final matches = sources.where((s) => s.id == pluginId).toList();
          if (matches.isNotEmpty) {
            final meta = await engine.ensureLoaded(matches.first) ?? const {};
            final label =
                <String?>[
                  meta['platform']?.toString(),
                  meta['pluginName']?.toString(),
                  matches.first.name,
                ].firstWhere(
                  (e) => (e ?? '').trim().isNotEmpty,
                  orElse: () => null,
                );
            mapped = lxSourceKeyForPlatform(label ?? '');
          }
        } catch (e) {
          AppLog.debug('lyric', '读取插件源信息失败: $e');
        }
      }
      sourceKey = mapped;
      if (!LyricsRepository._nativeLyricSources.contains(sourceKey)) {
        AppLog.warn(
          'lyric',
          '原生歌词兜底: 无法确定原生源 key (sourceKey=$sourceKey pluginId=$pluginId)',
        );
        return null;
      }
    }
    try {
      // lx_lyric 链路固定原生实现；服务端签名配置可关闭该链路
      if (fallbackMethodDisabled(kFallbackModuleLxLyric, 'fetchLyric')) {
        return null;
      }
      AppLog.debug('lyric', '原生歌词兜底: sourceKey=$sourceKey');
      final raw = await fetchLyricFromSource(
        source: sourceKey,
        songInfoJson: jsonEncode(songInfo),
      );
      if (raw.isEmpty || raw == 'null') return null;
      final obj = (jsonMap(jsonDecode(raw)) ?? const <String, dynamic>{});
      final lengths = obj.map(
        (k, v) => MapEntry(k, v is String ? v.length : 0),
      );
      AppLog.debug('lyric', '原生歌词兜底: 字段长度=$lengths');
      return {for (final e in obj.entries) e.key: jsonString(e.value)};
    } catch (e) {
      AppLog.warn('lyric', '原生歌词兜底: 抓取异常 $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchPluginLyric(QueueItem item) async {
    final online = item.onlineSongJson;
    if (online == null || online.isEmpty) return null;
    Map<String, dynamic> parsed;
    try {
      parsed = (jsonMap(jsonDecode(online)) ?? const <String, dynamic>{});
    } catch (_) {
      return null;
    }
    final pluginId = jsonNullableString(parsed['pluginId']);
    if (pluginId == null || pluginId.isEmpty) return null;
    final sourceKey = jsonString(parsed['source'], '');
    final musicInfo = jsonMap(parsed['musicInfo']) ?? const <String, dynamic>{};
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      final matches = sources.where((s) => s.id == pluginId).toList();
      if (matches.isEmpty) {
        AppLog.warn('lyric', '插件歌词: 插件不存在 pluginId=$pluginId');
        return null;
      }
      return await engine.getLyric(matches.first, sourceKey, musicInfo);
    } catch (e) {
      AppLog.warn('lyric', '插件歌词: 调用失败 $e');
      return null;
    }
  }
}
