import 'package:xianyu_client_shared/plugin_catalog_core.dart';
import 'package:xianyu_client_shared/plugin_catalog_service_core.dart';

import '../core/queue_item.dart';
import 'plugin_backup_import.dart' show lxSourceKeyForPlatform;
import 'plugin_engine.dart';
import 'plugin_models.dart';

export 'package:xianyu_client_shared/plugin_catalog_core.dart';
export 'plugin_catalog.utils.dart';

/// 插件目录服务（榜单/歌单/搜索/歌手/专辑/封面/导入）。
/// 公共业务编排与委托面在共享包 [PluginCatalogServiceCore] / [PluginCatalogCore]；
/// 本类只保留 Mobile 适配注入、链接规则静态入口与队列项转换。
class PluginCatalogService extends PluginCatalogServiceCore {
  PluginCatalogService(PluginEngine engine, List<PluginSource> sources)
    : super(
        adapter: CallbackPluginCatalogEngineAdapter(
          ensureLoaded: engine.ensureLoaded,
          metadataOf: engine.metadataOf,
          call: (pluginId, method, args, {int timeoutMs = 30000}) =>
              engine.call(pluginId, method, args, timeoutMs: timeoutMs),
          loadSources: engine.store.loadSources,
        ),
        sources: sources,
        topListCoverFetchCap: 32,
      );

  static Future<bool> looksLikeSheetLinkOrId(String keyword) =>
      pluginLooksLikeSheetLinkOrId(keyword);

  static Future<String> normalizeSheetLinkKeyword(String keyword) =>
      pluginNormalizeSheetLinkKeyword(keyword);

  static bool qqShareLinkMissingId(String keyword) =>
      pluginQqShareLinkMissingId(keyword);

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    // LX 聚合源取链依赖平台键（kg/kw/…），曲目平台键优先归一化
    String? sourceKey;
    if (source.format == PluginFormat.lx) {
      sourceKey = lxSourceKeyForPlatform(r.source);
      if (sourceKey.isEmpty && source.sources.length == 1) {
        sourceKey = source.sources.first;
      }
    }
    return QueueItem(
      path: 'plugin://${source.id}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: buildPluginCatalogSongJson(
        source,
        r,
        sourceKey: sourceKey,
      ),
      onlineQuality: '320k',
    );
  }

  /// Mobile 既有签名：返回曲目列表与 isEnd。
  Future<({List<PluginSearchResult> songs, bool? isEnd})> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => getAlbumSongsWithEnd(source, item, page: page);
}
