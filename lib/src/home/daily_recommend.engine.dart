part of 'daily_recommend.dart';

const _searchLimit = 20;

const _searchConcurrency = 4;

const _maxCandidates = 300;

const _maxCloudCandidates = 20;

const _maxLocalCandidates = 20;

const _minDurationMs = 45000;

const _cacheKey = 'daily_recommend_v6';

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
  String source,
  String sourceId,
  String strategyId,
  int rank,
  double weight,
  int durationMs,
});

({String source, String sourceId}) _candidateSource(DailyRecommendItem item) {
  final cloud = item.cloud;
  if (cloud != null) {
    var sourceId = jsonString(jsonMap(cloud['file'])?['id']);
    if (sourceId.isEmpty) sourceId = jsonString(item.song['songmid']);
    return (source: jsonString(cloud['providerId']), sourceId: sourceId);
  }
  final local = item.local;
  if (local != null) {
    return (source: 'local', sourceId: jsonString(local['path']));
  }
  if (usesMfSandboxValue(item.pluginFormat)) {
    var sourceId = jsonString(item.song['songmid']);
    if (sourceId.isEmpty) sourceId = jsonString(item.song['id']);
    return (source: item.pluginId, sourceId: sourceId);
  }
  var source = jsonString(item.song['source']);
  if (source.isEmpty) source = item.pluginId;
  var sourceId = jsonString(item.song['songmid']);
  if (sourceId.isEmpty) sourceId = jsonString(item.song['songId']);
  if (sourceId.isEmpty) sourceId = jsonString(item.song['id']);
  return (source: source, sourceId: sourceId);
}

String _clipCandidateField(String value, int max) =>
    value.length <= max ? value : value.substring(0, max);

Map<String, dynamic> _candidatePayload(_Collected c) => {
  'song_name': _clipCandidateField(c.item.title, 200),
  'singer': _clipCandidateField(c.item.artist, 200),
  'album': c.item.album,
  'duration_ms': c.durationMs,
  'cover_url': c.item.coverUrl ?? '',
  'source': c.source,
  'source_id': _clipCandidateField(c.sourceId, 128),
  'strategy_id': _clipCandidateField(c.strategyId, 32),
  'rank': c.rank,
  'weight': c.weight,
};

String _scorePrimaryKey(
  String songName,
  String singer,
  String sourceId,
  String strategyId,
) => '$songName\u001F$singer\u001F$sourceId\u001F$strategyId';

String _scoreSecondaryKey(String songName, String singer) =>
    '$songName\u001F$singer';

Future<List<_Collected>> _executeAlgorithm(
  DailyRecommendAlgorithm algorithm,
  PluginEngine engine,
  List<PluginSource> pluginSources,
  List<Song> localSongs,
  Ref ref, {
  bool Function()? shouldStop,
}) async {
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

  // 网盘收集与插件探活/搜索并发推进，各自写独立列表最后按收集顺序汇总。
  final cloudCollected = <_Collected>[];
  final cloudFuture = _collectCloudCandidates(
    algorithm,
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
  _collectLocalCandidates(algorithm, collected, localSongs);
  return collected.length > _maxCandidates
      ? collected.sublist(0, _maxCandidates)
      : collected;
}

/// DailyRecommendItem ↔ JSON（与 _DailyCache 条目序列化同构）。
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
