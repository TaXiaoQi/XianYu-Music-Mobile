import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/plugin/lx_update_alerts.dart';

void main() {
  group('parseSafeUpdateUri 插件自报更新链接校验', () {
    test('接受 http/https 绝对地址并去除首尾空白', () {
      expect(
        parseSafeUpdateUri('https://example.com/update.js')?.host,
        'example.com',
      );
      expect(
        parseSafeUpdateUri('  http://example.com/a?b=1  ').toString(),
        'http://example.com/a?b=1',
      );
    });

    test('拒绝非 http(s) scheme / intent / 空主机 / 畸形地址', () {
      const bad = <String?>[
        null,
        '',
        '   ',
        'javascript:alert(1)',
        'intent://scan/#Intent;scheme=zxing;end',
        'file:///etc/passwd',
        'xianyu://open',
        'data:text/html,hi',
        'https://',
        'http:///path',
        '//example.com/a',
        'not a url',
      ];
      for (final raw in bad) {
        expect(parseSafeUpdateUri(raw), isNull, reason: '应拒绝: $raw');
      }
    });
  });
}
