import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../analytics/recommend_events.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../download/download_provider.dart';
import '../core/saf_channel.dart';
import '../plugin/plugin_engine.dart';
import '../remote/remote_library_service.dart';
import 'cast_provider.dart';
import '../core/online_quality_probe.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierPlayback on PlayerNotifier {
  /// 正在播的在线歌/网盘歌刚下载完成：保进度换本地源。
  /// 走 _playAt 重分派（会命中本地优先总闸）；暂停中切源后维持暂停。
  Future<void> switchCurrentToLocalAfterDownload() async {
    final cur = state.current;
    if (cur == null) return;
    if (!cur.isOnline && !cur.path.startsWith('cloud://')) return;
    final local = await stateRef
        .read(downloadProvider.notifier)
        .localFileFor(cur.path);
    if (local == null) return;
    final pos = state.position;
    final playing = state.isPlaying;
    final idx = state.queueIndex;
    AppLog.info(
      'play',
      '[download-switch] ${cur.title} 下载完成，切本地源 $local @${pos.toStringAsFixed(1)}s',
    );
    if (idx < 0 || idx >= state.queue.length) return;
    await playAt(idx, startAtSecs: pos, continueStatsSession: true);
    if (!playing && state.isPlaying) {
      try {
        // 这只是「下载完成后保进度切本地源」，不是音频被打断；
        // 走 pauseFromSystem 避免误报“音频输出被其他应用占用”
        await pauseFromSystem(origin: 'downloadSwitch');
      } catch (e) {
        AppLog.warn('player', '切本地源后暂停失败: $e');
      }
    }
  }

  Future<void> playAt(
    int index, {
    double startAtSecs = 0,
    bool continueStatsSession = false,
    bool skipOnFailure = true,
    bool shuffleAdvance = true,
    // 手动切歌（下一首/上一首按钮与媒体会话）标记：失败时无论
    // onlineFailureBehavior 为何都自动跳下一首——用户明确表达了
    // 「切过去」的意图，失败死在原地（+DNS 故障下分钟级静默解析）
    // 即反馈的「切歌卡住」。
    bool manualNav = false,
    // 用户点播标记（点歌/播放全部/队列点歌）：跳过「已失败音源」快速
    // 拦截，真实尝试播放。失败标记只代表「当时的源」失败过（可能只是
    // 一次秒级熔断），用户明确点了这首歌就不该被静默跳到别的歌
    // ——beta7 反馈的「明明点的是这个歌，却跳到另一首歌」。
    bool userPicked = false,
  }) async {
    if (index < 0 || index >= state.queue.length) return;
    // 「同时播放」切换后的首次起播：播放器的会话激活行为构造期固定，
    // 模式不匹配先重建（源随后全量重载，用户无感）
    if (playerBuiltSimultaneous != simultaneousPlaybackActive) {
      await rebuildPlayer('simultaneous-playback-apply');
    }
    playEpoch++;
    final epoch = playEpoch;
    final previousItem = state.current;
    final wasPlaying = state.isPlaying;
    replayAnchorSecs = (continueStatsSession && startAtSecs > 0)
        ? startAtSecs
        : null;

    AppLog.info('play', '_playAt index=$index path=${state.queue[index].path}');
    // 用户主动点播/切歌开始新一次起播：清掉打断残留标记，避免后续无关打断
    // !begin 把用户手动暂停误自动续播；自动连播不清标记也不弹权限请求。
    if (userPicked || manualNav) {
      await clearInterruptionState();
    }
    unawaited(
      guardFuture(
        ensureNotificationPermission(userInitiated: userPicked || manualNav),
        tag: 'lib/src/player/player_provider.playback.dart:89',
      ),
    );
    statsReporter.flush(state);
    if (!continueStatsSession) {
      statsReporter.resetCounters();
    }

    restoredOnlinePending = null;
    restoredLocalPending = null;
    var item = state.queue[index];
    // 本地优先总闸（对齐桌面端下载联运）：在线歌/网盘歌已下载且本地文件
    // 仍在 → 直接换本地源，不再走在线/直链解析；未下载的歌零磁盘 IO。
    // 队列里的播链不动，本地文件被清理后自然回退在线。
    // 在线歌精确播链键未命中时再走跨源模糊匹配（同一首歌其他源的本地文件）；
    // 网盘歌无可靠时长只做精确匹配，避免网盘版本被同名在线版本顶替。
    if (item.isOnline || item.path.startsWith('cloud://')) {
      final dl = stateRef.read(downloadProvider.notifier);
      var local = await dl.localFileFor(item.path);
      if (item.isOnline) {
        local ??= await dl.localFileFuzzyFor(
          title: item.title,
          artist: item.artist,
          durationMs: item.durationMs,
          excludeSongPath: item.path,
        );
      }
      if (local != null && local != item.path) {
        AppLog.info('play', '[local-first] ${item.title} -> $local');
        item = item.withLocalFile(local);
      }
    }
    if (item.isOnline &&
        !userPicked &&
        skipDepth < state.queue.length &&
        isOnlineSourceFailed(item)) {
      // 「自动换源」模式下失败标记不拦截：标记只代表「当时的源」失败过，
      // 插件更新/换装后必须重新尝试解析与换源，否则整源歌曲被盲目跳过，
      // 自动换源永远没有出场机会
      final failBehavior =
          stateRef.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
          'stop';
      if (failBehavior != 'autoswitch') {
        AppLog.info('play', '[playAt] 快速跳过已失败音源歌曲 path=${item.path}');
        skipDepth++;
        final next = pickNextIndex();
        if (next >= 0 && next != index) {
          await playAt(next, manualNav: manualNav);
          return;
        }
        skipDepth = 0;
        state = state.copyWith(
          queueIndex: index,
          current: item,
          isPlaying: false,
          resolving: false,
          error: tr('该音源的歌曲在当前设备上无法播放，请更换音源或重新搜索添加'),
        );
        syncToSystemMediaSession();
        showPlaybackToast(tr('该音源的歌曲均无法播放，已停止'));
        replayAnchorSecs = null;
        return;
      }
      AppLog.info('play', '[playAt] 自动换源模式重试已失败音源歌曲 path=${item.path}');
    }
    final prev = state.current;
    // 随机模式换歌记账（对齐桌面端 handleBeforePlay）：离开的歌入本轮已播
    // 集合与 history，进入的歌记已播并从待播序列剔除。后退（随机上一首）
    // 不压 history 不清 future，前进时才可原路返回。
    if (state.playMode == 2 && prev != null && prev.path != item.path) {
      shuffleCyclePlayed.add(prev.path);
      shuffleCyclePlayed.add(item.path);
      removeFromShuffleRemaining(item.path);
      if (shuffleAdvance) {
        pushBounded(shuffleHistory, prev.path);
        shuffleFuture.clear();
      }
    }
    if (activeProbeKey != null && (prev == null || prev.path != item.path)) {
      onlineQualityProbeRegistry.invalidate(activeProbeKey!);
      activeProbeKey = null;
    }
    if (!item.isOnline && item.coverUrl?.isNotEmpty != true) {
      try {
        await resolveNotificationCover(item);
      } catch (e) {
        AppLog.debug('player', '通知封面解析失败: $e');
      }
      if (epoch != playEpoch) return;
    }
    if (!continueStatsSession &&
        previousItem != null &&
        previousItem.path != item.path) {
      final auth = stateRef.read(authProvider.notifier);
      final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
      trackRecommendPlaybackSkip(
        auth.requestAction,
        uid,
        path: previousItem.path,
        positionSecs: state.position,
      );
    }
    final sameSongReplay = continueStatsSession;
    state = state.copyWith(
      queueIndex: index,
      current: item,
      isPlaying: sameSongReplay ? state.isPlaying : false,
      position: sameSongReplay && startAtSecs > 0 ? startAtSecs : 0,
      duration: item.durationMs > 0
          ? item.durationMs / 1000.0
          : (sameSongReplay ? null : 0),
      resolving: item.isOnline,
      error: null,
    );
    syncToSystemMediaSession();
    precacheNextCover();
    try {
      if (stateRef.read(dlnaCastProvider).isCasting) {
        await stopExclusive();
        if (epoch != playEpoch) return;
        await castFollowPlay(item, epoch, startAtSecs: startAtSecs);
        if (epoch != playEpoch) return;
      } else if (item.isOnline) {
        await stopExclusive();
        if (epoch != playEpoch) return;
        if (sameSongReplay && startAtSecs > 0) {
          replayAnchorSecs = startAtSecs;
        }
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != playEpoch) return;
        await _playOnline(
          item,
          startAtSecs: startAtSecs,
          startPlayback: !continueStatsSession || wasPlaying,
        );
        if (epoch != playEpoch) return;
      } else if (item.path.startsWith('cloud://')) {
        // 网盘曲目：解析直链后复用在线 URL 管线（代理/DSP/ExoPlayer 全复用）
        await stopExclusive();
        if (epoch != playEpoch) return;
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != playEpoch) return;
        state = state.copyWith(resolving: true);
        await playCloud(
          item,
          startAtSecs: startAtSecs,
          startPlayback: !continueStatsSession || wasPlaying,
        );
        if (epoch != playEpoch) return;
      } else if (PlayerNotifier.isRemotePath(item.path)) {
        await stopExclusive();
        if (epoch != playEpoch) return;
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != playEpoch) return;
        rgGain = 1.0;
        await playRemote(item);
        if (epoch != playEpoch) return;
      } else {
        var target = item.path;
        if (target.startsWith('http://') || target.startsWith('https://')) {
          await stopExclusive();
          if (epoch != playEpoch) return;
          try {
            await player.stop();
          } catch (e) {
            AppLog.warn('player', '播放器停止失败: $e');
          }
          await startOnlineUrl(target, item: item, startAtSecs: startAtSecs);
        } else if (SafChannel.isSafPath(target)) {
          final tmp = await getTemporaryDirectory();
          target = await SafChannel.ensureLocalPlaybackCopy(
            target,
            p.join(tmp.path, 'saf_playback'),
          );
        }
        await updateRgGain(target);
        final s = stateRef.read(settingsProvider).valueOrNull;
        final isDsd = PlayerNotifier.isDsdPath(target);
        final exclusiveCapable =
            !PlayerNotifier.isTranscodePath(target) ||
            PlayerNotifier.isNativeExclusiveFormat(target);
        final useExclusive =
            exclusiveCapable &&
            ((s?.usbExclusiveOutput ?? false) ||
                (isDsd && (s?.dsdNativePassthrough ?? false)));
        var started = false;
        if (useExclusive) {
          await stopExclusive();
          if (epoch != playEpoch) return;
          started = await tryStartExclusive(
            target,
            startAtSecs: startAtSecs,
            isPlaying: true,
          );
          if (epoch != playEpoch) {
            await stopExclusive();
            return;
          }
        }
        if (!started) {
          await stopExclusive();
          if (epoch != playEpoch) return;
          try {
            await player.stop();
          } catch (e) {
            AppLog.warn('player', '播放器停止失败: $e');
          }
          if (PlayerNotifier.isTranscodePath(target)) {
            final result = await RemoteLibraryService(
              stateRef,
            ).transcodeToWav(target);
            target = result.path;
            await updateRgGain(target);
          }
          started = await tryStartDspPipeline(
            target,
            startAtSecs: startAtSecs,
            isPlaying: true,
          );
          if (epoch != playEpoch) {
            await stopExclusive();
            return;
          }
        }
        if (!started) {
          await setLocalSource(target);
          if (startAtSecs > 0) {
            try {
              await seek(startAtSecs);
            } catch (e) {
              AppLog.warn('player', '恢复播放进度失败: $e');
            }
          }
          await player.setVolume(effectiveVolume());
          if (epoch != playEpoch) return;
          await player.play();
        }
      }
      skipDepth = 0;
      if (epoch != playEpoch) return;
      state = state.copyWith(resolving: false, error: null);
      if (!continueStatsSession) {
        statsReporter.reportBehavior(item, 'play', 0);
        statsReporter.recordRecentPlay(item);
        statsReporter.recordHistory(item);
        final auth = stateRef.read(authProvider.notifier);
        final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
        trackRecommendPlaybackStart(
          auth.requestAction,
          uid,
          path: item.path,
          title: item.title,
          artist: item.artist,
        );
      }
      statsReporter.noteTrackStart();
      replayAnchorSecs = null;
      syncToSystemMediaSession();
      unawaited(
        guardFuture(
          Future(() => preloadQueueCovers()),
          tag: 'lib/src/player/player_provider.playback.dart:362',
        ),
      );
    } catch (e) {
      if (epoch != playEpoch) {
        isShareLinkPlayback = false;
        return;
      }
      replayAnchorSecs = null;
      state = state.copyWith(isPlaying: false, resolving: false);
      try {
        await stopExclusive();
      } catch (err) {
        AppLog.warn('player', '退出独占输出失败: $err');
      }
      try {
        await player.stop();
      } catch (err) {
        AppLog.warn('player', '播放器停止失败: $err');
      }
      if (!skipOnFailure) {
        final msg = e is PluginEngineException
            ? e.message
            : tr('播放失败：{e}', {'e': e.toString()});
        state = state.copyWith(error: msg);
        syncToSystemMediaSession();
        rethrow;
      }
      if (item.isOnline &&
          !isShareLinkPlayback &&
          skipDepth < state.queue.length) {
        final recovered = await reSearchOnlineSource(item);
        if (recovered) {
          isShareLinkPlayback = false;
          return;
        }
      }
      if (item.isOnline && skipDepth < state.queue.length) {
        final allowSwitch = !isShareLinkPlayback
            ? true
            : (stateRef
                          .read(settingsProvider)
                          .valueOrNull
                          ?.sharePlaybackFailureBehavior ??
                      'pause') ==
                  'replace';
        if (allowSwitch) {
          final switched = await autoSwitchSource(
            item,
            force: isShareLinkPlayback,
          );
          if (switched) {
            isShareLinkPlayback = false;
            return;
          }
        }
      }
      if (item.isOnline && skipDepth < state.queue.length) {
        final behavior =
            stateRef
                .read(settingsProvider)
                .valueOrNull
                ?.onlineFailureBehavior ??
            'stop';
        if (behavior == 'skip' || manualNav) {
          markOnlineSourceFailed(item, error: e);
          skipDepth++;
          final next = pickNextIndex();
          if (next >= 0 && next != index) {
            if (manualNav && behavior != 'skip') {
              showPlaybackToast(tr('已跳过无法播放的歌曲'));
            }
            await playAt(next, manualNav: manualNav);
            return;
          }
        }
      }
      if (item.isOnline) {
        final msg = e is PluginEngineException
            ? e.message
            : tr('播放失败：{e}', {'e': e.toString()});
        state = state.copyWith(error: msg);
        showPlaybackToast(tr('在线播放失败：{e}', {'e': e.toString()}));
      } else {
        AppLog.error('play', '本地播放失败 path=${item.path} error=$e');
        state = state.copyWith(
          error: e is PluginEngineException
              ? e.message
              : tr('本地播放失败：{e}', {'e': e.toString()}),
        );
      }
      syncToSystemMediaSession();
    }
    isShareLinkPlayback = false;
    if (!item.isOnline) persistSession();
  }

  Future<void> _playOnline(
    QueueItem item, {
    double startAtSecs = 0,
    bool startPlayback = true,
  }) async {
    final json = item.onlineSongJson;
    AppLog.info(
      'play',
      '[playOnline] ${item.title} path=${item.path} '
          'onlineSongJson=${json?.isNotEmpty ?? false}',
    );
    if (json != null && json.isNotEmpty) {
      final songJson = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
      // 设置若仍在加载（冷启动首播），valueOrNull 为 null 会静默回退到
      // 快照/320k，导致「默认音质=母带」首播却落在 HQ——先等设置就绪
      AppSettings? s0;
      try {
        s0 = await stateRef.read(settingsProvider.future);
      } catch (e) {
        AppLog.warn('play', '设置读取失败，回退缓存值: $e');
        s0 = stateRef.read(settingsProvider).valueOrNull;
      }
      final fb0 = s0?.onlineQualityFallbackBehavior ?? 'lower';
      final preferred =
          sessionQualityOverride ??
          s0?.onlineDefaultQuality ??
          item.onlineQuality ??
          '320k';
      final candidates = PlayerNotifier.qualityCandidates(preferred, fb0);
      AppLog.info(
        'play',
        '[playOnline] pluginId=${songJson['pluginId']} '
            'source=${songJson['source']} format=${songJson['format']} '
            'preferred=$preferred candidates=$candidates',
      );

      final key = songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        buildResolveCallback(songJson, item),
      );
      activeProbeKey = key;
      // 切歌中止（桌面端 qualitySharedProbe abort 同款）：废弃其它在途
      // 探针——快速连续切歌时不堆积无用的插件解析请求；当前探针与
      // done 缓存保留，预缓存目标随下次 schedule 重建
      onlineQualityProbeRegistry.abortOthers(key);

      final start = await probe
          .startBest(preferred, candidates)
          .timeout(const Duration(seconds: 45), onTimeout: () => null);
      AppLog.info(
        'play',
        '[playOnline] probe startBest result=${start == null ? 'NULL' : 'url=${start.url} q=${start.quality}'} '
            'available=${probe.availableQualities} probing=${probe.probing}',
      );
      if (start != null) {
        state = state.copyWith(resolving: false);
        try {
          await startOnlineUrl(
            start.url,
            headers: start.headers,
            item: item,
            ekey: start.ekey,
            cek: start.cek,
            startAtSecs: startAtSecs,
            isPlaying: startPlayback,
          );
          state = state.copyWith(currentQuality: start.quality);
          // 音质落盘：在线曲目无其他全量持久化触发点，不写则重启恢复后
          // 徽标/音质菜单拿不到上次实际音质（session 恢复依赖此字段）。
          unawaited(
            guardFuture(
              persistSession(),
              tag: 'lib/src/player/player_provider.playback.dart:532',
            ),
          );
        } on StartOnlineTimeoutException {
          final lowerChain = PlayerNotifier.lowerQualityChain(
            start.quality,
            candidates,
          );
          if (lowerChain.isEmpty) rethrow;
          AppLog.warn(
            'play',
            '[playOnline] 起播超时，降级音质重试 '
                'q=${start.quality} -> $lowerChain',
          );
          final retry = await probe
              .startBest(lowerChain.first, lowerChain)
              .timeout(const Duration(seconds: 45), onTimeout: () => null);
          if (retry == null) rethrow;
          AppLog.info(
            'play',
            '[playOnline] 降级重试 q=${retry.quality} url=${retry.url}',
          );
          await startOnlineUrl(
            retry.url,
            headers: retry.headers,
            item: item,
            ekey: retry.ekey,
            cek: retry.cek,
            startAtSecs: startAtSecs,
            isPlaying: startPlayback,
          );
          state = state.copyWith(currentQuality: retry.quality);
          unawaited(
            guardFuture(
              persistSession(),
              tag: 'lib/src/player/player_provider.playback.dart:567',
            ),
          );
        }
        refreshQualityMenuState(probe);
        unawaited(
          guardFuture(
            prewarmOnlineSizes(item),
            tag: 'lib/src/player/player_provider.playback.dart:575',
          ),
        );
        unawaited(
          guardFuture(
            maybeAutoUpgradeQuality(item, preferred, fb0),
            tag: 'lib/src/player/player_provider.playback.dart:581',
          ),
        );
        probeMvsAround(item);
        return;
      }
      final reason = probe.lastFailureReason;
      // PluginEngineException 的 toString 即 message 本体：toast 直接展示
      // 文案，不像 StateError 会带「Bad state: 」内部前缀
      throw PluginEngineException(
        reason == null ? tr('无法获取播放链接') : shortResolveReason(reason),
      );
    }
    final url = await resolveOnlineUrl(item);
    if (url == null) throw PluginEngineException(tr('无法获取播放链接'));
    final infoJson = item.onlineInfoJson;
    if (infoJson != null && infoJson.isNotEmpty) {
      try {
        final infoMap =
            (jsonMap(jsonDecode(infoJson)) ?? const <String, dynamic>{});
        final seedKey = songProbeKey(infoMap, item);
        onlineQualityProbeRegistry.seed(
          seedKey,
          url.quality ?? '320k',
          url.url,
          headers: url.headers,
          ekey: url.ekey,
          cek: url.cek,
        );
      } catch (_) {
        // 解析失败按默认值处理
      }
    }
    state = state.copyWith(resolving: false, currentQuality: url.quality);
    await startOnlineUrl(
      url.url,
      headers: url.headers,
      item: item,
      ekey: url.ekey,
      cek: url.cek,
      startAtSecs: startAtSecs,
      isPlaying: startPlayback,
    );
    unawaited(
      guardFuture(
        prewarmOnlineSizes(item),
        tag: 'lib/src/player/player_provider.playback.dart:627',
      ),
    );
    probeMvsAround(item);
  }
}
