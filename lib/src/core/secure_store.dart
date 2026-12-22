// 平台安全存储（Android Keystore / iOS Keychain / 鸿蒙 HUKS）轻封装。
// 敏感凭据（登录 token 加密密钥、桌面联动 token）不再明文落盘：
// 三平台均走真安全存储——鸿蒙由 vendored 插件
// third_party/flutter_secure_storage_ohos 提供原生实现（官方主包经同名
// MethodChannel 直连）；仅在安全存储不可用（插件缺失等异常场景）时
// 回退 SharedPreferences 同名键（安全等级降为混淆）。

import 'dart:convert';

import 'package:encrypt/encrypt.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'application_logger.dart';

class SecureStore {
  SecureStore._();

  static const _storage = FlutterSecureStorage();

  /// 读取。安全存储不可用时回退 SharedPreferences 同名键。
  ///
  /// [legacyPrefsKey] 非空时执行一次性迁移：读取旧键值写入安全存储后
  /// 删除旧键（仅安全存储可用时执行）。
  static Future<String?> read(String key, {String? legacyPrefsKey}) async {
    var secureBroken = false;
    try {
      final value = await _storage.read(key: key);
      if (value != null) return value;
    } catch (_) {
      secureBroken = true;
    }
    // 安全存储无值或不可用：读回退键。此前 write 失败可能已把值落到
    // prefs（如 Keystore 偶发故障），读取侧必须同样回退，否则该值
    // 永远读不出来——表现为密钥每次启动重新生成、加密凭据解不开。
    // prefs 插件自身异常（如依赖版本错位致 NoSuchMethodError）时按
    // 无值处理返回 null，不让回退路径把整条读取链路炸穿。
    final SharedPreferences prefs;
    final String? fallback;
    try {
      prefs = await SharedPreferences.getInstance();
      fallback = prefs.getString(key);
    } catch (_) {
      return null;
    }
    if (fallback != null && fallback.isNotEmpty) {
      if (!secureBroken) {
        // 安全存储可用：迁回安全存储后清掉明文回退键
        try {
          await _storage.write(key: key, value: fallback);
          await prefs.remove(key);
        } catch (_) {
          return fallback;
        }
      }
      return fallback;
    }
    if (legacyPrefsKey != null) {
      final legacy = prefs.getString(legacyPrefsKey);
      if (legacy != null && legacy.isNotEmpty) {
        if (!secureBroken) {
          try {
            await _storage.write(key: key, value: legacy);
            await prefs.remove(legacyPrefsKey);
          } catch (_) {
            return legacy;
          }
        }
        return legacy;
      }
    }
    return null;
  }

  /// 写入。安全存储不可用时回退 SharedPreferences 同名键。
  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    }
  }

  /// 删除（同时清理安全存储与回退/旧键位置）。
  static Future<void> delete(String key, {String? legacyPrefsKey}) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      AppLog.warn('secure_store', '删除安全存储键失败: $e');
    }
    if (legacyPrefsKey != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(legacyPrefsKey);
      } catch (_) {
        // prefs 不可用时清理尽力而为
      }
    }
  }
}

// ── 本地文本密封（登录 token / 网盘凭据本地落盘）──────────
//
// 本地敏感文本不再明文落盘：写入前以安全存储保管的 AES-256 密钥加密。
// 现行格式 `xy2:<iv>:<密文+tag>`（AES-256-GCM 认证加密，篡改可检测）；
// 读取兼容历史 `xy1:<iv>:<密文>`（AES-256-CBC 无认证）与更早的明文。

/// 历史本地密封前缀：AES-256-CBC（无认证），仅用于读取旧数据。
const String kLegacySealPrefix = 'xy1:';

/// 现行本地密封前缀：AES-256-GCM（认证加密）。
const String kSealPrefix = 'xy2:';

/// 登录 token 密封前缀（新写入统一 [kSealPrefix]）。
const String kTokenSealPrefix = kSealPrefix;

const String _kTokenAesKey = 'xianyu.auth.token_aes_key.v1';

/// 是否已是密封串（现行 GCM 或历史 CBC 格式）。
bool isSealedText(String stored) =>
    stored.startsWith(kSealPrefix) || stored.startsWith(kLegacySealPrefix);

/// 以 [key] 做 AES-256-GCM 认证加密，返回 `xy2:<iv>:<密文+tag>`。
String sealTextWithKey(String plain, Key key) {
  final iv = IV.fromSecureRandom(12);
  final encrypter = Encrypter(AES(key, mode: AESMode.gcm));
  final cipher = encrypter.encryptBytes(utf8.encode(plain), iv: iv);
  return '$kSealPrefix${iv.base64}:${cipher.base64}';
}

/// 解开 `xy2:`（GCM）或 `xy1:`（历史 CBC）密文。
///
/// 前缀不识别、格式错误、认证失败（密文被篡改）或密钥不匹配均返回 null。
String? unsealTextWithKey(String stored, Key key) {
  try {
    final String prefix;
    if (stored.startsWith(kSealPrefix)) {
      prefix = kSealPrefix;
    } else if (stored.startsWith(kLegacySealPrefix)) {
      prefix = kLegacySealPrefix;
    } else {
      return null;
    }
    final parts = stored.substring(prefix.length).split(':');
    if (parts.length != 2) return null;
    final mode = prefix == kSealPrefix ? AESMode.gcm : AESMode.cbc;
    final encrypter = Encrypter(AES(key, mode: mode));
    return encrypter.decrypt(
      Encrypted.fromBase64(parts[1]),
      iv: IV.fromBase64(parts[0]),
    );
  } catch (_) {
    return null;
  }
}

/// 加密 token，返回 `xy2:<iv>:<密文+tag>`。
Future<String> sealToken(String plain) async =>
    sealTextWithKey(plain, await _loadTokenAesKey());

/// 解开 [sealToken] 的密文。
///
/// - 无 `xy1:` / `xy2:` 前缀：旧版明文 token，原样返回（调用方负责重新加密迁移）。
/// - 前缀格式但解密/认证失败（密钥丢失、密文被篡改）：返回 null，按未登录处理。
Future<String?> unsealToken(String stored) async {
  if (!isSealedText(stored)) return stored;
  return unsealTextWithKey(stored, await _loadTokenAesKey());
}

Future<Key> _loadTokenAesKey() async {
  final stored = await SecureStore.read(_kTokenAesKey);
  if (stored != null && stored.isNotEmpty) return Key.fromBase64(stored);
  final key = Key.fromSecureRandom(32);
  await SecureStore.write(_kTokenAesKey, key.base64);
  return key;
}
