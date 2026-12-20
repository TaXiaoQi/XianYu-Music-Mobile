import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_filename.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../cloud/cloud_registry.dart';
import '../cloud/cloud_scoped_query.dart';
import '../cloud/cloud_types.dart';
import '../core/application_logger.dart';
import '../core/app_http.dart';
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

class DailyRecommendStrategy {
  final String id;
  final String type;
  final double weight;
  final List<String> queries;
  final String reason;
  const DailyRecommendStrategy({
    required this.id,
    required this.type,
    required this.weight,
    required this.queries,
    required this.reason,
  });
}

class DailyRecommendAlgorithm {
  final Map<String, dynamic> raw;
  final String date;
  final int dailySeed;
  final int targetCount;
  final List<DailyRecommendStrategy> strategies;
  final List<({String title, String artist})> exclusions;
  final List<String> topArtistNames;
  const DailyRecommendAlgorithm({
    required this.raw,
    required this.date,
    required this.dailySeed,
    required this.targetCount,
    required this.strategies,
    required this.exclusions,
    required this.topArtistNames,
  });

  factory DailyRecommendAlgorithm.fromJson(Map<String, dynamic> j) {
    // Core 优先：单点实现在 Rust core（music::recommend::parse_dsl），返回已按
    // 本地语义归一化的 JSON；Rust 不可用或解析失败时回退本地实现。
    try {
      final rustJson = parseRecommendDsl(json: jsonEncode(j));
      if (rustJson != null) {
        final r = jsonDecode(rustJson) as Map<String, dynamic>;
        final strategies = (r['strategies'] as List? ?? const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => DailyRecommendStrategy(
                id: (e['id'] as String?) ?? '',
                type: (e['type'] as String?) ?? '',
                weight: (e['weight'] as num?)?.toDouble() ?? 0,
                queries: (e['queries'] as List? ?? const [])
                    .map((q) => q.toString())
                    .toList(),
                reason: (e['reason'] as String?) ?? '',
              ),
            )
            .toList();
        final exclusions = (r['exclusions'] as List? ?? const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => (
                title: (e['title'] as String?) ?? '',
                artist: (e['artist'] as String?) ?? '',
              ),
            )
            .toList();
        return DailyRecommendAlgorithm(
          raw: j,
          date: (r['date'] as String?) ?? '',
          dailySeed: (r['daily_seed'] as num?)?.toInt() ?? 0,
          targetCount: (r['target_count'] as num?)?.toInt() ?? 30,
          strategies: strategies,
          exclusions: exclusions,
          topArtistNames: (r['top_artist_names'] as List? ?? const [])
              .map((e) => e.toString())
              .toList(),
        );
      }
    } catch (_) {
      // native 库未加载或 Core 解析失败：走本地 fallback
    }
    // 本地 fallback：与 Core parse_dsl 语义对齐的原始实现。
    final strategies = (j['strategies'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map(
          (e) => DailyRecommendStrategy(
            id: (e['id'] as String?) ?? '',
            type: (e['type'] as String?) ?? '',
            weight: (e['weight'] as num?)?.toDouble() ?? 0,
            queries: (e['queries'] as List? ?? const [])
                .map((q) => q.toString().trim())
                .where((q) => q.isNotEmpty)
                .toList(),
            reason: (e['reason'] as String?) ?? '',
          ),
        )
        .where((s) => s.queries.isNotEmpty && s.weight > 0)
        .toList();
    if (strategies.isEmpty) {
      throw FormatException(tr('算法数据无效'));
    }
    final exclusions =
        (((j['exclusions'] as Map<String, dynamic>?)?['songs']) as List? ??
                const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => (
                title: (e['title'] as String?) ?? '',
                artist: (e['artist'] as String?) ?? '',
              ),
            )
            .toList();
    final profile = j['profile'] as Map<String, dynamic>?;
    final topArtists = (profile?['top_artists'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map((e) => (e['name'] as String?) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    return DailyRecommendAlgorithm(
      raw: j,
      date: (j['date'] as String?) ?? '',
      dailySeed: (j['daily_seed'] as num?)?.toInt() ?? 0,
      targetCount: (j['target_count'] as num?)?.toInt() ?? 30,
      strategies: strategies,
      exclusions: exclusions,
      topArtistNames: topArtists.take(3).toList(),
    );
  }
}

class DailyRecommendItem {
  final Map<String, dynamic> song;
  final String reason;
  final String strategyId;
  final String pluginId;
  final String pluginFormat;

  /// 网盘载荷：存在时播放走 cloud:// 链路（pluginId 等插件字段不参与）。
  /// 结构：{providerId, accountId, providerName, file: CloudFile json}
  final Map<String, dynamic>? cloud;

  /// 本地库载荷：存在时按本地文件路径播放（与网盘候选同构兜底）。
  /// 结构：{path, durationMs, coverThumbPath?}
  final Map<String, dynamic>? local;

  const DailyRecommendItem({
    required this.song,
    required this.reason,
    required this.strategyId,
    required this.pluginId,
    this.pluginFormat = 'musicfree',
    this.cloud,
    this.local,
  });

  String get title => (song['name'] as String?) ?? '';
  String get artist => (song['singer'] as String?) ?? '';
  String get album => (song['albumName'] as String?) ?? '';
  String? get coverUrl {
    final resolved = resolveSongCoverUrl(song);
    if (resolved != null && resolved.isNotEmpty) return resolved;
    return song['img'] as String?;
  }

  int get durationMs => _intervalToMs((song['interval'] as String?) ?? '');

  String? get dedupKey {
    // Core 优先（music/recommend::recommend_dedup_key，7202283）；桥异常回退 Dart 原实现
    try {
      return recommendDedupKey(title: title, artist: artist);
    } catch (e) {
      AppLog.debug('app', 'daily_recommend 忽略异常: $e');
    }
    final normTitle = _normalizeText(title);
    final normArtist = _normalizeText(_firstArtist(artist));
    if (normTitle.isEmpty || normArtist.isEmpty) return null;
    return '$normTitle|$normArtist';
  }

  QueueItem toQueueItem(String quality) {
    final c = cloud;
    if (c != null) {
      // 网盘曲目：cloud:// 管线（时长由播放器实测回填）
      return cloudPlayQueueItem(
        CloudPlayContext(
          provider: (c['providerId'] as String?) ?? '',
          accountId: (c['accountId'] as String?) ?? '',
          file: CloudFile.fromJson(
            (c['file'] as Map?)?.cast<String, dynamic>() ?? const {},
          ),
        ),
        title: title,
        artist: artist,
      );
    }
    final l = local;
    if (l != null) {
      // 本地曲目：直接按库内文件路径播放
      return QueueItem(
        path: (l['path'] as String?) ?? '',
        title: title,
        artist: artist,
        album: album,
        durationMs: (l['durationMs'] as num?)?.toInt() ?? 0,
        coverPath: l['coverThumbPath'] as String?,
        fromDailyRecommend: true,
      );
    }
    final isMf = usesMfSandboxValue(pluginFormat);
    final src = (song['source'] as String?) ?? '';
    final mid = (song['songmid'] as String?) ?? '';
    return QueueItem(
      path: isMf ? 'plugin://$pluginId/$mid' : 'lx://$src/$mid',
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      coverUrl: coverUrl,
      onlineSongJson: jsonEncode({
        'pluginId': pluginId,
        'format': pluginFormat,
        if (!isMf) 'source': src,
        'musicInfo': song,
      }),
      onlineQuality: quality,
      source: isMf ? null : src,
      onlineInfoJson: isMf ? null : jsonEncode(song),
      fromDailyRecommend: true,
    );
  }
}

class DailyRecommendState {
  final bool loggedIn;
  final List<DailyRecommendItem> items;
  final DailyRecommendAlgorithm? algorithm;
  final int batch;
  const DailyRecommendState({
    this.loggedIn = true,
    this.items = const [],
    this.algorithm,
    this.batch = 0,
  });
}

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
  // Core 优先（music/match_norm::strong_norm，7202283）；桥异常回退 Dart 原实现
  try {
    return strongNorm(text: input);
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
  var s = input.toLowerCase();
  s = s.replaceAll(RegExp(r'[（(【\[][^）)】\]]*[）)】\]]'), '');
  s = s.replaceAll(RegExp(r"[\s'’`·・~～!！?？.。,，、]"), '');
  return s.trim();
}

String _firstArtist(String artist) {
  // Core 优先（music/match_norm::first_artist）
  try {
    return firstArtist(artist: artist);
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
  final parts = artist.split(RegExp(r'[/、,&]'));
  return parts.isEmpty ? '' : parts.first.trim();
}

int _intervalToMs(String interval) {
  // Core 优先（music/recommend::interval_to_ms，7202283）；桥异常回退 Dart 原实现
  try {
    return intervalToMs(interval: interval);
  } catch (e) {
    AppLog.debug('app', 'daily_recommend 忽略异常: $e');
  }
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

class _PluginSearchTask {
  final DailyRecommendStrategy strategy;
  final String query;
  final PluginSource plugin;
  const _PluginSearchTask(this.strategy, this.query, this.plugin);
}

typedef _Collected = ({DailyRecommendItem item, double score});

Future<List<DailyRecommendItem>> _executeAlgorithm(
  DailyRecommendAlgorithm algorithm,
  PluginEngine engine,
  List<PluginSource> pluginSources,
  List<Song> localSongs,
) async {
  final exclusionSet = <String>{};
  for (final e in algorithm.exclusions) {
    if (e.title.isEmpty) continue;
    // Core 优先（music/recommend::recommend_exclusion_key，7202283）
    try {
      exclusionSet.add(recommendExclusionKey(title: e.title, artist: e.artist));
    } catch (_) {
      exclusionSet.add(
        '${_normalizeText(e.title)}|${_normalizeText(_firstArtist(e.artist))}',
      );
    }
  }

  final enabledPlugins = pluginSources.where((s) => s.enabled).toList();
  final playable = <PluginSource>[];
  for (final p in enabledPlugins) {
    if (await engine.canPlayMusic(p)) playable.add(p);
  }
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
  final collected = <_Collected>[];
  // 网盘候选先收集：无可用插件时仍可仅凭网盘出候选
  await _collectCloudCandidates(algorithm, exclusionSet, collected);
  if (alivePlugins.isNotEmpty) {
    await _searchAll(engine, algorithm, alivePlugins, exclusionSet, collected);
  }
  // 本地库候选并入（同 key 按分数竞争）：无插件/网盘时本地兜底
  _collectLocalCandidates(algorithm, exclusionSet, collected, localSongs);

  final best = <String, _Collected>{};
  for (final c in collected) {
    final key = c.item.dedupKey;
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
      return [
        for (final m in shuffled)
          _itemFromJson((m as Map).cast<String, dynamic>()),
      ];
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
  song: (e['song'] as Map?)?.cast<String, dynamic>() ?? const {},
  reason: (e['reason'] as String?) ?? '',
  strategyId: (e['strategyId'] as String?) ?? '',
  pluginId: (e['pluginId'] as String?) ?? '',
  pluginFormat: e['pluginFormat'] as String? ?? 'musicfree',
  cloud: (e['cloud'] as Map?)?.cast<String, dynamic>(),
  local: (e['local'] as Map?)?.cast<String, dynamic>(),
);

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
) async {
  final keywords = algorithm.topArtistNames
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty)
      .toList();
  if (keywords.isEmpty) return;

  final tasks = <_CloudSearchTask>[];
  for (final p in cloudProviders) {
    try {
      final accounts = await CloudCredentialsStore.instance.accountsFor(p.id);
      if (accounts.isEmpty) continue;
      final acc = accounts.first; // 同盘多账号取首个
      // 已选文件夹范围：非空则只遍历这些文件夹；没选目录默认全部目录
      final roots = await CloudFolderSelectionStore.instance.pathsFor(
        p.id,
        acc.accountId,
      );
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
        final provider = cloudProviderById(task.providerId);
        if (provider == null) continue;
        // 已选范围只遍历选定文件夹；没选目录默认全部目录（盘侧搜索
        // 失败自动回退根目录全盘遍历）
        final hits = await cloudKeywordSearchAudio(
          provider: provider,
          cred: task.cred,
          accountId: task.accountId,
          selectedRoots: task.roots,
          keyword: task.keyword,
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
      final songInfo = first.rawData is Map<String, dynamic>
          ? Map<String, dynamic>.from(first.rawData as Map)
          : first.toJson();
      final r = await engine
          .getMusicUrl(p, lxSource, songInfo, '128k')
          .timeout(_aliveProbeTimeout);
      alive = r != null && (r['url'] as String?)?.isNotEmpty == true;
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
      return [
        for (final m in shuffled)
          _itemFromJson((m as Map).cast<String, dynamic>()),
      ];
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

class _DailyCache {
  final String ciyuanxiId;
  final String date;
  final int batch;
  final DailyRecommendAlgorithm algorithm;
  final List<DailyRecommendItem> candidates;
  const _DailyCache({
    required this.ciyuanxiId,
    required this.date,
    required this.batch,
    required this.algorithm,
    required this.candidates,
  });

  Map<String, dynamic> toJson() => {
    'ciyuanxiId': ciyuanxiId,
    'date': date,
    'batch': batch,
    'algorithm': algorithm.raw,
    'candidates': [
      for (final c in candidates)
        {
          'song': c.song,
          'reason': c.reason,
          'strategyId': c.strategyId,
          'pluginId': c.pluginId,
          'pluginFormat': c.pluginFormat,
          if (c.cloud != null) 'cloud': c.cloud,
          if (c.local != null) 'local': c.local,
        },
    ],
  };

  static _DailyCache? fromJson(Map<String, dynamic> j) {
    final algoRaw = j['algorithm'];
    if (algoRaw is! Map<String, dynamic>) return null;
    final DailyRecommendAlgorithm algorithm;
    try {
      algorithm = DailyRecommendAlgorithm.fromJson(algoRaw);
    } catch (_) {
      return null;
    }
    final candidates = (j['candidates'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map(
          (e) => DailyRecommendItem(
            song: (e['song'] as Map?)?.cast<String, dynamic>() ?? const {},
            reason: (e['reason'] as String?) ?? '',
            strategyId: (e['strategyId'] as String?) ?? '',
            pluginId: (e['pluginId'] as String?) ?? '',
            pluginFormat: e['pluginFormat'] as String? ?? 'musicfree',
            cloud: (e['cloud'] as Map?)?.cast<String, dynamic>(),
            local: (e['local'] as Map?)?.cast<String, dynamic>(),
          ),
        )
        .where(
          (c) =>
              c.song.isNotEmpty &&
              (c.pluginId.isNotEmpty || c.cloud != null || c.local != null),
        )
        .toList();
    if (candidates.isEmpty) return null;
    return _DailyCache(
      ciyuanxiId: (j['ciyuanxiId'] as String?) ?? '',
      date: (j['date'] as String?) ?? '',
      batch: (j['batch'] as num?)?.toInt() ?? 0,
      algorithm: algorithm,
      candidates: candidates,
    );
  }
}

Future<_DailyCache?> _loadCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    return _DailyCache.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

Future<void> _saveCache(_DailyCache cache) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(cache.toJson()));
  } catch (e) {
    AppLog.debug('home', '写入每日推荐缓存失败: $e');
  }
}

Future<void> clearDailyRecommendCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
  } catch (e) {
    AppLog.debug('home', '清除每日推荐缓存失败: $e');
  }
}

String? _wySongId(Map<String, dynamic> song) {
  final id = (song['songmid'] ?? song['songId'] ?? song['id'] ?? '')
      .toString()
      .trim();
  if (RegExp(r'^\d+$').hasMatch(id) && id != '0') return id;
  return null;
}

typedef _WyTrackPatch = ({String coverUrl, int durationMs});

Future<Map<String, _WyTrackPatch>> _fetchWyTrackMeta(List<String> ids) async {
  final result = <String, _WyTrackPatch>{};
  final all = ids.where((id) => RegExp(r'^\d+$').hasMatch(id)).toList();
  if (all.isEmpty) return result;

  try {
    final payload = jsonEncode({
      'c': '[${all.map((id) => '{"id":$id}').join(',')}]',
      'ids': '[${all.join(',')}]',
    });
    final encRaw = await hostWeapiEncrypt(payload: payload);
    final enc = jsonDecode(encRaw) as Map<String, dynamic>;
    final params = enc['params']?.toString() ?? '';
    final encSecKey = enc['encSecKey']?.toString() ?? '';
    if (params.isEmpty || encSecKey.isEmpty) return result;

    final body =
        'params=${Uri.encodeComponent(params)}&encSecKey=${Uri.encodeComponent(encSecKey)}';

    final resp = await appRequest(
      'POST',
      Uri.parse('https://music.163.com/weapi/v3/song/detail'),
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'User-Agent':
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/60.0.3112.90 Safari/537.36',
        'Origin': 'https://music.163.com',
        'Referer': 'https://music.163.com/',
      },
      body: body,
    ).timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 400) return result;
    final text = await resp.transform(utf8.decoder).join();
    final data = jsonDecode(text);
    if (data is! Map || data['code'] != 200) return result;
    final songs = data['songs'];
    if (songs is! List) return result;
    for (final s in songs) {
      if (s is! Map) continue;
      final id = (s['id'] ?? '').toString();
      if (!RegExp(r'^\d+$').hasMatch(id)) continue;
      final al = s['al'] is Map
          ? (s['al'] as Map).cast<String, dynamic>()
          : null;
      final album = s['album'] is Map
          ? (s['album'] as Map).cast<String, dynamic>()
          : null;
      final img =
          (al?['picUrl'] as String?) ?? (album?['picUrl'] as String?) ?? '';
      if (img.isEmpty) continue;
      final dtRaw = s['dt'] ?? s['duration'];
      final dur = dtRaw is num && dtRaw > 0 ? dtRaw.toInt() : 0;
      result[id] = (coverUrl: img, durationMs: dur);
    }
  } catch (e) {
    AppLog.debug('home', '获取网易云歌曲元信息失败: $e');
  }
  return result;
}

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
      unawaited(_backfillWyCovers(items));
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
    unawaited(_backfillWyCovers(items));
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
    state = AsyncData(
      DailyRecommendState(
        items: _pickBatch(cached.candidates, cached.algorithm, nextBatch),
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
    await ref.read(playerProvider.notifier).playQueue(queue, startIndex: index);
  }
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
}
