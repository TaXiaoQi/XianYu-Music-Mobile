import '../player/media_url.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

/// baka 模块单例：baka 系插件的能力全部自持（识别/取链/音质/缓存），
/// 不挂在 mf 引擎（PluginEngine）上，二者仅在 plugin_dispatch.dart 交汇。
final bakaManager = BakaPluginManager();

class BakaPluginManager {
  BakaPluginManager();

  final Map<String, bool> _cache = {};

  final Map<String, Future<ResolvedMediaUrl?>> _pending = {};

  final Map<String, ResolvedMediaUrl?> _mediaCache = {};
  static const int _mediaCacheMax = 128;

  /// 是否为 baka 插件（含旧装插件的运行时启发式识别）。
  bool isBakaPlugin(
    PluginEngine engine,
    String pluginId, {
    PluginSource? source,
  }) {
    // 一等 baka 格式优先（安装时按 author 写入，不依赖运行时 author 字符串）
    if (source?.format == PluginFormat.baka) return true;
    final cached = _cache[pluginId];
    if (cached != null) return cached;
    final meta = engine.metadataOf(pluginId);
    if (meta == null) return false;
    final result = _detectBakaPlugin(meta);
    _cache[pluginId] = result;
    return result;
  }

  /// format 路由判定：baka 一等格式直判；anime 格式永不走 baka；
  /// 其余沙箱格式用启发式识别（兼容未打 format 标的旧装插件）。
  bool shouldRouteToBaka(PluginEngine engine, PluginSource source) {
    if (source.format == PluginFormat.baka) return true;
    if (source.format == PluginFormat.anime) return false;
    return isBakaPlugin(engine, source.id, source: source);
  }

  bool _detectBakaPlugin(Map<String, dynamic> meta) {
    // 2026-12-13 修正：评论 API 已不再是 Baka 独占能力（弦予 MF/AM 插件也支持），
    // 与桌面端对齐改为「双信号」：需同时具备评论 API 与 baka 档位声明才判 Baka。
    // 旧 Baka V1 脚本（Toskysun/时迁酱）两者都具备，不受影响。
    final methods = meta['_availableMethods'];
    final hasComment = methods is List && methods.contains('getMusicComments');
    final raw = meta['supportedQualities'];
    var hasBakaQuality = false;
    if (raw is List) {
      for (final dq in raw) {
        if (PluginEngine.normalizeQualityKey(dq) != null) {
          hasBakaQuality = true;
          break;
        }
      }
    }
    return hasComment && hasBakaQuality;
  }

  void clearCache([String? pluginId]) {
    if (pluginId == null || pluginId.isEmpty) {
      _cache.clear();
      _mediaCache.clear();
      return;
    }
    _cache.remove(pluginId);
    _mediaCache.removeWhere(
      (k, _) => k == pluginId || k.startsWith('$pluginId|'),
    );
  }

  List<String> getSupportedQualities(PluginEngine engine, String pluginId) {
    final raw = engine.metadataOf(pluginId)?['supportedQualities'];
    if (raw is List) {
      final out = <String>{};
      for (final dq in raw) {
        final norm = PluginEngine.normalizeQualityKey(dq);
        if (norm != null) out.add(norm);
      }
      if (out.isNotEmpty) return out.toList();
    }
    return const ['128k', '320k', 'flac'];
  }

  /// baka 取链入口：自持加载、歌曲条目归一化与声明音质收集。
  Future<ResolvedMediaUrl?> getMediaSource(
    PluginEngine engine,
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) async {
    await engine.ensureLoaded(source);
    final musicItem = engine.prepareMusicItem(source, songInfo);
    final declaredKeys = _declaredKeysOf(engine, source.id);
    final songId = (musicItem['id'] ?? musicItem['songmid'] ?? '').toString();
    final cacheKey = '${source.id}|$songId|$preferred|$fallback';
    if (_mediaCache.containsKey(cacheKey)) return _mediaCache[cacheKey];
    final existing = _pending[cacheKey];
    if (existing != null) return existing;

    final future = _resolveMediaSource(
      engine,
      source,
      musicItem,
      preferred: preferred,
      fallback: fallback,
      declaredKeys: declaredKeys,
    );
    _pending[cacheKey] = future;
    try {
      final res = await future;
      if (_mediaCache.length >= _mediaCacheMax) {
        _mediaCache.remove(_mediaCache.keys.first);
      }
      _mediaCache[cacheKey] = res;
      return res;
    } finally {
      _pending.remove(cacheKey);
    }
  }

  Set<String> _declaredKeysOf(PluginEngine engine, String pluginId) {
    final declaredKeys = <String>{};
    final declaredRaw = engine.metadataOf(pluginId)?['supportedQualities'];
    if (declaredRaw is List) {
      for (final dq in declaredRaw) {
        final norm = PluginEngine.normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }
    return declaredKeys;
  }

  Future<ResolvedMediaUrl?> _resolveMediaSource(
    PluginEngine engine,
    PluginSource source,
    Map<String, dynamic> musicItem, {
    required String preferred,
    required String fallback,
    required Set<String> declaredKeys,
  }) async {
    // 确保梯子/别名/legacy 映射已从 Rust（Core music/quality）缓存
    await ensurePluginQualityFromRust();
    final tryKeys = _qualityCandidates(preferred, fallback, declaredKeys);
    final attempted = <String>{};
    for (final qk in tryKeys) {
      final pluginQ = PluginEngine.qualityKeyToPluginString(qk);
      if (!attempted.add(pluginQ)) continue;
      final url = await _tryOnce(engine, source, musicItem, pluginQ, qk);
      if (url != null) return url;
      final legacy = pluginBakaLegacyQuality(qk);
      if (legacy != null && attempted.add(legacy)) {
        final legacyUrl = await _tryOnce(engine, source, musicItem, legacy, qk);
        if (legacyUrl != null) return legacyUrl;
      }
    }
    return null;
  }

  Future<ResolvedMediaUrl?> _tryOnce(
    PluginEngine engine,
    PluginSource source,
    Map<String, dynamic> musicItem,
    String pluginQ,
    String requestedKey,
  ) async {
    try {
      final response = await engine.call(source.id, 'getMediaSource', [
        musicItem,
        pluginQ,
      ]);
      return PluginEngine.extractMfPlayableUrl(
        response,
        requestedKey: requestedKey,
      );
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      if (PluginEngine.isAuthFailureMessage(msg)) rethrow;
      return null;
    }
  }

  static List<String> _qualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) {
    final ladder = PluginEngine.qualityLadder;
    final ladderDesc = ladder.reversed.toList();
    final native = <String>[];
    final seen = <String>{};
    void add(String qk) {
      if (seen.add(qk)) native.add(qk);
    }

    if (fallback == 'pause') {
      add(preferred);
    } else if (fallback == 'higher') {
      final start = ladder.indexOf(preferred);
      if (start >= 0) {
        for (var i = start; i < ladder.length; i++) {
          add(ladder[i]);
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
      final filtered = native.where(declaredKeys.contains).toList();
      if (filtered.isNotEmpty) {
        native
          ..clear()
          ..addAll(filtered);
      }
    } else {
      final idx = ladder.indexOf(preferred);
      if (idx >= 0) {
        final adj = fallback == 'higher'
            ? (idx + 1 < ladder.length ? ladder[idx + 1] : null)
            : (idx - 1 >= 0 ? ladder[idx - 1] : null);
        if (adj != null) add(adj);
      }
    }
    return native;
  }

  // legacy 音质降级映射已下沉 Core（music/quality::baka_to_mf_quality），
  // 由 plugin_engine_quality.dart 从 Rust 缓存（pluginQualityBakaLegacy），
  // 调用方经 pluginBakaLegacyQuality() 读取。
}
