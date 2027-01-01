import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../analytics/recommend_events.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import '../ui/app_toast.dart';
import '../core/navigation_keys.dart';
import 'cast_provider.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierSystem on PlayerNotifier {
  Future<void> toggleFavoriteFromSystem() async {
    final item = state.current;
    if (item == null) return;
    await stateRef.read(favoritesProvider.notifier).toggle(item);
    syncToSystemMediaSession();
  }

  Future<void> resumeFromSystem() async {
    if (state.isPlaying) return;
    await toggle();
  }

  Future<void> sleepFadeOutAndPause() async {
    if (sleepFadeBusy) return;
    sleepFadeBusy = true;
    try {
      // Keep the user's effective volume and all DSP/RG gains intact; only
      // multiply a temporary fade factor into _effectiveVolume().
      for (var step = 20; step >= 0; step--) {
        sleepFade = step / 20;
        await _applySleepFadeVolume();
        if (step != 0) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
      }
      await pauseFromSystem(origin: 'sleepTimer');
    } finally {
      sleepFade = 1.0;
      try {
        await _applySleepFadeVolume();
      } catch (e) {
        AppLog.warn('player', '音量恢复失败: $e');
      }
      sleepFadeBusy = false;
    }
  }

  /// 睡眠定时渐弱要作用到「当前真正在出声」的输出上：
  /// 管线/独占在播时 `_player.setVolume` 不会生效，需要显式下发到管线
  Future<void> _applySleepFadeVolume() async {
    final vol = effectiveVolume();
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: stateRef.read(volumeProvider) * mvSongGain * sleepFade,
        );
        return;
      } catch (e) {
        AppLog.warn('player', '睡眠定时音量下发失败: $e');
      }
    }
    await player.setVolume(vol);
  }

  /// 最近一次暂停的来源标签，供 MV 等外部逻辑判断是否为系统打断
  String get lastPauseOrigin => pauseOrigin;

  /// 打断压低/恢复音量：普通输出改 player 音量，USB/DSP 独占管线同步下发
  /// 音量（与 [_applySleepFadeVolume] 同口径），保证两条输出路径都生效。
  Future<void> applyInterruptionVolume(double factor) async {
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume:
              stateRef.read(volumeProvider) * mvSongGain * sleepFade * factor,
        );
        return;
      } catch (e) {
        AppLog.warn('player', '打断音量下发失败: $e');
      }
    }
    await player.setVolume(effectiveVolume() * factor);
  }

  /// 用户主动播放/暂停/切歌时清理打断残留标记，防止后续无关 !begin
  /// 把用户手动暂停的音乐自动唤醒。
  Future<void> clearInterruptionState() async {
    interruptedByInterruption = false;
    pendingInterruptionNotice = false;
    final wasDucked = duckedByInterruption;
    duckedByInterruption = false;
    volumeBeforeDuck = null;
    if (wasDucked) {
      try {
        await applyInterruptionVolume(1.0);
      } catch (e) {
        AppLog.warn('player', '清理打断音量失败: $e');
      }
    }
  }

  Future<void> pauseFromSystem({String origin = 'unknown'}) async {
    if (!state.isPlaying) return;
    pauseOrigin = origin;
    final st = StackTrace.current.toString().split('\n').take(3).join(' <- ');
    AppLog.warn('playgate', 'pauseFromSystem[$origin] $st');
    await toggle();
  }

  DateTime get lastUserPauseAt => lastPauseAt;

  Future<void> resumeAfterMvPause() async {
    AppLog.warn('playgate', 'resume after mv focus-fight pause');
    await player.play();
  }

  Future<void> pauseForInterruption({
    bool toast = true,
    String origin = 'audioInterruption',
    bool allowPendingNotice = true,
  }) async {
    if (stateRef.read(dlnaCastProvider).isCasting) return;
    // 走 _player.pause() 不经 toggle，必须在这里自己标注来源：日志里
    // 「player PAUSED origin=interruption」即可与其它暂停路径区分
    pauseOrigin = origin;
    AppLog.warn('playgate', 'interruption pause origin=$pauseOrigin');
    try {
      if (state.usbExclusive || state.dspActive) {
        await pauseUsbExclusive();
      } else {
        await player.pause();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption pause failed: $e');
    }
    state = state.copyWith(isPlaying: false);
    syncToSystemMediaSession();
    persistSession();
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      if (toast) showPlaybackToast(tr('音频输出被其他应用占用，已暂停'));
    } else if (toast && allowPendingNotice) {
      // 关闭/后台期间被抢占输出：toast 无处展示，记标记回前台补弹窗
      pendingInterruptionNotice = true;
    }
  }

  Future<void> resumeAfterInterruption() async {
    if (stateRef.read(dlnaCastProvider).isCasting) return;
    try {
      statsReporter.noteTrackStart();
      if (state.usbExclusive || state.dspActive) {
        // 永久性焦点丢失后原生侧已自动 abandon，恢复前必须重新申请
        if (!await ensurePipelineAudioFocus()) return;
        await resumeUsbExclusive();
      } else {
        await player.play();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption resume failed: $e');
      return;
    }
    state = state.copyWith(isPlaying: true);
    syncToSystemMediaSession();
    persistSession();
  }

  Future<void> toggle({String origin = 'unknown'}) async {
    if (PlayerNotifier.autoResumeOrigins.contains(origin)) {
      if (state.isPlaying || autoResuming) return;
      autoResuming = true;
      try {
        await _toggle(origin: origin);
      } finally {
        autoResuming = false;
      }
      return;
    }
    await _toggle(origin: origin);
  }

  Future<void> _toggle({String origin = 'unknown'}) async {
    if (state.current == null) return;
    if (!PlayerNotifier.autoResumeOrigins.contains(origin)) {
      await clearInterruptionState();
    }
    if (origin != 'unknown') pauseOrigin = origin;
    AppLog.info(
      'playgate',
      'toggle cur=${state.isPlaying ? "play->pause" : "pause->play"} '
          'origin=$pauseOrigin',
    );
    pauseOrigin = 'unknown';
    if (stateRef.read(dlnaCastProvider).isCasting) {
      final cast = stateRef.read(dlnaCastProvider.notifier);
      if (state.isPlaying) {
        statsReporter.flush(state);
        await cast.castPause();
        state = state.copyWith(isPlaying: false);
      } else {
        statsReporter.noteTrackStart();
        await cast.castResume();
        state = state.copyWith(isPlaying: true);
      }
      syncToSystemMediaSession();
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      if (state.isPlaying) {
        statsReporter.flush(state);
        lastPauseAt = DateTime.now();
        await pauseUsbExclusive();
        state = state.copyWith(isPlaying: false);
      } else {
        if (!await ensurePipelineAudioFocus()) return;
        statsReporter.noteTrackStart();
        await resumeUsbExclusive();
        state = state.copyWith(isPlaying: true);
      }
      syncToSystemMediaSession();
      persistSession();
      return;
    }
    if (state.isPlaying) {
      statsReporter.flush(state);
      lastPauseAt = DateTime.now();
      await player.pause();
    } else {
      statsReporter.noteTrackStart();
      final pendingPos = restoredOnlinePending;
      if (pendingPos != null) {
        restoredOnlinePending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          try {
            await playAt(idx, startAtSecs: pendingPos, skipOnFailure: false);
          } catch (e) {
            AppLog.warn('player', '恢复上次播放失败: $e');
          }
          persistSession();
          return;
        }
      }
      final pendingLocalPos = restoredLocalPending;
      if (pendingLocalPos != null) {
        restoredLocalPending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          await playAt(idx, startAtSecs: pendingLocalPos);
          persistSession();
          return;
        }
      }
      await player.play();
    }
    syncToSystemMediaSession();
    persistSession();
  }

  Future<void> seek(double secs) async {
    final st = StackTrace.current.toString().split('\n').take(4).join(' <- ');
    AppLog.info('play', '[seek] t=$secs $st');
    if (stateRef.read(dlnaCastProvider).isCasting) {
      await stateRef.read(dlnaCastProvider.notifier).castSeek(secs);
      state = state.copyWith(position: secs);
      syncToSystemMediaSession(force: true);
      return;
    }
    if (restoredOnlinePending != null) {
      restoredOnlinePending = secs;
      state = state.copyWith(position: secs);
      syncToSystemMediaSession(force: true);
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      await seekUsbExclusive(timeSecs: secs, isPlaying: state.isPlaying);
      exclusiveLastPos = secs;
      state = state.copyWith(position: secs);
      syncToSystemMediaSession(force: true);
      return;
    }
    await player.seek(Duration(milliseconds: (secs * 1000).round()));
    syncToSystemMediaSession(force: true);
  }

  Future<void> next() async {
    if (await playFromTempQueue()) return;
    final i = pickNextIndex();
    if (i >= 0) await playAt(i, manualNav: true);
  }

  Future<void> previous() async {
    if (state.position > 3) {
      await seek(0);
      return;
    }
    final n = state.queue.length;
    if (n == 0) return;
    if (state.playMode == 2) {
      final i = randomPrevIndex();
      // 后退不压 history 不清 future（future 已在 _randomPrevIndex 中记下
      // 返程），否则前进时无法原路返回
      if (i >= 0) await playAt(i, shuffleAdvance: false, manualNav: true);
      return;
    }
    final i = state.queueIndex <= 0 ? n - 1 : state.queueIndex - 1;
    await playAt(i, manualNav: true);
  }

  void showPlaybackToast(String message) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    showXianYuToastByOverlay(overlay, message);
  }

  /// 后台/关闭期间被其他应用占用输出的补弹窗：当时 toast 无处展示，回到
  /// 前台后询问是否继续播放，或跳转修改「被打断后自动恢复播放」开关。
  Future<void> showPendingInterruptionDialog() async {
    if (!pendingInterruptionNotice) return;
    pendingInterruptionNotice = false;
    if (state.current == null || state.isPlaying) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: Text(tr('播放被打断')),
        content: Text(
          tr('上次播放被其他应用占用音频输出，已暂停。是否继续播放？'),
          style: const TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dctx);
              GoRouter.of(ctx).push('/settings/playback');
            },
            child: Text(tr('修改开关')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dctx);
              unawaited(
                guardFuture(
                  resumeAfterInterruption(),
                  tag: 'lib/src/player/player_provider.system.dart:352',
                ),
              );
            },
            child: Text(tr('继续播放')),
          ),
        ],
      ),
    );
  }

  Future<void> onPlaybackError(Object e) async {
    if (playbackErrorHandling) return;
    final item = state.current;
    if (item == null) return;
    AppLog.error('play', '播放器错误 path=${item.path} error=$e');
    playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false);
      syncToSystemMediaSession();
      if (item.isOnline) {
        final behavior =
            stateRef
                .read(settingsProvider)
                .valueOrNull
                ?.onlineFailureBehavior ??
            'stop';
        final switched = await autoSwitchSource(item);
        if (switched) return;
        if (state.current?.path != item.path) return;
        if (behavior == 'skip') {
          markOnlineSourceFailed(item, error: e);
          skipDepth++;
          final next = pickNextIndex();
          if (next >= 0 && next != state.queueIndex) {
            await playAt(next);
            return;
          }
        }
        state = state.copyWith(
          error: tr('播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        showPlaybackToast(
          behavior == 'autoswitch'
              ? tr('在线播放失败，已自动换源无果，请重试或更换音源')
              : tr('在线播放失败：{e}', {'e': e.toString()}),
        );
        syncToSystemMediaSession();
      } else {
        if (state.current?.path != item.path) return;
        state = state.copyWith(
          error: tr('本地播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        syncToSystemMediaSession();
      }
    } finally {
      playbackErrorHandling = false;
    }
  }

  Future<void> _handleBrokenOnlineStream(QueueItem item) async {
    if (playbackErrorHandling) return;
    playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false, resolving: true);
      final behavior =
          stateRef.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
          'skip';
      final switched = await autoSwitchSource(item);
      if (switched) return;
      if (state.current?.path != item.path) return;
      if (behavior == 'skip') {
        markOnlineSourceFailed(item);
        skipDepth++;
        final next = pickNextIndex();
        if (next >= 0 && next != state.queueIndex) {
          await playAt(next);
          return;
        }
      }
      final msg = behavior == 'autoswitch'
          ? tr('在线音源已失效，未能自动换源')
          : tr('在线音源已失效');
      state = state.copyWith(error: msg, isPlaying: false, resolving: false);
      showPlaybackToast(msg);
      syncToSystemMediaSession();
    } finally {
      playbackErrorHandling = false;
    }
  }

  void checkStalledProgress() {
    if (state.usbExclusive || state.dspActive) return;
    if (!state.isPlaying ||
        playbackErrorHandling ||
        onTrackEndBusy ||
        state.resolving ||
        stateRef.read(dlnaCastProvider).isCasting) {
      _resetStallTracking();
      return;
    }
    final item = state.current;
    if (item == null) return;
    final pos = state.position;
    if (pos <= 0 || stallLastPos < 0 || (pos - stallLastPos).abs() >= 0.05) {
      stallLastPos = pos;
      stallTicks = 0;
    } else {
      stallTicks++;
    }
    final dur = state.duration;
    if (dur > 0 && pos >= dur - 0.3) {
      _resetStallTracking();
      AppLog.warn('play', '[stall] 进度到达末尾未收到 completed，兜底切歌 pos=$pos dur=$dur');
      unawaited(
        guardFuture(
          onTrackEnd(),
          tag: 'lib/src/player/player_provider.system.dart:471',
        ),
      );
      return;
    }
    final unknownDur = dur <= 0;
    final nearEnd = dur > 0 && pos >= dur - 3;
    final required = item.isOnline ? 12 : 4;
    if (stallTicks >= required && (unknownDur || nearEnd)) {
      _resetStallTracking();
      AppLog.warn(
        'play',
        '[stall] 进度停滞判定为播放结束 pos=$pos dur=$dur '
            'online=${item.isOnline} ticks=$required',
      );
      unawaited(
        guardFuture(
          onTrackEnd(),
          tag: 'lib/src/player/player_provider.system.dart:489',
        ),
      );
    }
  }

  void _resetStallTracking() {
    stallLastPos = -1;
    stallTicks = 0;
  }

  String? onlineSourceKey(QueueItem item) {
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json != null && json.isNotEmpty) {
      try {
        final m = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
        final pid = m['pluginId'];
        if (pid is String && pid.isNotEmpty) return 'plugin:$pid';
        final src = m['source'];
        if (src is String && src.isNotEmpty) return 'lx:$src';
      } catch (_) {
        // 解析失败按默认值处理
      }
    }
    final src = item.source;
    if (src != null && src.isNotEmpty) return 'lx:$src';
    return null;
  }

  void markOnlineSourceFailed(QueueItem item, {Object? error}) {
    final key = onlineSourceKey(item);
    if (key == null) return;
    final temporary =
        error != null &&
        PlayerNotifier.temporarySourceFailurePattern.hasMatch(error.toString());
    failedOnlineSources[key] = DateTime.now();
    if (temporary) {
      failedOnlineSourcesTemporary.add(key);
    } else {
      failedOnlineSourcesTemporary.remove(key);
    }
    if (failedOnlineSources.length > 32) {
      final evict = failedOnlineSources.keys.first;
      failedOnlineSources.remove(evict);
      failedOnlineSourcesTemporary.remove(evict);
    }
  }

  bool isOnlineSourceFailed(QueueItem item) {
    final key = onlineSourceKey(item);
    if (key == null) return false;
    final t = failedOnlineSources[key];
    if (t == null) return false;
    // 临时性故障 30 秒即过期（对齐插件熔断量级），持久性故障 600 秒
    final ttl = failedOnlineSourcesTemporary.contains(key)
        ? PlayerNotifier.onlineSourceTemporaryFailureTtl
        : PlayerNotifier.onlineSourcePersistentFailureTtl;
    if (DateTime.now().difference(t) > ttl) {
      failedOnlineSources.remove(key);
      failedOnlineSourcesTemporary.remove(key);
      return false;
    }
    return true;
  }

  Future<void> onTrackEnd() async {
    if (onTrackEndBusy) return;
    onTrackEndBusy = true;
    try {
      await _onTrackEndInner();
    } finally {
      onTrackEndBusy = false;
    }
  }

  Future<void> _onTrackEndInner() async {
    final ended = state.current;
    if (ended != null &&
        ended.isOnline &&
        !playbackErrorHandling &&
        skipDepth < state.queue.length) {
      final declaredMs = ended.durationMs;
      final actualMs = state.duration * 1000.0;
      if (declaredMs >= 30000 &&
          actualMs > 0 &&
          actualMs < declaredMs * 0.5 &&
          actualMs < 15000) {
        AppLog.warn(
          'play',
          '[onTrackEnd] 在线流异常完成 '
              'declared=${declaredMs}ms actual=${actualMs}ms path=${ended.path}',
        );
        await _handleBrokenOnlineStream(ended);
        return;
      }
    }
    if (ended != null) {
      statsReporter.reportBehavior(ended, 'complete', 0);
      final auth = stateRef.read(authProvider.notifier);
      final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
      trackRecommendPlaybackFinish(
        auth.requestAction,
        uid,
        path: ended.path,
        positionSecs: state.position,
        durationSecs: state.duration,
      );
    }
    statsReporter.flush(state);
    if (state.playMode == 1) {
      await seek(0);
      await player.play();
      statsReporter.noteTrackStart();
      if (ended != null) {
        final auth = stateRef.read(authProvider.notifier);
        final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
        trackRecommendPlaybackStart(
          auth.requestAction,
          uid,
          path: ended.path,
          title: ended.title,
          artist: ended.artist,
        );
      }
      return;
    }
    if (await playFromTempQueue()) return;
    final next = pickNextIndex();
    if (next < 0) {
      // 队列播完自动停：不经 toggle，自行标注来源
      pauseOrigin = 'queueEnded';
      await player.pause();
      if (state.current != null) await seek(0);
      return;
    }
    await playAt(next);
  }
}
