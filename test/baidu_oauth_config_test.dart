import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_types.dart';
import 'package:xianyu_music_mobile/src/cloud/providers/baidu_provider.dart';

void main() {
  group('BaiduProvider 客户端不内置 OAuth 密钥', () {
    test('WebView 通道始终降级为 Cookie 引导壳页', () {
      final provider = BaiduProvider();
      expect(provider.webviewLoginUrl, isEmpty);
      expect(provider.webviewShellHtml, isNotNull);
      expect(provider.webviewShellHtml, contains('填 Cookie'));
    });

    test('拒绝在客户端用 code / refresh_token 换票', () async {
      final provider = BaiduProvider();
      await expectLater(
        provider.completeLogin(
          const CloudCaptureResult(token: 'authorization-code-123456'),
        ),
        throwsA(
          isA<CloudException>().having(
            (e) => e.message,
            'message',
            contains('Cookie'),
          ),
        ),
      );
      await expectLater(
        provider.completeLogin(
          const CloudCaptureResult(token: '{"refresh_token":"r-123"}'),
        ),
        throwsA(
          isA<CloudException>().having(
            (e) => e.message,
            'message',
            contains('OAuth'),
          ),
        ),
      );
    });
  });
}
