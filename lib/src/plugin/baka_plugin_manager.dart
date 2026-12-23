import 'package:xianyu_client_shared/baka_plugin_manager.dart' as shared;

import '../core/media_url.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

final bakaManager = BakaPluginManager();

class _BakaEngineAdapter implements shared.BakaPluginEngine {
  _BakaEngineAdapter(this.engine);
  final PluginEngine engine;

  @override
  Map<String, dynamic>? metadataOf(String pluginId) =>
      engine.metadataOf(pluginId);

  @override
  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) =>
      engine.ensureLoaded(source);

  @override
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) => engine.prepareMusicItem(source, songInfo);

  @override
  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
    Map<String, String>? userVars,
  }) => engine.call(
    pluginId,
    method,
    args,
    timeoutMs: timeoutMs,
    userVars: userVars,
  );

  @override
  String? normalizeQuality(dynamic raw) => engine.normalizeQuality(raw);

  @override
  List<String> get bakaQualityLadder => engine.bakaQualityLadder;

  @override
  String pluginQualityString(String q) => engine.pluginQualityString(q);

  @override
  ResolvedMediaUrl? extractPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) => engine.extractPlayableUrl(response, requestedKey: requestedKey);

  @override
  bool isAuthFailure(String msg) => engine.isAuthFailure(msg);

  @override
  String? bakaLegacyQuality(String q) => engine.bakaLegacyQuality(q);

  @override
  List<String> bakaQualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) => engine.bakaQualityCandidates(preferred, fallback, declaredKeys);
}

/// 客户端薄适配：将 PluginEngine 包装为共享包 BakaPluginEngine。
class BakaPluginManager {
  final _core = shared.BakaPluginManager();

  bool isBakaPlugin(
    PluginEngine engine,
    String pluginId, {
    PluginSource? source,
  }) => _core.isBakaPlugin(
    _BakaEngineAdapter(engine),
    pluginId,
    source: source,
  );

  bool shouldRouteToBaka(PluginEngine engine, PluginSource source) =>
      _core.shouldRouteToBaka(_BakaEngineAdapter(engine), source);

  void clearCache([String? pluginId]) => _core.clearCache(pluginId);

  List<String> getSupportedQualities(PluginEngine engine, String pluginId) =>
      _core.getSupportedQualities(_BakaEngineAdapter(engine), pluginId);

  Future<ResolvedMediaUrl?> getMediaSource(
    PluginEngine engine,
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) => _core.getMediaSource(
    _BakaEngineAdapter(engine),
    source,
    songInfo,
    preferred: preferred,
    fallback: fallback,
  );
}
