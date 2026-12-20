part of 'player_page.dart';

class _PlayModePainter extends CustomPainter {
  _PlayModePainter({required this.mode, required this.color});

  final int mode;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final s = size.width / 24;
    final path = Path();
    if (mode == 0 || mode == 1) {
      path
        ..moveTo(4 * s, 4 * s)
        ..lineTo(4 * s, 9 * s)
        ..lineTo(4.582 * s, 9 * s)
        ..moveTo(19.938 * s, 11 * s)
        ..arcToPoint(
          Offset(4.582 * s, 9 * s),
          radius: Radius.circular(8.001 * s),
          largeArc: false,
          clockwise: false,
        )
        ..moveTo(4.582 * s, 9 * s)
        ..lineTo(9 * s, 9 * s)
        ..moveTo(20 * s, 20 * s)
        ..lineTo(20 * s, 15 * s)
        ..lineTo(19.419 * s, 15 * s)
        ..arcToPoint(
          Offset(4.062 * s, 13 * s),
          radius: Radius.circular(8.003 * s),
          largeArc: false,
          clockwise: true,
        )
        ..moveTo(19.419 * s, 15 * s)
        ..lineTo(15 * s, 15 * s);
    } else {
      path
        ..moveTo(16 * s, 3 * s)
        ..lineTo(21 * s, 3 * s)
        ..lineTo(21 * s, 8 * s)
        ..moveTo(4 * s, 20 * s)
        ..lineTo(21 * s, 3 * s)
        ..moveTo(21 * s, 16 * s)
        ..lineTo(21 * s, 21 * s)
        ..lineTo(16 * s, 21 * s)
        ..moveTo(15 * s, 15 * s)
        ..lineTo(21 * s, 21 * s)
        ..moveTo(4 * s, 4 * s)
        ..lineTo(9 * s, 9 * s);
    }
    canvas.drawPath(path, paint);

    if (mode == 1) {
      final tp = TextPainter(
        text: TextSpan(
          text: '1',
          style: TextStyle(
            fontSize: 10 * s,
            fontWeight: FontWeight.bold,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2),
      );
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _PlayModePainter oldDelegate) =>
      oldDelegate.mode != mode || oldDelegate.color != color;
}

String _cleanLyricText(String raw) {
  if (raw.isEmpty) return '';

  String text = raw;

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

String _cleanLyricWordText(String raw) {
  if (raw.isEmpty) return '';

  String text = raw.replaceAll('\u200b', '').replaceAll('\u2063', '');

  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');

  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');

  text = text.replaceAll(RegExp(r'<[^>]*>'), '');

  return text;
}

List<_LyricLineItem> _parseLyricsJson(String jsonStr) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonStr);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final map = decoded.map((key, value) => MapEntry(key.toString(), value));
  final rawLinesValue =
      map['displayLines'] ?? map['display_lines'] ?? map['lines'];
  final List<dynamic> rawLines = rawLinesValue is List
      ? rawLinesValue
      : const <dynamic>[];
  final lines = <_LyricLineItem>[];
  for (final rawItem in rawLines) {
    if (rawItem is! Map) continue;
    final item = rawItem.map((key, value) => MapEntry(key.toString(), value));
    {
      double timeSec = 0.0;
      if (item['time'] is num) {
        timeSec = (item['time'] as num).toDouble();
      } else if (item['timeMs'] is num) {
        timeSec = (item['timeMs'] as num).toDouble() / 1000.0;
      } else if (item['startTime'] is num) {
        timeSec = (item['startTime'] as num).toDouble();
      } else if (item['startTimeMs'] is num) {
        timeSec = (item['startTimeMs'] as num).toDouble() / 1000.0;
      }

      double endTimeSec = 0.0;
      final rawEndTime = item['endTime'] ?? item['end_time'];
      if (rawEndTime is num) {
        endTimeSec = rawEndTime.toDouble();
      } else if (item['endTimeMs'] is num) {
        endTimeSec = (item['endTimeMs'] as num).toDouble() / 1000.0;
      }

      final rawText = item['text'] is String ? item['text'] as String : '';
      final text = _cleanLyricText(rawText);

      final rawTrans = item['translation'] is String
          ? item['translation'] as String
          : null;
      final translation = rawTrans != null ? _cleanLyricText(rawTrans) : null;

      final rawRomaji = item['romaji'] is String
          ? (item['romaji'] as String).trim()
          : null;
      final romaji = (rawRomaji != null && rawRomaji.isNotEmpty)
          ? rawRomaji
          : null;

      final words = <_LyricWordItem>[];
      final rawWordsValue = item['words'];
      final List<dynamic> rawWords = rawWordsValue is List
          ? rawWordsValue
          : const <dynamic>[];
      if (rawWords.isNotEmpty) {
        for (final rawWord in rawWords) {
          if (rawWord is! Map) continue;
          final word = rawWord.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          final wText = _cleanLyricWordText(
            word['text'] is String ? word['text'] as String : '',
          );
          final wStart = word['start'] is num
              ? (word['start'] as num).toDouble()
              : 0.0;
          final wEnd = word['end'] is num
              ? (word['end'] as num).toDouble()
              : 0.0;
          if (wText.isNotEmpty) {
            words.add(_LyricWordItem(text: wText, start: wStart, end: wEnd));
          }
        }
      }

      if (text.isNotEmpty) {
        lines.add(
          _LyricLineItem(
            timeMs: (timeSec * 1000).toInt(),
            endTimeMs: (endTimeSec * 1000).round(),
            text: text,
            translation: (translation != null && translation.isNotEmpty)
                ? translation
                : null,
            romaji: romaji,
            words: words,
          ),
        );
      }
    }
  }
  return lines;
}

List<_LyricLineItem> _normalizeBoundaries(List<_LyricLineItem> lines) {
  // Core 优先（music/lyrics/lyric_boundary 单点移植，7202283）：桥异常回退
  // 下方 Dart 原实现。
  try {
    final out = jsonDecode(
      normalizeLyricBoundaries(
        linesJson: jsonEncode([
          for (final line in lines)
            {
              'time_ms': line.timeMs,
              'end_ms': line.endTimeMs,
              'text': line.text,
              if (line.translation != null) 'translation': line.translation,
              if (line.romaji != null) 'romaji': line.romaji,
              'words': [
                for (final w in line.words)
                  {'text': w.text, 'start': w.start, 'end': w.end},
              ],
            },
        ]),
      )!,
    );
    if (out is List) {
      return [
        for (final m in out)
          _LyricLineItem(
            timeMs: ((m['time_ms'] as num?) ?? 0).toInt(),
            endTimeMs: ((m['end_ms'] as num?) ?? 0).toInt(),
            text: (m['text'] as String?) ?? '',
            translation: m['translation'] as String?,
            romaji: m['romaji'] as String?,
            words: [
              for (final w in (m['words'] as List? ?? const []))
                _LyricWordItem(
                  text: (w['text'] as String?) ?? '',
                  start: ((w['start'] as num?) ?? 0).toDouble(),
                  end: ((w['end'] as num?) ?? 0).toDouble(),
                ),
            ],
          ),
      ];
    }
  } catch (_) {
    // Core 桥异常：走 Dart 原实现
  }
  final result = <_LyricLineItem>[];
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

    final words = <_LyricWordItem>[];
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
            _LyricWordItem(
              text: String.fromCharCode(chars[c]),
              start: (wStartMs + durMs * c) / 1000.0,
              end: (wStartMs + durMs * (c + 1)) / 1000.0,
            ),
          );
        }
      } else {
        words.add(
          _LyricWordItem(
            text: w.text,
            start: wStartMs / 1000.0,
            end: wEndMs / 1000.0,
          ),
        );
      }
    }

    result.add(
      _LyricLineItem(
        timeMs: line.timeMs,
        endTimeMs: endMs.round(),
        text: line.text,
        translation: line.translation,
        romaji: line.romaji,
        words: words,
      ),
    );
  }
  return result;
}

class _DislikeStrokePainter extends CustomPainter {
  final Color color;
  const _DislikeStrokePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.14, size.height * 0.14),
      Offset(size.width * 0.86, size.height * 0.86),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DislikeStrokePainter old) => old.color != color;
}
