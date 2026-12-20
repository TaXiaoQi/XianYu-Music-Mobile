import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/i18n/en_dict_gen.dart';
import 'package:xianyu_music_mobile/src/i18n/en_dict_manual.dart';
import 'package:xianyu_music_mobile/src/i18n/tw_dict.dart';

final RegExp _hanRe = RegExp(r'[\u3400-\u9fff\uf900-\ufaff]');
final RegExp _placeholderRe = RegExp(r'\{([a-zA-Z][a-zA-Z0-9]*)\}');
final RegExp _trCallRe = RegExp(r'(?<![A-Za-z0-9_])tr\s*\(\s*');

Set<String> _placeholders(String source) =>
    _placeholderRe.allMatches(source).map((m) => m.group(1)!).toSet();

class _StringLiteral {
  const _StringLiteral(this.value, this.end, this.hasInterpolation);

  final String value;
  final int end;
  final bool hasInterpolation;
}

bool _isWhitespace(String c) => c == ' ' || c == '\n' || c == '\r' || c == '\t';

int _skipBlockComment(String source, int start) {
  var depth = 1;
  var i = start;
  while (i < source.length) {
    if (source.startsWith('/*', i)) {
      depth++;
      i += 2;
    } else if (source.startsWith('*/', i)) {
      depth--;
      i += 2;
      if (depth == 0) return i;
    } else {
      i++;
    }
  }
  return i;
}

int _skipInterpolation(String source, int start) {
  var depth = 1;
  var i = start;
  while (i < source.length) {
    final c = source[i];
    if (c == "'" ||
        c == '"' ||
        (c == 'r' &&
            i + 1 < source.length &&
            (source[i + 1] == "'" || source[i + 1] == '"'))) {
      final nested = _readStringLiteral(source, i);
      if (nested != null) {
        i = nested.end;
        continue;
      }
    }
    if (c == '/' && i + 1 < source.length) {
      if (source[i + 1] == '/') {
        final nextLine = source.indexOf('\n', i + 2);
        i = nextLine < 0 ? source.length : nextLine + 1;
        continue;
      }
      if (source[i + 1] == '*') {
        i = _skipBlockComment(source, i + 2);
        continue;
      }
    }
    if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return i + 1;
    }
    i++;
  }
  return i;
}

_StringLiteral? _readStringLiteral(String source, int start) {
  var i = start;
  var raw = false;
  if (i < source.length && source[i] == 'r') {
    raw = true;
    i++;
  }
  if (i >= source.length || (source[i] != "'" && source[i] != '"')) {
    return null;
  }
  final quote = source[i];
  final triple = source.startsWith(quote * 3, i);
  final delimiter = triple ? quote * 3 : quote;
  i += delimiter.length;
  final buffer = StringBuffer();
  var hasInterpolation = false;

  while (i < source.length) {
    if (source.startsWith(delimiter, i)) {
      return _StringLiteral(
        buffer.toString(),
        i + delimiter.length,
        hasInterpolation,
      );
    }
    final c = source[i];
    if (!raw && c == r'\') {
      i++;
      if (i >= source.length) return null;
      final e = source[i];
      if (e == 'n') {
        buffer.write('\n');
        i++;
      } else if (e == 'r') {
        buffer.write('\r');
        i++;
      } else if (e == 't') {
        buffer.write('\t');
        i++;
      } else if (e == 'b') {
        buffer.write('\b');
        i++;
      } else if (e == 'f') {
        buffer.write('\f');
        i++;
      } else if (e == 'v') {
        buffer.write('\v');
        i++;
      } else if (e == r'\' || e == "'" || e == '"' || e == r'$') {
        buffer.write(e);
        i++;
      } else if (e == 'u') {
        if (i + 1 < source.length && source[i + 1] == '{') {
          final close = source.indexOf('}', i + 2);
          if (close < 0) return null;
          buffer.writeCharCode(
            int.parse(source.substring(i + 2, close), radix: 16),
          );
          i = close + 1;
        } else {
          if (i + 5 > source.length) return null;
          buffer.writeCharCode(
            int.parse(source.substring(i + 1, i + 5), radix: 16),
          );
          i += 5;
        }
      } else {
        buffer.write(e);
        i++;
      }
      continue;
    }
    if (!raw && c == r'$') {
      hasInterpolation = true;
      if (i + 1 < source.length && source[i + 1] == '{') {
        i = _skipInterpolation(source, i + 2);
      } else {
        i++;
        while (i < source.length &&
            RegExp(r'[A-Za-z0-9_]').hasMatch(source[i])) {
          i++;
        }
      }
      continue;
    }
    buffer.write(c);
    i++;
  }
  return null;
}

void main() {
  final enDict = <String, String>{...enDictGen, ...enDictManual};

  test('English 与繁中词表占位符完整、无空译文', () {
    final errors = <String>[];
    for (final entry in enDict.entries) {
      if (entry.value.trim().isEmpty) {
        errors.add('enDict 空译文: ${entry.key}');
        continue;
      }
      final src = _placeholders(entry.key);
      final dst = _placeholders(entry.value);
      if (src.length != dst.length || !src.containsAll(dst)) {
        errors.add(
          'enDict 占位符不一致: ${entry.key} ($src) => ${entry.value} ($dst)',
        );
      }
    }
    for (final entry in twDict.entries) {
      final src = _placeholders(entry.key);
      final dst = _placeholders(entry.value);
      if (src.length != dst.length || !src.containsAll(dst)) {
        errors.add(
          'twDict 占位符不一致: ${entry.key} ($src) => ${entry.value} ($dst)',
        );
      }
    }
    expect(errors, isEmpty, reason: errors.take(50).join('\n'));
  });

  test('en_dict_gen 与 en_dict_manual 无重复 key', () {
    final overlap = enDictGen.keys.toSet().intersection(
      enDictManual.keys.toSet(),
    );
    expect(overlap, isEmpty, reason: '重复 key 请只保留在 en_dict_manual：$overlap');
  });

  test('lib 中所有 tr() 中文字面量均已登记英文翻译', () {
    final errors = <String>[];
    final usedKeys = <String>{};
    var literalCalls = 0;
    var chineseKeys = 0;

    final files =
        Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in files) {
      final relPath = file.path.replaceAll(r'\', '/');
      if (relPath.contains('/src/i18n/') || relPath.contains('/src/rust/')) {
        continue;
      }
      final source = file.readAsStringSync();
      for (final match in _trCallRe.allMatches(source)) {
        final lineStart = source.lastIndexOf('\n', match.start) + 1;
        final prefix = source.substring(lineStart, match.start);
        if (prefix.contains('//')) continue;

        final first = _readStringLiteral(source, match.end);
        if (first == null) continue;
        var value = first.value;
        var cursor = first.end;
        var hasInterpolation = first.hasInterpolation;
        while (true) {
          var next = cursor;
          while (next < source.length && _isWhitespace(source[next])) {
            next++;
          }
          final adjacent = _readStringLiteral(source, next);
          if (adjacent == null) break;
          value += adjacent.value;
          cursor = adjacent.end;
          hasInterpolation = hasInterpolation || adjacent.hasInterpolation;
        }
        literalCalls++;
        final line = source.substring(0, match.start).split('\n').length;
        final location = '$relPath:$line';

        if (hasInterpolation) {
          errors.add('$location: tr() 字面量内使用插值，请改用 {占位符} 与 args');
          continue;
        }
        if (!_hanRe.hasMatch(value)) continue;

        chineseKeys++;
        usedKeys.add(value);
        final translated = enDict[value];
        if (translated == null) {
          errors.add('$location: en_dict_manual 缺少译文: $value');
          continue;
        }
        final src = _placeholders(value);
        final dst = _placeholders(translated);
        if (src.length != dst.length || !src.containsAll(dst)) {
          errors.add('$location: 占位符不一致: $value ($src) => $translated ($dst)');
        }
      }
    }

    expect(errors, isEmpty, reason: errors.take(50).join('\n'));
    expect(literalCalls, greaterThan(3000), reason: 'tr() 扫描数量异常');
    expect(chineseKeys, greaterThan(2000), reason: '中文 key 扫描数量异常');
    expect(usedKeys.length, greaterThan(1500));
  });
}
