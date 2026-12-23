// 音质档位映射（part 拆分自 plugin_engine.dart，实现顶层化，PluginEngine 类内保留薄别名）
// 梯子/别名/legacy 映射数据源改为 Rust（Core music/quality 单点化，commit 3860a42）：
// 首次使用时经 FRB 缓存一次，Rust 不可用或调用失败时保留下方原常量作 fallback。
part of 'plugin_engine.dart';

/// 当前生效的音质梯子（Rust 加载成功后覆盖为 Core 下发数据，否则为 fallback）。
List<String> pluginQualityLadder = pluginQualityLadderFallback;

/// 当前生效的音质别名表（同上）。
Map<String, String> pluginQualityAliases = pluginQualityAliasesFallback;

Map<String, String> pluginQualityBakaLegacy =
    pluginQualityBakaLegacyFallback;

bool _pluginQualityLoadStarted = false;

/// 从 Rust（Core music/quality）缓存梯子/别名/legacy 映射一次。
/// 幂等；失败静默保留 fallback（调用方无需感知）。
Future<void> ensurePluginQualityFromRust() async {
  if (_pluginQualityLoadStarted) return;
  _pluginQualityLoadStarted = true;
  try {
    final ladder = await frb.qualityLadder();
    final aliasList = await frb.qualityAliases();
    if (ladder.isNotEmpty) {
      pluginQualityLadder = List.unmodifiable(ladder);
    }
    if (aliasList.isNotEmpty) {
      pluginQualityAliases = Map.unmodifiable({
        for (final a in aliasList) a.from: a.to,
      });
    }
    final legacy = <String, String>{};
    for (final q in pluginQualityLadder) {
      final mf = await frb.bakaToMfQuality(q: q);
      if (mf != null) legacy[q] = mf;
    }
    if (legacy.isNotEmpty) {
      pluginQualityBakaLegacy = Map.unmodifiable(legacy);
    }
  } catch (_) {
    // Rust 桥不可用：保留内置 fallback（数据与 Core 3860a42 一致）
  }
}

String? _pluginNormalizeQualityKey(dynamic raw) =>
    pluginNormalizeQualityKeyFallback(
      raw,
      ladder: pluginQualityLadder,
      aliases: pluginQualityAliases,
    );

String _pluginQualityKeyToPluginString(String q) =>
    pluginQualityKeyToPluginString(q);

String _pluginQualityKeyToMfQuality(String q) =>
    pluginQualityKeyToMfQualityFallback(q, ladder: pluginQualityLadder);

List<String> _pluginMusicFreeQualityCandidates(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) => pluginMusicFreeQualityCandidatesFallback(
  preferred,
  fallback,
  ladder: pluginQualityLadder,
);

List<String> _pluginMusicFreeNativeCandidatesDart(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) => pluginMusicFreeNativeCandidatesDartFallback(
  preferred,
  fallback,
  declaredKeys,
  ladder: pluginQualityLadder,
  aliases: pluginQualityAliases,
);

/// Baka legacy 音质降级映射（数据源：Rust baka_to_mf_quality 缓存）。
String? pluginBakaLegacyQuality(String q) => pluginQualityBakaLegacy[q];

// ==================== mf 原生音质候选：Rust Core 优先（缓存模式） ====================
// 数据源 Core music::quality::mf_native_candidates（c91c401，无损后插 super、
// 声明键归一过滤）；Rust 不可用或失败时回退 [_pluginMusicFreeNativeCandidatesDart]。

/// 缓存：键 `preferred|policy|declaredKeys 排序拼接`，值为 Rust 结果。
final Map<String, List<String>> _mfNativeCandidatesCache = {};

/// Rust 桥失败记账：命中后本进程内不再重试（静默走 Dart fallback）。
bool _mfNativeCandidatesRustFailed = false;

/// mf 原生音质尝试序列（Core 优先 + 按入参缓存，失败回退 Dart 实现）。
Future<List<String>> _pluginMusicFreeNativeCandidates(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) async {
  final sortedKeys = declaredKeys.toList()..sort();
  final cacheKey = '$preferred|$fallback|${sortedKeys.join('\u0000')}';
  final cached = _mfNativeCandidatesCache[cacheKey];
  if (cached != null) return cached;
  if (!_mfNativeCandidatesRustFailed) {
    try {
      final rustResult = await frb.mfNativeCandidates(
        preferred: preferred,
        policy: fallback,
        declaredKeys: sortedKeys,
      );
      if (rustResult.isNotEmpty) {
        return _mfNativeCandidatesCache[cacheKey] = List.unmodifiable(
          rustResult,
        );
      }
    } catch (_) {
      _mfNativeCandidatesRustFailed = true;
    }
  }
  return _pluginMusicFreeNativeCandidatesDart(
    preferred,
    fallback,
    declaredKeys,
  );
}
