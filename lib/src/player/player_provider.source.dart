import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../online/online_search_provider.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_dispatch.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import '../core/media_url.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierSourceSwitch on PlayerNotifier {
  Future<ResolvedMediaUrl?> _tryLxResolve(
    String songInfoJson,
    List<String> candidates,
  ) async {
    try {
      return await _tryLxResolveInner(
        songInfoJson,
        candidates,
      ).timeout(const Duration(seconds: 45));
    } catch (_) {
      return null;
    }
  }

  Future<ResolvedMediaUrl?> _tryLxResolveInner(
    String songInfoJson,
    List<String> candidates,
  ) async {
    final engine = await stateRef.read(pluginEngineProvider.future);
    final songInfo =
        jsonMap(jsonDecode(songInfoJson)) ?? const <String, dynamic>{};
    // qs 源走原生取流（带 CENC cek），不依赖 lx 源脚本
    if (songInfo['source'] == 'qs') {
      return resolveQsUrl(candidates.first, songInfo);
    }
    for (final quality in candidates) {
      try {
        final resolved = await engine.resolveLxUrl(songInfo, quality);
        if (resolved == null) continue;
        final url = jsonNullableString(resolved['url']);
        if (PlayerNotifier.isPlayableUrl(url)) {
          return ResolvedMediaUrl(
            url: url!,
            quality: quality,
            headers: jsonStringMap(resolved['headers']),
          );
        }
      } catch (e) {
        AppLog.debug('player', '音源候选解析失败: $e');
      }
    }
    return null;
  }

  Future<ResolvedMediaUrl?> resolveOnlineUrl(QueueItem item) async {
    final infoJson = item.onlineInfoJson;
    if (infoJson == null) return null;
    final s = stateRef.read(settingsProvider).valueOrNull;
    final preferred =
        sessionQualityOverride ?? s?.onlineDefaultQuality ?? '320k';
    final fb = s?.onlineQualityFallbackBehavior ?? 'lower';
    return _tryLxResolve(
      infoJson,
      PlayerNotifier.qualityCandidates(preferred, fb),
    );
  }

  /// 在线歌曲起播失败后（日推/歌单导入/收藏等快照类歌曲均适用），
  /// 不依赖入库时的插件快照换源，而是用「歌名+歌手」实时重搜当前
  /// 可用插件，用新结果解析播放。
  Future<bool> reSearchOnlineSource(QueueItem item) async {
    final songKey = '${item.title}|${item.artist}';
    if (onlineReSearchDone.contains(songKey)) return false;
    if (item.title.trim().isEmpty) return false;
    if (state.current?.path != item.path) return false;
    onlineReSearchDone.add(songKey);
    if (onlineReSearchDone.length > 64) {
      onlineReSearchDone.remove(onlineReSearchDone.first);
    }

    var failedPluginId = '';
    final failedJson = item.onlineSongJson;
    if (failedJson != null && failedJson.isNotEmpty) {
      try {
        failedPluginId =
            jsonNullableString(jsonMap(jsonDecode(failedJson))?['pluginId']) ??
            '';
      } catch (_) {
        // 解析失败按默认值处理
      }
    }

    AppLog.info('autoswitch', '重搜换源: ${item.title}');
    try {
      final engine = await stateRef.read(pluginEngineProvider.future);
      final sources = (await engine.store.loadSources())
          .where((s) => s.id != failedPluginId)
          .toList();
      final playable = <PluginSource>[];
      for (final s in sources) {
        if (await engine.canPlayMusic(s)) playable.add(s);
      }
      if (playable.isEmpty) return false;

      // 用户设置了首选音源：声明了该平台子源的插件排到队首（稳定排序，
      // 同级保持原顺序），重搜时优先命中用户偏好的平台
      final prefSource =
          stateRef.read(settingsProvider).valueOrNull?.preferredOnlineSource ??
          '';
      if (prefSource.isNotEmpty) {
        final indexed = [
          for (var i = 0; i < playable.length; i++) (i, playable[i]),
        ];
        indexed.sort((a, b) {
          final ar = a.$2.sources.contains(prefSource) ? 0 : 1;
          final br = b.$2.sources.contains(prefSource) ? 0 : 1;
          if (ar != br) return ar.compareTo(br);
          return a.$1.compareTo(b.$1);
        });
        for (var i = 0; i < playable.length; i++) {
          playable[i] = indexed[i].$2;
        }
      }

      // 上次该源重搜命中的插件置顶优先：跨平台兜底成功后，
      // 同源后续歌曲直达命中插件，免去逐首全量重搜
      final sourceKey = onlineSourceKey(item);
      final learnedId = sourceKey == null
          ? null
          : reSearchPluginForSource[sourceKey];
      if (learnedId != null) {
        final li = playable.indexWhere((s) => s.id == learnedId);
        if (li > 0) {
          final p = playable.removeAt(li);
          playable.insert(0, p);
          AppLog.info('autoswitch', '学习映射直达: $sourceKey -> $learnedId');
        } else if (li < 0) {
          reSearchPluginForSource.remove(sourceKey!);
        }
      }

      final keyword = item.artist.trim().isEmpty
          ? item.title.trim()
          : '${item.title.trim()} ${item.artist.trim()}';
      final normTitle = PlayerNotifier.normSongText(item.title);
      final normArtist = PlayerNotifier.normSongText(
        PlayerNotifier.firstArtistOf(item.artist),
      );

      Future<List<PluginSearchResult>> searchOne(PluginSource plugin) async {
        try {
          if (plugin.format.usesMfSandbox) {
            return await PluginCatalogService(engine, [plugin])
                .searchMusic(plugin, keyword, limit: 10)
                .timeout(const Duration(seconds: 8));
          }
          for (final key
              in (plugin.sources.isEmpty
                  ? const ['default']
                  : plugin.sources)) {
            try {
              final r = await engine
                  .searchInPlugin(plugin, key, keyword, limit: 10)
                  .timeout(const Duration(seconds: 8));
              if (r.isNotEmpty) return r;
            } catch (e) {
              AppLog.debug('player', '插件子源搜索失败: $e');
            }
          }
        } catch (e) {
          AppLog.debug('player', '插件搜索失败: $e');
        }
        return const [];
      }

      final searchResults = await Future.wait([
        for (final p in playable) searchOne(p),
      ]);

      final candidates = <(PluginSource, PluginSearchResult)>[];
      for (var i = 0; i < playable.length; i++) {
        for (final r in searchResults[i]) {
          if (PlayerNotifier.normSongText(r.name) != normTitle) continue;
          final ra = PlayerNotifier.normSongText(
            PlayerNotifier.firstArtistOf(r.singer),
          );
          if (ra.isEmpty ||
              normArtist.isEmpty ||
              !(ra.contains(normArtist) || normArtist.contains(ra))) {
            continue;
          }
          candidates.add((playable[i], r));
          break;
        }
        if (candidates.length >= 4) break;
      }

      final settings = stateRef.read(settingsProvider).valueOrNull;
      final preferred =
          sessionQualityOverride ??
          settings?.onlineDefaultQuality ??
          item.onlineQuality ??
          '320k';
      final fb = settings?.onlineQualityFallbackBehavior ?? 'lower';
      final qualityChain = PlayerNotifier.qualityCandidates(preferred, fb);

      for (final (plugin, r) in candidates) {
        final song = r.toJson();
        final isMf = plugin.format.usesMfSandbox;
        final cover = resolveSongCoverUrl(song) ?? r.img;
        final newItem = isMf
            ? QueueItem(
                path: 'plugin://${plugin.id}/${r.songmid}',
                title: r.name,
                artist: r.singer,
                album: r.albumName,
                durationMs: PlayerNotifier.intervalStrToMs(r.interval),
                coverUrl: cover,
                onlineSongJson: jsonEncode({
                  'pluginId': plugin.id,
                  'format': plugin.format.value,
                  'musicInfo': song,
                }),
                onlineQuality: preferred,
              )
            : QueueItem(
                path: 'lx://${r.source}/${r.songmid}',
                title: r.name,
                artist: r.singer,
                album: r.albumName,
                durationMs: PlayerNotifier.intervalStrToMs(r.interval),
                coverUrl: cover,
                onlineSongJson: jsonEncode({
                  'pluginId': plugin.id,
                  'format': plugin.format.value,
                  'source': r.source,
                  'musicInfo': song,
                }),
                onlineQuality: preferred,
                source: r.source,
                onlineInfoJson: jsonEncode(song),
              );

        ResolvedMediaUrl? url;
        try {
          if (isMf) {
            url = await pluginGetMediaUrl(
              engine,
              plugin,
              song,
              preferred: preferred,
              fallback: fb,
            ).timeout(const Duration(seconds: 10));
          } else {
            url = await _tryLxResolve(jsonEncode(song), qualityChain);
          }
        } catch (e) {
          AppLog.debug('player', '换源候选解析失败: $e');
        }
        if (url == null || !PlayerNotifier.isPlayableUrl(url.url)) continue;
        if (state.current?.path != item.path) return false;

        final idx = state.queueIndex;
        final queue = [...state.queue];
        if (idx >= 0 && idx < queue.length) queue[idx] = newItem;
        state = state.copyWith(
          queue: queue,
          current: newItem,
          isPlaying: false,
          resolving: true,
          position: 0,
          duration: newItem.durationMs / 1000.0,
          error: null,
        );
        syncToSystemMediaSession();
        try {
          state = state.copyWith(resolving: false);
          await startOnlineUrl(
            url.url,
            headers: url.headers,
            item: newItem,
            ekey: url.ekey,
            cek: url.cek,
          );
        } catch (_) {
          continue;
        }
        skipDepth = 0;
        state = state.copyWith(resolving: false, error: null);
        statsReporter.resetCounters();
        statsReporter.recordRecentPlay(newItem);
        statsReporter.recordHistory(newItem);
        statsReporter.reportBehavior(newItem, 'play', 0);
        statsReporter.noteTrackStart();
        syncToSystemMediaSession();
        AppLog.info('autoswitch', '重搜换源命中: ${plugin.name}');
        final sk = onlineSourceKey(item);
        if (sk != null) {
          reSearchPluginForSource[sk] = plugin.id;
          if (reSearchPluginForSource.length > 32) {
            reSearchPluginForSource.remove(reSearchPluginForSource.keys.first);
          }
        }
        showPlaybackToast(tr('已切换到 {source} 音源', {'source': plugin.name}));
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> autoSwitchSource(QueueItem item, {bool force = false}) async {
    final settings = stateRef.read(settingsProvider).valueOrNull;
    final now = DateTime.now();
    if (lastAutoSwitchAt != null &&
        lastAutoSwitchPath == item.path &&
        now.difference(lastAutoSwitchAt!) < const Duration(milliseconds: 800)) {
      return false;
    }
    lastAutoSwitchAt = now;
    lastAutoSwitchPath = item.path;
    if ((settings?.onlineFailureBehavior ?? 'stop') != 'autoswitch' && !force) {
      return false;
    }

    final infoJson = item.onlineInfoJson ?? item.onlineSongJson;
    if (infoJson == null || infoJson.isEmpty) return false;
    var info = <String, dynamic>{};
    try {
      info = jsonMap(jsonDecode(infoJson)) ?? const <String, dynamic>{};
    } catch (_) {
      return false;
    }

    final key = '${item.title}|${item.artist}';
    if (switchCtxKey != key) {
      switchCtxKey = key;
      failedSources.clear();
      urlFailedPlugins.clear();
    }
    if (item.title.trim().isEmpty) return false;
    AppLog.info('autoswitch', '起播失败自动换源: ${item.title}');

    // 换源全程（兄弟插件/落雪候选解析各耗时数秒）用户可能已切歌：
    // 期望 current 随每次占位推进，失配即放弃，防止旧歌换源把新歌顶掉
    var expectPath = state.current?.path;
    if (await switchViaSiblingPlatform(item)) return true;

    final curSource = jsonNullableString(info['source']) ?? item.source;
    var curKey = (curSource == null || curSource.isEmpty) ? '' : curSource;
    if (curKey.isEmpty) {
      final mj = info['musicInfo'];
      var label = mj is Map<String, dynamic>
          ? (mj['platform'] ?? mj['source'])?.toString() ?? ''
          : '';
      if (label.isEmpty) {
        try {
          final sj = jsonMap(jsonDecode(item.onlineSongJson ?? ''));
          final sm = sj?['musicInfo'];
          if (sm is Map<String, dynamic>) {
            label = (sm['platform'] ?? sm['source'])?.toString() ?? '';
          }
          if (label.trim().isEmpty) {
            final pid = jsonNullableString(sj?['pluginId']);
            if (pid != null && pid.isNotEmpty) {
              final engine = await stateRef.read(pluginEngineProvider.future);
              label = await platformLabelFromPluginMeta(engine, pid);
              if (label.isNotEmpty) {
                AppLog.info('autoswitch', 'musicInfo 无平台标签，回退插件元数据: $label');
              }
            }
          }
        } catch (_) {
          // 解析失败按默认值处理
        }
      }
      curKey = lxSourceKeyForPlatform(label);
    }
    if (curKey.isEmpty) {
      AppLog.warn('autoswitch', '无法识别平台标签，放弃落雪换源: ${item.title}');
      return false;
    }
    failedSources.add(curKey);

    final fb = settings?.onlineQualityFallbackBehavior ?? 'lower';
    final preferred = settings?.onlineDefaultQuality ?? '320k';
    final prefSource = settings?.preferredOnlineSource ?? '';
    final sourceLabels = {for (final s in kOnlineSources) s.id: s.label};

    // 用户设置了首选换源音源：先定向只搜该平台（把其余平台全部传入
    // 失败清单，rust 侧按平台串行搜索时即只命中首选平台），无果再回
    // 落默认优先级 kw > tx > wy > kg > mg
    var preferredProbe =
        prefSource.isNotEmpty &&
        prefSource != curKey &&
        kOnlineSources.any((s) => s.id == prefSource);

    // 占位歌可能已经写回 current，若所有候选都失败需要回滚到原歌，
    // 否则 UI 会停在「假已暂停」的占位歌上
    String? lastCandidatePath;
    while (true) {
      final wasPreferredProbe = preferredProbe;
      preferredProbe = false;
      final String rawJson;
      try {
        rawJson = await findAlternativeLxSource(
          songName: item.title,
          songArtist: item.artist,
          songDuration: item.durationMs / 1000.0,
          failedSourcesJson: jsonEncode(
            wasPreferredProbe
                ? [
                    for (final s in kOnlineSources)
                      if (s.id != prefSource) s.id,
                  ]
                : failedSources.toList(),
          ),
        );
      } catch (_) {
        if (wasPreferredProbe) continue;
        break;
      }
      if (rawJson.isEmpty || rawJson == 'null') {
        // 首选平台没搜到同名歌：回默认优先级继续，不整体放弃
        if (wasPreferredProbe) continue;
        break;
      }
      final Map<String, dynamic> raw;
      try {
        raw = jsonMap(jsonDecode(rawJson)) ?? const <String, dynamic>{};
      } catch (_) {
        break;
      }
      final newItem = OnlineTrack.fromJson(raw).toQueueItem();
      final srcId = newItem.source;
      final infoJson = newItem.onlineInfoJson;
      if (srcId == null ||
          srcId.isEmpty ||
          failedSources.contains(srcId) ||
          infoJson == null ||
          infoJson.isEmpty) {
        break;
      }
      final url = await _tryLxResolve(
        infoJson,
        PlayerNotifier.qualityCandidates(preferred, fb),
      );
      if (url == null) {
        AppLog.warn('autoswitch', '落雪换源候选解析失败: $srcId');
        failedSources.add(srcId);
        continue;
      }
      // 解析直链耗时数秒，期间用户可能已切歌：current 偏离期望即放弃，
      // 否则旧歌的换源会把新歌从播放器里顶掉
      if (state.current?.path != expectPath) return false;
      final idx = state.queueIndex;
      final queue = [...state.queue];
      if (idx >= 0 && idx < queue.length) queue[idx] = newItem;
      state = state.copyWith(
        queue: queue,
        current: newItem,
        isPlaying: false,
        resolving: true,
        position: 0,
        duration: newItem.durationMs / 1000.0,
        error: null,
      );
      expectPath = newItem.path;
      lastCandidatePath = newItem.path;
      syncToSystemMediaSession();
      try {
        state = state.copyWith(resolving: false);
        await startOnlineUrl(
          url.url,
          headers: url.headers,
          item: newItem,
          ekey: url.ekey,
          cek: url.cek,
        );
      } catch (_) {
        failedSources.add(srcId);
        continue;
      }
      skipDepth = 0;
      state = state.copyWith(resolving: false, error: null);
      statsReporter.resetCounters();
      statsReporter.recordRecentPlay(newItem);
      statsReporter.recordHistory(newItem);
      statsReporter.reportBehavior(newItem, 'play', 0);
      statsReporter.noteTrackStart();
      syncToSystemMediaSession();
      AppLog.info('autoswitch', '落雪换源命中: $srcId');
      showPlaybackToast(
        tr('已自动切换到 {source} 音源', {'source': sourceLabels[srcId] ?? srcId}),
      );
      return true;
    }
    // 兄弟插件与落雪换源均无果：最后用「歌名+歌手」重搜全部可用插件，
    // 兜底「插件 A 挂掉、新装跨平台插件 B」的收藏/歌单场景
    // 所有候选都失败且 current 已被占位歌替换：先回滚到原歌，
    // 让后续的全量重搜兜底还有机会命中原歌
    if (lastCandidatePath != null && state.current?.path == lastCandidatePath) {
      state = state.copyWith(
        current: item,
        isPlaying: false,
        resolving: false,
        error: null,
      );
      syncToSystemMediaSession();
    }
    if (await reSearchOnlineSource(item)) return true;
    return false;
  }
}
