part of 'daily_recommend.dart';

const _searchLimit = 20;

const _searchConcurrency = 4;

const _maxCandidates = 90;

const _maxCloudCandidates = 20;

const _maxLocalCandidates = 20;

const _minDurationMs = 45000;

const _cacheKey = 'daily_recommend_v5';

int _imul(int a, int b) => ((a * b) & 0xFFFFFFFF).toSigned(32);

double Function() _mulberry32(int seed) {
  var a = seed.toUnsigned(32);
  return () {
    a = (a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = a.toSigned(32);
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t + _imul(t ^ (t >>> 7), t | 61)) ^ t;
    return ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296;
  };
}

String _normalizeText(String input) {
  // 与 Core strong_norm 逐字符等价的纯 Dart 实现，避免曲库循环逐首走同步 FFI。
  return strongMatchNormText(input);
}

String _firstArtist(String artist) {
  final parts = artist.split(RegExp(r'[/、,&]'));
  return parts.isEmpty ? '' : parts.first.trim();
}

int _intervalToMs(String interval) {
  final m = RegExp(r'^(\d+):(\d+)$').firstMatch(interval.trim());
  if (m == null) return 0;
  return (int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000;
}

String _localDateKey() {
  // Core 优先（music/recommend::local_date_key）；桥异常回退 Dart 原实现
  try {
    return localDateKey();
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

typedef _Collected = ({
  DailyRecommendItem item,
  double score,
  String? dedupKey,
  int durationMs,
});

Future<List<DailyRecommendItem>> _executeAlgorithm(
  DailyRecommendAlgorithm algorithm,
  PluginEngine engine,
  List<PluginSource> pluginSources,
  List<Song> localSongs,
  Ref ref, {
  bool Function()? shouldStop,
}) async {
  final exclusionSet = <String>{};
  for (final e in algorithm.exclusions) {
    if (e.title.isEmpty) continue;
    exclusionSet.add(
      '${_normalizeText(e.title)}|${_normalizeText(_firstArtist(e.artist))}',
    );
  }

  final enabledPlugins = pluginSources.where((s) => s.enabled).toList();
  // canPlayMusic 冷加载 QuickJS 沙箱较重：4 路 worker 池限流并发，不串行干等。
  final playableFlags = List<bool>.filled(enabledPlugins.length, false);
  var playCursor = 0;
  Future<void> playWorker() async {
    while (playCursor < enabledPlugins.length &&
        !(shouldStop?.call() ?? false)) {
      final index = playCursor++;
      try {
        playableFlags[index] = await engine
            .canPlayMusic(enabledPlugins[index])
            .timeout(const Duration(seconds: 8), onTimeout: () => false);
      } catch (e) {
        AppLog.debug('home', 'canPlayMusic 检查失败: $e');
      }
    }
  }

  final playWorkerCount = math.min(_searchConcurrency, enabledPlugins.length);
  await Future.wait([for (var i = 0; i < playWorkerCount; i++) playWorker()]);
  final playable = <PluginSource>[];
  for (var i = 0; i < enabledPlugins.length; i++) {
    if (playableFlags[i]) playable.add(enabledPlugins[i]);
  }

  // 网盘收集与插件探活/搜索并发推进，各自写独立列表最后再合并去重。
  final cloudCollected = <_Collected>[];
  final cloudFuture = _collectCloudCandidates(
    algorithm,
    exclusionSet,
    cloudCollected,
    ref,
    shouldStop: shouldStop,
  );
  String probeKeyword = '热门音乐';
  for (final s in algorithm.strategies) {
    if (s.queries.isNotEmpty) {
      probeKeyword = s.queries.first;
      break;
    }
  }
  final probes = await Future.wait(
    playable.map((p) => _probePluginAlive(engine, p, probeKeyword)),
  );
  final alivePlugins = <PluginSource>[
    for (var i = 0; i < playable.length; i++)
      if (probes[i]) playable[i],
  ];
  final pluginCollected = <_Collected>[];
  final searchFuture = alivePlugins.isNotEmpty
      ? _searchAll(
          engine,
          algorithm,
          alivePlugins,
          exclusionSet,
          pluginCollected,
          shouldStop: shouldStop,
        )
      : Future<void>.value();
  try {
    await Future.wait([cloudFuture, searchFuture]);
  } catch (e) {
    AppLog.debug('home', '候选并发收集异常: $e');
  }
  final collected = <_Collected>[...cloudCollected, ...pluginCollected];
  // 本地库候选并入（同 key 按分数竞争）：无插件/网盘时本地兜底
  _collectLocalCandidates(algorithm, exclusionSet, collected, localSongs);

  final best = <String, _Collected>{};
  for (final c in collected) {
    final key = c.dedupKey;
    if (key == null) continue;
    final prev = best[key];
    if (prev == null || c.score > prev.score) best[key] = c;
  }

  final candidates = best.values.map((v) => v.item).toList();
  // Core 优先（music/recommend::shuffle_picked，7202283）：mulberry32(dailySeed)
  // 洗牌；桥异常回退 Dart mulberry32 原实现。
  try {
    final shuffled = jsonDecode(
      recommendShufflePicked(
        itemsJson: jsonEncode([for (final c in candidates) _itemJson(c)]),
        seed: algorithm.dailySeed,
        count: _maxCandidates,
      )!,
    );
    if (shuffled is List) {
      return jsonMapList(shuffled).map(_itemFromJson).toList();
    }
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
  final rand = _mulberry32(algorithm.dailySeed);
  for (var i = candidates.length - 1; i > 0; i--) {
    final j = (rand() * (i + 1)).floor();
    final tmp = candidates[i];
    candidates[i] = candidates[j];
    candidates[j] = tmp;
  }
  return candidates.length > _maxCandidates
      ? candidates.sublist(0, _maxCandidates)
      : candidates;
}

/// DailyRecommendItem ↔ JSON（与 _DailyCache 候选序列化同构）。
Map<String, dynamic> _itemJson(DailyRecommendItem c) => {
  'song': c.song,
  'reason': c.reason,
  'strategyId': c.strategyId,
  'pluginId': c.pluginId,
  'pluginFormat': c.pluginFormat,
  if (c.cloud != null) 'cloud': c.cloud,
  if (c.local != null) 'local': c.local,
};

DailyRecommendItem _itemFromJson(Map<String, dynamic> e) => DailyRecommendItem(
  song: jsonMap(e['song']) ?? const <String, dynamic>{},
  reason: jsonString(e['reason']),
  strategyId: jsonString(e['strategyId']),
  pluginId: jsonString(e['pluginId']),
  pluginFormat: jsonString(e['pluginFormat'], 'musicfree'),
  cloud: jsonMap(e['cloud']),
  local: jsonMap(e['local']),
);
