part of 'lyrics_repository.dart';

extension LyricsRepositoryPart2 on LyricsRepository {
  Future<Map<String, String>?> fetchNativeLyricResult(QueueItem item) async {
    Map<String, dynamic>? songInfo;
    String? pluginId;
    final online = item.onlineSongJson;
    if (online != null && online.isNotEmpty) {
      try {
        final parsed = jsonDecode(online) as Map<String, dynamic>;
        final musicInfo = parsed['musicInfo'];
        if (musicInfo is Map<String, dynamic>) songInfo = musicInfo;
        final pid = parsed['pluginId'] as String?;
        if (pid != null && pid.isNotEmpty) pluginId = pid;
      } catch (_) {
        /* 解析失败按默认值处理 */
      }
    }
    if (songInfo == null && item.onlineInfoJson != null) {
      try {
        songInfo = jsonDecode(item.onlineInfoJson!) as Map<String, dynamic>;
      } catch (_) {
        /* 解析失败按默认值处理 */
      }
    }
    if (songInfo == null || songInfo.isEmpty) {
      AppLog.warn('lyric', '原生歌词兜底: 无 songInfo');
      return null;
    }
    var sourceKey =
        (songInfo['source'] ?? songInfo['platform']) as String? ??
        item.source ??
        '';
    if (!LyricsRepository._nativeLyricSources.contains(sourceKey)) {
      var mapped = lxSourceKeyForPlatform(sourceKey);
      if (!LyricsRepository._nativeLyricSources.contains(mapped) &&
          pluginId != null &&
          pluginId.isNotEmpty) {
        try {
          final engine = await _ref.read(pluginEngineProvider.future);
          final sources = await engine.store.loadSources();
          final matches = sources.where((s) => s.id == pluginId).toList();
          if (matches.isNotEmpty) {
            final meta = await engine.ensureLoaded(matches.first) ?? const {};
            final label =
                <String?>[
                  meta['platform']?.toString(),
                  meta['pluginName']?.toString(),
                  matches.first.name,
                ].firstWhere(
                  (e) => (e ?? '').trim().isNotEmpty,
                  orElse: () => null,
                );
            mapped = lxSourceKeyForPlatform(label ?? '');
          }
        } catch (e) {
          AppLog.debug('lyric', '读取插件源信息失败: $e');
        }
      }
      sourceKey = mapped;
      if (!LyricsRepository._nativeLyricSources.contains(sourceKey)) {
        AppLog.warn(
          'lyric',
          '原生歌词兜底: 无法确定原生源 key (sourceKey=$sourceKey pluginId=$pluginId)',
        );
        return null;
      }
    }
    try {
      // lx_lyric 链路固定原生实现；服务端签名配置可关闭该链路
      if (fallbackMethodDisabled(kFallbackModuleLxLyric, 'fetchLyric')) {
        return null;
      }
      AppLog.debug('lyric', '原生歌词兜底: sourceKey=$sourceKey');
      final raw = await fetchLyricFromSource(
        source: sourceKey,
        songInfoJson: jsonEncode(songInfo),
      );
      if (raw.isEmpty || raw == 'null') return null;
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      final lengths = obj.map(
        (k, v) => MapEntry(k, v is String ? v.length : 0),
      );
      AppLog.debug('lyric', '原生歌词兜底: 字段长度=$lengths');
      return {
        for (final e in obj.entries)
          e.key: e.value is String ? e.value as String : '',
      };
    } catch (e) {
      AppLog.warn('lyric', '原生歌词兜底: 抓取异常 $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchPluginLyric(QueueItem item) async {
    final online = item.onlineSongJson;
    if (online == null || online.isEmpty) return null;
    Map<String, dynamic> parsed;
    try {
      parsed = jsonDecode(online) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
    final pluginId = parsed['pluginId'] as String?;
    if (pluginId == null || pluginId.isEmpty) return null;
    final sourceKey = parsed['source'] as String? ?? '';
    final musicInfo = parsed['musicInfo'] as Map<String, dynamic>? ?? {};
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      final matches = sources.where((s) => s.id == pluginId).toList();
      if (matches.isEmpty) {
        AppLog.warn('lyric', '插件歌词: 插件不存在 pluginId=$pluginId');
        return null;
      }
      return await engine.getLyric(matches.first, sourceKey, musicInfo);
    } catch (e) {
      AppLog.warn('lyric', '插件歌词: 调用失败 $e');
      return null;
    }
  }
}
