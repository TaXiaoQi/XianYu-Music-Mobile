part of 'daily_recommend.dart';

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
        final r = jsonMap(jsonDecode(rustJson)) ?? const <String, dynamic>{};
        final strategies = jsonMapList(r['strategies'])
            .map(
              (e) => DailyRecommendStrategy(
                id: jsonString(e['id']),
                type: jsonString(e['type']),
                weight: jsonDouble(e['weight']),
                queries: jsonList(
                  e['queries'],
                ).map((q) => q.toString()).toList(),
                reason: jsonString(e['reason']),
              ),
            )
            .toList();
        final exclusions = jsonMapList(r['exclusions'])
            .map(
              (e) => (
                title: jsonString(e['title']),
                artist: jsonString(e['artist']),
              ),
            )
            .toList();
        return DailyRecommendAlgorithm(
          raw: j,
          date: jsonString(r['date']),
          dailySeed: jsonInt(r['daily_seed'], 0),
          targetCount: jsonInt(r['target_count'], 30),
          strategies: strategies,
          exclusions: exclusions,
          topArtistNames: jsonList(
            r['top_artist_names'],
          ).map((e) => e.toString()).toList(),
        );
      }
    } catch (_) {
      // native 库未加载或 Core 解析失败：走本地 fallback
    }
    // 本地 fallback：与 Core parse_dsl 语义对齐的原始实现。
    final strategies = jsonMapList(j['strategies'])
        .map(
          (e) => DailyRecommendStrategy(
            id: jsonString(e['id']),
            type: jsonString(e['type']),
            weight: jsonDouble(e['weight']),
            queries: jsonList(e['queries'])
                .map((q) => q.toString().trim())
                .where((q) => q.isNotEmpty)
                .toList(),
            reason: jsonString(e['reason']),
          ),
        )
        .where((s) => s.queries.isNotEmpty && s.weight > 0)
        .toList();
    if (strategies.isEmpty) {
      throw FormatException(tr('算法数据无效'));
    }
    final exclusions = jsonMapList(jsonMap(j['exclusions'])?['songs'])
        .map(
          (e) =>
              (title: jsonString(e['title']), artist: jsonString(e['artist'])),
        )
        .toList();
    final profile = jsonMap(j['profile']);
    final topArtists = jsonMapList(
      profile?['top_artists'],
    ).map((e) => jsonString(e['name'])).where((s) => s.isNotEmpty).toList();
    return DailyRecommendAlgorithm(
      raw: j,
      date: jsonString(j['date']),
      dailySeed: jsonInt(j['daily_seed'], 0),
      targetCount: jsonInt(j['target_count'], 30),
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

  String get title => jsonString(song['name']);
  String get artist => jsonString(song['singer']);
  String get album => jsonString(song['albumName']);
  String? get coverUrl {
    final resolved = resolveSongCoverUrl(song);
    if (resolved != null && resolved.isNotEmpty) return resolved;
    return jsonNullableString(song['img']);
  }

  int get durationMs => _intervalToMs(jsonString(song['interval']));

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
          provider: jsonString(c['providerId']),
          accountId: jsonString(c['accountId']),
          file: CloudFile.fromJson(
            jsonMap(c['file']) ?? const <String, dynamic>{},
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
        path: jsonString(l['path']),
        title: title,
        artist: artist,
        album: album,
        durationMs: jsonInt(l['durationMs'], 0),
        coverPath: jsonNullableString(l['coverThumbPath']),
        fromDailyRecommend: true,
      );
    }
    final isMf = usesMfSandboxValue(pluginFormat);
    final src = jsonString(song['source']);
    final mid = jsonString(song['songmid']);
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
  final bool isRefreshing;
  const DailyRecommendState({
    this.loggedIn = true,
    this.items = const [],
    this.algorithm,
    this.batch = 0,
    this.isRefreshing = false,
  });
}
