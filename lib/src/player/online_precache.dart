import '../core/json_safe.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../lyrics/lyrics_repository.dart';
import '../core/cover_proxy.dart';
import 'audio_head_cache.dart';
import '../core/media_url.dart';
import '../core/online_quality_probe.dart';
import 'player_provider.dart';

const int _maxPrefetchSongs = 5;

const Duration _prefetchTtl = Duration(minutes: 10);

const Duration _perSongTimeout = Duration(seconds: 45);

int estimateHeadBytes(String quality) {
  switch (quality) {
    case 'mgg':
    case '128k':
      return 260_000;
    case '192k':
      return 380_000;
    case '320k':
      return 630_000;
    case 'flac':
      return 2_700_000;
    case 'flac24bit':
    case 'vinyl':
    case 'dolby':
    case 'dts':
    case 'atmos':
      return 3_300_000;
    case 'hires':
      return 4_600_000;
    case 'atmos_plus':
      return 4_400_000;
    case 'atmos_pro':
      return 5_000_000;
    case 'master':
      return 5_800_000;
    default:
      return 2_700_000;
  }
}

class OnlinePrecache {
  OnlinePrecache();

  final Map<String, DateTime> _recent = {};

  int _generation = 0;

  void schedule({
    required Ref ref,
    required PlayerNotifier notifier,
    required List<QueueItem> queue,
    required int queueIndex,
    required int playMode,
    required String? currentPath,
    required String preferred,
    required String fallback,
  }) {
    try {
      if (playMode == 1 || playMode == 2) return;
      if (currentPath == null || currentPath.isEmpty) return;
      if (queueIndex < 0 || queueIndex + 1 >= queue.length) return;

      final upcoming = queue
          .sublist(queueIndex + 1)
          .where((s) => s.isOnline)
          .take(_maxPrefetchSongs)
          .toList();
      if (upcoming.isEmpty) return;

      final gen = ++_generation;
      unawaited(
        guardFuture(
          _run(gen, ref, notifier, upcoming, preferred, fallback),
          tag: 'lib/src/player/online_precache.dart:83',
        ),
      );
    } catch (e) {
      AppLog.debug('player', '在线预缓存调度失败: $e');
    }
  }

  Future<void> _run(
    int gen,
    Ref ref,
    PlayerNotifier notifier,
    List<QueueItem> upcoming,
    String preferred,
    String fallback,
  ) async {
    final candidates = notifier.precacheCandidates(preferred, fallback);
    for (final item in upcoming) {
      if (gen != _generation) return;
      try {
        await _prefetchOne(
          gen,
          ref,
          notifier,
          item,
          candidates,
        ).timeout(_perSongTimeout, onTimeout: () {});
      } catch (e) {
        AppLog.debug('player', '预缓存单曲失败 ${item.path}: $e');
      }
    }
  }

  Future<void> _prefetchOne(
    int gen,
    Ref ref,
    PlayerNotifier notifier,
    QueueItem item,
    List<String> candidates,
  ) async {
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json == null || json.isEmpty) return;
    final Map<String, dynamic> songJson;
    try {
      songJson = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
    } catch (_) {
      return;
    }
    final key = notifier.precacheProbeKey(songJson, item);

    final now = DateTime.now();
    _recent.removeWhere((_, t) => now.difference(t) > _prefetchTtl);
    if (_recent.containsKey(key)) return;
    _recent[key] = now;

    final probe = notifier.precacheProbeEnsure(songJson, item, key);
    QualityProbeResult? resolved;
    for (final q in candidates) {
      if (gen != _generation) return;
      try {
        final r = await probe
            .probe(q)
            .timeout(const Duration(seconds: 12), onTimeout: () => null);
        if (r != null && r.url.isNotEmpty) {
          resolved = r;
          break;
        }
      } catch (e) {
        AppLog.debug('player', '预缓存音质探测失败: $e');
      }
    }
    if (resolved == null || resolved.url.isEmpty) return;

    try {
      await ref
          .read(lyricsRepositoryProvider)
          .fetchLyrics(item)
          .timeout(const Duration(seconds: 10), onTimeout: () => const []);
    } catch (e) {
      AppLog.debug('player', '歌词预取失败: $e');
    }

    final cover = item.coverUrl;
    if (cover != null && cover.isNotEmpty && !cover.startsWith('file:')) {
      unawaited(
        guardFuture(
          ref.read(coverProxyProvider).fetch(cover),
          tag: 'lib/src/player/online_precache.dart:170',
        ),
      );
    }

    final headers = await withBilibiliStreamCookie(
      resolved.url,
      normalizeMediaRequestHeaders(resolved.url, resolved.headers),
      dataDir: ref.read(appDataDirProvider.future),
    );
    await ref
        .read(audioHeadCacheProvider)
        .prefetch(
          url: resolved.url,
          headers: headers,
          maxBytes: estimateHeadBytes(resolved.quality),
        );
  }
}

final onlinePrecacheProvider = Provider<OnlinePrecache>(
  (ref) => OnlinePrecache(),
);
