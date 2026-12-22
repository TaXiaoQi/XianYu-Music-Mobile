import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../core/saf_channel.dart';
import '../remote/remote_library_service.dart';
import '../core/media_url.dart';
import 'cast_provider.dart';
import '../core/online_quality_probe.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierCast on PlayerNotifier {
  // ---------------- DLNA 投屏支持 ----------------

  Future<void> pauseLocalEngine() async {
    statsReporter.flush(state);
    // 不经 toggle，需自行标注来源，否则日志只显示 origin=unknown
    pauseOrigin = 'castLocalEngine';
    try {
      await stopExclusive();
    } catch (e) {
      AppLog.warn('player', '停止独占失败: $e');
    }
    try {
      await player.pause();
    } catch (e) {
      AppLog.warn('player', '暂停播放器失败: $e');
    }
    state = state.copyWith(isPlaying: false);
    syncToSystemMediaSession();
  }

  void syncCastPosition(double pos, double dur, bool playing) {
    if (state.current == null) return;
    state = state.copyWith(
      position: pos < 0 ? 0 : pos,
      duration: dur > 0.5 ? dur : null,
      isPlaying: playing,
    );
  }

  Future<void> playExternalUri({
    required String uri,
    required String title,
    String artist = '',
    String album = '',
    int durationMs = 0,
    String coverUrl = '',
    String lyricUrl = '',
  }) async {
    await stopExclusive();
    playEpoch++;
    statsReporter.flush(state);
    statsReporter.resetCounters();
    restoredOnlinePending = null;
    restoredLocalPending = null;
    if (activeProbeKey != null) {
      onlineQualityProbeRegistry.invalidate(activeProbeKey!);
      activeProbeKey = null;
    }
    final item = QueueItem(
      path: uri,
      title: title.isEmpty ? tr('DLNA 投放') : title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      coverUrl: coverUrl.isEmpty ? null : coverUrl,
      lyricUrl: lyricUrl.isEmpty ? null : lyricUrl,
    );
    state = state.copyWith(
      queue: [item],
      queueIndex: 0,
      current: item,
      isPlaying: false,
      position: 0,
      duration: durationMs / 1000.0,
      resolving: false,
      error: null,
    );
    syncToSystemMediaSession();
    try {
      // 被投播放按 DLNA 语义强制原速：DSP 管线与 ExoPlayer 均不吃
      // 本机音效里的变速/变调设置，否则桌面端原速音频会被加速播放
      await startOnlineUrl(uri, item: item, castPlayback: true);
      state = state.copyWith(isPlaying: true);
      statsReporter.noteTrackStart();
      syncToSystemMediaSession();
    } catch (e) {
      state = state.copyWith(
        isPlaying: false,
        error: tr('播放失败：{e}', {'e': e.toString()}),
      );
      showPlaybackToast(tr('DLNA 投放播放失败'));
      syncToSystemMediaSession();
    }
  }

  Future<CastMediaResolution?> resolveForCast(QueueItem item) async {
    if (item.isOnline) {
      final json = item.onlineSongJson;
      if (json != null && json.isNotEmpty) {
        final songJson =
            (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
        final s0 = stateRef.read(settingsProvider).valueOrNull;
        final fb0 = s0?.onlineQualityFallbackBehavior ?? 'lower';
        final preferred =
            sessionQualityOverride ??
            s0?.onlineDefaultQuality ??
            item.onlineQuality ??
            '320k';
        final candidates = PlayerNotifier.qualityCandidates(preferred, fb0);
        final key = songProbeKey(songJson, item);
        final probe = onlineQualityProbeRegistry.ensure(
          key,
          buildResolveCallback(songJson, item),
        );
        activeProbeKey = key;
        final start = await probe
            .startBest(preferred, candidates)
            .timeout(const Duration(seconds: 45), onTimeout: () => null);
        if (start == null) return null;
        final clean = sanitizeMediaUrl(start.url);
        if (clean.isEmpty) return null;
        return CastMediaResolution(
          url: clean,
          headers:
              await withBilibiliStreamCookie(
                clean,
                normalizeMediaRequestHeaders(clean, start.headers),
                dataDir: stateRef.read(appDataDirProvider.future),
              ) ??
              const {},
          isRemote: true,
        );
      }
      final url = await resolveOnlineUrl(item);
      if (url == null) return null;
      final clean = sanitizeMediaUrl(url.url);
      if (clean.isEmpty) return null;
      return CastMediaResolution(
        url: clean,
        headers:
            await withBilibiliStreamCookie(
              clean,
              normalizeMediaRequestHeaders(clean, url.headers),
              dataDir: stateRef.read(appDataDirProvider.future),
            ) ??
            const {},
        isRemote: true,
      );
    }
    if (PlayerNotifier.isRemotePath(item.path)) {
      final plan = await RemoteLibraryService(
        stateRef,
      ).playbackSource(item.path);
      if (plan.isCached) {
        return CastMediaResolution(
          url: plan.cachedPath!,
          headers: const {},
          isRemote: false,
        );
      }
      if (plan.url.isEmpty) return null;
      return CastMediaResolution(
        url: plan.url,
        headers: plan.headers ?? const {},
        isRemote: true,
      );
    }
    var target = item.path;
    if (SafChannel.isSafPath(target)) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        target,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    if (!await File(target).exists()) return null;
    return CastMediaResolution(url: target, headers: const {}, isRemote: false);
  }

  Future<void> castFollowPlay(
    QueueItem item,
    int epoch, {
    double startAtSecs = 0,
  }) async {
    state = state.copyWith(resolving: item.isOnline);
    final media = await resolveForCast(item);
    if (epoch != playEpoch) return;
    if (media == null) throw StateError(tr('无法获取播放链接'));
    try {
      await player.stop();
    } catch (e) {
      AppLog.warn('player', '播放器停止失败: $e');
    }
    await stateRef
        .read(dlnaCastProvider.notifier)
        .castMedia(
          title: item.title,
          artist: item.artist,
          album: item.album,
          url: media.url,
          isRemote: media.isRemote,
          headers: media.headers,
          durationMs: item.durationMs,
          coverUrl: item.coverUrl,
          startAtSecs: startAtSecs,
        );
    if (epoch != playEpoch) return;
    state = state.copyWith(isPlaying: true, resolving: false);
  }
}

class CastMediaResolution {
  final String url;
  final Map<String, String> headers;

  final bool isRemote;
  const CastMediaResolution({
    required this.url,
    required this.headers,
    required this.isRemote,
  });
}
