// 音质档位映射（part 拆分自 plugin_engine.dart，实现顶层化，PluginEngine 类内保留薄别名）
// 梯子/别名/legacy 映射数据源改为 Rust（Core music/quality 单点化，commit 3860a42）：
// 首次使用时经 FRB 缓存一次，Rust 不可用或调用失败时保留下方原常量作 fallback。
part of 'plugin_engine.dart';

/// fallback 梯子（从低到高）。`mgg` 为内部规范键，传给插件前经
/// [_pluginQualityKeyToPluginString] 转成 `96k`。
const List<String> pluginQualityLadderFallback = [
  'mgg',
  '128k',
  '192k',
  '320k',
  'flac',
  'flac24bit',
  'hires',
  'vinyl',
  'dolby',
  'dts',
  'atmos',
  'atmos_plus',
  'atmos_pro',
  'master',
];

/// fallback 别名表：非规范键 → 梯子规范键（含 atmospro/galaxy916→atmos_pro 等）。
const Map<String, String> pluginQualityAliasesFallback = {
  '96k': 'mgg',
  'ogg96': 'mgg',
  'mgg': 'mgg',
  '128': '128k',
  '128k': '128k',
  '192': '192k',
  '192k': '192k',
  'ogg192': '192k',
  '320': '320k',
  '320k': '320k',
  'ogg320': '320k',
  'exhigh': '320k',
  'flac': 'flac',
  'sq': 'flac',
  'super': 'flac',
  'lossless': 'flac',
  'flac24': 'flac24bit',
  '24bit': 'flac24bit',
  '24bits': 'flac24bit',
  '24_bit': 'flac24bit',
  'flac24bit': 'flac24bit',
  'hires': 'hires',
  'hi-res': 'hires',
  'hi_res': 'hires',
  'hr': 'hires',
  'vinyl': 'vinyl',
  'dolby': 'dolby',
  'dts': 'dts',
  'atmos': 'atmos',
  'galaxy': 'atmos',
  'atmosplus': 'atmos_plus',
  'atmos_plus': 'atmos_plus',
  'atmos+': 'atmos_plus',
  'galaxy51': 'atmos_plus',
  'atmospro': 'atmos_pro',
  'atmos_pro': 'atmos_pro',
  'galaxy916': 'atmos_pro',
  'master': 'master',
};

/// 当前生效的音质梯子（Rust 加载成功后覆盖为 Core 下发数据，否则为 fallback）。
List<String> pluginQualityLadder = pluginQualityLadderFallback;

/// 当前生效的音质别名表（同上）。
Map<String, String> pluginQualityAliases = pluginQualityAliasesFallback;

/// 当前生效的 Baka legacy 音质降级映射（Rust baka_to_mf_quality 逐键缓存）。
Map<String, String> pluginQualityBakaLegacy = const {
  'mgg': 'low',
  '128k': 'low',
  '192k': 'standard',
  '320k': 'high',
  'flac': 'super',
  'flac24bit': 'super',
  'hires': 'super',
  'vinyl': 'super',
  'dolby': 'super',
  'dts': 'super',
  'atmos': 'super',
  'atmos_plus': 'super',
  'atmos_pro': 'super',
  'master': 'super',
};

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

const List<String> _mfQualityOrder = ['low', 'standard', 'high', 'super'];

String? _pluginNormalizeQualityKey(dynamic raw) {
  if (raw is! String) return null;
  final normalized = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('-', '_');
  if (normalized.isEmpty) return null;
  return pluginQualityLadder.contains(normalized)
      ? normalized
      : pluginQualityAliases[normalized];
}

String _pluginQualityKeyToPluginString(String q) => q == 'mgg' ? '96k' : q;

bool _pluginIsLossless(String q) =>
    pluginQualityLadder.indexOf(q) >= pluginQualityLadder.indexOf('flac');

String _pluginQualityKeyToMfQuality(String q) {
  final rank = pluginQualityLadder.indexOf(q);
  if (rank < 0) return 'standard';
  if (rank >= 5) return 'super';
  if (rank >= 4) return 'high';
  if (rank >= 3) return 'standard';
  return 'low';
}

List<String> _pluginMusicFreeQualityCandidates(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) {
  final baseMf = _pluginQualityKeyToMfQuality(preferred);
  if (fallback == 'pause') return [baseMf];
  final baseIdx = _mfQualityOrder.indexOf(baseMf);
  final order = <String>[baseMf];
  for (var i = baseIdx + 1; i < _mfQualityOrder.length; i++) {
    order.add(_mfQualityOrder[i]);
  }
  for (var i = baseIdx - 1; i >= 0; i--) {
    order.add(_mfQualityOrder[i]);
  }
  return order;
}

List<String> _pluginMusicFreeNativeCandidatesDart(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) {
  final ladderDesc = pluginQualityLadder.reversed.toList();
  final candidates = <String>[];
  final seen = <String>{};
  void add(String qk) {
    final pluginQ = _pluginQualityKeyToPluginString(qk);
    if (seen.add(pluginQ)) candidates.add(pluginQ);
    if (_pluginIsLossless(qk) && seen.add('super')) candidates.add('super');
  }

  if (fallback == 'pause') {
    add(preferred);
  } else if (fallback == 'higher') {
    final start = pluginQualityLadder.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < pluginQualityLadder.length; i++) {
        add(pluginQualityLadder[i]);
      }
    } else {
      add(preferred);
    }
  } else {
    final start = ladderDesc.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < ladderDesc.length; i++) {
        add(ladderDesc[i]);
      }
    } else {
      add(preferred);
    }
  }

  if (declaredKeys.isNotEmpty) {
    final filtered = candidates.where((c) {
      final norm = _pluginNormalizeQualityKey(c);
      return norm != null && declaredKeys.contains(norm);
    }).toList();
    if (filtered.isNotEmpty) return filtered;
  }
  return candidates.take(1).toList();
}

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
