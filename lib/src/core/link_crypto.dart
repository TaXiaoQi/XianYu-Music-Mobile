// 联动链路应用层加密原语（v4：X25519 临时密钥交换 + AES-256-CTR + HMAC-SHA256）。
// 与桌面端 Rust 实现（XianYu-Music-Desktop/src-tauri/src/control_channel/crypto.rs）
// 逐字节对齐；移动端与腕上端各自保留一份同构副本。
//
// 帧载荷加密信封：`{"e":"base64(iv16 || ciphertext || hmac32)"}`，
// 明文 = 8 字节大端方向内递增计数器 || 原始载荷 JSON 字节；
// 计数器置于密文内（受 MAC 保护），接收端严格校验连续性以拒绝重放/乱序。
// 会话密钥由「长期密钥 + X25519 临时共享密钥 + 两端随机 nonce」派生，
// 临时私钥用完即弃 → 具备前向保密。

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart' show AESEngine, KeyParameter;

/// 控制通道/联动链路统一加密算法标识。
const String kLinkEncAlgo = 'x25519-aes256ctr-hmac-sha256';

/// 生成 [len] 字节密码学安全随机数。
Uint8List linkRandomBytes(int len) {
  final rnd = Random.secure();
  return Uint8List.fromList(List<int>.generate(len, (_) => rnd.nextInt(256)));
}

/// 生成 [len] 字节随机数的 hex 串。
String linkRandomHex(int len) =>
    linkRandomBytes(len).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List linkHmacSha256(List<int> key, List<int> data) =>
    Uint8List.fromList(Hmac(sha256, key).convert(data).bytes);

String linkHmacSha256Hex(List<int> key, List<int> data) => linkHmacSha256(
  key,
  data,
).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// 常数时间比较：长度不同直接 false；内容逐字节 XOR 累积。
bool linkConstantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

bool linkConstantTimeEqualsStr(String a, String b) =>
    linkConstantTimeEquals(utf8.encode(a), utf8.encode(b));

/// 迭代 HMAC-SHA256 KDF：k0 = HMAC(secret, salt)，k_i = HMAC(secret, k_{i-1})。
Uint8List linkIteratedHmacKdf(
  List<int> secret,
  List<int> salt,
  int iterations,
) {
  var block = linkHmacSha256(secret, salt);
  final rounds = iterations < 1 ? 1 : iterations;
  for (var i = 1; i < rounds; i++) {
    block = linkHmacSha256(secret, block);
  }
  return block;
}

// ==================== X25519（RFC 7748 Montgomery ladder） ====================

final BigInt _edP = (BigInt.one << 255) - BigInt.from(19);
final BigInt _edA24 = BigInt.from(121665);

BigInt _decodeLittleEndian(List<int> bytes) {
  var result = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    result = (result << 8) | BigInt.from(bytes[i] & 0xFF);
  }
  return result;
}

Uint8List _encodeLittleEndian(BigInt value, int length) {
  final out = Uint8List(length);
  var v = value;
  for (var i = 0; i < length; i++) {
    out[i] = (v & BigInt.from(0xFF)).toInt();
    v = v >> 8;
  }
  return out;
}

BigInt _modP(BigInt value) {
  final r = value % _edP;
  return r.isNegative ? r + _edP : r;
}

/// X25519(scalar, u)：32 字节 scalar 与 32 字节 u 坐标。
Uint8List linkX25519(List<int> scalar, List<int> uCoordinate) {
  if (scalar.length != 32 || uCoordinate.length != 32) {
    throw ArgumentError('X25519 requires 32-byte scalar and coordinate');
  }
  final k = Uint8List.fromList(scalar);
  k[0] &= 248;
  k[31] &= 127;
  k[31] |= 64;
  final uBytes = Uint8List.fromList(uCoordinate);
  uBytes[31] &= 127;
  final x1 = _decodeLittleEndian(uBytes) % _edP;
  var x2 = BigInt.one;
  var z2 = BigInt.zero;
  var x3 = x1;
  var z3 = BigInt.one;
  var swap = 0;
  for (var t = 254; t >= 0; t--) {
    final kt = (k[t >> 3] >> (t & 7)) & 1;
    swap ^= kt;
    if (swap != 0) {
      final tx = x2;
      x2 = x3;
      x3 = tx;
      final tz = z2;
      z2 = z3;
      z3 = tz;
    }
    swap = kt;
    final a = _modP(x2 + z2);
    final aa = _modP(a * a);
    final b = _modP(x2 - z2);
    final bb = _modP(b * b);
    final e = _modP(aa - bb);
    final c = _modP(x3 + z3);
    final d = _modP(x3 - z3);
    final da = _modP(d * a);
    final cb = _modP(c * b);
    final daPlusCb = _modP(da + cb);
    x3 = _modP(daPlusCb * daPlusCb);
    final daMinusCb = _modP(da - cb);
    z3 = _modP(x1 * _modP(daMinusCb * daMinusCb));
    x2 = _modP(aa * bb);
    z2 = _modP(e * _modP(aa + _modP(_edA24 * e)));
  }
  if (swap != 0) {
    final tx = x2;
    x2 = x3;
    x3 = tx;
    final tz = z2;
    z2 = z3;
    z3 = tz;
  }
  // z2^(p-2) mod p（费马小定理求逆）
  var exp = _edP - BigInt.two;
  var base = z2;
  var inv = BigInt.one;
  while (exp > BigInt.zero) {
    if (exp.isOdd) inv = _modP(inv * base);
    base = _modP(base * base);
    exp = exp >> 1;
  }
  return _encodeLittleEndian(_modP(x2 * inv), 32);
}

/// X25519 临时密钥对（仅握手期存活，用完丢弃）。
class LinkX25519KeyPair {
  LinkX25519KeyPair._(this.privateKey, this.publicKeyBytes);

  factory LinkX25519KeyPair.generate() {
    final priv = linkRandomBytes(32);
    final pub = linkX25519(priv, _basePoint);
    return LinkX25519KeyPair._(priv, pub);
  }

  static final Uint8List _basePoint = Uint8List(32)..[0] = 9;

  final Uint8List privateKey;
  final Uint8List publicKeyBytes;

  String get publicKeyBase64 => base64Encode(publicKeyBytes);

  /// 与对端 32 字节公钥协商共享密钥（全零输出视为非法，返回 null）。
  Uint8List? agree(List<int> peerPublicKey) {
    if (peerPublicKey.length != 32) return null;
    final shared = linkX25519(privateKey, peerPublicKey);
    var acc = 0;
    for (final b in shared) {
      acc |= b;
    }
    if (acc == 0) return null;
    return shared;
  }

  void wipe() {
    for (var i = 0; i < privateKey.length; i++) {
      privateKey[i] = 0;
    }
  }
}

// ==================== AES-256-CTR ====================

/// AES-256-CTR：16 字节大端计数器（初值 = iv），逐块生成密钥流。
Uint8List linkAes256Ctr(List<int> key, List<int> iv, List<int> data) {
  if (key.length != 32) throw ArgumentError('AES-256 key must be 32 bytes');
  if (iv.length != 16) throw ArgumentError('CTR iv must be 16 bytes');
  final engine = AESEngine()..init(true, KeyParameter(Uint8List.fromList(key)));
  final counter = Uint8List.fromList(iv);
  final out = Uint8List(data.length);
  final keystream = Uint8List(16);
  for (var offset = 0; offset < data.length; offset += 16) {
    engine.processBlock(counter, 0, keystream, 0);
    final end = (offset + 16 < data.length) ? offset + 16 : data.length;
    for (var i = offset; i < end; i++) {
      out[i] = data[i] ^ keystream[i - offset];
    }
    for (var pos = 15; pos >= 0; pos--) {
      counter[pos] = (counter[pos] + 1) & 0xFF;
      if (counter[pos] != 0) break;
    }
  }
  return out;
}

// ==================== 帧加密器（带内置防重放计数器） ====================

/// 单方向帧加密器：独立 encKey / macKey + 发送/接收计数器。
class LinkFrameCipher {
  LinkFrameCipher(this._encKey, this._macKey);

  /// 由 master key 与方向信息派生（对齐 Rust `FrameCipher::derive`）。
  factory LinkFrameCipher.derive(List<int> masterKey, String info) {
    final sub = linkHmacSha256(masterKey, utf8.encode(info));
    return LinkFrameCipher(
      linkHmacSha256(sub, utf8.encode('enc')),
      linkHmacSha256(sub, utf8.encode('mac')),
    );
  }

  final List<int> _encKey;
  final List<int> _macKey;
  int _sendCounter = 0;
  int _recvCounter = 0;

  /// 用指定 IV 封包当前计数器值（确定性，供跨语言固定向量测试）。
  String sealWithIv(int msgType, String payloadJson, List<int> iv) {
    final counter = _sendCounter;
    _sendCounter = (_sendCounter + 1) & 0xFFFFFFFFFFFFFFFF;
    return jsonEncode({'e': _sealBase64(msgType, payloadJson, iv, counter)});
  }

  String _sealBase64(
    int msgType,
    String payloadJson,
    List<int> iv,
    int counter,
  ) {
    final payload = utf8.encode(payloadJson);
    final plaintext = Uint8List(8 + payload.length);
    var c = counter;
    for (var i = 7; i >= 0; i--) {
      plaintext[i] = c & 0xFF;
      c = c >> 8;
    }
    plaintext.setRange(8, plaintext.length, payload);
    final ciphertext = linkAes256Ctr(_encKey, iv, plaintext);
    final macInput = Uint8List(1 + iv.length + ciphertext.length);
    macInput[0] = msgType & 0xFF;
    macInput.setRange(1, 1 + iv.length, iv);
    macInput.setRange(1 + iv.length, macInput.length, ciphertext);
    final tag = linkHmacSha256(_macKey, macInput);
    final blob = Uint8List(iv.length + ciphertext.length + tag.length);
    blob
      ..setRange(0, iv.length, iv)
      ..setRange(iv.length, iv.length + ciphertext.length, ciphertext)
      ..setRange(iv.length + ciphertext.length, blob.length, tag);
    return base64Encode(blob);
  }

  /// 随机 16B IV 封包，返回 `{"e":"<base64>"}` 文本。
  String seal(int msgType, String payloadJson) =>
      sealWithIv(msgType, payloadJson, linkRandomBytes(16));

  /// 随机 16B IV 封包，返回可直接作为 `LinkMessage.payload` 的 Map。
  Map<String, dynamic> sealPayload(int msgType, String payloadJson) {
    final iv = linkRandomBytes(16);
    final counter = _sendCounter;
    _sendCounter = (_sendCounter + 1) & 0xFFFFFFFFFFFFFFFF;
    return {'e': _sealBase64(msgType, payloadJson, iv, counter)};
  }

  /// 解包并校验 MAC（入参为信封 JSON 文本）；失败返回 null。
  String? open(int msgType, String envelopeJson) {
    try {
      final decoded = jsonDecode(envelopeJson);
      if (decoded is! Map) return null;
      final encoded = decoded['e'];
      if (encoded is! String) return null;
      return _openBase64(msgType, encoded);
    } catch (_) {
      return null;
    }
  }

  /// 解包消息载荷 Map（必须只含 `e` 字段），失败返回 null（fail-closed）。
  String? openPayload(int msgType, Map<String, dynamic> payload) {
    if (payload.length != 1) return null;
    final encoded = payload['e'];
    if (encoded is! String) return null;
    return _openBase64(msgType, encoded);
  }

  String? _openBase64(int msgType, String encoded) {
    try {
      final blob = base64Decode(encoded);
      if (blob.length < 16 + 8 + 32) return null;
      final iv = blob.sublist(0, 16);
      final ciphertext = blob.sublist(16, blob.length - 32);
      final tag = blob.sublist(blob.length - 32);
      final macInput = Uint8List(1 + iv.length + ciphertext.length);
      macInput[0] = msgType & 0xFF;
      macInput.setRange(1, 1 + iv.length, iv);
      macInput.setRange(1 + iv.length, macInput.length, ciphertext);
      final expected = linkHmacSha256(_macKey, macInput);
      if (!linkConstantTimeEquals(expected, tag)) return null;
      final plain = linkAes256Ctr(_encKey, iv, ciphertext);
      // 8 字节大端计数器必须严格等于期望值：重放/乱序/丢帧一律丢弃
      var counter = 0;
      for (var i = 0; i < 8; i++) {
        counter = (counter << 8) | plain[i];
      }
      if (counter != _recvCounter) return null;
      _recvCounter = (_recvCounter + 1) & 0xFFFFFFFFFFFFFFFF;
      return utf8.decode(plain.sublist(8));
    } catch (_) {
      return null;
    }
  }
}
