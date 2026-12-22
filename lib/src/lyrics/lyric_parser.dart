import 'dart:convert';
import 'dart:math' as math;

import '../core/json_safe.dart';
import '../rust/api.dart' as rust;
import '../core/lyric_model.dart';

/// 清洗歌词正文：去除 LRC 元信息标签、QRC 时长标签与富文本标签。
String cleanLyricText(String raw) {
  if (raw.isEmpty) return '';
  var text = raw;
  text = text.replaceAll(
    RegExp(
      r'\[(ar|ti|al|by|offset|kuwo|kugou|hash|sign|qq|total|language|types):[^\]]*\]',
      caseSensitive: false,
    ),
    '',
  );
  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');
  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');
  text = text.replaceAll(RegExp(r'<[^>]*>'), '');
  return text.trim();
}

/// 清洗逐字歌词文本：仅去除零宽字符与 QRC 标签，保留行内空白。
String cleanLyricWordText(String raw) {
  if (raw.isEmpty) return '';
  var text = raw.replaceAll('\u200b', '').replaceAll('\u2063', '');
  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');
  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');
  text = text.replaceAll(RegExp(r'<[^>]*>'), '');
  return text;
}

/// 解析歌词接口返回的统一 JSON 结构（displayLines/lines）。
///
/// 同时供播放页与歌词仓库复用；纯函数、可安全传入 [compute]。
List<LyricLine> parseLyricLinesJson(String jsonStr) {
  final Map<String, dynamic> map;
  try {
    map = jsonMap(jsonDecode(jsonStr)) ?? const <String, dynamic>{};
  } on FormatException {
    return const [];
  }
  final rawLines = map['displayLines'] is List
      ? jsonList(map['displayLines'])
      : map['display_lines'] is List
      ? jsonList(map['display_lines'])
      : jsonList(map['lines']);
  final lines = <LyricLine>[];
  for (final item in jsonMapList(rawLines)) {
    var timeSec = 0.0;
    if (item['time'] is num) {
      timeSec = jsonDouble(item['time']);
    } else if (item['timeMs'] is num) {
      timeSec = jsonDouble(item['timeMs']) / 1000.0;
    } else if (item['startTime'] is num) {
      timeSec = jsonDouble(item['startTime']);
    } else if (item['startTimeMs'] is num) {
      timeSec = jsonDouble(item['startTimeMs']) / 1000.0;
    }

    var endTimeSec = 0.0;
    final rawEndTime = item['endTime'] ?? item['end_time'];
    if (rawEndTime is num) {
      endTimeSec = rawEndTime.toDouble();
    } else if (item['endTimeMs'] is num) {
      endTimeSec = jsonDouble(item['endTimeMs']) / 1000.0;
    }

    final text = cleanLyricText(jsonString(item['text']));
    final rawTrans = jsonNullableString(item['translation']);
    final translation = rawTrans != null && rawTrans.trim().isNotEmpty
        ? cleanLyricText(rawTrans)
        : null;
    final rawRomaji = jsonNullableString(item['romaji'])?.trim();
    final romaji = (rawRomaji != null && rawRomaji.isNotEmpty)
        ? rawRomaji
        : null;

    final secondary = <String>[];
    if (item['secondary'] is List) {
      for (final s in jsonList(item['secondary'])) {
        if (s is String && s.trim().isNotEmpty) {
          secondary.add(cleanLyricText(s));
        }
      }
    }

    final words = <LyricWord>[];
    for (final w in jsonMapList(item['words'])) {
      final wText = cleanLyricWordText(jsonString(w['text']));
      final wStart = jsonDouble(w['start']);
      final wEnd = jsonDouble(w['end']);
      final wRomaji = jsonNullableString(w['romaji'])?.trim();
      if (wText.isNotEmpty) {
        words.add(
          LyricWord(
            text: wText,
            start: wStart,
            end: wEnd,
            romaji: (wRomaji != null && wRomaji.isNotEmpty) ? wRomaji : null,
          ),
        );
      }
    }

    if (text.isNotEmpty) {
      final speaker = jsonNullableString(item['speaker'])?.trim();
      lines.add(
        LyricLine(
          timeMs: (timeSec * 1000).toInt(),
          endTimeMs: (endTimeSec * 1000).round(),
          text: text,
          translation: translation,
          romaji: romaji,
          words: words,
          secondary: secondary,
          speaker: (speaker != null && speaker.isNotEmpty) ? speaker : null,
          isBg: item['isBg'] == true,
          isDuet: item['isDuet'] == true,
          isDuetPartner: item['isDuetPartner'] == true,
        ),
      );
    }
  }
  return lines;
}

/// 规整歌词行时间边界与逐字进度：优先调用 Core 单点，桥异常回退 Dart 实现。
///
/// 纯函数、可安全传入 [compute]。
List<LyricLine> normalizeLyricLineBoundaries(List<LyricLine> lines) {
  try {
    final out = jsonDecode(
      rust.normalizeLyricBoundaries(
        linesJson: jsonEncode([
          for (final line in lines)
            {
              'time_ms': line.timeMs,
              'end_ms': line.endTimeMs,
              'text': line.text,
              if (line.translation != null) 'translation': line.translation,
              if (line.romaji != null) 'romaji': line.romaji,
              if (line.secondary.isNotEmpty) 'secondary': line.secondary,
              if (line.speaker != null) 'speaker': line.speaker,
              'isBg': line.isBg,
              'isDuet': line.isDuet,
              'isDuetPartner': line.isDuetPartner,
              'words': [
                for (final w in line.words)
                  {
                    'text': w.text,
                    'start': w.start,
                    'end': w.end,
                    if (w.romaji != null) 'romaji': w.romaji,
                  },
              ],
            },
        ]),
      )!,
    );
    if (out is List) {
      return [
        for (final m in jsonMapList(out))
          LyricLine(
            timeMs: jsonInt(m['time_ms']),
            endTimeMs: jsonInt(m['end_ms']),
            text: jsonString(m['text']),
            translation: jsonNullableString(m['translation']),
            romaji: jsonNullableString(m['romaji']),
            words: [
              for (final w in jsonMapList(m['words']))
                LyricWord(
                  text: jsonString(w['text']),
                  start: jsonDouble(w['start']),
                  end: jsonDouble(w['end']),
                  romaji: jsonNullableString(w['romaji']),
                ),
            ],
            secondary: jsonList(m['secondary']).whereType<String>().toList(),
            speaker: jsonNullableString(m['speaker']),
            isBg: m['isBg'] == true,
            isDuet: m['isDuet'] == true,
            isDuetPartner: m['isDuetPartner'] == true,
          ),
      ];
    }
  } catch (_) {
    // Core 桥异常：走 Dart 回退实现
  }
  final result = <LyricLine>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final startMs = line.timeMs.toDouble();
    final nextStartMs = i + 1 < lines.length
        ? lines[i + 1].timeMs.toDouble()
        : double.infinity;

    var endMs = line.endTimeMs.toDouble();
    if (endMs <= startMs) {
      if (nextStartMs.isFinite) {
        final gap = nextStartMs - startMs;
        final leadIn = math.min(300.0, gap * 0.25);
        endMs = nextStartMs - leadIn;
      } else {
        endMs = startMs + 5000;
      }
    }
    endMs = math.max(endMs, startMs + 40);

    final words = <LyricWord>[];
    for (var j = 0; j < line.words.length; j++) {
      final w = line.words[j];
      final wStartMs = w.start * 1000.0;
      var wEndMs = w.end * 1000.0;
      if (j + 1 < line.words.length) {
        wEndMs = math.min(wEndMs, line.words[j + 1].start * 1000.0);
      }
      wEndMs = math.min(wEndMs, endMs);
      wEndMs = math.max(wEndMs, wStartMs + 20);

      final chars = w.text.runes.toList();
      if (chars.length > 1) {
        final durMs = (wEndMs - wStartMs) / chars.length;
        for (var c = 0; c < chars.length; c++) {
          words.add(
            LyricWord(
              text: String.fromCharCode(chars[c]),
              start: (wStartMs + durMs * c) / 1000.0,
              end: (wStartMs + durMs * (c + 1)) / 1000.0,
              romaji: c == 0 ? w.romaji : null,
            ),
          );
        }
      } else {
        words.add(
          LyricWord(
            text: w.text,
            start: wStartMs / 1000.0,
            end: wEndMs / 1000.0,
            romaji: w.romaji,
          ),
        );
      }
    }

    result.add(
      LyricLine(
        timeMs: line.timeMs,
        endTimeMs: endMs.round(),
        text: line.text,
        translation: line.translation,
        romaji: line.romaji,
        words: words,
        secondary: line.secondary,
        speaker: line.speaker,
        isBg: line.isBg,
        isDuet: line.isDuet,
        isDuetPartner: line.isDuetPartner,
      ),
    );
  }
  return result;
}
