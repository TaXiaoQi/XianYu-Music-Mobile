part of 'daily_recommend.dart';

const _cloudTotalBudget = dailyCloudTotalBudget;
const _cloudKeywordBudget = dailyCloudKeywordBudget;
const _searchSoftBudget = dailySearchSoftBudget;
const _singleSourceSearchTimeout = dailySingleSourceSearchTimeout;
const _mfSearchTimeout = dailyMfSearchTimeout;

class _SourceSearchTarget {
  final PluginSource plugin;
  final String sourceKey;
  const _SourceSearchTarget(this.plugin, this.sourceKey);
}

class _PluginSearchTask {
  final DailyRecommendStrategy strategy;
  final String query;
  final List<_SourceSearchTarget> targets;
  final PluginSource? mfPlugin;
  const _PluginSearchTask(
    this.strategy,
    this.query, {
    this.targets = const [],
    this.mfPlugin,
  });
}

Future<void> _searchAll(
  PluginEngine engine,
  DailyRecommendAlgorithm algorithm,
  List<PluginSource> plugins,
  List<_Collected> collected, {
  bool Function()? shouldStop,
}) async {
  final strategyByQuery = <String, DailyRecommendStrategy>{};
  for (final strategy in algorithm.strategies) {
    for (final q in strategy.queries) {
      final query = q.trim();
      if (query.isNotEmpty) strategyByQuery.putIfAbsent(query, () => strategy);
    }
  }
  final mfPlugins = plugins.where((p) => p.format.usesMfSandbox).toList();
  final nonMfPlugins = plugins.where((p) => !p.format.usesMfSandbox).toList();
  // 非 MF 插件 searchInPlugin 实际走 lxHostSearchFallback 直连平台；汇总可用
  // 平台键后按轮转把每个关键词绑定 1~2 个平台，不再逐词串行扫全部源。
  final platformOwners = <String, _SourceSearchTarget>{};
  for (final plugin in nonMfPlugins) {
    final keys = plugin.sources.isEmpty ? const ['default'] : plugin.sources;
    for (final key in keys) {
      platformOwners.putIfAbsent(key, () => _SourceSearchTarget(plugin, key));
    }
  }
  final plans = planDailyPlatformTasks(
    queries: strategyByQuery.keys.toList(),
    platforms: platformOwners.keys.toList(),
    maxTasks: 11,
    platformsPerTask: 2,
  );
  final tasks = <_PluginSearchTask>[];
  var mfCursor = 0;
  for (var i = 0; i < plans.length; i++) {
    final plan = plans[i];
    final strategy = strategyByQuery[plan.query]!;
    final useMf =
        mfPlugins.isNotEmpty && (plan.platforms.isEmpty || i % 3 == 2);
    if (useMf) {
      tasks.add(
        _PluginSearchTask(
          strategy,
          plan.query,
          mfPlugin: mfPlugins[mfCursor++ % mfPlugins.length],
        ),
      );
    } else if (plan.platforms.isNotEmpty) {
      tasks.add(
        _PluginSearchTask(
          strategy,
          plan.query,
          targets: [
            for (final key in plan.platforms)
              if (platformOwners[key] != null) platformOwners[key]!,
          ],
        ),
      );
    }
  }

  final batches = await runDailySoftBudgetPool<List<_Collected>>(
    taskCount: tasks.length,
    concurrency: _searchConcurrency,
    budget: _searchSoftBudget,
    runTask: (index) async {
      if (shouldStop?.call() ?? false) return null;
      final task = tasks[index];
      try {
        final results = await _searchPlugin(engine, task);
        final batch = <_Collected>[];
        for (var rank = 0; rank < results.length; rank++) {
          final entry = results[rank];
          final item = _fromPluginResult(entry.$1, entry.$2, task.strategy);
          final durationMs = item.durationMs;
          if (!_accept(item, durationMs: durationMs)) {
            continue;
          }
          final src = _candidateSource(item);
          batch.add((
            item: item,
            source: src.source,
            sourceId: src.sourceId,
            strategyId: task.strategy.id,
            rank: rank,
            weight: task.strategy.weight,
            durationMs: durationMs,
          ));
        }
        return batch;
      } catch (e) {
        AppLog.debug('home', '插件搜索任务失败: $e');
        return null;
      }
    },
  );
  for (final batch in batches) {
    collected.addAll(batch);
  }
}

Future<List<(PluginSource, PluginSearchResult)>> _searchPlugin(
  PluginEngine engine,
  _PluginSearchTask task,
) async {
  final mf = task.mfPlugin;
  if (mf != null) {
    try {
      // searchMusic 无 timeoutMs 形参：外层 6s 软超时兜底 MF 沙箱调用。
      final list = await PluginCatalogService(engine, [mf])
          .searchMusic(mf, task.query, limit: _searchLimit)
          .timeout(_mfSearchTimeout, onTimeout: () => const []);
      return [for (final r in list) (mf, r)];
    } catch (e) {
      AppLog.debug('home', 'MF 插件搜索失败: $e');
      return const [];
    }
  }
  // 1~2 个目标平台并发执行：每个直连请求 5s 软超时并独立吞错，其他平台
  // 已返回的部分结果照常合并返回，不被慢平台拖住。
  final pages = await Future.wait([
    for (final target in task.targets)
      engine
          .searchInPlugin(
            target.plugin,
            target.sourceKey,
            task.query,
            limit: _searchLimit,
          )
          .timeout(_singleSourceSearchTimeout, onTimeout: () => const [])
          .then<List<PluginSearchResult>>(
            (r) => r,
            onError: (Object e) {
              AppLog.debug('home', '平台源 ${target.sourceKey} 搜索失败: $e');
              return const <PluginSearchResult>[];
            },
          ),
  ]);
  return [
    for (var i = 0; i < task.targets.length; i++)
      for (final r in pages[i]) (task.targets[i].plugin, r),
  ];
}

class _CloudSearchTask {
  final String providerId;
  final String accountId;
  final String providerName;
  final Map<String, String> cred;
  final String keyword;

  /// 已选文件夹范围；非空时只遍历这些文件夹（不调全盘 searchFiles）。
  final List<String> roots;
  const _CloudSearchTask(
    this.providerId,
    this.accountId,
    this.providerName,
    this.cred,
    this.keyword, {
    this.roots = const [],
  });
}

/// 网盘候选收集：整体 3s 预算、单关键词约 3s、最多 20 首，并给底层遍历
/// 传真实 deadline / shouldStop / maxResults（到期真停 BFS 领新任务）。
Future<void> _collectCloudCandidates(
  DailyRecommendAlgorithm algorithm,
  List<_Collected> collected,
  Ref ref, {
  bool Function()? shouldStop,
}) async {
  final deadline = dailyBudgetDeadline(_cloudTotalBudget);
  bool stop() => dailyBudgetExpired(deadline) || (shouldStop?.call() ?? false);
  final keywords = algorithm.topArtistNames
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty)
      .toList();
  if (keywords.isEmpty || stop()) return;

  final tasks = <_CloudSearchTask>[];
  for (final p in ref.read(cloudProvidersProvider)) {
    if (stop()) break;
    try {
      final accounts = await ref
          .read(cloudCredentialsStoreProvider)
          .accountsFor(p.id);
      if (accounts.isEmpty) continue;
      final acc = accounts.first; // 同盘多账号取首个
      // 已选文件夹范围：非空则只遍历这些文件夹；没选目录默认全部目录
      final roots = await ref
          .read(cloudFolderSelectionStoreProvider)
          .pathsFor(p.id, acc.accountId);
      for (final kw in keywords) {
        tasks.add(
          _CloudSearchTask(
            p.id,
            acc.accountId,
            p.displayName,
            acc.cred,
            kw,
            roots: roots,
          ),
        );
      }
    } catch (e) {
      AppLog.debug('app', 'daily_recommend 忽略异常: $e');
    }
  }
  if (tasks.isEmpty) return;

  var cloudCount = 0;
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < tasks.length &&
        cloudCount < _maxCloudCandidates &&
        !stop()) {
      final task = tasks[cursor++];
      final leftMs = deadline.difference(DateTime.now()).inMilliseconds;
      if (leftMs <= 0) break;
      final perTaskMs = math.min(leftMs, _cloudKeywordBudget.inMilliseconds);
      final remainingSlots = math.max(1, _maxCloudCandidates - cloudCount);
      try {
        final provider = cloudProviderByIdRef(ref, task.providerId);
        if (provider == null) continue;
        // 日推场景只走盘侧搜索，失败/超时直接放弃该任务，不再回退全盘遍历。
        final hits =
            await cloudKeywordSearchAudio(
              provider: provider,
              cred: task.cred,
              accountId: task.accountId,
              selectedRoots: task.roots,
              keyword: task.keyword,
              scanCacheStore: ref.read(cloudScanCacheStoreProvider),
              totalBudget: Duration(milliseconds: perTaskMs),
              shouldStop: stop,
              maxResults: remainingSlots,
              allowWalkFallback: false,
            ).timeout(
              Duration(milliseconds: perTaskMs + 150),
              onTimeout: () => const <CloudFile>[],
            );
        final total = hits.length;
        final additions = <_Collected>[];
        for (var rank = 0; rank < total; rank++) {
          if (cloudCount + additions.length >= _maxCloudCandidates) break;
          final f = hits[rank];
          if (f.isDir || !f.isAudio) continue;
          final nk = _normalizeText(task.keyword);
          final parts = parseCloudFileName(f.name);
          final hitArtist =
              parts.artist != null &&
              _normalizeText(_firstArtist(parts.artist!)) == nk;
          final hitTitle = _normalizeText(parts.title) == nk;
          if (!hitArtist && !hitTitle) continue;
          final item = DailyRecommendItem(
            song: {
              'name': parts.title,
              'singer': parts.artist ?? task.providerName,
              'source': task.providerId,
              'songmid': f.id,
            },
            reason: tr('来自{name}网盘', {'name': task.providerName}),
            strategyId: 'cloud',
            pluginId: '',
            pluginFormat: 'musicfree',
            cloud: {
              'providerId': task.providerId,
              'accountId': task.accountId,
              'providerName': task.providerName,
              'file': f.toJson(),
            },
          );
          if (!_accept(item, durationMs: 0)) {
            continue;
          }
          final src = _candidateSource(item);
          additions.add((
            item: item,
            source: src.source,
            sourceId: src.sourceId,
            strategyId: 'cloud',
            rank: rank,
            weight: 0.3,
            durationMs: 0,
          ));
        }
        cloudCount += additions.length;
        collected.addAll(additions);
      } catch (e) {
        AppLog.debug('home', '网盘候选搜索失败: $e');
      }
    }
  }

  final workerCount = math.min(_searchConcurrency, tasks.length);
  await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
}

/// 本地候选收集（与网盘候选同构）：库内歌曲歌手段或歌名命中推荐歌手才收，
/// 全局限量；归一化全程纯 Dart，统一交由服务端打分。
void _collectLocalCandidates(
  DailyRecommendAlgorithm algorithm,
  List<_Collected> collected,
  List<Song> localSongs,
) {
  final keywords = <String>{
    for (final k in algorithm.topArtistNames)
      if (_normalizeText(k.trim()).isNotEmpty) _normalizeText(k.trim()),
  };
  if (keywords.isEmpty || localSongs.isEmpty) return;

  final seen = <String>{};
  final hits = <(Song, String)>[];
  for (final s in localSongs) {
    if (hits.length >= _maxLocalCandidates) break;
    if (s.path.isEmpty || s.title.isEmpty) continue;
    final normTitle = _normalizeText(s.title);
    if (normTitle.isEmpty) continue;
    // 与插件候选一致：短于 45s 的曲目不参与
    if (s.duration > 0 && s.duration * 1000 < _minDurationMs) continue;
    final artistSegs = s.artist
        .split(RegExp(r'[/、,&]'))
        .map((seg) => strongMatchNormText(seg))
        .toList();
    if (!artistSegs.any(keywords.contains) && !keywords.contains(normTitle)) {
      continue;
    }
    final key = '$normTitle|${_normalizeText(_firstArtist(s.artist))}';
    if (!seen.add(key)) continue;
    hits.add((s, key));
  }

  for (var rank = 0; rank < hits.length; rank++) {
    final s = hits[rank].$1;
    final durationMs = s.duration * 1000;
    collected.add((
      item: DailyRecommendItem(
        song: {
          'name': s.title,
          'singer': s.artist.isEmpty ? tr('本地音乐') : s.artist,
          'albumName': s.album,
          'source': '',
          'songmid': s.path,
        },
        reason: tr('来自本地音乐'),
        strategyId: 'local',
        pluginId: '',
        pluginFormat: 'musicfree',
        local: {
          'path': s.path,
          'durationMs': s.duration * 1000,
          if (s.coverThumbPath != null) 'coverThumbPath': s.coverThumbPath,
        },
      ),
      source: 'local',
      sourceId: s.path,
      strategyId: 'local',
      rank: rank,
      weight: 0.3,
      durationMs: durationMs,
    ));
  }
}

const Duration _aliveProbeTtl = Duration(minutes: 15);

const Duration _aliveProbeTimeout = Duration(seconds: 3);

final BoundedCache<String, ({bool alive, DateTime at})> _aliveProbes =
    BoundedCache(128);

/// 插件探活（保留供其他入口/测试按需调用）。
/// 正式日推主链路不再调用：不阻塞候选收集，搜索成功即视为可用。
Future<bool> probePluginAlive(
  PluginEngine engine,
  PluginSource p,
  String keyword,
) async {
  final cached = _aliveProbes[p.id];
  if (cached != null && DateTime.now().difference(cached.at) < _aliveProbeTtl) {
    return cached.alive;
  }
  var alive = false;
  try {
    // 外层刚做过 canPlayMusic，这里不重复；只跑一次快速搜索判活。
    // 不再调 getMusicUrl/pluginGetMediaUrl：彻底消除底层音质循环与 800ms 重试
    // 在 Dart 4s 超时后仍持 Rust call_lock 造成后续搜索锁车队的根因。
    await _probeSearchOne(engine, p, keyword).timeout(_aliveProbeTimeout);
    alive = true;
  } catch (_) {
    alive = false;
  }
  _aliveProbes[p.id] = (alive: alive, at: DateTime.now());
  return alive;
}

Future<List<PluginSearchResult>> _probeSearchOne(
  PluginEngine engine,
  PluginSource p,
  String keyword,
) async {
  if (p.format.usesMfSandbox) {
    return PluginCatalogService(engine, [p]).searchMusic(p, keyword, limit: 1);
  }
  for (final key in (p.sources.isEmpty ? <String>['default'] : p.sources)) {
    try {
      final r = await engine.searchInPlugin(p, key, keyword, limit: 1);
      if (r.isNotEmpty) return r;
    } catch (e) {
      AppLog.debug('home', '插件源探测搜索失败: $e');
    }
  }
  return const [];
}

DailyRecommendItem _fromPluginResult(
  PluginSource plugin,
  PluginSearchResult r,
  DailyRecommendStrategy strategy,
) {
  return DailyRecommendItem(
    song: r.toJson(),
    reason: strategy.reason,
    strategyId: strategy.id,
    pluginId: plugin.id,
    pluginFormat: plugin.format.value,
  );
}

bool _accept(DailyRecommendItem item, {required int durationMs}) {
  if (item.title.isEmpty || item.artist.isEmpty) return false;
  if (durationMs > 0 && durationMs < _minDurationMs) return false;
  return true;
}
