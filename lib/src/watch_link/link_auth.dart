// 蓝牙/云端联动链路应用层鉴权与会话加密（v4，两端同构）：
// 链路建立后手表发起挑战（随机 nonce + X25519 临时公钥）；手机回应
// 「密钥证明 + 己方临时公钥」；手表验证后回发己方证明。双方用
// 「长期配对密钥 + X25519 共享密钥 + 两端 nonce/临时公钥」派生方向独立的
// 帧加密器（AES-256-CTR + HMAC-SHA256，内置防重放计数器）。
// 未完成鉴权前丢弃全部业务帧（fail-closed）；密钥 32B base64 存 SecureStore。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../core/link_crypto.dart';
import '../core/secure_store.dart';

/// 单条传输通道（蓝牙 SPP / 云端中继 WS）各自的鉴权会话状态。
/// 两条通道的握手完全独立：蓝牙断连/重连只允许作废蓝牙侧会话。
class LinkChannelAuth {
  LinkChannelAuth(this.fromCloud);

  /// true = 云端中继通道会话；false = 蓝牙 SPP 通道会话。
  final bool fromCloud;

  bool authed = false;
  String? myNonce;
  Timer? timer;

  // ---- v4 握手上下文（仅握手期存活） ----
  String? watchNonce;
  String? watchEph;
  String? phoneNonce;
  String? phoneEph;
  LinkX25519KeyPair? pendingKeyPair;
  List<int>? sharedSecret;

  /// v4 链路加密：鉴权通过后启用（手机侧 send=p2w / recv=w2p），
  /// reset 时随本通道会话一起作废（蓝牙与云端互不影响）。
  LinkFrameCipher? sendCipher;
  LinkFrameCipher? recvCipher;

  void startTimeout(void Function() onTimeout, Duration timeout) {
    timer?.cancel();
    timer = Timer(timeout, () {
      if (!authed) onTimeout();
    });
  }

  void markAuthed() {
    timer?.cancel();
    timer = null;
    myNonce = null;
    authed = true;
  }

  void clearHandshakeSecrets() {
    pendingKeyPair?.wipe();
    pendingKeyPair = null;
    sharedSecret = null;
    watchNonce = null;
    watchEph = null;
    phoneNonce = null;
    phoneEph = null;
  }

  /// 鉴权通过后由配对密钥 + X25519 共享密钥 + 握手记录派生双向加密器。
  void enableEncryption(String secretBase64) {
    final base = _decodePairSecret(secretBase64);
    final shared = sharedSecret;
    final wN = watchNonce;
    final wE = watchEph;
    final pN = phoneNonce;
    final pE = phoneEph;
    if (shared == null ||
        wN == null ||
        wE == null ||
        pN == null ||
        pE == null) {
      throw const FormatException('握手上下文不完整');
    }
    final master = watchLinkMasterKey(
      secret: base,
      sharedSecret: shared,
      watchNonce: wN,
      watchEph: wE,
      phoneNonce: pN,
      phoneEph: pE,
    );
    sendCipher = LinkFrameCipher.derive(master, 'xy-link-v4|p2w');
    recvCipher = LinkFrameCipher.derive(master, 'xy-link-v4|w2p');
    clearHandshakeSecrets();
  }

  void reset() {
    timer?.cancel();
    timer = null;
    authed = false;
    myNonce = null;
    sendCipher = null;
    recvCipher = null;
    clearHandshakeSecrets();
  }
}

const String kLinkPairSecretKey = 'link.pairSecret.v1';

/// 鉴权超时：链路建立后 10s 内未完成挑战-应答即判死。
const Duration kLinkAuthTimeout = Duration(seconds: 10);

/// 生成 16B 随机 nonce（hex）。
String randomNonceHex() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

List<int> _decodePairSecret(String secretBase64) {
  final key = base64Decode(secretBase64);
  if (key.length != 32) {
    throw const FormatException('配对密钥长度异常');
  }
  return key;
}

String _hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// 手表 → 手机链路会话 master key（两端同构）。
List<int> watchLinkMasterKey({
  required List<int> secret,
  required List<int> sharedSecret,
  required String watchNonce,
  required String watchEph,
  required String phoneNonce,
  required String phoneEph,
}) => linkHmacSha256(
  secret,
  utf8.encode(
    'xy-link-v4|master|${_hexOf(sharedSecret)}|$watchNonce|$watchEph|$phoneNonce|$phoneEph',
  ),
);

/// 手机对挑战的应答证明。
String phoneAuthProofHex({
  required String secretBase64,
  required String watchNonce,
  required String watchEph,
  required String phoneNonce,
  required String phoneEph,
}) => linkHmacSha256Hex(
  _decodePairSecret(secretBase64),
  utf8.encode('xy-link-v4|phone|$watchNonce|$watchEph|$phoneNonce|$phoneEph'),
);

/// 手表对手机应答的确认证明。
String watchAuthProofHex({
  required String secretBase64,
  required String watchNonce,
  required String watchEph,
  required String phoneNonce,
  required String phoneEph,
}) => linkHmacSha256Hex(
  _decodePairSecret(secretBase64),
  utf8.encode('xy-link-v4|watch|$watchNonce|$watchEph|$phoneNonce|$phoneEph'),
);

/// 兼容 v2/v3 旧调用：计算 HMAC-SHA256(key=密钥原始字节, msg=nonceHex) 的 hex 证明。
String authProofHex({required String nonceHex, required String secretBase64}) {
  final key = base64Decode(secretBase64);
  final msg = utf8.encode(nonceHex);
  return Hmac(sha256, key).convert(msg).toString();
}

/// 兼容校验（旧测试/旧消息格式）：常数时间比较校验证明。
bool verifyAuthProof({
  required String nonceHex,
  required String secretBase64,
  required String proofHex,
}) {
  if (nonceHex.isEmpty || proofHex.isEmpty) return false;
  List<int> key;
  try {
    key = base64Decode(secretBase64);
  } catch (_) {
    return false;
  }
  if (key.length != 32) return false;
  final expect = authProofHex(nonceHex: nonceHex, secretBase64: secretBase64);
  return linkConstantTimeEqualsStr(expect, proofHex);
}

/// 读取配对密钥；缺失或损坏（非 32B）按无密钥处理。
Future<String?> readPairSecret() async {
  final raw = await SecureStore.read(kLinkPairSecretKey);
  if (raw == null || raw.isEmpty) return null;
  try {
    if (base64Decode(raw).length != 32) return null;
  } catch (_) {
    return null;
  }
  return raw;
}

/// 覆盖写入配对密钥。
Future<void> writePairSecret(String secretBase64) =>
    SecureStore.write(kLinkPairSecretKey, secretBase64);
