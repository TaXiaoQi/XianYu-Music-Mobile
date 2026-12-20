part of 'daily_recommend.dart';

class _PluginSearchTask {
  final DailyRecommendStrategy strategy;
  final String query;
  final PluginSource plugin;
  const _PluginSearchTask(this.strategy, this.query, this.plugin);
}

Future<void> _searchAll(
  PluginEngine engine,
  DailyRecommendAlgorithm algorithm,
  List<PluginSource> plugins,
  Set<String> exclusionSet,
  List<_Collected> collected,
) async {
  final tasks = <_PluginSearchTask>[];
  var slot = 0;
  for (final strategy in algorithm.strategies) {
    for (final q in strategy.queries) {
      tasks.add(
        _PluginSearchTask(strategy, q, plugins[(slot++) % plugins.length]),
      );
    }
  }

  var cursor = 0;
  Future<void> worker() async {
    while (cursor < tasks.length) {
      final task = tasks[cursor++];
      try {
        final results = await _searchPlugin(engine, task.plugin, task.query);
        for (var rank = 0; rank < results.length; rank++) {
          final r = results[rank];
          final item = _fromPluginResult(task.plugin, r, task.strategy);
          if (!_accept(
            item,
            durationMs: item.durationMs,
            exclusionSet: exclusionSet,
          )) {
            continue;
          }
          collected.add((
            item: item,
            score: task.strategy.weight * 0.6 + (1 - rank / _searchLimit) * 0.4,
          ));
        }
      } catch (e) {
        AppLog.debug('home', '插件搜索任务失败: $e');
      }
    }
  }

  final workerCount = math.min(_searchConcurrency, tasks.length);
  await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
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

/// 网盘候选收集：推荐歌手名作关键词对各支持搜索的绑定盘并发 searchFiles
/// 首页，文件名解析出的歌手/歌名任一段命中推荐歌手才收。strategyId 固定
/// 'cloud'，dedup 分数带 +0.05 偏置（同 key 竞争时网盘略优先），全局限量。
Future<void> _collectCloudCandidates(
  DailyRecommendAlgorithm algorithm,
  Set<String> exclusionSet,
  List<_Collected> collected,
  Ref ref,
) async {
  final keywords = algorithm.topArtistNames
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty)
      .toList();
  if (keywords.isEmpty) return;

  final tasks = <_CloudSearchTask>[];
  for (final p in ref.read(cloudProvidersProvider)) {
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
    while (cursor < tasks.length && cloudCount < _maxCloudCandidates) {
      final task = tasks[cursor++];
      try {
        final provider = cloudProviderByIdRef(ref, task.providerId);
        if (provider == null) continue;
        // 已选范围只遍历选定文件夹；没选目录默认全部目录（盘侧搜索
        // 失败自动回退根目录全盘遍历）
        final hits = await cloudKeywordSearchAudio(
          provider: provider,
          cred: task.cred,
          accountId: task.accountId,
          selectedRoots: task.roots,
          keyword: task.keyword,
          scanCacheStore: ref.read(cloudScanCacheStoreProvider),
        );
        final total = hits.length;
        for (
          var rank = 0;
          rank < total && cloudCount < _maxCloudCandidates;
          rank++
        ) {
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
          if (!_accept(item, durationMs: 0, exclusionSet: exclusionSet)) {
            continue;
          }
          cloudCount++;
          collected.add((
            item: item,
            score: (total > 0 ? (1 - rank / total) * 0.5 : 0.5) + 0.05,
          ));
        }
      } catch (e) {
        AppLog.debug('home', '网盘候选搜索失败: $e');
      }
    }
  }

  final workerCount = math.min(_searchConcurrency, tasks.length);
  await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
}

/// 本地候选收集（与网盘候选同构）：库内歌曲歌手段或歌名命中推荐歌手才收；
/// 分数同网盘尺度（+0.05 偏置），同池竞争，全局限量。
void _collectLocalCandidates(
  DailyRecommendAlgorithm algorithm,
  Set<String> exclusionSet,
  List<_Collected> collected,
  List<Song> localSongs,
) {
  final keywords = <String>{
    for (final k in algorithm.topArtistNames)
      if (_normalizeText(k.trim()).isNotEmpty) _normalizeText(k.trim()),
  };
  if (keywords.isEmpty || localSongs.isEmpty) return;

  final seen = <String>{};
  final hits = <Song>[];
  for (final s in localSongs) {
    if (hits.length >= _maxLocalCandidates) break;
    if (s.path.isEmpty || s.title.isEmpty) continue;
    final normTitle = _normalizeText(s.title);
    if (normTitle.isEmpty) continue;
    // 与插件候选一致：短于 45s 的曲目不参与
    if (s.duration > 0 && s.duration * 1000 < _minDurationMs) continue;
    final artistSegs = s.artist
        .split(RegExp(r'[/、,&]'))
        .map(_normalizeText)
        .toList();
    if (!artistSegs.any(keywords.contains) && !keywords.contains(normTitle)) {
      continue;
    }
    final key = '$normTitle|${_normalizeText(_firstArtist(s.artist))}';
    if (exclusionSet.contains(key) || !seen.add(key)) continue;
    hits.add(s);
  }

  for (var rank = 0; rank < hits.length; rank++) {
    final s = hits[rank];
    collected.add((
      item: DailyRecommendItem(
        song: {
          'name': s.title,
          'singer': s.artist.isEmpty ? tr('本地音乐') : s.artist,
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
      score: (1 - rank / hits.length) * 0.5 + 0.05,
    ));
  }
}

Future<List<PluginSearchResult>> _searchPlugin(
  PluginEngine engine,
  PluginSource plugin,
  String keyword,
) async {
  if (plugin.format.usesMfSandbox) {
    return PluginCatalogService(engine, [
      plugin,
    ]).searchMusic(plugin, keyword, limit: _searchLimit);
  }
  final sourceKeys = plugin.sources.isEmpty
      ? <String>['default']
      : plugin.sources;
  final merged = <PluginSearchResult>[];
  for (final key in sourceKeys) {
    try {
      merged.addAll(
        await engine.searchInPlugin(plugin, key, keyword, limit: _searchLimit),
      );
    } catch (e) {
      AppLog.debug('home', '插件源搜索失败: $e');
    }
  }
  return merged;
}

const Duration _aliveProbeTtl = Duration(minutes: 15);

const Duration _aliveProbeTimeout = Duration(seconds: 4);

final BoundedCache<String, ({bool alive, DateTime at})> _aliveProbes =
    BoundedCache(128);

Future<bool> _probePluginAlive(
  PluginEngine engine,
  PluginSource p,
  String keyword,
) async {
  final cached = _aliveProbes[p.id];
  if (cached != null && DateTime.now().difference(cached.at) < _aliveProbeTtl) {
    return cached.alive;
  }
  bool alive = false;
  try {
    if (!await engine.canPlayMusic(p)) throw StateError('not playable');
    final hits = await _probeSearchOne(
      engine,
      p,
      keyword,
    ).timeout(_aliveProbeTimeout);
    if (hits.isEmpty) {
      alive = true;
    } else if (p.format == PluginFormat.lx) {
      final first = hits.first;
      final lxSource = first.source.isNotEmpty ? first.source : 'kw';
      final songInfo = jsonMap(first.rawData) ?? first.toJson();
      final r = await engine
          .getMusicUrl(p, lxSource, songInfo, '128k')
          .timeout(_aliveProbeTimeout);
      alive = r != null && jsonString(r['url']).isNotEmpty;
    } else {
      final r = await pluginGetMediaUrl(
        engine,
        p,
        Map<String, dynamic>.from(hits.first.toJson()),
        preferred: 'low',
        fallback: 'pause',
      ).timeout(_aliveProbeTimeout);
      alive = r != null && r.url.isNotEmpty;
    }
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

bool _accept(
  DailyRecommendItem item, {
  required int durationMs,
  required Set<String> exclusionSet,
}) {
  if (item.title.isEmpty || item.artist.isEmpty) return false;
  if (durationMs > 0 && durationMs < _minDurationMs) return false;
  final key = item.dedupKey;
  if (key == null) return false;
  if (exclusionSet.contains(key)) return false;
  return true;
}

List<DailyRecommendItem> _pickBatch(
  List<DailyRecommendItem> candidates,
  DailyRecommendAlgorithm algorithm,
  int batch,
) {
  // Core 优先（music/recommend::pick_batch_seed + shuffle_picked，7202283）；
  // 桥异常回退 Dart mulberry32 原实现。
  try {
    final shuffled = jsonDecode(
      recommendShufflePicked(
        itemsJson: jsonEncode([for (final c in candidates) _itemJson(c)]),
        seed: pickBatchSeed(dailySeed: algorithm.dailySeed, batch: batch),
        count: algorithm.targetCount,
      )!,
    );
    if (shuffled is List) {
      return jsonMapList(shuffled).map(_itemFromJson).toList();
    }
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
  final seed = algorithm.dailySeed + batch * 7919;
  final rand = _mulberry32(seed);
  final pool = List<DailyRecommendItem>.from(candidates);
  for (var i = pool.length - 1; i > 0; i--) {
    final j = (rand() * (i + 1)).floor();
    final tmp = pool[i];
    pool[i] = pool[j];
    pool[j] = tmp;
  }
  return pool.sublist(
    0,
    math.min(math.max(1, algorithm.targetCount), pool.length),
  );
}
