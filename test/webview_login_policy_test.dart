import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_credentials_store.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_registry.dart';

void main() {
  final providers = createCloudProviders(CloudCredentialsStore());
  group('CloudProvider WebView 域名策略', () {
    test('夸克/UC 登录与票据兑换域名放行，越界与明文拒绝', () {
      final quark = cloudProviderByIdIn(providers, 'quark')!;
      expect(
        quark.isAllowedWebviewUrl(
          Uri.parse('https://uop.quark.cn/cas/custom/login?display=pc'),
        ),
        isTrue,
      );
      expect(
        quark.isAllowedWebviewUrl(
          Uri.parse('https://pan.quark.cn/account/info'),
        ),
        isTrue,
      );
      expect(
        quark.isAllowedWebviewUrl(
          Uri.parse('http://uop.quark.cn/cas/custom/login'),
        ),
        isFalse,
      );
      expect(
        quark.isAllowedWebviewUrl(Uri.parse('https://quark.cn.evil.example/')),
        isFalse,
      );
      expect(
        quark.isAllowedWebviewUrl(Uri.parse('https://evil-quark.cn/')),
        isFalse,
      );

      final uc = cloudProviderByIdIn(providers, 'uc')!;
      expect(
        uc.isAllowedWebviewUrl(
          Uri.parse('https://open.uc.cn/cas/custom/login'),
        ),
        isTrue,
      );
      expect(uc.isAllowedWebviewUrl(Uri.parse('https://drive.uc.cn/')), isTrue);
      expect(
        uc.isAllowedWebviewUrl(Uri.parse('https://drive.uc.cn.evil.com/')),
        isFalse,
      );
    });

    test('迅雷、微云、阿里云盘按 provider 声明放行且补同集团认证域', () {
      final thunder = cloudProviderByIdIn(providers, 'thunder')!;
      expect(
        thunder.isAllowedWebviewUrl(Uri.parse('https://pan.xunlei.com/login/')),
        isTrue,
      );
      expect(
        thunder.isAllowedWebviewUrl(Uri.parse('https://login.xunlei.com/')),
        isTrue,
      );
      expect(
        thunder.isAllowedWebviewUrl(Uri.parse('https://xunlei.com.evil.com/')),
        isFalse,
      );

      final weiyun = cloudProviderByIdIn(providers, 'weiyun')!;
      expect(
        weiyun.isAllowedWebviewUrl(Uri.parse('https://www.weiyun.com/')),
        isTrue,
      );
      expect(
        weiyun.isAllowedWebviewUrl(Uri.parse('https://xui.ptlogin2.qq.com/')),
        isTrue,
      );
      expect(
        weiyun.isAllowedWebviewUrl(Uri.parse('https://qq.com.evil.example/')),
        isFalse,
      );

      final aliyun = cloudProviderByIdIn(providers, 'aliyun')!;
      expect(
        aliyun.isAllowedWebviewUrl(
          Uri.parse('https://auth.aliyundrive.com/v2/oauth/authorize'),
        ),
        isTrue,
      );
      expect(
        aliyun.isAllowedWebviewUrl(Uri.parse('https://www.alipan.com/')),
        isTrue,
      );
      expect(
        aliyun.isAllowedWebviewUrl(
          Uri.parse('https://aliyundrive.com.evil.com/'),
        ),
        isFalse,
      );
    });

    test('JS 通道仅接受官方字段登录页来源，日志 URL 去掉 query', () {
      final quark = cloudProviderByIdIn(providers, 'quark')!;
      expect(
        quark.isWebviewChannelOriginAllowed(
          Uri.parse(
            'https://uop.quark.cn/cas/custom/login?custom_login_type=mobile',
          ),
        ),
        isTrue,
      );
      expect(
        quark.isWebviewChannelOriginAllowed(
          Uri.parse('https://pan.quark.cn/account/info?st=secret'),
        ),
        isFalse,
      );
      expect(
        quark.isWebviewChannelOriginAllowed(
          Uri.parse('https://uop.quark.cn/other/path'),
        ),
        isFalse,
      );

      final thunder = cloudProviderByIdIn(providers, 'thunder')!;
      expect(
        thunder.isWebviewChannelOriginAllowed(
          Uri.parse('https://pan.xunlei.com/login/?next=1'),
        ),
        isTrue,
      );
      expect(
        thunder.isWebviewChannelOriginAllowed(
          Uri.parse('https://pan.xunlei.com/drive/'),
        ),
        isFalse,
      );

      expect(
        quark.describeUrlForLog(
          Uri.parse('https://pan.quark.cn/account/info?st=super-secret'),
        ),
        'https://pan.quark.cn/account/info',
      );
    });
  });
}
