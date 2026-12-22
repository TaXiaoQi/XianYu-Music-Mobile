import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/watch_link/link_auth.dart';
import 'package:xianyu_music_mobile/src/core/link_protocol.dart';

void main() {
  group('LinkChannelAuth 蓝牙/云端会话隔离', () {
    test('蓝牙会话重置不影响云端已通过的鉴权', () {
      final bt = LinkChannelAuth(false);
      final cloud = LinkChannelAuth(true);
      cloud.markAuthed();
      expect(cloud.authed, isTrue);

      // 蓝牙断连/重连事件：只允许重置蓝牙侧
      bt.reset();
      expect(bt.authed, isFalse);
      expect(cloud.authed, isTrue, reason: '云端中继鉴权不得被蓝牙事件连带清除');
    });

    test('云端会话重置不影响蓝牙侧', () {
      final bt = LinkChannelAuth(false);
      final cloud = LinkChannelAuth(true);
      bt.markAuthed();
      cloud.reset();
      expect(bt.authed, isTrue);
      expect(cloud.authed, isFalse);
    });

    test('markAuthed 清除挂起超时与 nonce', () async {
      final auth = LinkChannelAuth(false);
      var fired = false;
      auth.startTimeout(() => fired = true, const Duration(milliseconds: 10));
      auth.myNonce = 'abc';
      auth.markAuthed();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fired, isFalse, reason: '鉴权通过后超时必须撤销');
      expect(auth.myNonce, isNull);
    });

    test('未鉴权超时仍会触发', () async {
      final auth = LinkChannelAuth(true);
      var fired = false;
      auth.startTimeout(() => fired = true, const Duration(milliseconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fired, isTrue);
    });

    test('reset 清除挂起超时', () async {
      final auth = LinkChannelAuth(false);
      var fired = false;
      auth.startTimeout(() => fired = true, const Duration(milliseconds: 10));
      auth.reset();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fired, isFalse);
    });
  });

  group('腕表命令帧编解码回归（协议 v2）', () {
    test('cmd toggle/next/seek 帧可编解码往返', () {
      final seq = makeSeqGenerator();
      for (final entry in [
        (LinkCmdAction.toggle, null),
        (LinkCmdAction.next, null),
        (LinkCmdAction.seek, <String, dynamic>{'pos': 42.5}),
        (LinkCmdAction.volume, <String, dynamic>{'v': 0.8}),
      ]) {
        final frames = encodeFrames(
          LinkMessage.cmd(entry.$1, entry.$2),
          nextSeq: seq,
        );
        final decoder = FrameDecoder();
        final msgs = <LinkMessage>[];
        for (final f in frames) {
          msgs.addAll(decoder.feed(f));
        }
        expect(msgs.length, 1);
        expect(msgs.first.type, LinkMsgType.cmd);
        expect(msgs.first.action(), entry.$1);
        expect(msgs.first.payload['arg'], entry.$2);
      }
    });
  });

  group('腕表链路 v4 加密助手向量（与 Rust/Node 一致）', () {
    test('master / phoneProof / watchProof 跨端一致', () {
      const secretB64 = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
      final secret = List<int>.generate(32, (i) => i);
      final shared = [
        0x4a,
        0x5d,
        0x9d,
        0x5b,
        0xa4,
        0xce,
        0x2d,
        0xe1,
        0x72,
        0x8e,
        0x3b,
        0xf4,
        0x80,
        0x35,
        0x0f,
        0x25,
        0xe0,
        0x7e,
        0x21,
        0xc9,
        0x47,
        0xd1,
        0x9e,
        0x33,
        0x76,
        0xf0,
        0x9b,
        0x3c,
        0x1e,
        0x16,
        0x17,
        0x42,
      ];
      final master = watchLinkMasterKey(
        secret: secret,
        sharedSecret: shared,
        watchNonce: 'wnonce',
        watchEph: 'd1B1Yg==',
        phoneNonce: 'pnonce',
        phoneEph: 'cHVi',
      );
      expect(
        master.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'b7adddadbb04b504ec63586eef471e8a3ee175225c6f5f22cf935057fccac1c6',
      );
      expect(
        phoneAuthProofHex(
          secretBase64: secretB64,
          watchNonce: 'wnonce',
          watchEph: 'd1B1Yg==',
          phoneNonce: 'pnonce',
          phoneEph: 'cHVi',
        ),
        '581e77af8caaeb36ef4b197cc2563a6dc42b223bcac570303d1ca18dd2e98525',
      );
      expect(
        watchAuthProofHex(
          secretBase64: secretB64,
          watchNonce: 'wnonce',
          watchEph: 'd1B1Yg==',
          phoneNonce: 'pnonce',
          phoneEph: 'cHVi',
        ),
        '321f0be11b3c00cc2fa9c8ab7470ef8a990f7298246902cf98c386f9475f31b7',
      );
    });
  });
}
