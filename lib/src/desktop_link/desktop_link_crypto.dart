// 桌面联动通道 v4 加密握手与会话密钥（与桌面端 Rust `control_channel/crypto.rs` 对齐）。
// 握手仅交换 nonce / X25519 临时公钥 / HMAC 证明，token 与配对码永不明文上线；
// 会话主密钥绑定 X25519 共享密钥（前向保密）与两端 nonce；
// 鉴权通过后所有业务帧载荷走 `{"e":"base64(iv||ct||hmac)"}` 加密信封（内置防重放计数器）。

import 'dart:convert';

import '../core/link_crypto.dart';
import '../watch_link/protocol.dart';

const int kDesktopLinkProtocolVersion = 4;
const String kDesktopLinkEncAlgo = kLinkEncAlgo;
const int kDesktopLinkKdfIterations = 20000;
const String _label = 'xy-control-v4';

List<int> _hexDecodeStrict(String value) {
  if (value.isEmpty || value.length.isOdd) {
    throw const FormatException('invalid hex');
  }
  final out = <int>[];
  for (var i = 0; i < value.length; i += 2) {
    out.add(int.parse(value.substring(i, i + 2), radix: 16));
  }
  return out;
}

String desktopLinkHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String desktopLinkRandomNonceHex() => linkRandomHex(16);

/// 已配对 token（64 位 hex = 32 字节熵）→ 原始密钥字节。
List<int>? desktopTokenKeyBytes(String tokenHex) {
  try {
    final bytes = _hexDecodeStrict(tokenHex);
    return bytes.length == 32 ? bytes : null;
  } catch (_) {
    return null;
  }
}

/// 客户端 token 证明：`HMAC(token, "xy-control-v4|token|C|device_name|pubC")`。
String? desktopTokenClientProof(
  String tokenHex,
  String clientNonce,
  String deviceName,
  String clientEphB64,
) {
  final key = desktopTokenKeyBytes(tokenHex);
  if (key == null) return null;
  return linkHmacSha256Hex(
    key,
    utf8.encode('$_label|token|$clientNonce|$deviceName|$clientEphB64'),
  );
}

/// 服务端 token 接受证明：`HMAC(token, "xy-control-v4|accept|C|S|pubC|pubS")`。
String? desktopTokenServerProof(
  String tokenHex,
  String clientNonce,
  String serverNonce,
  String clientEphB64,
  String serverEphB64,
) {
  final key = desktopTokenKeyBytes(tokenHex);
  if (key == null) return null;
  return linkHmacSha256Hex(
    key,
    utf8.encode(
      '$_label|accept|$clientNonce|$serverNonce|$clientEphB64|$serverEphB64',
    ),
  );
}

/// token 模式会话主密钥：绑定两端 nonce 与 X25519 共享密钥（hex）。
List<int>? desktopTokenMasterKey(
  String tokenHex,
  String clientNonce,
  String serverNonce,
  String sharedHex,
) {
  final key = desktopTokenKeyBytes(tokenHex);
  if (key == null) return null;
  return linkHmacSha256(
    key,
    utf8.encode('$_label|master|$clientNonce|$serverNonce|$sharedHex'),
  );
}

/// 配对码基础密钥：以两端 nonce、临时公钥与 X25519 共享密钥为盐迭代拉伸。
List<int> desktopPairBaseKey(
  String code,
  String clientNonce,
  String serverNonce,
  String clientEphB64,
  String serverEphB64,
  String sharedHex,
) => linkIteratedHmacKdf(
  utf8.encode(code),
  utf8.encode(
    '$_label|pair|$clientNonce|$serverNonce|$clientEphB64|$serverEphB64|$sharedHex',
  ),
  kDesktopLinkKdfIterations,
);

String desktopPairClientProof(
  List<int> baseKey,
  String clientNonce,
  String serverNonce,
  String clientEphB64,
  String serverEphB64,
) => linkHmacSha256Hex(
  baseKey,
  utf8.encode(
    '$_label|pair|$clientNonce|$serverNonce|$clientEphB64|$serverEphB64',
  ),
);

String desktopPairServerProof(
  List<int> baseKey,
  String clientNonce,
  String serverNonce,
  String clientEphB64,
  String serverEphB64,
) => linkHmacSha256Hex(
  baseKey,
  utf8.encode(
    '$_label|pair-accept|$clientNonce|$serverNonce|$clientEphB64|$serverEphB64',
  ),
);

List<int> desktopPairMasterKey(List<int> baseKey) =>
    linkHmacSha256(baseKey, utf8.encode('$_label|master'));

/// 客户端侧会话：发送用 c2s 密钥，接收用 s2c 密钥；内置防重放收发计数器。
class DesktopLinkSession {
  DesktopLinkSession(this._send, this._recv);

  factory DesktopLinkSession.client(
    List<int> masterKey,
    String clientNonce,
    String serverNonce,
  ) {
    return DesktopLinkSession(
      LinkFrameCipher.derive(
        masterKey,
        '$_label|c2s|$clientNonce|$serverNonce',
      ),
      LinkFrameCipher.derive(
        masterKey,
        '$_label|s2c|$clientNonce|$serverNonce',
      ),
    );
  }

  final LinkFrameCipher _send;
  final LinkFrameCipher _recv;

  /// 握手帧（HELLO）保持明文；其余消息封进加密信封。
  LinkMessage sealMessage(LinkMessage msg) {
    if (msg.type == LinkMsgType.hello) return msg;
    return LinkMessage(
      msg.type,
      _send.sealPayload(msg.type, jsonEncode(msg.payload)),
    );
  }

  /// 解密入站帧（会话建立后所有帧，包括配对模式的加密 HELLO 接受帧）；
  /// 解密/验签/计数器失败返回 null（调用方必须丢弃）。
  LinkMessage? openMessage(LinkMessage msg) {
    final plain = _recv.openPayload(msg.type, msg.payload);
    if (plain == null) return null;
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! Map) return null;
      return LinkMessage(msg.type, Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }
}
