import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/lyrics/lyric_parser.dart';

void main() {
  group('lyric_parser', () {
    test('cleanLyricText 去除元信息标签、QRC 时间戳与富文本标签', () {
      expect(
        cleanLyricText('[ar:周杰伦][ti:晴天] (12,340,0) [123,456] <b>故事的小黄花</b> '),
        '故事的小黄花',
      );
      expect(cleanLyricText(''), '');
      expect(cleanLyricText('  纯文本  '), '纯文本');
    });

    test('cleanLyricWordText 去除零宽字符与标签但保留行内文本', () {
      expect(
        cleanLyricWordText('你\u200b好\u2063 (1,2) [3,4] <c>世界</c>'),
        '你好   世界',
      );
      expect(cleanLyricWordText(''), '');
    });

    test('parseLyricLinesJson 解析行、翻译、罗马音与逐字并清洗', () {
      final lines = parseLyricLinesJson('''
{
  "displayLines": [
    {
      "time": 1.5,
      "endTime": 3.0,
      "text": " [ar:周杰伦]你好 ",
      "translation": "hello",
      "romaji": " ni hao ",
      "words": [
        {"text": "你", "start": 1.5, "end": 2.0},
        {"text": "", "start": 2.0, "end": 2.5},
        {"text": "好", "start": 2.5, "end": 3.0}
      ]
    },
    {"timeMs": 4000, "text": "   "},
    {"startTime": 5.0, "text": "世界"},
    {"startTimeMs": 6500, "endTimeMs": 8000, "text": "结尾"}
  ]
}''');
      expect(lines.length, 3);
      expect(lines[0].timeMs, 1500);
      expect(lines[0].endTimeMs, 3000);
      expect(lines[0].text, '你好');
      expect(lines[0].translation, 'hello');
      expect(lines[0].romaji, 'ni hao');
      expect(lines[0].words.map((w) => w.text).toList(), ['你', '好']);
      expect(lines[0].words.first.start, 1.5);
      expect(lines[1].timeMs, 5000);
      expect(lines[2].timeMs, 6500);
      expect(lines[2].endTimeMs, 8000);
    });

    test('parseLyricLinesJson 兼容 lines/display_lines 字段与扩展元数据', () {
      final lines = parseLyricLinesJson('''
{
  "lines": [
    {
      "startTime": 0,
      "text": "主行",
      "secondary": ["副行", " "],
      "speaker": " 歌手A ",
      "isBg": true,
      "isDuet": true,
      "isDuetPartner": true
    }
  ]
}''');
      expect(lines, hasLength(1));
      final line = lines.single;
      expect(line.text, '主行');
      expect(line.secondary, ['副行']);
      expect(line.speaker, '歌手A');
      expect(line.isBg, isTrue);
      expect(line.isDuet, isTrue);
      expect(line.isDuetPartner, isTrue);
    });

    test('parseLyricLinesJson 对畸形 JSON/非对象/空输入安全返回空列表', () {
      expect(parseLyricLinesJson('not-json'), isEmpty);
      expect(parseLyricLinesJson('[]'), isEmpty);
      expect(parseLyricLinesJson('{}'), isEmpty);
      expect(parseLyricLinesJson(''), isEmpty);
    });

    test('normalizeLyricLineBoundaries 修复缺失结束时间并保证逐字进度有效', () {
      final lines = parseLyricLinesJson('''
{
  "lines": [
    {"timeMs": 1000, "text": "第一行", "words": [{"text": "第一", "start": 1.0, "end": 0.0}]},
    {"timeMs": 5000, "text": "第二行"}
  ]
}''');
      final normalized = normalizeLyricLineBoundaries(lines);
      expect(normalized, hasLength(2));
      expect(normalized[0].endTimeMs, greaterThan(normalized[0].timeMs));
      expect(normalized[1].endTimeMs, greaterThan(normalized[1].timeMs));
      expect(normalized[0].words, isNotEmpty);
      for (final w in normalized[0].words) {
        expect(w.start, lessThan(w.end));
      }
      expect(normalizeLyricLineBoundaries(const []), isEmpty);
    });
  });
}
