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
import '../core/text_norm.dart';
import '../library/library_provider.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../rust/api.dart';
import '../i18n/i18n.dart';
import '../analytics/recommend_events.dart';
import 'daily_recommend_plan.dart';
part 'daily_recommend.model.dart';
part 'daily_recommend.engine.dart';
part 'daily_recommend.search.dart';
part 'daily_recommend.cache.dart';

final dailyRecommendProvider =
    AsyncNotifierProvider<DailyRecommendNotifier, DailyRecommendState>(
      DailyRecommendNotifier.new,
    );

class DailyRecommendNotifier extends AsyncNotifier<DailyRecommendState> {
  int _buildRun = 0;
  bool _disposed = false;

  bool _isRunCurrent(int runId) => !_disposed && runId == _buildRun;

  @override
  Future<DailyRecommendState> build() async {
    ref.onDispose(() {
      _disposed = true;
      _buildRun++;
    });
    _disposed = false;
    final runId = ++_buildRun;
    // 只订阅用户 id：资料/头像等无关变更不触发整趟日推重跑。
    ref.watch(authProvider.select((s) => s.user?.ciyuanxiId?.trim() ?? ''));
    // 先等凭据恢复落定：恢复期 user 必为空，提前走未登录分支
    // 会把当天日推缓存清掉，表现为每次重启都重新生成
    var restored = true;
    await ref
        .read(authProvider.notifier)
        .whenRestored
        .timeout(
          const Duration(seconds: 6),
          onTimeout: () {
            restored = false;
          },
        );
    if (!_isRunCurrent(runId)) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) {
      // 恢复超时仍未拿到用户时不清当天缓存，避免凭据慢把缓存误删。
      if (restored) await clearDailyRecommendCache();
      return const DailyRecommendState(loggedIn: false);
    }

    final today = _localDateKey();
    final cached = await _loadCache();
    if (!_isRunCurrent(runId)) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    if (cached != null &&
        cached.ciyuanxiId == ciyuanxiId &&
        cached.date == today) {
      final items = cached.items;
      buildDailyRecommendMetas(items);
      unawaited(
        guardFuture(
          _backfillWyCovers(items),
          tag: 'lib/src/home/daily_recommend.dart:91',
        ),
      );
      return DailyRecommendState(
        items: items,
        algorithm: cached.algorithm,
        batch: cached.batch,
      );
    }

    // 当天缓存未命中但有历史服务端结果：先展示历史列表并后台刷新。
    final historical =
        cached != null &&
            cached.ciyuanxiId == ciyuanxiId &&
            cached.items.isNotEmpty
        ? cached
        : null;
    var initialItems = <DailyRecommendItem>[];
    DailyRecommendAlgorithm? initialAlgorithm;
    var initialBatch = 0;
    if (historical != null) {
      initialAlgorithm = historical.algorithm;
      initialBatch = historical.batch;
      initialItems = historical.items;
    }

    // 只取一次插件快照：pluginManager 初始 sources=[] 随后 refresh 写回
    // 不再触发整趟日推重建，也不再让两套流水线互抢 call_lock。
    final pluginSources = List<PluginSource>.from(
      ref.read(pluginManagerProvider).sources,
    );
    if (initialItems.isNotEmpty) {
      unawaited(
        guardFuture(
          _refreshInBackground(
            runId: runId,
            ciyuanxiId: ciyuanxiId,
            today: today,
            pluginSources: pluginSources,
            currentBatch: initialBatch,
          ),
          tag: 'lib/src/home/daily_recommend.dart:126',
        ),
      );
      return DailyRecommendState(
        items: initialItems,
        algorithm: initialAlgorithm,
        batch: initialBatch,
        isRefreshing: true,
      );
    }

    final fresh = await _generateFresh(
      runId: runId,
      ciyuanxiId: ciyuanxiId,
      pluginSources: pluginSources,
    );
    if (!_isRunCurrent(runId) || fresh == null) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    if (fresh.items.isNotEmpty) {
      await _saveCache(
        _DailyCache(
          ciyuanxiId: ciyuanxiId,
          date: today,
          batch: 0,
          algorithm: fresh.algorithm,
          items: fresh.items,
        ),
      );
    }
    if (!_isRunCurrent(runId)) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    final items = fresh.items;
    buildDailyRecommendMetas(items);
    unawaited(
      guardFuture(
        _backfillWyCovers(items),
        tag: 'lib/src/home/daily_recommend.dart:170',
      ),
    );
    return DailyRecommendState(
      items: items,
      algorithm: fresh.algorithm,
      batch: 0,
    );
  }

  Future<void> _refreshInBackground({
    required int runId,
    required String ciyuanxiId,
    required String today,
    required List<PluginSource> pluginSources,
    required int currentBatch,
  }) async {
    try {
      final fresh = await _generateFresh(
        runId: runId,
        ciyuanxiId: ciyuanxiId,
        pluginSources: pluginSources,
      );
      if (!_isRunCurrent(runId) || fresh == null) return;
      if (fresh.items.isEmpty) {
        // 空结果不覆盖已有非空列表/缓存，仅结束刷新态。
        final cur = state.valueOrNull;
        if (cur != null && cur.isRefreshing) {
          state = AsyncData(
            DailyRecommendState(
              items: cur.items,
              algorithm: cur.algorithm,
              batch: cur.batch,
              loggedIn: cur.loggedIn,
              isRefreshing: false,
            ),
          );
        }
        return;
      }
      await _saveCache(
        _DailyCache(
          ciyuanxiId: ciyuanxiId,
          date: today,
          batch: currentBatch + 1,
          algorithm: fresh.algorithm,
          items: fresh.items,
        ),
      );
      if (!_isRunCurrent(runId)) return;
      final items = fresh.items;
      buildDailyRecommendMetas(items);
      unawaited(
        guardFuture(
          _backfillWyCovers(items),
          tag: 'lib/src/home/daily_recommend.dart:_refreshInBackground',
        ),
      );
      if (!_isRunCurrent(runId)) return;
      state = AsyncData(
        DailyRecommendState(
          items: items,
          algorithm: fresh.algorithm,
          batch: currentBatch + 1,
        ),
      );
    } catch (e) {
      AppLog.warn('home', '后台刷新每日推荐失败，保留当前列表: $e');
      if (!_isRunCurrent(runId)) return;
      final cur = state.valueOrNull;
      if (cur != null && cur.isRefreshing) {
        state = AsyncData(
          DailyRecommendState(
            items: cur.items,
            algorithm: cur.algorithm,
            batch: cur.batch,
            loggedIn: cur.loggedIn,
            isRefreshing: false,
          ),
        );
      }
    }
  }

  Future<({DailyRecommendAlgorithm algorithm, List<DailyRecommendItem> items})?>
  _generateFresh({
    required int runId,
    required String ciyuanxiId,
    required List<PluginSource> pluginSources,
  }) async {
    var localSongs = ref.read(libraryProvider).songs;
    if (localSongs.isEmpty) {
      try {
        await ref
            .read(libraryProvider.notifier)
            .load()
            .timeout(const Duration(seconds: 5));
        localSongs = ref.read(libraryProvider).songs;
      } catch (e) {
        AppLog.debug('app', 'daily_recommend 等待曲库加载超时/失败: $e');
      }
    }
    if (!_isRunCurrent(runId)) return null;

    final data = await ref
        .read(authProvider.notifier)
        .requestAction('get_daily_recommend', {
          'ciyuanxi_id': ciyuanxiId,
        }, fetchTimeoutMs: 8000)
        .timeout(const Duration(seconds: 10));
    final algorithm = DailyRecommendAlgorithm.fromJson(data);
    if (algorithm.strategies.isEmpty) {
      throw StateError('get_daily_recommend 返回空策略');
    }
    if (!_isRunCurrent(runId)) return null;

    final engine = await ref
        .read(pluginEngineProvider.future)
        .timeout(const Duration(seconds: 8));
    if (!_isRunCurrent(runId)) return null;
    final collected = await _executeAlgorithm(
      algorithm,
      engine,
      pluginSources,
      localSongs,
      ref,
      shouldStop: () => !_isRunCurrent(runId),
    );
    if (!_isRunCurrent(runId)) return null;
    if (collected.isEmpty) {
      return (algorithm: algorithm, items: const <DailyRecommendItem>[]);
    }

    final payloads = [for (final c in collected) _candidatePayload(c)];
    final limit = math.min(50, math.max(1, algorithm.targetCount));
    final scored = await ref
        .read(authProvider.notifier)
        .requestAction('score_daily_recommend', {
          'ciyuanxi_id': ciyuanxiId,
          'limit': limit,
          'include_pool': false,
          'candidates': payloads,
        }, fetchTimeoutMs: 12000)
        .timeout(const Duration(seconds: 15));
    if (!_isRunCurrent(runId)) return null;

    // 服务端原样回传 song_name/singer/source_id/strategy_id：建主/备双索引
    // 还原带完整播放载荷的原 DailyRecommendItem，保持服务端顺序。
    final primaryQueues = <String, List<int>>{};
    final primaryCursors = <String, int>{};
    final secondaryQueues = <String, List<int>>{};
    final secondaryCursors = <String, int>{};
    for (var i = 0; i < payloads.length; i++) {
      final p = payloads[i];
      final songName = jsonString(p['song_name']);
      final singer = jsonString(p['singer']);
      final pk = _scorePrimaryKey(
        songName,
        singer,
        jsonString(p['source_id']),
        jsonString(p['strategy_id']),
      );
      final sk = _scoreSecondaryKey(songName, singer);
      primaryQueues.putIfAbsent(pk, () => <int>[]).add(i);
      secondaryQueues.putIfAbsent(sk, () => <int>[]).add(i);
    }
    final used = List<bool>.filled(collected.length, false);
    int? takeMatch(
      Map<String, List<int>> queues,
      Map<String, int> cursors,
      String key,
    ) {
      final list = queues[key];
      if (list == null) return null;
      var cursor = cursors[key] ?? 0;
      while (cursor < list.length) {
        final idx = list[cursor++];
        if (!used[idx]) {
          used[idx] = true;
          cursors[key] = cursor;
          return idx;
        }
      }
      cursors[key] = cursor;
      return null;
    }

    final items = <DailyRecommendItem>[];
    for (final entry in jsonMapList(scored['items'])) {
      final songName = jsonString(entry['song_name']);
      final singer = jsonString(entry['singer']);
      final pk = _scorePrimaryKey(
        songName,
        singer,
        jsonString(entry['source_id']),
        jsonString(entry['strategy_id']),
      );
      final sk = _scoreSecondaryKey(songName, singer);
      final idx =
          takeMatch(primaryQueues, primaryCursors, pk) ??
          takeMatch(secondaryQueues, secondaryCursors, sk);
      if (idx != null) items.add(collected[idx].item);
    }
    return (algorithm: algorithm, items: items);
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
          isRefreshing: cur.isRefreshing,
        ),
      );
    } catch (e) {
      AppLog.debug('home', '回填网易云封面失败: $e');
    }
  }

  Future<void> refresh() async {
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) return;
    final runId = ++_buildRun;
    final today = _localDateKey();
    final cur = state.valueOrNull;
    if (cur != null && cur.items.isNotEmpty) {
      state = AsyncData(
        DailyRecommendState(
          items: cur.items,
          algorithm: cur.algorithm,
          batch: cur.batch,
          loggedIn: cur.loggedIn,
          isRefreshing: true,
        ),
      );
    } else {
      state = const AsyncLoading();
    }
    final pluginSources = List<PluginSource>.from(
      ref.read(pluginManagerProvider).sources,
    );
    try {
      final fresh = await _generateFresh(
        runId: runId,
        ciyuanxiId: ciyuanxiId,
        pluginSources: pluginSources,
      );
      if (!_isRunCurrent(runId) || fresh == null) return;
      final nextBatch = (cur?.batch ?? 0) + 1;
      if (fresh.items.isEmpty) {
        // 空结果不覆盖当前已有列表（也不写缓存）。
        final latest = state.valueOrNull;
        if (latest != null && latest.items.isNotEmpty) {
          state = AsyncData(
            DailyRecommendState(
              items: latest.items,
              algorithm: latest.algorithm,
              batch: latest.batch,
              loggedIn: latest.loggedIn,
              isRefreshing: false,
            ),
          );
          return;
        }
      }
      if (fresh.items.isNotEmpty) {
        await _saveCache(
          _DailyCache(
            ciyuanxiId: ciyuanxiId,
            date: today,
            batch: nextBatch,
            algorithm: fresh.algorithm,
            items: fresh.items,
          ),
        );
      }
      if (!_isRunCurrent(runId)) return;
      buildDailyRecommendMetas(fresh.items);
      unawaited(
        guardFuture(
          _backfillWyCovers(fresh.items),
          tag: 'lib/src/home/daily_recommend.dart:refresh',
        ),
      );
      state = AsyncData(
        DailyRecommendState(
          items: fresh.items,
          algorithm: fresh.algorithm,
          batch: nextBatch,
        ),
      );
    } catch (e, st) {
      if (!_isRunCurrent(runId)) return;
      AppLog.warn('home', '刷新每日推荐失败: $e');
      final latest = state.valueOrNull;
      if (latest != null && latest.items.isNotEmpty) {
        state = AsyncData(
          DailyRecommendState(
            items: latest.items,
            algorithm: latest.algorithm,
            batch: latest.batch,
            loggedIn: latest.loggedIn,
            isRefreshing: false,
          ),
        );
      } else {
        state = AsyncError(e, st);
      }
    }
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
