import 'dart:convert';

import 'package:encrypt/encrypt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/secure_store.dart';

void main() {
  final key = Key.fromUtf8('0123456789abcdef0123456789abcdef');

  group('本地文本密封（AES-256-GCM + 历史 CBC 兼容）', () {
    test('sealTextWithKey 产出 xy2 认证密文并可还原，随机 IV 不复用', () {
      final sealed = sealTextWithKey('hello-token', key);
      expect(sealed.startsWith('xy2:'), isTrue);
      expect(sealed.contains('hello-token'), isFalse);
      expect(unsealTextWithKey(sealed, key), 'hello-token');
      expect(sealTextWithKey('hello-token', key), isNot(sealed));
    });

    test('兼容解开历史 xy1（AES-256-CBC）密文', () {
      final iv = IV.fromLength(16);
      final cipher = Encrypter(
        AES(key, mode: AESMode.cbc),
      ).encryptBytes(utf8.encode('legacy-token'), iv: iv);
      final legacy = 'xy1:${iv.base64}:${cipher.base64}';
      expect(unsealTextWithKey(legacy, key), 'legacy-token');
    });

    test('GCM 密文被篡改时认证失败返回 null', () {
      final sealed = sealTextWithKey('tamper-me', key);
      final parts = sealed.substring('xy2:'.length).split(':');
      final bytes = base64Decode(parts[1]);
      bytes[0] ^= 0x01;
      final tampered = 'xy2:${parts[0]}:${base64Encode(bytes)}';
      expect(unsealTextWithKey(tampered, key), isNull);
    });

    test('错误密钥 / 未知前缀 / 畸形串返回 null', () {
      final sealed = sealTextWithKey('secret', key);
      final other = Key.fromUtf8('ffffffffffffffffffffffffffffffff');
      expect(unsealTextWithKey(sealed, other), isNull);
      expect(unsealTextWithKey('plain', key), isNull);
      expect(unsealTextWithKey('xy2:onlyone', key), isNull);
      expect(unsealTextWithKey('xy1:bad:data', key), isNull);
    });

    test('isSealedText 识别 xy1/xy2，明文返回 false', () {
      expect(isSealedText('xy2:a:b'), isTrue);
      expect(isSealedText('xy1:a:b'), isTrue);
      expect(isSealedText('plain-token'), isFalse);
    });
  });
}
