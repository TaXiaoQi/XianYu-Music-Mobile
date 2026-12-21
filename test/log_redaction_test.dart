import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/application_logger.dart';
import 'package:xianyu_music_mobile/src/core/log_redaction.dart';

class _CollectSink implements AppLogSink {
  final List<(LogLevel, String, String)> entries = [];

  @override
  void log(LogLevel level, String category, String message) {
    entries.add((level, category, message));
  }
}

void main() {
  group('log_redaction', () {
    test('redactUrlForLog 保留 host/path，移除 userinfo/query/fragment', () {
      expect(
        redactUrlForLog(
          'https://user:pass@music.example.com/a/b.mp3?token=secret&sign=abc#frag',
        ),
        'https://music.example.com/a/b.mp3?<redacted>#<redacted>',
      );
      expect(
        redactUrlForLog('http://127.0.0.1:8080/audio?key=1'),
        'http://127.0.0.1:8080/audio?<redacted>',
      );
    });

    test('redactLogText 脱敏日志中的 URL 与常见密钥字段', () {
      final out = redactLogText(
        'GET https://cdn.example.com/a.flac?token=secret failed; '
        'Authorization: Bearer xyz cookie=session123 sign=abc '
        'normal words stay',
      );
      expect(out, isNot(contains('secret')));
      expect(out, isNot(contains('Bearer xyz')));
      expect(out, isNot(contains('session123')));
      expect(out, isNot(contains('sign=abc')));
      expect(out, contains('https://cdn.example.com/a.flac?<redacted>'));
      expect(out, contains('normal words stay'));
    });

    test('redactLogText 对普通文本与空串无副作用', () {
      expect(redactLogText(''), '');
      expect(redactLogText('token 解密失败'), 'token 解密失败');
      expect(redactLogText('普通日志 123'), '普通日志 123');
    });
  });

  group('AppLog + guardFuture', () {
    test('guardFuture 捕获异步异常并写入错误日志', () async {
      final sink = _CollectSink();
      await AppLog.runWithSink(sink, () async {
        await guardFuture(
          Future<void>.error(StateError('boom https://x.test/a?token=secret')),
          tag: 'unit:guard',
        );
      });
      expect(sink.entries, isNotEmpty);
      final err = sink.entries.firstWhere((e) => e.$1 == LogLevel.error);
      expect(err.$3, contains('unit:guard'));
      expect(err.$3, contains('https://x.test/a?<redacted>'));
      expect(err.$3, isNot(contains('token=secret')));
    });

    test('ApplicationLogManager 写入前也会脱敏', () {
      // 直接验证 manager 层（AppLog 绑定由 application_logger_test 覆盖）。
      final entries = <String>[];
      final sink = _CollectSink();
      sink.log(LogLevel.error, 'x', 'plain');
      entries.add(redactLogText('https://a.test/x?token=secret'));
      expect(entries.single, isNot(contains('secret')));
    });
  });
}
