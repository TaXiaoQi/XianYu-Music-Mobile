import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../core/saf_channel.dart';
import '../core/cover_proxy.dart';
import '../remote/remote_library_service.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'player_provider.dart';

extension PlayerNotifierSession on PlayerNotifier {
  /// 媒体会话内容签名：元数据没变就绝不下发。
  /// 管线轮询（250ms）曾把本方法当心跳用，每轮全量 setMediaItem +
  /// syncQueue（整队列 JSON）+ setState + startContinuousTask 全跑在
  /// 平台主线程，hilog 实测 AVSession napi 失败风暴（每轮 4 条错误日志），
  /// 鸿蒙上主线程 100% 满转、整机 UI 巨慢。seek 用 [force] 位置校准。
  String? _mediaSessionSignature() {
    final cur = state.current;
    if (cur == null) return null;
    final fav = stateRef.read(favoritesProvider).contains(cur.path);
    return '${cur.path}|${cur.coverPath}|${cur.coverUrl}'
        '|${state.duration}|${state.isPlaying}|${state.queueIndex}'
        '|${state.playMode}|${state.queue.length}|$fav';
  }

  void syncToSystemMediaSession({bool force = false}) {
    final sig = _mediaSessionSignature();
    if (sig == null) return;
    // 先确认 handler 已就绪再认领签名：冷启动首播时 AudioService.init 可能
    // 晚于首帧完成，提前认领会令该签名永久短路、通知栏/车机拿不到媒体卡。
    final handler = stateRef.read(playerRuntimeProvider).audioHandler;
    if (handler == null) return;
    if (!force && sig == mediaSessionSig) return;
    mediaSessionSig = sig;
    final playback = state;
    final token = ++mediaSyncToken;
    unawaited(
      guardFuture(
        _syncToSystemMediaSessionNow(playback, token, handler),
        tag: 'lib/src/player/player_provider.session.dart:45',
      ),
    );
  }

  Future<void> _syncToSystemMediaSessionNow(
    PlaybackState playback,
    int token,
    XianYuAudioHandler handler,
  ) async {
    final cur = playback.current;
    if (cur == null) return;
    var item = cur;
    if (!cur.isOnline && cur.coverUrl?.isNotEmpty != true) {
      final hd = coverMaterializer.hdCoverCache[cur.path];
      if (hd != null && hd.isNotEmpty && await File(hd).exists()) {
        item = cur.copyWith(coverPath: hd);
      } else {
        final cp = cur.coverPath;
        final coverPathLive =
            cp != null &&
            cp.isNotEmpty &&
            !cp.startsWith('http') &&
            await File(cp).exists();
        if (!coverPathLive) {
          final cached = coverMaterializer.notifCoverCache[cur.path];
          if (cached != null && cached.isNotEmpty) {
            item = cur.copyWith(coverPath: cached);
          }
        }
        unawaited(
          guardFuture(
            _materializeLocalHdCover(cur),
            tag: 'lib/src/player/player_provider.session.dart:78',
          ),
        );
      }
    }
    if (token != mediaSyncToken) return;
    await handler.syncMediaItem(item, playback.duration);
    if (token != mediaSyncToken) return;
    if (playback.queue.isNotEmpty) {
      await handler.syncQueue(
        playback.queue,
        coverMaterializer.notifCoverCache,
      );
      if (token != mediaSyncToken) return;
    }
    handler.syncPlaybackState(
      isPlaying: playback.isPlaying,
      positionSecs: playback.position,
      durationSecs: playback.duration,
      isFavorite: stateRef.read(favoritesProvider).contains(cur.path),
      playMode: playback.playMode,
      queueIndex: playback.queueIndex,
    );
  }

  Future<void> resolveNotificationCover(QueueItem item) async {
    if (item.isOnline) return;
    if (item.coverUrl?.isNotEmpty == true) return;
    final cp = item.coverPath;
    if (cp != null && cp.isNotEmpty && !cp.startsWith('http')) {
      if (await File(cp).exists()) return;
      AppLog.info('media_cover', 'coverPath 失效，走缩略图兜底: $cp');
    }
    final pending = coverMaterializer.notifCoverPending[item.path];
    if (pending != null) {
      await pending;
      return;
    }
    final fut = _resolveNotificationCoverInner(item);
    coverMaterializer.notifCoverPending[item.path] = fut;
    try {
      await fut;
    } finally {
      coverMaterializer.notifCoverPending.remove(item.path);
    }
  }

  /// 提取本地歌内嵌原图（getSongCover，带 Rust 侧缓存/负缓存/信号量），
  /// 完成后若仍是当前曲目则重推媒体会话，通知/锁屏展示高清封面。
  Future<void> _materializeLocalHdCover(QueueItem item) async {
    if (coverMaterializer.hdCoverPending.contains(item.path)) return;
    if (coverMaterializer.hdCoverCache.containsKey(item.path)) return;
    coverMaterializer.hdCoverPending.add(item.path);
    try {
      final dbPath = await stateRef.read(dbPathProvider.future);
      final cacheRoot = await stateRef.read(coverCacheRootProvider.future);
      final p = await getSongCover(
        dbPath: dbPath,
        cacheRoot: cacheRoot,
        path: item.path,
      );
      if (p.isEmpty) return;
      coverMaterializer.hdCoverCache[item.path] = p;
      if (state.current?.path == item.path) {
        syncToSystemMediaSession();
      }
    } catch (_) {
      // 提取失败保持缩略图占位，下次播放重新尝试。
    } finally {
      coverMaterializer.hdCoverPending.remove(item.path);
    }
  }

  List<QueueItem> peekUpcomingItems(int count) {
    final n = state.queue.length;
    if (n == 0 || count <= 0 || state.playMode == 1) return const [];
    if (state.playMode == 2) {
      if (shuffleFuture.isEmpty) return const [];
      final i = state.queue.indexWhere((q) => q.path == shuffleFuture.last);
      return i >= 0 ? [state.queue[i]] : const [];
    }
    final start = state.queueIndex < 0 ? 0 : state.queueIndex + 1;
    final take = count < n ? count : n;
    return List.generate(
      take,
      (k) => state.queue[(start + k) % n],
      growable: false,
    );
  }

  Future<String?> resolveLinkCoverPath(QueueItem item) async {
    if (item.isOnline || item.coverUrl?.isNotEmpty == true) return null;
    try {
      await resolveNotificationCover(item);
    } catch (_) {
      return null;
    }
    final p = coverMaterializer.notifCoverCache[item.path];
    if (p == null || p.isEmpty) return null;
    return await File(p).exists() ? p : null;
  }

  Future<String> _resolveNotificationCoverInner(QueueItem item) async {
    if (coverMaterializer.notifCoverCache.containsKey(item.path)) {
      return coverMaterializer.notifCoverCache[item.path] ?? '';
    }
    coverMaterializer.notifCoverCache[item.path] = '';
    try {
      final dbPath = await stateRef.read(dbPathProvider.future);
      final cacheRoot = await stateRef.read(coverCacheRootProvider.future);
      var p = await getSongCoverThumbnail(
        dbPath: dbPath,
        cacheRoot: cacheRoot,
        path: item.path,
      );
      if (p.isEmpty && SafChannel.isSafPath(item.path)) {
        final healed = await SafChannel.extractCoverToCache(
          item.path,
          cacheRoot,
        );
        if (healed.isNotEmpty) {
          p = await getSongCoverThumbnail(
            dbPath: dbPath,
            cacheRoot: cacheRoot,
            path: item.path,
          );
        }
      }
      coverMaterializer.notifCoverCache[item.path] = p;
      if (p.isNotEmpty && state.current?.path == item.path) {
        syncToSystemMediaSession();
      } else if (p.isEmpty) {
        AppLog.info('media_cover', '缩略图兜底为空: ${item.path}');
      }
      return p;
    } catch (e) {
      AppLog.info('media_cover', '缩略图兜底异常: $e');
      return '';
    }
  }

  void preloadQueueCovers() {
    final targets = <QueueItem>{};
    for (var k = 1; k <= 6 && state.queueIndex + k < state.queue.length; k++) {
      targets.add(state.queue[state.queueIndex + k]);
    }
    if (state.playMode == 2 && state.queue.length > 1) {
      for (var i = 0; i < 3; i++) {
        final idx = rand.nextInt(state.queue.length);
        if (idx != state.queueIndex) targets.add(state.queue[idx]);
      }
    }
    for (final item in targets) {
      if (!coverMaterializer.preloadedCovers.add(item.path)) continue;
      if (coverMaterializer.preloadedCovers.length > 64) {
        coverMaterializer.preloadedCovers.remove(
          coverMaterializer.preloadedCovers.first,
        );
      }
      Future(() => _preloadOneCover(item));
    }
  }

  Future<void> _preloadOneCover(QueueItem item) async {
    try {
      if (item.isOnline) {
        final url = item.coverUrl;
        final coverProxy = stateRef.read(coverProxyProvider);
        if (url != null && url.isNotEmpty && coverProxy.needsProxy(url)) {
          await coverProxy.fetch(url);
        }
        return;
      }
      if (item.coverUrl?.isNotEmpty == true) return;
      final dbPath = await stateRef.read(dbPathProvider.future);
      final cacheRoot = await stateRef.read(coverCacheRootProvider.future);
      await getSongCoverThumbnail(
        dbPath: dbPath,
        cacheRoot: cacheRoot,
        path: item.path,
      );
    } catch (e) {
      AppLog.debug('player', '封面预加载失败: $e');
    }
  }

  Future<void> restoreSession() async {
    try {
      String jsonStr = '';
      try {
        final dbPath = await stateRef.read(dbPathProvider.future);
        jsonStr = await loadPlaybackSession(dbPath: dbPath);
      } catch (e) {
        AppLog.warn('session', '读取数据库播放会话失败: $e');
      }

      if (jsonStr.isEmpty || jsonStr == 'null') {
        AppLog.info('session', 'restore skip: empty session');
        return;
      }

      final Map<String, dynamic> data =
          (jsonMap(jsonDecode(jsonStr)) ?? const <String, dynamic>{});
      final String curPath = jsonString(data['currentSongPath'], '');
      final List<dynamic> rawQueue = jsonList(data['playQueuePaths']);
      final Map<String, dynamic> rawMeta =
          jsonMap(data['queueSongMeta']) ?? const <String, dynamic>{};
      final int mode = jsonInt(data['playMode']);
      final double pos = jsonDouble(data['currentPositionSecs']);

      if (rawQueue.isEmpty || curPath.isEmpty) {
        AppLog.info(
          'session',
          'restore skip: queue=${rawQueue.length} curPath=$curPath',
        );
        return;
      }

      final List<QueueItem> queue = [];
      for (final p in rawQueue) {
        final pathStr = jsonString(p);
        final meta = jsonMap(rawMeta[pathStr]);
        if (meta != null) {
          queue.add(
            QueueItem(
              path: pathStr,
              title:
                  jsonNullableString(meta['title']) ?? _titleFromPath(pathStr),
              artist: jsonString(meta['artist'], ''),
              album: jsonString(meta['album'], ''),
              durationMs: (jsonInt(meta['durationMs'])),
              coverUrl: jsonNullableString(meta['coverUrl']),
              coverPath: jsonNullableString(meta['coverPath']),
              source: jsonNullableString(meta['source']),
              onlineSongJson: jsonNullableString(meta['onlineSongJson']),
              onlineQuality: jsonNullableString(meta['onlineQuality']),
              onlineInfoJson: jsonNullableString(meta['onlineInfoJson']),
              cloudInfoJson: jsonNullableString(meta['cloudInfoJson']),
              fromDailyRecommend: jsonBool(meta['fromDailyRecommend'], false),
            ),
          );
        } else {
          queue.add(
            QueueItem(
              path: pathStr,
              title: _titleFromPath(pathStr),
              artist: '',
              album: '',
            ),
          );
        }
      }

      final curIdx = queue.indexWhere((q) => q.path == curPath);
      final currentItem = curIdx >= 0 ? queue[curIdx] : queue.first;

      // 恒为暂停态恢复：持久化的 isPlaying 不可信（播放中每 5 秒防抖写 true，
      // 退出收尾写库与进程退出存在竞态、后台被杀不落盘暂停态），信任它会导致
      // 重启概率性自动出声。首次点播放经 _restoredLocalPending/_restoredOnlinePending
      // 从原进度续播。
      state = PlaybackState(
        queue: queue,
        queueIndex: curIdx >= 0 ? curIdx : 0,
        current: currentItem,
        isPlaying: false,
        position: pos,
        duration: currentItem.durationMs / 1000.0,
        playMode: mode,
        // 恢复上次实际播放音质，否则重启后徽标/音质菜单兜底成「HQ · 默认」，
        // 用户会误以为设置的最高音质没生效（2026-10-22 反馈：牡丹亭母带放
        // 着，徽标却显示 HQ，需手动重选才恢复显示）。
        currentQuality: jsonNullableString(data['currentQuality']),
      );

      if (!currentItem.isOnline && currentItem.coverUrl?.isNotEmpty != true) {
        try {
          await resolveNotificationCover(currentItem);
        } catch (e) {
          AppLog.debug('player', '恢复封面解析失败: $e');
        }
      }
      syncToSystemMediaSession();

      final vol = stateRef.read(settingsProvider).valueOrNull?.volume ?? 1.0;
      await player.setVolume(vol);

      if (!currentItem.isOnline) {
        if (currentItem.path.startsWith('cloud://')) {
          // 网盘曲目：直链需起播时经 _playCloud 现取，恢复阶段不能预载——
          // cloud:// 不是文件路径，喂给 DSP/ExoPlayer 只会「文件不存在」，
          // 还会白烧 60s DSP 冷却，污染紧随其后的真实起播（2026-10-17 实测）
          restoredLocalPending = pos;
        } else if (PlayerNotifier.isRemotePath(currentItem.path)) {
          final cached = await preloadRemote(currentItem);
          await updateRgGain(cached);
          await seek(pos);
          await player.setVolume(effectiveVolume());
        } else if (SafChannel.isSafPath(currentItem.path)) {
          restoredLocalPending = pos;
        } else {
          await updateRgGain(currentItem.path);
          final useExclusive =
              stateRef.read(settingsProvider).valueOrNull?.usbExclusiveOutput ??
              false;
          var restored = false;
          if (useExclusive) {
            restored = await tryStartExclusive(
              currentItem.path,
              startAtSecs: pos,
              isPlaying: false,
            );
          }
          if (!restored) {
            var path = currentItem.path;
            final isHttpSource =
                path.startsWith('http://') || path.startsWith('https://');
            if (PlayerNotifier.isTranscodePath(path) && !isHttpSource) {
              try {
                path = (await RemoteLibraryService(
                  stateRef,
                ).transcodeToWav(path)).path;
                await updateRgGain(path);
              } catch (e) {
                AppLog.warn('session', '转码预载失败: $e');
              }
            }
            if (!isHttpSource) {
              restored = await tryStartDspPipeline(
                path,
                startAtSecs: pos,
                isPlaying: false,
              );
            }
            if (!restored) {
              try {
                await setLocalSource(path);
                await seek(pos);
              } catch (e) {
                AppLog.warn('session', '本地曲目预加载失败: $e');
              }
              await player.setVolume(effectiveVolume());
            }
          }
        }
      } else {
        restoredOnlinePending = pos;
      }
      AppLog.info(
        'session',
        'restored queue=${queue.length} cur="${currentItem.title}" '
            'pos=${pos.toStringAsFixed(1)} '
            'dur=${state.duration.toStringAsFixed(1)} '
            'online=${currentItem.isOnline}',
      );
      // 「自动播放」：恢复完成后自动续播。经 toggle 走 pending 恢复链
      // （在线/SAF/网盘重载源，本地已预载直接 play），origin 归入自动
      // 续播类，与蓝牙自动续播互斥防双触发。
      if (state.current != null) {
        try {
          final s = await stateRef.read(settingsProvider.future);
          if (s.autoPlayOnLaunch) {
            unawaited(
              guardFuture(
                toggle(origin: 'autoPlayOnLaunch'),
                tag: 'lib/src/player/player_provider.session.dart:442',
              ),
            );
          }
        } catch (e) {
          AppLog.warn('session', '自动播放触发失败: $e');
        }
      }
    } catch (e) {
      AppLog.warn('session', '恢复播放会话异常: $e');
    }
  }

  String _titleFromPath(String p) {
    final name = p.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  void persistPositionDebounced() {
    final current = state.current;
    if (current == null) return;
    final now = DateTime.now();
    if (now.difference(lastPosPersist).inSeconds < 5) return;
    lastPosPersist = now;
    final pos = state.position;
    final isPlaying = state.isPlaying;
    Future(() async {
      try {
        final dbPath = await stateRef.read(dbPathProvider.future);
        await updatePlaybackPosition(
          dbPath: dbPath,
          positionSecs: pos,
          isPlaying: isPlaying,
        );
      } catch (e) {
        AppLog.warn('session', 'position save failed: $e');
      }
    });
  }

  Future<void> ensureNotificationPermission({bool userInitiated = true}) async {
    if (!userInitiated || notifPermissionAsked) return;
    notifPermissionAsked = true;
    if (!Platform.isAndroid) return;
    try {
      final status = await Permission.notification.status;
      if (status.isGranted ||
          status.isPermanentlyDenied ||
          status.isRestricted) {
        return;
      }
      // 自动请求最多 2 次（跨冷启动持久化），避免用户拒绝后每次点播都弹窗。
      const key = 'notif_permission_auto_requests';
      final prefs = await SharedPreferences.getInstance();
      final count = prefs.getInt(key) ?? 0;
      if (count >= 2) return;
      await prefs.setInt(key, count + 1);
      await Permission.notification.request();
    } catch (e) {
      AppLog.warn('player', '通知权限检查失败: $e');
    }
  }

  Future<void> persistSession() async {
    try {
      final dbPath = await stateRef.read(dbPathProvider.future);
      final settings = stateRef.read(settingsProvider).valueOrNull;
      final item = state.current;
      if (item == null || state.queue.isEmpty) {
        await savePlaybackSession(
          dbPath: dbPath,
          sessionJson: jsonEncode({
            'currentSongPath': '',
            'playQueuePaths': <String>[],
            'sourceSongPaths': <String>[],
            'playMode': 0,
            'volume': (settings?.volume ?? 1.0) * 100.0,
            'currentPositionSecs': 0.0,
            'isPlaying': false,
            'sessionQualityOverride': null,
            'currentQuality': null,
            'queueSongMeta': <String, dynamic>{},
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          }),
        );
        return;
      }

      final Map<String, dynamic> queueSongMeta = {};
      for (final q in state.queue) {
        queueSongMeta[q.path] = {
          'path': q.path,
          'title': q.title,
          'artist': q.artist,
          'album': q.album,
          'durationMs': q.durationMs,
          'coverUrl': q.coverUrl,
          'coverPath': q.coverPath,
          'source': q.source,
          'onlineSongJson': q.onlineSongJson,
          'onlineQuality': q.onlineQuality,
          'onlineInfoJson': q.onlineInfoJson,
          'cloudInfoJson': q.cloudInfoJson,
        };
      }

      final sessionJson = jsonEncode({
        'currentSongPath': item.path,
        'playQueuePaths': state.queue.map((q) => q.path).toList(),
        'sourceSongPaths': state.queue.map((q) => q.path).toList(),
        'playMode': state.playMode,
        'volume': (settings?.volume ?? 1.0) * 100.0,
        'currentPositionSecs': state.position,
        'isPlaying': state.isPlaying,
        'sessionQualityOverride': null,
        'currentQuality': state.currentQuality,
        'queueSongMeta': queueSongMeta,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
      await savePlaybackSession(dbPath: dbPath, sessionJson: sessionJson);
    } catch (e) {
      AppLog.warn('session', '播放会话保存失败: $e');
    }
  }
}
