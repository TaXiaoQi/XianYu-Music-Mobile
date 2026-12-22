import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_scan_cache_store.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_filename.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../cloud/cloud_registry.dart';
import '../cloud/cloud_scoped_query.dart';
import '../cloud/cloud_types.dart';
import '../core/application_logger.dart';
import '../core/app_http.dart';
import '../core/json_safe.dart';
import '../core/bounded_cache.dart';
import '../core/settings.dart';
import '../library/library_provider.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_dispatch.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../rust/api.dart';
import '../i18n/i18n.dart';
import 'recommend_events.dart';
part 'daily_recommend.model.dart';
part 'daily_recommend.engine.dart';
part 'daily_recommend.search.dart';
part 'daily_recommend.cache.dart';

final dailyRecommendProvider =
    AsyncNotifierProvider<DailyRecommendNotifier, DailyRecommendState>(
      DailyRecommendNotifier.new,
    );

class DailyRecommendNotifier extends AsyncNotifier<DailyRecommendState> {
  @override
  Future<DailyRecommendState> build() async {
    // 先等凭据恢复落定：恢复期 user 必为空，提前走未登录分支
    // 会把当天日推缓存清掉，表现为每次重启都重新生成
    await ref.read(authProvider.notifier).whenRestored;
    final auth = ref.watch(authProvider);
    final ciyuanxiId = auth.user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) {
      await clearDailyRecommendCache();
      return const DailyRecommendState(loggedIn: false);
    }

    final today = _localDateKey();
    final cached = await _loadCache();
    if (cached != null &&
        cached.ciyuanxiId == ciyuanxiId &&
        cached.date == today) {
      final items = _pickBatch(
        cached.candidates,
        cached.algorithm,
        cached.batch,
      );
      buildDailyRecommendMetas(items);
      unawaited(
        guardFuture(
          _backfillWyCovers(items),
          tag: 'lib/src/home/daily_recommend.dart:66',
        ),
      );
      return DailyRecommendState(
        items: items,
        algorithm: cached.algorithm,
        batch: cached.batch,
      );
    }

    // 本地库未加载时先读一次（轻量 DB 读），保证本地候选可用
    var localSongs = ref.read(libraryProvider).songs;
    if (localSongs.isEmpty) {
      try {
        await ref.read(libraryProvider.notifier).load();
        localSongs = ref.read(libraryProvider).songs;
      } catch (e) {
        AppLog.debug('app', 'daily_recommend 忽略异常: $e');
      }
    }

    // 登录即生成：插件/网盘/本地任一来源都能出候选（全部缺失时候选为空，
    // 由页面空态提示补充来源），不再把插件作为前置门槛
    final pluginSources = ref.watch(pluginManagerProvider).sources;

    final data = await ref.read(authProvider.notifier).requestAction(
      'get_daily_recommend',
      {'ciyuanxi_id': ciyuanxiId},
    );
    final algorithm = DailyRecommendAlgorithm.fromJson(data);
    final engine = await ref.read(pluginEngineProvider.future);
    final candidates = await _executeAlgorithm(
      algorithm,
      engine,
      pluginSources,
      localSongs,
      ref,
    );
    if (candidates.isNotEmpty) {
      await _saveCache(
        _DailyCache(
          ciyuanxiId: ciyuanxiId,
          date: today,
          batch: 0,
          algorithm: algorithm,
          candidates: candidates,
        ),
      );
    }
    final items = _pickBatch(candidates, algorithm, 0);
    buildDailyRecommendMetas(items);
    unawaited(
      guardFuture(
        _backfillWyCovers(items),
        tag: 'lib/src/home/daily_recommend.dart:120',
      ),
    );
    return DailyRecommendState(items: items, algorithm: algorithm, batch: 0);
  }

  Future<void> _backfillWyCovers(List<DailyRecommendItem> items) async {
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final pluginSources = await engine.store.loadSources();
      final wyIds = <String>{
        for (final p in pluginSources)
          if (p.enabled && lxPlatformCodeOf(p) == 'wy') p.id,
      };
      if (wyIds.isEmpty) return;

      final pending = <DailyRecommendItem>[];
      final ids = <String>[];
      final seen = <String>{};
      for (final it in items) {
        if (!usesMfSandboxValue(it.pluginFormat)) {
          continue;
        }
        if (!wyIds.contains(it.pluginId)) continue;
        final cover = it.coverUrl;
        if (cover != null && cover.isNotEmpty) continue;
        final id = _wySongId(it.song);
        if (id == null || !seen.add(id)) continue;
        pending.add(it);
        ids.add(id);
      }
      if (pending.isEmpty) return;

      final patches = await _fetchWyTrackMeta(ids);
      if (patches.isEmpty) return;

      var changed = false;
      for (final it in pending) {
        final id = _wySongId(it.song);
        if (id == null) continue;
        final p = patches[id];
        if (p == null) continue;
        if (p.coverUrl.isNotEmpty) {
          it.song['coverUrl'] = p.coverUrl;
          changed = true;
        }
        if (it.durationMs <= 0 && p.durationMs > 0) {
          it.song['durationMs'] = p.durationMs;
          it.song['dt'] = p.durationMs;
          final sec = p.durationMs ~/ 1000;
          it.song['interval'] =
              '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
          changed = true;
        }
      }
      if (!changed || state is! AsyncData) return;
      final cur = state.valueOrNull;
      if (cur == null) return;
      state = AsyncData(
        DailyRecommendState(
          items: cur.items,
          algorithm: cur.algorithm,
          batch: cur.batch,
          loggedIn: cur.loggedIn,
        ),
      );
    } catch (e) {
      AppLog.debug('home', '回填网易云封面失败: $e');
    }
  }

  Future<void> refresh() async {
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) return;
    final today = _localDateKey();
    final cached = await _loadCache();
    if (cached == null ||
        cached.ciyuanxiId != ciyuanxiId ||
        cached.date != today) {
      state = const AsyncLoading();
      state = await AsyncValue.guard(build);
      return;
    }
    final nextBatch = cached.batch + 1;
    await _saveCache(
      _DailyCache(
        ciyuanxiId: ciyuanxiId,
        date: today,
        batch: nextBatch,
        algorithm: cached.algorithm,
        candidates: cached.candidates,
      ),
    );
    final nextItems = _pickBatch(
      cached.candidates,
      cached.algorithm,
      nextBatch,
    );
    buildDailyRecommendMetas(nextItems);
    state = AsyncData(
      DailyRecommendState(
        items: nextItems,
        algorithm: cached.algorithm,
        batch: nextBatch,
      ),
    );
  }

  Future<void> play(int index) async {
    final st = state.valueOrNull;
    if (st == null || index < 0 || index >= st.items.length) return;
    final quality =
        ref.read(settingsProvider).valueOrNull?.onlineDefaultQuality ?? '320k';
    final queue = st.items.map((it) => it.toQueueItem(quality)).toList();
    trackDailyRecommendClickItem(
      ref,
      st.items[index],
      path: queue[index].path,
      position: index + 1,
    );
    await ref.read(playerProvider.notifier).playQueue(queue, startIndex: index);
  }
}

RecommendEventMeta _metaForDailyItem(
  DailyRecommendItem item, {
  required String path,
  required int position,
}) {
  var source = '';
  var sourceId = '';
  final cloud = item.cloud;
  if (cloud != null) {
    source = jsonString(cloud['providerId']);
    final file = jsonMap(cloud['file']);
    sourceId = jsonString(file?['id']);
    if (sourceId.isEmpty) sourceId = path;
  } else if (item.local != null) {
    source = 'local';
    sourceId = jsonString(item.local!['path']);
    if (sourceId.isEmpty) sourceId = path;
  } else if (usesMfSandboxValue(item.pluginFormat)) {
    source = item.pluginId;
    sourceId = jsonString(item.song['songmid']);
    if (sourceId.isEmpty) sourceId = jsonString(item.song['id']);
  } else {
    source = jsonString(item.song['source']);
    if (source.isEmpty) source = item.pluginId;
    sourceId = jsonString(item.song['songmid']);
    if (sourceId.isEmpty) sourceId = jsonString(item.song['songId']);
    if (sourceId.isEmpty) sourceId = jsonString(item.song['id']);
  }
  return RecommendEventMeta(
    songName: item.title,
    singer: item.artist,
    strategyId: item.strategyId,
    source: source,
    sourceId: sourceId,
    position: position,
  );
}

/// 注册当前批次日推条目的元数据（播放/收藏等埋点按路径或歌名回查）。
List<RecommendEventMeta> buildDailyRecommendMetas(
  List<DailyRecommendItem> items,
) {
  final metas = <RecommendEventMeta>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    try {
      final path = item.toQueueItem('320k').path;
      final meta = _metaForDailyItem(item, path: path, position: i + 1);
      registerRecommendMeta(meta, path: path);
      metas.add(meta);
    } catch (e) {
      AppLog.warn('home', '日推元数据构建失败: $e');
    }
  }
  return metas;
}

/// 日推页面实际展示某批列表时调用：上报曝光。
void trackDailyRecommendExposures(
  WidgetRef ref,
  List<DailyRecommendItem> items,
) {
  if (items.isEmpty) return;
  final auth = ref.read(authProvider.notifier);
  final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
  if (ciyuanxiId.isEmpty) return;
  final metas = buildDailyRecommendMetas(items);
  trackRecommendExposure(auth.requestAction, ciyuanxiId, metas);
}

/// 用户点播某条日推歌曲时调用：上报点击。
void trackDailyRecommendClickItem(
  Ref ref,
  DailyRecommendItem item, {
  required String path,
  required int position,
}) {
  final auth = ref.read(authProvider.notifier);
  final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
  if (ciyuanxiId.isEmpty) return;
  final meta = _metaForDailyItem(item, path: path, position: position);
  registerRecommendMeta(meta, path: path);
  trackRecommendClick(auth.requestAction, ciyuanxiId, meta);
}

Future<void> reportDailyLikeSignals(
  AuthNotifier auth,
  String ciyuanxiId, {
  required String signalType,
  required List<({String songName, String singer})> songs,
}) async {
  if (ciyuanxiId.isEmpty) return;
  final payload = [
    for (final s in songs)
      if (s.songName.trim().isNotEmpty)
        {'song_name': s.songName.trim(), 'singer': s.singer.trim()},
  ];
  if (payload.isEmpty) return;
  try {
    await auth.requestAction('report_daily_like', {
      'ciyuanxi_id': ciyuanxiId,
      'signal_type': signalType,
      'songs': payload,
    });
  } catch (e) {
    AppLog.debug('home', '上报每日推荐喜欢信号失败: $e');
  }
  for (final song in songs) {
    trackRecommendFeedback(
      auth.requestAction,
      ciyuanxiId,
      songName: song.songName,
      singer: song.singer,
      eventType: signalType == 'playlist' ? 'playlist' : 'favorite',
    );
  }
}
