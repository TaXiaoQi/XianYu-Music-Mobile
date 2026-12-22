import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/link_crypto.dart';
import 'package:xianyu_music_mobile/src/desktop_link/desktop_link_crypto.dart';
import 'package:xianyu_music_mobile/src/watch_link/protocol.dart';

const String _sharedHex =
    '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742';
const String _pubC = 'cHViQw==';
const String _pubS = 'cHViUw==';

void main() {
  test('桌面联动 v4 握手证明与密钥派生向量与 Rust 实现一致', () {
    final token = 'ab' * 32;
    expect(
      desktopTokenClientProof(token, 'cnonce', '手机', _pubC),
      'f0a77c6477a4a9b3e4543d9a1bebcaec8059d3ddf0ee4672c2a744c3c9203fbb',
    );
    expect(
      desktopTokenServerProof(token, 'cnonce', 'sn', _pubC, _pubS),
      '189c27dc573e2b49ed6900a21e149d4b5506b2af865345714362a0ff23998aa1',
    );
    final master = desktopTokenMasterKey(token, 'cnonce', 'sn', _sharedHex);
    expect(
      desktopLinkHex(master!),
      '13bbb3e8a3d2ec9bdeb68cc46193866c15dc5649d179e68fa48fedc09a6a38e3',
    );
    final base = desktopPairBaseKey(
      '123456',
      'cnonce',
      'sn',
      _pubC,
      _pubS,
      _sharedHex,
    );
    expect(
      desktopLinkHex(base),
      '1e07392e7cf24f17e12144ae37d428dcf830300e2bc610330a5e1ccbba0c3f80',
    );
    expect(
      desktopPairClientProof(base, 'cnonce', 'sn', _pubC, _pubS),
      '098fef6e8da5e3eb29a522d24f332e9161ef88d95aa89cfc4e1973d5e3722cfd',
    );
    expect(
      desktopPairServerProof(base, 'cnonce', 'sn', _pubC, _pubS),
      '6b2107242298ea4e96a1d3f2b1501cf3e311bfdca360f0b7abf0aebadabdd690',
    );
    expect(
      desktopLinkHex(desktopPairMasterKey(base)),
      'adb174a5eca97d6b5bd608ce6b3ec9cac42bb3112d25707b334cea767feb3204',
    );
  });

  test('DesktopLinkSession 加密信封往返、防重放与明文拒绝', () {
    final master = desktopTokenMasterKey(
      'ab' * 32,
      'cnonce',
      'sn',
      _sharedHex,
    )!;
    final client = DesktopLinkSession.client(master, 'cnonce', 'sn');
    // 服务端侧（s2c 发送 / c2s 接收）用相同派生信息构造，验证互通
    final serverSend = LinkFrameCipher.derive(
      master,
      'xy-control-v4|s2c|cnonce|sn',
    );
    final serverRecv = LinkFrameCipher.derive(
      master,
      'xy-control-v4|c2s|cnonce|sn',
    );
    final cmd = LinkMessage.cmd('seek', {'pos': 12.5});
    final sealed = client.sealMessage(cmd);
    expect(sealed.payload.length, 1);
    final plain = serverRecv.openPayload(sealed.type, sealed.payload);
    expect(plain, isNotNull);
    expect(jsonDecode(plain!), {
      'action': 'seek',
      'arg': {'pos': 12.5},
    });
    // 重放同一加密载荷必须被计数器拒绝
    expect(serverRecv.openPayload(sealed.type, sealed.payload), isNull);

    // 服务端加密下发 → 客户端解包
    final stateMsg = LinkMessage.state(
      isPlaying: true,
      playMode: LinkPlayMode.order,
      liked: false,
    );
    final sealedDown = LinkMessage(
      stateMsg.type,
      serverSend.sealPayload(stateMsg.type, jsonEncode(stateMsg.payload)),
    );
    final opened = client.openMessage(sealedDown);
    expect(opened, isNotNull);
    expect(opened!.payload['isPlaying'], true);
    // 重放同一服务端帧必须被拒绝
    expect(client.openMessage(sealedDown), isNull);
    // 明文业务帧在会话建立后必须被拒绝
    expect(client.openMessage(stateMsg), isNull);
  });
}
