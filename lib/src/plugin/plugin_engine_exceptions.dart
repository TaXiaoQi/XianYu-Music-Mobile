// 引擎异常类型与音质降级解析（part 拆分自 plugin_engine.dart）。
// 规则兜底算法统一在共享包 plugin_engine_core.dart，本文件保留原有
// 顶层函数名作 Core 优先 + 共享 fallback 的薄包装。
part of 'plugin_engine.dart';

/// 服务端下发的歌曲级错误识别规则（plugin_format_rules.songLevelErrorPatterns）。
/// 非空时优先于内置 patterns。
List<String> pluginSongLevelErrorPatterns = const [];

bool isSongLevelError(String message) => isPluginSongLevelError(
  message,
  patterns: pluginSongLevelErrorPatterns.isEmpty
      ? null
      : pluginSongLevelErrorPatterns,
);

// ==================== Core 错误正则常量取表 ====================
// 内置错误识别正则已三端收口到 Rust core（plugins::error_patterns）。
// FRB 同步取表并按 key 缓存；native 库未加载或取表失败回退共享内置常量。
final Map<String, List<String>?> _corePatternCache = {};

List<String>? _coreErrorPatterns(String key, List<String> Function() fetch) {
  if (_corePatternCache.containsKey(key)) return _corePatternCache[key];
  List<String>? out;
  try {
    out = fetch();
  } catch (_) {
    // native 库未加载/取表失败：回退共享内置常量
    out = null;
  }
  _corePatternCache[key] = out;
  return out;
}

bool isUnsupportedQualityError(String message) =>
    pluginEngineCircuit.isUnsupportedQualityError(message);

/// 从「不支持的音质: 192k」这类报错里解析出插件自报**支持的档位**。
Future<List<String>> parseSupportedQualities(String message) async {
  // core 单点（plugins::resolve_plan）；native 不可用回退共享 fallback
  try {
    final out = await frb.pluginParseSupportedQualities(
      message: message,
      ladderJson: jsonEncode(PluginEngine.qualityLadder),
    );
    final list = jsonDecode(out);
    if (list is List) return list.map(jsonString).toList();
  } catch (e) {
    AppLog.debug('app', 'plugin_engine_exceptions 忽略异常: $e');
  }
  return parsePluginSupportedQualitiesFallback(
    message,
    ladder: PluginEngine.qualityLadder,
  );
}

/// 按用户偏好从插件自报的可用档位里挑一个。
Future<String?> pickSupportedQuality(
  String preferred,
  String fallback,
  List<String> supported,
) async {
  // core 单点（plugins::resolve_plan）；native 不可用回退共享 fallback
  try {
    final picked = await frb.pluginPickSupportedQuality(
      preferred: preferred,
      fallback: fallback,
      supportedJson: jsonEncode(supported),
      ladderJson: jsonEncode(PluginEngine.qualityLadder),
    );
    return picked.isEmpty ? null : picked;
  } catch (e) {
    AppLog.debug('app', 'plugin_engine_exceptions 忽略异常: $e');
  }
  return pickPluginSupportedQualityFallback(
    preferred,
    fallback,
    supported,
    ladder: PluginEngine.qualityLadder,
  );
}
