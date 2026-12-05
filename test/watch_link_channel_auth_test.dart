import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/watch_link/link_auth.dart';
import 'package:xianyu_music_mobile/src/watch_link/protocol.dart';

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
        expect(msgs.first.payload['arg'] ?? null, entry.$2 ?? null);
      }
    });
  });
}
