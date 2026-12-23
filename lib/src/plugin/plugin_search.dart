import 'dart:convert';

import 'package:xianyu_client_shared/plugin_search_core.dart';

import '../core/queue_item.dart';
import 'plugin_catalog.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

class PluginSearchService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  PluginSearchService(this.engine, this.sources);

  Future<List<(PluginSource, List<PluginSearchResult>)>> searchAll(
    String keyword, {
    int limit = 30,
  }) {
    final catalog = PluginCatalogService(engine, sources);
    return searchAllPlugins(
      sources: sources,
      keyword: keyword,
      limit: limit,
      searchMf: (source, kw, lim) =>
          catalog.searchMusic(source, kw, limit: lim),
      searchLx: (source, key, kw, lim) =>
          engine.searchInPlugin(source, key, kw, limit: lim),
    );
  }

  QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    if (source.format.usesMfSandbox) {
      return PluginCatalogService.toQueueItem(source, r);
    }
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': 'lx',
      'source': r.source,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'lx://${r.source}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parsePluginIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: bestPluginSearchQuality(r),
      source: r.source,
      onlineInfoJson: jsonEncode(r.toJson()),
    );
  }
}
