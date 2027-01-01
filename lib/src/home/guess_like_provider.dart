import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import 'daily_recommend.dart' show DailyRecommendItem;
import 'guess_like_plan.dart';

/// 独立「猜你喜欢」板块状态（独立于日推，不写日推缓存，也不污染日推漏斗）。
class GuessLikeState {
  final bool loggedIn;
  final List<DailyRecommendItem> items;
  final int batch;
  final bool isRefreshing;
  final bool failed;

  const GuessLikeState({
    this.loggedIn = true,
    this.items = const [],
    this.batch = 0,
    this.isRefreshing = false,
    this.failed = false,
  });
}

final guessLikeProvider =
    AsyncNotifierProvider<GuessLikeNotifier, GuessLikeState>(
      GuessLikeNotifier.new,
    );

class GuessLikeNotifier extends AsyncNotifier<GuessLikeState> {
  static const Duration _fetchTimeout = Duration(seconds: 12);
  static const Duration _resolveBudget = Duration(seconds: 9);
  static const Duration _singleSearchTimeout = Duration(seconds: 5);
  static const int _requestLimit = 24;
  static const int _targetResolved = 12;
  static const int _concurrency = 4;

  int _runId = 0;
  bool _disposed = false;
  Set<String> _shownKeys = <String>{};

  bool _isCurrent(int runId) => !_disposed && runId == _runId;

  @override
  Future<GuessLikeState> build() async {
    ref.onDispose(() {
      _disposed = true;
      _runId++;
    });
    _disposed = false;
    final runId = ++_runId;
    final watchedId = ref.watch(
      authProvider.select((s) => s.user?.ciyuanxiId?.trim() ?? ''),
    );
    try {
      await ref
          .read(authProvider.notifier)
          .whenRestored
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      AppLog.debug('home', '猜你喜欢凭据恢复超时，按当前会话继续: $e');
    }
    if (!_isCurrent(runId)) return const GuessLikeState();
    final cid = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? watchedId;
    if (cid.isEmpty) {
      _shownKeys = <String>{};
      return const GuessLikeState(loggedIn: false);
    }
    final plugins = List<PluginSource>.from(
      ref.read(pluginManagerProvider).sources,
    ).where((p) => p.enabled).toList();
    if (plugins.isEmpty) return const GuessLikeState();
    try {
      final res = await _generate(runId, cid, plugins, 0, const <String>{});
      if (!_isCurrent(runId)) return const GuessLikeState();
      _shownKeys = res.$2;
      return GuessLikeState(items: res.$1, batch: 0);
    } catch (e) {
      AppLog.warn('home', '猜你喜欢首次加载失败: $e');
      return const GuessLikeState(failed: true);
    }
  }

  /// 换一批：优先避开已展示过的 song_key；池子被排除耗尽时自动重置再拉。
  Future<void> nextBatch() async {
    final cur = state.valueOrNull;
    if (cur == null || _batchLoading) return;
    final cid = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (cid.isEmpty) return;
    _batchLoading = true;
    final runId = ++_runId;
    final plugins = List<PluginSource>.from(
      ref.read(pluginManagerProvider).sources,
    ).where((p) => p.enabled).toList();
    final prev = cur.items;
    state = AsyncData(
      GuessLikeState(
        items: prev,
        batch: cur.batch,
        isRefreshing: true,
        failed: false,
      ),
    );
    try {
      var batch = cur.batch + 1;
      var exclude = _shownKeys.length > 240
          ? _shownKeys.skip(_shownKeys.length - 240).toSet()
          : Set<String>.from(_shownKeys);
      var res = await _generate(runId, cid, plugins, batch, exclude);
      if (res.$1.isEmpty && exclude.isNotEmpty) {
        exclude = <String>{};
        batch = batch + 1;
        res = await _generate(runId, cid, plugins, batch, exclude);
      }
      if (!_isCurrent(runId)) return;
      if (res.$1.isEmpty) {
        state = AsyncData(GuessLikeState(items: prev, batch: cur.batch));
        return;
      }
      _shownKeys = res.$2;
      state = AsyncData(GuessLikeState(items: res.$1, batch: batch));
    } catch (e) {
      AppLog.warn('home', '猜你喜欢换一批失败，保留当前列表: $e');
      if (_isCurrent(runId)) {
        state = AsyncData(
          GuessLikeState(items: prev, batch: cur.batch, failed: prev.isEmpty),
        );
      }
    } finally {
      _batchLoading = false;
    }
  }

  bool _batchLoading = false;

  Future<void> retry() async {
    if (_batchLoading) return;
    ref.invalidateSelf();
  }

  Future<void> play(int index) async {
    final st = state.valueOrNull;
    if (st == null || index < 0 || index >= st.items.length) return;
    final quality =
        ref.read(settingsProvider).valueOrNull?.onlineDefaultQuality ?? '320k';
    final queue = st.items.map((it) => it.toQueueItem(quality)).toList();
    try {
      await ref
          .read(playerProvider.notifier)
          .playQueue(queue, startIndex: index);
    } catch (e) {
      AppLog.warn('home', '猜你喜欢播放失败: $e');
    }
  }

  Future<(List<DailyRecommendItem>, Set<String>)> _generate(
    int runId,
    String cid,
    List<PluginSource> plugins,
    int batch,
    Set<String> exclude,
  ) async {
    final data = await ref
        .read(authProvider.notifier)
        .requestAction('get_guess_like', {
          'ciyuanxi_id': cid,
          'batch': batch,
          'limit': _requestLimit,
          if (exclude.isNotEmpty) 'exclude': exclude.take(240).toList(),
        }, fetchTimeoutMs: 10000)
        .timeout(_fetchTimeout);
    final specs = <GuessLikeCandidateSpec>[];
    for (final m in jsonMapList(data['items'])) {
      final s = GuessLikeCandidateSpec.tryFromMap(m);
      if (s != null) specs.add(s);
    }
    if (!_isCurrent(runId) || specs.isEmpty || plugins.isEmpty) {
      return (<DailyRecommendItem>[], <String>{});
    }
    final engine = await ref
        .read(pluginEngineProvider.future)
        .timeout(const Duration(seconds: 8));

    final slots = List<DailyRecommendItem?>.filled(specs.length, null);
    var cursor = 0;
    final deadline = DateTime.now().add(_resolveBudget);
    int foundCount() => slots.whereType<DailyRecommendItem>().length;

    Future<void> worker() async {
      while (_isCurrent(runId) && DateTime.now().isBefore(deadline)) {
        if (foundCount() >= _targetResolved) break;
        final i = cursor++;
        if (i >= specs.length) break;
        slots[i] = await _resolveOne(engine, plugins, specs[i]);
      }
    }

    final workers = specs.length < _concurrency ? specs.length : _concurrency;
    await Future.wait([
      for (var w = 0; w < workers; w++) worker(),
    ]).timeout(const Duration(seconds: 12), onTimeout: () => <void>[]);

    // 快照当前已完成项并按服务端原始顺序排序，后续迟到写入不再影响本次列表
    final resolved = <DailyRecommendItem>[for (final it in slots) ?it];
    final nextExclude = <String>{...exclude};
    for (final p in specs) {
      if (p.songKey.isNotEmpty && nextExclude.length < 240) {
        nextExclude.add(p.songKey);
      }
    }
    return (resolved.take(_targetResolved).toList(), nextExclude);
  }

  List<PluginSource> _pluginOrder(List<PluginSource> plugins, String songKey) {
    final mf = plugins.where((p) => p.format.usesMfSandbox).toList();
    final lx = plugins.where((p) => !p.format.usesMfSandbox).toList();
    if (mf.isEmpty) return lx;
    // 按 songKey 稳定旋转起始插件，避免整批候选都打在同一沙箱上
    final rot = songKey.hashCode.abs() % mf.length;
    return <PluginSource>[...mf.sublist(rot), ...mf.take(rot), ...lx];
  }

  Future<DailyRecommendItem?> _resolveOne(
    PluginEngine engine,
    List<PluginSource> plugins,
    GuessLikeCandidateSpec spec,
  ) async {
    final query = spec.searchQuery;
    final candidates = _pluginOrder(plugins, spec.songKey);
    for (final p in candidates.take(3)) {
      List<PluginSearchResult> list = const [];
      try {
        if (p.format.usesMfSandbox) {
          list = await PluginCatalogService(engine, [p])
              .searchMusic(p, query, limit: 5)
              .timeout(
                _singleSearchTimeout,
                onTimeout: () => const <PluginSearchResult>[],
              );
        } else {
          final keys = p.sources.isEmpty
              ? const <String>['default']
              : p.sources.take(2).toList();
          for (final k in keys) {
            final r = await engine
                .searchInPlugin(p, k, query, limit: 5)
                .timeout(
                  _singleSearchTimeout,
                  onTimeout: () => const <PluginSearchResult>[],
                );
            list = <PluginSearchResult>[...list, ...r];
          }
        }
      } catch (e) {
        AppLog.debug('home', '猜你喜欢插件搜索失败(${p.id}): $e');
        continue;
      }
      if (list.isEmpty) continue;
      final items = <DailyRecommendItem>[];
      final payloads = <Map<String, Object?>>[];
      for (final r in list) {
        final item = DailyRecommendItem(
          song: r.toJson(),
          reason: spec.reason,
          strategyId: 'guess_like',
          pluginId: p.id,
          pluginFormat: p.format.value,
        );
        if (item.title.isEmpty) continue;
        items.add(item);
        payloads.add(<String, Object?>{
          'title': item.title,
          'artist': item.artist,
          'duration_ms': item.durationMs,
        });
      }
      if (items.isEmpty) continue;
      // 规则单点实现在 Core Rust recommend_match：标题归一严格相等 + 时长>=45s +
      // 歌手相交（精确>部分），同分取更靠前；这里只按返回下标取本地播放载荷。
      final idx = pickGuessMatchIndex(spec.songName, spec.singer, payloads);
      if (idx >= 0 && idx < items.length) return items[idx];
    }
    return null;
  }
}
