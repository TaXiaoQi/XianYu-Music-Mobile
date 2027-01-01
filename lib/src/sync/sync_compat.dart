/// 旧同步模块保留的纯函数兼容入口：仅供既有指纹/分节 LWW 回归测试使用，
/// 不参与自动同步或手动覆盖（两者统一走 Sync V3）。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import '../core/json_safe.dart';
import '../rust/api.dart' as rust;

/// http(s) URL 前缀判定（大小写不敏感，对齐桌面端正则）。
final RegExp _httpPrefixRe = RegExp(r'^https?://', caseSensitive: false);

bool _pluginHasHttpSource(String sourceUrl, String filePath) =>
    _httpPrefixRe.hasMatch(sourceUrl) || _httpPrefixRe.hasMatch(filePath);

String _pluginContentHash(String script, Map<String, String> userVars) {
  final keys = userVars.keys.toList()..sort();
  final payload =
      '$script\u0000${[for (final k in keys) '$k=${userVars[k]}'].join('\u0001')}';
  return sha256.convert(utf8.encode(payload)).toString();
}

/// 仅供测试：Core sync_fingerprint 单点 fixture 锁定入口。
String pluginContentHashForTest(String script, Map<String, String> userVars) =>
    _pluginContentHash(script, userVars);

bool pluginHasHttpSourceForTest(String sourceUrl, String filePath) =>
    _pluginHasHttpSource(sourceUrl, filePath);

/// 分节 LWW 合并结果（兼容旧测试的纯函数结果类型）。
class SettingsSectionLwwResult {
  final Map<String, dynamic> cloudWon;
  final List<String> localWon;
  final Map<String, int> mergedTs;
  const SettingsSectionLwwResult({
    required this.cloudWon,
    required this.localWon,
    required this.mergedTs,
  });
}

/// 分节 LWW 合并（Core 优先，native 未加载或失败时走与 Core 对齐的 Dart 回退）。
SettingsSectionLwwResult mergeSettingsSectionLww({
  required Map<String, dynamic> localTs,
  required Map<String, dynamic> cloudTs,
  required Map<String, dynamic> localPayload,
  required Map<String, dynamic> cloudPayload,
  required List<String> sectionKeys,
}) {
  try {
    final rJson = rust.mergeSettingsBySection(
      localTsJson: jsonEncode(localTs),
      cloudTsJson: jsonEncode(cloudTs),
      localPayloadJson: jsonEncode(localPayload),
      cloudPayloadJson: jsonEncode(cloudPayload),
      sectionKeys: sectionKeys,
    );
    if (rJson != null) {
      final r = jsonMap(jsonDecode(rJson)) ?? const <String, dynamic>{};
      final mergedMap = jsonMap(r['merged']) ?? const <String, dynamic>{};
      final cloudWon = <String, dynamic>{};
      for (final key in jsonList(r['cloudWonKeys'])) {
        final k = key.toString();
        if (mergedMap[k] != null) cloudWon[k] = mergedMap[k];
      }
      final mergedTs = jsonMap(r['mergedTs']) ?? const <String, dynamic>{};
      return SettingsSectionLwwResult(
        cloudWon: cloudWon,
        localWon: [for (final e in jsonList(r['localWonKeys'])) e.toString()],
        mergedTs: {for (final e in mergedTs.entries) e.key: jsonInt(e.value)},
      );
    }
  } catch (_) {
    // native 库未加载或 Core 合并失败：走本地 fallback
  }
  final cloudWon = <String, dynamic>{};
  final localWon = <String>[];
  final mergedTs = <String, int>{};
  for (final key in sectionKeys) {
    final cts = jsonInt(cloudTs[key]);
    final lts = jsonInt(localTs[key]);
    if (cts > lts && cloudPayload[key] != null) {
      cloudWon[key] = cloudPayload[key];
      mergedTs[key] = cts;
    } else {
      mergedTs[key] = lts;
      if (lts > cts) localWon.add(key);
    }
  }
  return SettingsSectionLwwResult(
    cloudWon: cloudWon,
    localWon: localWon,
    mergedTs: mergedTs,
  );
}
