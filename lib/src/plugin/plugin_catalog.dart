import 'dart:convert';

import 'package:xianyu_client_shared/plugin_catalog_core.dart';
import 'package:xianyu_client_shared/plugin_catalog_service_core.dart';

import '../core/queue_item.dart';
import 'host_sheet_import.dart';
import 'plugin_backup_import.dart' show lxSourceKeyForPlatform;
import 'plugin_engine.dart';
import 'plugin_models.dart';

export 'package:xianyu_client_shared/plugin_catalog_core.dart';
export 'plugin_catalog.utils.dart';

class _CatalogEngineAdapter implements PluginCatalogEngineAdapter {
  _CatalogEngineAdapter(this.engine);

  final PluginEngine engine;

  @override
  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) =>
      engine.ensureLoaded(source);

  @override
  Map<String, dynamic>? metadataOf(String pluginId) =>
      engine.metadataOf(pluginId);

  @override
  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
  }) => engine.call(pluginId, method, args, timeoutMs: timeoutMs);

  @override
  Future<List<PluginSource>> loadSources() => engine.store.loadSources();
}

/// 插件目录服务（榜单/歌单/搜索/歌手/专辑/封面/导入）。
/// 业务编排统一在共享包 [PluginCatalogCore]，本类只保留端专属适配与队列项转换。
class PluginCatalogService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  late final PluginCatalogCore _core = PluginCatalogCore(
    engine: _CatalogEngineAdapter(engine),
    sources: sources,
    topListCoverFetchCap: 32,
  );

  PluginCatalogService(this.engine, this.sources);

  // ==================== 静态链接规则 ====================

  /// 判断输入是否像歌单分享链接或纯数字歌单 ID（Core 优先由共享 hooks 注入）。
  static Future<bool> looksLikeSheetLinkOrId(String keyword) =>
      pluginLooksLikeSheetLinkOrId(keyword);

  static Future<String> normalizeSheetLinkKeyword(String keyword) =>
      pluginNormalizeSheetLinkKeyword(keyword);

  static bool qqShareLinkMissingId(String keyword) =>
      pluginQqShareLinkMissingId(keyword);

  // ==================== 队列项转换 ====================

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    String? sourceKey;
    if (source.format == PluginFormat.lx) {
      sourceKey = lxSourceKeyForPlatform(r.source);
      if (sourceKey.isEmpty && source.sources.length == 1) {
        sourceKey = source.sources.first;
      }
    }
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': source.format.value,
      if (sourceKey != null && sourceKey.isNotEmpty) 'source': sourceKey,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'plugin://${source.id}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: '320k',
    );
  }

  // ==================== 来源筛选 ====================

  List<PluginSource> get musicFreeSources => _core.musicFreeSources;
  List<PluginSource> get lxToplistSources => _core.lxToplistSources;

  // ==================== 基础能力 ====================

  Future<Set<String>> availableMethods(PluginSource source) =>
      _core.availableMethods(source);

  Future<bool> supportsTopLists(PluginSource source) =>
      _core.supportsTopLists(source);

  Future<dynamic> callPlugin(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
  }) => _core.callPlugin(source, method, args, timeoutMs: timeoutMs);

  Future<List<MfSheetItem>> getTopLists(
    PluginSource source, {
    String? lxKey,
  }) => _core.getTopLists(source, lxKey: lxKey);

  Future<List<PluginSearchResult>> getTopListDetail(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getTopListDetail(source, item, page: page);

  Future<List<MfSheetItem>> enrichTopListCovers(
    PluginSource source,
    List<MfSheetItem> boards,
  ) => _core.enrichTopListCovers(source, boards);

  Future<bool> supportsRecommendSheets(PluginSource source) =>
      _core.supportsRecommendSheets(source);

  Future<List<MfSheetItem>> getRecommendSheets(
    PluginSource source, {
    String? lxKey,
  }) => _core.getRecommendSheets(source, lxKey: lxKey);

  Future<({List<PluginSearchResult> songs, bool? isEnd})>
  getMusicSheetInfoWithEnd(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getMusicSheetInfoWithEnd(source, item, page: page);

  Future<List<PluginSearchResult>> getMusicSheetInfo(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getMusicSheetInfo(source, item, page: page);

  Future<bool> supportsSheetImport(PluginSource source) =>
      _core.supportsSheetImport(source);

  Future<List<Map<String, dynamic>>> importSheetRaw(
    PluginSource source,
    String urlLike,
  ) => _core.importSheetRaw(source, urlLike);

  Future<List<PluginSearchResult>> importMusicSheet(
    PluginSource source,
    String urlLike,
  ) => _core.importMusicSheet(source, urlLike);

  Future<PluginSearchResult?> importMusicItem(
    PluginSource source,
    String urlLike,
  ) => _core.importMusicItem(source, urlLike);

  Future<MfSheetItem?> importSheetExact(
    PluginSource source,
    String keyword,
  ) => _core.importSheetExact(source, keyword);

  Future<List<MfSheetItem>> searchSheets(
    PluginSource source,
    String keyword,
  ) => _core.searchSheets(source, keyword);

  List<MfSheetItem> sheetFromImportedTracks(
    PluginSource source,
    String keyword,
    List<Map<String, dynamic>> tracks,
  ) => _core.sheetFromImportedTracks(source, keyword, tracks);

  Future<MfSheetItem> hostImportSheetItem(
    PluginSource source,
    String keyword,
    HostSheetImportResult result,
  ) => _core.hostImportSheetItem(source, keyword, result);

  Future<MfSheetItem?> kgFallbackSheet(PluginSource source, String keyword) =>
      _core.kgFallbackSheet(source, keyword);

  Future<MfSheetItem?> qsFallbackSheet(PluginSource source, String keyword) =>
      _core.qsFallbackSheet(source, keyword);

  Future<MfSheetItem?> wyFallbackSheet(PluginSource source, String keyword) =>
      _core.wyFallbackSheet(source, keyword);

  Future<MfSheetItem?> txFallbackSheet(PluginSource source, String keyword) =>
      _core.txFallbackSheet(source, keyword);

  Future<MfSheetItem?> kwFallbackSheet(PluginSource source, String keyword) =>
      _core.kwFallbackSheet(source, keyword);

  Future<MfSheetItem?> mgFallbackSheet(PluginSource source, String keyword) =>
      _core.mgFallbackSheet(source, keyword);

  Future<List<Map<String, dynamic>>> importHostSheetRaw(
    PluginSource source,
    String urlLike,
  ) => _core.importHostSheetRaw(source, urlLike);

  Future<List<MfArtistItem>> searchArtists(
    PluginSource source,
    String keyword,
  ) => _core.searchArtists(source, keyword);

  Future<List<PluginSearchResult>> getArtistWorks(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getArtistWorks(source, item, page: page);

  Future<List<MfAlbumItem>> getArtistAlbums(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getArtistAlbums(source, item, page: page);

  Future<String> getArtistInfo(
    PluginSource source,
    Map<String, dynamic> item,
  ) => _core.getArtistInfo(source, item);

  Future<List<MfAlbumItem>> searchAlbums(
    PluginSource source,
    String keyword,
  ) => _core.searchAlbums(source, keyword);

  Future<({List<PluginSearchResult> songs, bool? isEnd})> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getAlbumSongsWithEnd(source, item, page: page);

  Future<List<PluginSearchResult>> maybeFillQqDurations(
    PluginSource source,
    List<PluginSearchResult> list,
  ) => _core.maybeFillQqDurations(source, list);

  Future<List<PluginSearchResult>> searchMusic(
    PluginSource source,
    String keyword, {
    int limit = 30,
  }) => _core.searchMusic(source, keyword, limit: limit);

  // ==================== 内部工具（兼容旧调用面） ====================

  Future<List<PluginSearchResult>> tryCallList(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int limit = 100,
  }) => _core.tryCallList(source, method, args, limit: limit);

  Future<dynamic> tryCallRaw(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) => _core.tryCallRaw(source, method, args);

  Future<List<Map<String, dynamic>>> tryCallRawList(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) => _core.tryCallRawList(source, method, args);

  MfSheetItem toSheet(
    Map<String, dynamic> m,
    PluginSource source, {
    dynamic categoryTitle,
  }) => _core.toSheet(m, source, categoryTitle: categoryTitle);
}
