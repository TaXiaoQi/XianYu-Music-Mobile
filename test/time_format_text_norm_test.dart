import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/text_norm.dart';
import 'package:xianyu_music_mobile/src/core/time_format.dart';

void main() {
  group('time_format', () {
    test('formatClockDuration 支持分钟/小时与负数兜底', () {
      expect(formatClockDuration(0), '0:00');
      expect(formatClockDuration(5), '0:05');
      expect(formatClockDuration(59), '0:59');
      expect(formatClockDuration(60), '1:00');
      expect(formatClockDuration(299), '4:59');
      expect(formatClockDuration(3599), '59:59');
      expect(formatClockDuration(3600), '1:00:00');
      expect(formatClockDuration(3661), '1:01:01');
      expect(formatClockDuration(7325), '2:02:05');
      expect(formatClockDuration(-3), '0:00');
    });

    test('formatClockDurationMs 按秒四舍五入', () {
      expect(formatClockDurationMs(0), '0:00');
      expect(formatClockDurationMs(999), '0:01');
      expect(formatClockDurationMs(61000), '1:01');
      expect(formatClockDurationMs(-100), '0:00');
      expect(formatClockDurationMs(3661000), '1:01:01');
    });
  });

  group('text_norm', () {
    test('simpleMatchNorm 对大小写与首尾空白归一', () {
      expect(
        simpleMatchNorm('  Hello World  '),
        simpleMatchNorm('hello world'),
      );
      expect(simpleMatchNorm(''), '');
    });

    test('matchMetaKey 由标题与歌手的归一化结果拼接', () {
      final key = matchMetaKey(' 晴天 ', '周杰伦');
      expect(key, '${simpleMatchNorm(' 晴天 ')}|${simpleMatchNorm('周杰伦')}');
      expect(key.split('|'), hasLength(2));
    });
  });
}
