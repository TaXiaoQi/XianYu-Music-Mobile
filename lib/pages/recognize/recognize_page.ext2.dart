part of 'recognize_page.dart';

extension _RecognizePageStatePart2 on _RecognizePageState {
  Future<QueueItem?> _buildKgFallbackItem(RecognizeMatch m) async {
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final plugins = await engine.store.loadSources();
      final enabled = plugins.where((p) => p.enabled).toList();
      final plugin = findPluginForPlatform(
        platformLabel: 'kg',
        installedPlugins: enabled,
        format: PluginFormat.lx,
        allowCrossFormat: true,
      );
      if (plugin == null) return null;
      final musicInfo = <String, dynamic>{
        'name': m.name,
        'singer': m.singer,
        'albumName': m.albumName,
        'songmid': m.songmid,
        'source': 'kg',
        'interval': m.interval,
        'img': m.img,
        'hash': m.hash,
        '_types': m.types,
      };
      final isMusicFree = plugin.format.usesMfSandbox;
      final songJson = <String, dynamic>{
        'pluginId': plugin.id,
        'format': isMusicFree ? plugin.format.value : 'lx',
        if (!isMusicFree) 'source': 'kg',
        'musicInfo': musicInfo,
      };
      for (final q in ['320k', '128k', 'flac']) {
        try {
          if (isMusicFree) {
            final r = await pluginGetMediaUrl(
              engine,
              plugin,
              musicInfo,
              preferred: q,
              fallback: 'pause',
            ).timeout(const Duration(seconds: 4));
            if (r != null) {
              return _toQueueItem(m).copyWithOnlineSource(
                onlineSongJson: jsonEncode(songJson),
                source: 'kg',
              );
            }
          } else {
            final r = await engine
                .getMusicUrl(plugin, 'kg', musicInfo, q)
                .timeout(const Duration(seconds: 4));
            if (r != null && r['url'] != null) {
              return _toQueueItem(m).copyWithOnlineSource(
                onlineSongJson: jsonEncode(songJson),
                source: 'kg',
              );
            }
          }
        } catch (e) {
          AppLog.debug('recognize', 'kg 取链失败: $e');
        }
      }
    } catch (e) {
      AppLog.warn('recognize', 'kg 兜底匹配失败: $e');
    }
    return null;
  }

  Future<QueueItem?> _findOnlineMatch(RecognizeMatch m) async {
    final keyword = m.singer.trim().isEmpty
        ? m.name.trim()
        : '${m.name.trim()} ${m.singer.trim()}';
    if (keyword.isEmpty) return null;

    final engine = await ref.read(pluginEngineProvider.future);
    final plugins = await engine.store.loadSources();
    final enabled = plugins.where((p) => p.enabled).toList();
    if (enabled.isEmpty) return null;

    for (final src in kOnlineSources) {
      final plugin = findPluginForPlatform(
        platformLabel: src.id,
        installedPlugins: enabled,
        format: PluginFormat.lx,
        allowCrossFormat: true,
      );
      if (plugin == null) continue;
      try {
        final res = await ref
            .read(onlineSearchServiceProvider)
            .lxSearch(source: src.id, keyword: keyword, limit: 10);
        final list = jsonMapList(jsonDecode(res));
        final matches = <Map<String, dynamic>>[];
        for (final raw in list) {
          final track = OnlineTrack.fromJson(raw);
          if (!_RecognizePageState._titleMatches(m.name, track.title)) continue;
          if (_RecognizePageState._artistMatches(m.singer, track.artist)) {
            matches.insert(0, raw);
          } else {
            matches.add(raw);
          }
        }
        for (final hit in matches.take(3)) {
          final item = await _buildPlayableItem(engine, plugin, src.id, hit);
          if (item != null) return item;
        }
      } catch (e) {
        AppLog.warn('recognize', '在线匹配失败(${src.id}): $e');
      }
    }
    return null;
  }

  Future<QueueItem?> _buildPlayableItem(
    PluginEngine engine,
    PluginSource plugin,
    String sourceKey,
    Map<String, dynamic> raw,
  ) async {
    final track = OnlineTrack.fromJson(raw);
    final isMusicFree = plugin.format.usesMfSandbox;
    final songJson = <String, dynamic>{
      'pluginId': plugin.id,
      'format': isMusicFree ? plugin.format.value : 'lx',
      if (!isMusicFree) 'source': sourceKey,
      'musicInfo': raw,
    };
    final qualities = ['320k', '128k', 'flac'];
    for (final q in qualities) {
      try {
        if (isMusicFree) {
          final r = await pluginGetMediaUrl(
            engine,
            plugin,
            raw,
            preferred: q,
            fallback: 'pause',
          ).timeout(const Duration(seconds: 4));
          if (r != null) {
            return _queueItemFromTrack(track, songJson, sourceKey);
          }
        } else {
          final r = await engine
              .getMusicUrl(plugin, sourceKey, raw, q)
              .timeout(const Duration(seconds: 4));
          if (r != null && r['url'] != null) {
            return _queueItemFromTrack(track, songJson, sourceKey);
          }
        }
      } catch (e) {
        AppLog.debug('recognize', '在线取链失败($sourceKey): $e');
      }
    }
    return null;
  }

  QueueItem _queueItemFromTrack(
    OnlineTrack track,
    Map<String, dynamic> songJson,
    String sourceKey,
  ) => QueueItem(
    path: 'lx://$sourceKey/${track.songmid}',
    title: track.title,
    artist: track.artist,
    album: track.album,
    durationMs: track.durationSeconds * 1000,
    coverUrl: track.coverUrl,
    source: sourceKey,
    onlineSongJson: jsonEncode(songJson),
    onlineQuality: '320k',
  );

  void _toggleFavorite(RecognizeMatch m) {
    final item = _toQueueItem(m);
    final wasFav = ref.read(favoritesProvider).contains(item.path);
    ref.read(favoritesProvider.notifier).toggle(item);
    showXianYuToast(
      context,
      wasFav ? tr('已取消收藏') : tr('已收藏'),
      duration: const Duration(seconds: 1),
    );
  }

  void _addToPlaylist(RecognizeMatch m) {
    final item = _toQueueItem(m);
    showAddToPlaylistSheet(context, ref, [importedSongFromQueueItem(item)]);
  }

  String get _statusText => switch (_phase) {
    _Phase.recording => tr('正在聆听 {cur}s / {max}s', {
      'cur': (RecognizeService.maxSeconds * _progress).round(),
      'max': RecognizeService.maxSeconds,
    }),
    _Phase.recognizing => tr('识别中…'),
    _Phase.done =>
      _matches.isEmpty ? tr('识别失败') : tr('识别到 {n} 首匹配', {'n': _matches.length}),
    _Phase.idle => tr('点击麦克风开始识别'),
  };
}
