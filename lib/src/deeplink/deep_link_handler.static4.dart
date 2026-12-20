part of 'deep_link_handler.dart';

/// 拷入沙盒扫描目录 Documents/Music（重名自动加序号）→ 注册扫描目录
/// （幂等）→ 全量扫描，返回沙盒内最终路径；失败返回 null 走原路径播放
Future<String?> _importOpenedFileToLibrary(
  ProviderContainer container,
  String filePath,
) async {
  try {
    final docs = await getApplicationDocumentsDirectory();
    final destDir = Directory(p.join(docs.path, 'Music'));
    if (!destDir.existsSync()) destDir.createSync(recursive: true);
    final base = p.basename(filePath);
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    final ext = dot > 0 ? base.substring(dot) : '';
    var dest = p.join(destDir.path, base);
    var i = 1;
    while (File(dest).existsSync()) {
      dest = p.join(destDir.path, '$stem (${i++})$ext');
    }
    await File(filePath).copy(dest);
    final folders = container.read(scanFoldersProvider).valueOrNull ?? const [];
    final already = folders.any((f) => f.path == destDir.path);
    if (!already) {
      await container
          .read(scanFoldersProvider.notifier)
          .addFolder(destDir.path);
    }
    final count = await container
        .read(libraryProvider.notifier)
        .scanAllFolders();
    AppLog.info('deeplink', '深链导入曲库完成: $dest, 扫描入库 $count 首');
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) {
      showXianYuToastByOverlay(overlay, tr('已导入到曲库'));
    }
    return dest;
  } catch (e, st) {
    AppLog.warn('deeplink', '深链导入曲库失败: $e\n$st');
    return null;
  }
}

Future<QueueItem?> _searchOnlineShare(
  ProviderContainer container,
  String name,
  String artist,
  String source,
  int durationSec,
) async {
  final keyword = artist.isEmpty ? name : '$name $artist';

  final searchNotifier = container.read(onlineSearchProvider.notifier);
  final src = kOnlineSources.any((s) => s.id == source) ? source : 'kw';
  try {
    await searchNotifier.setSource(src);
    await searchNotifier.search(keyword);
  } catch (e) {
    AppLog.debug('deeplink', '在线搜索分享曲失败: $e');
  }
  final results = container.read(onlineSearchProvider).results;
  if (results.isNotEmpty) {
    return results[_bestMatch(
          [for (final t in results) (t.title, t.artist)],
          name,
          artist,
        )]
        .toQueueItem();
  }

  try {
    final manager = container.read(pluginManagerProvider);
    final engine = await container.read(pluginEngineProvider.future);
    final service = PluginSearchService(engine, manager.sources);
    final all = await service.searchAll(keyword, limit: 30);
    for (final (ps, items) in all) {
      if (items.isNotEmpty) return service.toQueueItem(ps, items.first);
    }
  } catch (e) {
    AppLog.debug('deeplink', '插件搜索分享曲失败: $e');
  }
  return null;
}

Future<void> _playOnlineOnce(
  ProviderContainer container,
  GoRouter router,
  QueueItem item,
) async {
  final playerNotifier = container.read(playerProvider.notifier);
  try {
    await playerNotifier.playQueue(
      [item],
      startIndex: 0,
      shareLinkPlayback: true,
    );
    _openPlayerOnce(router);
  } catch (e) {
    AppLog.warn('deeplink', '播放分享歌曲失败: $e');
    _openPlayerOnce(router);
  }
}

Future<QueueItem?> _searchViaPlugin(
  ProviderContainer container,
  PluginSource plugin,
  String name,
  String artist,
) async {
  try {
    final engine = await container.read(pluginEngineProvider.future);
    final service = PluginSearchService(engine, [plugin]);
    final keyword = artist.isEmpty ? name : '$name $artist';
    final all = await service.searchAll(keyword, limit: 30);
    for (final (_, items) in all) {
      if (items.isEmpty) continue;
      final idx = _bestMatch(
        [for (final r in items) (r.name, r.singer)],
        name,
        artist,
      );
      return service.toQueueItem(plugin, items[idx]);
    }
  } catch (e) {
    AppLog.warn('deeplink', '插件搜索分享曲失败: $e');
  }
  return null;
}

Future<void> _playFallback(
  ProviderContainer container,
  GoRouter router,
  String name,
  String artist,
  String source,
  int durationSec,
) async {
  final online = await _searchOnlineShare(
    container,
    name,
    artist,
    source,
    durationSec,
  );
  if (online == null) return;
  await _playOnlineOnce(container, router, online);
}

int _bestMatch(List<(String, String)> results, String name, String artist) {
  final ln = name.trim().toLowerCase();
  int best = 0;
  int bestScore = -1;
  for (var i = 0; i < results.length; i++) {
    final tn = results[i].$1.trim().toLowerCase();
    final ta = results[i].$2.trim().toLowerCase();
    var score = 0;
    if (tn == ln) {
      score += 3;
    } else if (tn.contains(ln)) {
      score += 2;
    } else if (ln.contains(tn)) {
      score += 1;
    }
    if (artist.isNotEmpty && ta.contains(artist.trim().toLowerCase())) {
      score += 2;
    }
    if (score > bestScore) {
      bestScore = score;
      best = i;
    }
  }
  return best;
}

Song? _tryLocalMatch(
  ProviderContainer container,
  String name,
  String artist,
  int durationSec,
) {
  final library = container.read(libraryProvider);
  if (library.songs.isEmpty) return null;
  final key = '${_normMeta(name)}|${_normMeta(artist)}';
  final candidates = <Song>[];
  for (final s in library.songs) {
    if ('${_normMeta(s.title)}|${_normMeta(s.artist)}' == key) {
      candidates.add(s);
    }
  }
  if (candidates.isEmpty) return null;
  if (candidates.length == 1) return candidates.first;
  if (durationSec <= 0) return candidates.first;
  Song? best;
  var bestDiff = 5;
  for (final c in candidates) {
    final diff = (c.duration - durationSec).abs();
    if (diff <= bestDiff) {
      bestDiff = diff;
      best = c;
    }
  }
  return best;
}

String _normMeta(String s) {
  // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
  try {
    return simpleNorm(text: s);
  } catch (e) {
    AppLog.debug('app', 'deep_link_handler 忽略异常: $e');
  }
  return s.trim().toLowerCase();
}
