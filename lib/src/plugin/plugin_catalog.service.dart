part of 'plugin_catalog.dart';

// 榜单封面回填缓存：部分 MF 插件的榜单 API 不返回封面（如 bilibili 每周必看/
// 排行榜只有标题），插件只能给所有条目塞同一张静态图标；App 侧按「榜单第一页
// 首个视频封面」回填，结果持久化 7 天（每周必看期号每周轮换，缓存键含期号自然失效）
const String _kTopListCoverCacheKey = 'plugin.toplist_covers.v1';
const int _topListCoverTtlMs = 7 * 24 * 60 * 60 * 1000;
// bilibili 官方榜（热门/入站必刷/排行榜 17 个）排在每周必看 12 期之后，
// 上限须覆盖全部榜单条目，否则官方榜抢不到回填名额
const int _topListCoverFetchCap = 32;
Map<String, Map<String, dynamic>>? _topListCoverCache;
final Map<String, Future<String?>> _topListCoverInflight = {};

Future<Map<String, Map<String, dynamic>>> _loadTopListCoverCache() async {
  final cached = _topListCoverCache;
  if (cached != null) return cached;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kTopListCoverCacheKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _topListCoverCache = decoded.map<String, Map<String, dynamic>>(
          (k, v) => MapEntry(
            k.toString(),
            v is Map ? Map<String, dynamic>.from(v) : {},
          ),
        );
      }
    }
  } catch (e) {
    AppLog.debug('app', 'plugin_catalog.service 忽略异常: $e');
  }
  return _topListCoverCache ??= {};
}

Future<void> _saveTopListCoverCache(
  Map<String, Map<String, dynamic>> cache,
) async {
  _topListCoverCache = cache;
  try {
    final now = DateTime.now().millisecondsSinceEpoch;
    cache.removeWhere(
      (k, v) => now - ((v['ts'] as num?)?.toInt() ?? 0) >= _topListCoverTtlMs,
    );
    if (cache.length > 300) {
      final keys = cache.keys.toList()
        ..sort(
          (a, b) => ((cache[a]!['ts'] as num?)?.toInt() ?? 0).compareTo(
            (cache[b]!['ts'] as num?)?.toInt() ?? 0,
          ),
        );
      for (final k in keys.take(cache.length - 300)) {
        cache.remove(k);
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTopListCoverCacheKey, jsonEncode(cache));
  } catch (e) {
    AppLog.debug('app', 'plugin_catalog.service 忽略异常: $e');
  }
}

extension PluginCatalogServiceMethods on PluginCatalogService {
  List<PluginSource> get musicFreeSources =>
      sources.where((s) => s.enabled && s.format.usesMfSandbox).toList();

  /// 已启用且覆盖榜单平台（wy/kg/kw/tx）的 LX 音源，
  /// 榜单能力由 lx_toplist 兜底模块保证，无需探测插件方法
  List<PluginSource> get lxToplistSources => sources
      .where(
        (s) =>
            s.enabled &&
            s.format == PluginFormat.lx &&
            s.sources.toSet().intersection(const {
              'wy',
              'kg',
              'kw',
              'tx',
            }).isNotEmpty,
      )
      .toList();

  Future<Set<String>> _availableMethods(PluginSource source) async {
    await engine.ensureLoaded(source);
    final meta = engine.metadataOf(source.id);
    final list = meta?['_availableMethods'];
    if (list is List) return list.map((e) => e.toString()).toSet();
    return const {};
  }

  Future<bool> supportsTopLists(PluginSource source) async {
    if (source.format == PluginFormat.lx) {
      return lxToplistSources.contains(source);
    }
    return (await _availableMethods(source)).contains('getTopLists');
  }

  // ==================== 基础调用 ====================

  Future<dynamic> _call(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
  }) async {
    await engine.ensureLoaded(source);
    return engine.call(source.id, method, args, timeoutMs: timeoutMs);
  }

  // ==================== 榜单 ====================

  Future<List<MfSheetItem>> getTopLists(
    PluginSource source, {
    String? lxKey,
  }) async {
    if (source.format == PluginFormat.lx) {
      return _getLxTopLists(source, lxKey: lxKey);
    }
    try {
      final result = await _call(source, 'getTopLists', []);
      if (result is! List) return const [];
      final items = <MfSheetItem>[];
      for (final category in result) {
        if (category is! Map) continue;
        final cat = category.cast<String, dynamic>();
        final data = cat['data'];
        if (data is List && data.isNotEmpty) {
          for (final e in data) {
            if (e is! Map) continue;
            final m = Map<String, dynamic>.from(e);
            m['_isTopList'] = true;
            items.add(_toSheet(m, source, categoryTitle: cat['title']));
          }
        } else {
          cat['_isTopList'] = true;
          items.add(_toSheet(cat, source));
        }
      }
      return items;
    } catch (_) {
      return const [];
    }
  }

  /// LX 榜单数据：走 lx_toplist 元数据链路（Rust 固定原生实现，签名配置可
  /// 关闭/调整平台来源），
  /// 各平台分组扁平进单组。subtitle 取榜单 description（MfSheetItem.subtitle
  /// 首段为 artist，分组标题在榜单页无独立展示位，故不传 categoryTitle）。
  Future<List<MfSheetItem>> _getLxTopLists(
    PluginSource source, {
    String? lxKey,
  }) async {
    final keys = source.sources
        .where((k) => const {'wy', 'kg', 'kw', 'tx'}.contains(k))
        .where((k) => lxKey == null || k == lxKey)
        .toList();
    final groups = await lxToplistBoardsFallback(keys);
    final items = <MfSheetItem>[];
    for (final category in groups) {
      if (category is! Map) continue;
      final cat = category.cast<String, dynamic>();
      final data = cat['data'];
      if (data is! List) continue;
      for (final e in data) {
        if (e is! Map) continue;
        final m = Map<String, dynamic>.from(e);
        m['_isTopList'] = true;
        // chip 即平台：条目缺 source 时回退 chip 的 lxKey
        final src = (m['source'] ?? '').toString();
        m['_lxSource'] = src.isNotEmpty
            ? src
            : (lxKey ?? (keys.length == 1 ? keys.first : ''));
        final desc = (m['description'] ?? '').toString();
        if (desc.isNotEmpty) m['artist'] = desc;
        items.add(_toSheet(m, source));
      }
    }
    return items;
  }

  Future<List<PluginSearchResult>> getTopListDetail(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final list = await _tryCallList(source, 'getTopListDetail', [item, page]);
    return _maybeFillQqDurations(source, list);
  }

  /// 回填榜单真实封面：同 coverUrl 复用 ≥3 次视为插件静态图标（榜单 API 无封面），
  /// 取该榜单第一页首个视频封面替代。单次最多 12 条控制成本，持久缓存 7 天；
  /// 拉取失败保持原图。仅 MF 源（LX 榜单封面来自真实数据）。调用方应先展示
  /// 原列表、后台调用本方法后再刷新，避免阻塞首屏
  Future<List<MfSheetItem>> enrichTopListCovers(
    PluginSource source,
    List<MfSheetItem> boards,
  ) async {
    if (boards.isEmpty || source.format == PluginFormat.lx) return boards;
    final counts = <String, int>{};
    for (final b in boards) {
      final c = b.coverUrl;
      if (c != null && c.isNotEmpty) counts[c] = (counts[c] ?? 0) + 1;
    }
    final generic = counts.entries
        .where((e) => e.value >= 3)
        .map((e) => e.key)
        .toSet();
    if (generic.isEmpty) return boards;

    final cache = await _loadTopListCoverCache();
    final now = DateTime.now().millisecondsSinceEpoch;
    final targets = <MfSheetItem>[];
    for (final b in boards) {
      if (targets.length >= _topListCoverFetchCap) break;
      final c = b.coverUrl;
      if (c != null && generic.contains(c)) targets.add(b);
    }
    if (targets.isEmpty) return boards;

    final resolved = <MfSheetItem, String>{};
    // 分批回填：bilibili 榜单官方榜（热门/排行榜）排每周必看 12 期之后，
    // 一次性并发全量拉取易触发 B 站风控（-412），按每批 8 个串行推进
    Future<void> fetchOne(MfSheetItem b) async {
      final key = '${source.id}|${b.id}';
      final hit = cache[key];
      if (hit != null &&
          now - ((hit['ts'] as num?)?.toInt() ?? 0) < _topListCoverTtlMs) {
        final c = hit['cover'] as String?;
        if (c != null && c.isNotEmpty) resolved[b] = c;
        return;
      }
      final inflight = _topListCoverInflight[key];
      final task = inflight ?? _fetchTopListFirstCover(source, b.raw);
      _topListCoverInflight[key] = task;
      try {
        final cover = await task;
        if (cover != null && cover.isNotEmpty) {
          resolved[b] = cover;
          cache[key] = {'cover': cover, 'ts': now};
        }
      } catch (_) {
        // 拉取失败保持静态图标，不缓存失败结果
      } finally {
        if (identical(_topListCoverInflight[key], task)) {
          _topListCoverInflight.remove(key);
        }
      }
    }

    for (var i = 0; i < targets.length; i += 8) {
      await Future.wait(targets.skip(i).take(8).map(fetchOne));
    }
    if (resolved.isEmpty) return boards;
    await _saveTopListCoverCache(cache);
    return boards.map((b) {
      final cover = resolved[b];
      if (cover == null) return b;
      return MfSheetItem(
        id: b.id,
        title: b.title,
        artist: b.artist,
        coverUrl: cover,
        playCount: b.playCount,
        trackCount: b.trackCount,
        platform: b.platform,
        pluginId: b.pluginId,
        isTopList: b.isTopList,
        isAlbum: b.isAlbum,
        raw: b.raw,
      );
    }).toList();
  }

  Future<String?> _fetchTopListFirstCover(
    PluginSource source,
    Map<String, dynamic> item,
  ) async {
    final tracks = await getTopListDetail(source, item);
    for (final t in tracks) {
      final c = t.img;
      if (c != null && c.trim().isNotEmpty) return c;
    }
    return null;
  }

  // ==================== 推荐歌单 ====================

  /// MF 插件协议自带推荐歌单能力（getRecommendSheetTags/getRecommendSheetsByTag）；
  /// LX 音源经 lx_recommend_sheets 兜底模块提供同协议能力（平台集合与榜单一致）
  Future<bool> supportsRecommendSheets(PluginSource source) async {
    if (source.format == PluginFormat.lx) {
      return lxToplistSources.contains(source);
    }
    return (await _availableMethods(source)).contains('getRecommendSheetTags');
  }

  /// MF 插件 getRecommendSheetTags 的标签形态：
  /// {defaultTag}（少数插件）、{tags:[...]}（旧约定）、
  /// {pinned:[...], data:[{title, data:[...]}]}（MusicFree 标准形态，
  /// 酷我/JOOX 等社区插件）。标准形态按 pinned 首个标签作默认，兜底
  /// 首分组首标签；标签须原样回传（如酷我 pinned 带 digest 影响取数端点）。
  dynamic _defaultRecommendTag(dynamic tags) {
    if (tags is! Map) return null;
    final defaultTag = tags['defaultTag'];
    if (defaultTag != null) return defaultTag;
    final legacyTags = tags['tags'];
    if (legacyTags is List && legacyTags.isNotEmpty) return legacyTags.first;
    final candidates = <dynamic>[
      if (tags['pinned'] is List) ...(tags['pinned'] as List),
      if (tags['data'] is List &&
          (tags['data'] as List).isNotEmpty &&
          (tags['data'] as List).first is Map)
        ...((((tags['data'] as List).first as Map)['data'] ?? const [])
            as List),
    ];
    for (final candidate in candidates) {
      if (candidate is Map && candidate['id'] != null) {
        return Map<String, dynamic>.from(candidate);
      }
    }
    return null;
  }

  /// 推荐歌单首页：getRecommendSheetTags 取默认标签，getRecommendSheetsByTag
  /// 拉第一页。无标签协议的插件以 null 标签调用，由插件自身回退默认。
  /// lxKey 用于二级页把多平台 LX 音源按平台拆分（与榜单页同款）
  Future<List<MfSheetItem>> getRecommendSheets(
    PluginSource source, {
    String? lxKey,
  }) async {
    if (source.format == PluginFormat.lx) {
      return _getLxRecommendSheets(source, lxKey: lxKey);
    }
    try {
      dynamic tag;
      try {
        tag = _defaultRecommendTag(
          await _call(source, 'getRecommendSheetTags', []),
        );
      } catch (_) {
        // 标签接口异常不阻塞默认推荐，交由插件以 null 标签走自身默认逻辑
      }
      final result = await _call(source, 'getRecommendSheetsByTag', [tag, 1]);
      return extractMfResultList(result)
          .map((m) => _toSheet(m, source))
          .where((s) => s.title.isNotEmpty)
          .toList();
    } catch (e) {
      AppLog.warn('plugin', '[catalog] ${source.name} 推荐歌单获取失败: $e');
      return const [];
    }
  }

  /// LX 推荐歌单数据：走 lx_recommend_sheets 元数据链路（Rust 固定原生实现，
  /// 签名配置可关闭/调整平台来源）。取 pinned 首个标签（按其 source 平台）拉第一页；
  /// 空结果且有标签时以 null 标签（各平台默认推荐）对首个平台重试一次。
  /// 指定 lxKey 时仅在该平台内取数，且只接受该平台的标签
  Future<List<MfSheetItem>> _getLxRecommendSheets(
    PluginSource source, {
    String? lxKey,
  }) async {
    final keys = source.sources
        .where((k) => const {'wy', 'kg', 'kw', 'tx'}.contains(k))
        .where((k) => lxKey == null || k == lxKey)
        .toList();
    if (keys.isEmpty) return const [];
    try {
      final tags = await lxRecommendSheetTagsFallback(keys);
      Map<String, dynamic>? tag;
      final pinned = tags?['pinned'];
      if (pinned is List && pinned.isNotEmpty && pinned.first is Map) {
        final first = (pinned.first as Map).cast<String, dynamic>();
        if (lxKey == null || (first['source'] ?? '').toString() == lxKey) {
          tag = first;
        }
      }
      final tagSource = (tag?['source'] ?? '').toString();
      final srcKey = tagSource.isNotEmpty ? tagSource : keys.first;
      var list = _lxRecommendSheetList(
        await lxRecommendSheetsByTagFallback(srcKey, tag, 1),
        srcKey,
        source,
      );
      if (list.isEmpty && tag != null) {
        list = _lxRecommendSheetList(
          await lxRecommendSheetsByTagFallback(keys.first, null, 1),
          keys.first,
          source,
        );
      }
      return list;
    } catch (e, st) {
      AppLog.warn('plugin', '[catalog] ${source.name} LX推荐歌单获取失败: $e\n$st');
      return const [];
    }
  }

  List<MfSheetItem> _lxRecommendSheetList(
    Map<String, dynamic>? result,
    String fallbackSource,
    PluginSource source,
  ) {
    final data = result?['data'];
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .map((m) {
          // 条目缺 source 时回退请求的平台键
          final src = (m['source'] ?? '').toString();
          m['_lxSource'] = src.isNotEmpty ? src : fallbackSource;
          m['_lxPlaylistId'] = (m['id'] ?? '').toString();
          return m;
        })
        .map((m) => _toSheet(m, source))
        .where((s) => s.title.isNotEmpty)
        .toList();
  }

  // ==================== 歌单 ====================

  Future<({List<PluginSearchResult> songs, bool? isEnd})>
  getMusicSheetInfoWithEnd(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final imported = _importedTracksOf(item);
    if (imported != null) {
      final songs = page == 1
          ? imported
                .map((e) => mfItemToSearchResult(e, source))
                .where((r) => r.name.isNotEmpty)
                .toList()
          : const <PluginSearchResult>[];
      return (songs: await _maybeFillQqDurations(source, songs), isEnd: true);
    }
    final methods = await _availableMethods(source);
    if (methods.contains('getMusicSheetInfo')) {
      final raw = await _tryCallRaw(source, 'getMusicSheetInfo', [item, page]);
      if (raw != null) {
        final list = extractMfResultList(raw);
        if (list.isNotEmpty) {
          // MusicFree 宿主协议：插件把 trackIds 放在 result.sheetItem 里回传
          // （如网易云插件用模块级缓存 + sheetItem._trackIds 续页）。原样合并回
          // item（与调用方共享同一引用），下一页调用时插件可直接拿到全量 ID，
          // 不依赖其模块缓存在沙箱里存活。
          final resultSheet = raw['sheetItem'];
          if (resultSheet is Map) {
            try {
              item.addAll(Map<String, dynamic>.from(resultSheet));
            } catch (_) {
              // 只读 map 忽略
            }
          }
          if (page == 1) {
            // 插件歌单详情单页截断时用宿主全量补齐（酷狗 31 / QQ 50 场景）
            final fullSheet = await _hostFullSheetIfTruncated(
              source,
              item,
              list,
              extractMfIsEnd(raw),
            );
            if (fullSheet != null && fullSheet.isNotEmpty) {
              return (
                songs: await _maybeFillQqDurations(source, fullSheet),
                isEnd: true,
              );
            }
          }
          final songs = list
              .map((e) => mfItemToSearchResult(e, source))
              .where((r) => r.name.isNotEmpty)
              .toList();
          return (
            songs: await _maybeFillQqDurations(source, songs),
            isEnd: extractMfIsEnd(raw),
          );
        }
      }
    }
    if (page == 1 && methods.contains('search')) {
      final title = _stripHtml(item['title'] ?? item['name'] ?? '');
      if (title.isNotEmpty) {
        final songs = await _tryCallList(source, 'search', [title, 1, 'music']);
        return (songs: songs, isEnd: true);
      }
    }
    return (songs: const <PluginSearchResult>[], isEnd: true);
  }

  // ==================== 宿主歌单全量兜底（插件单页截断） ====================

  // 部分聚合插件歌单详情不分页，且上游接口单页有上限（酷狗 31 / QQ 50），
  // 而宿主 playlist_fetcher（导入链路）能拿全量。此处仅在插件首页之后做
  // 截断检测，命中时用宿主实现补全（kg/wy/tx/kw/mg 有宿主实现的平台）。
  int? _sheetDeclaredCount(Map<String, dynamic> sheetItem) {
    const keys = [
      'trackCount',
      'trackcount',
      'track_count',
      'worksNum',
      'worksnum',
      'totalworks',
      'songcount',
      'songCount',
      'song_count',
      'totalSongNum',
      'total_song_num',
    ];
    final raw = sheetItem['rawData'];
    for (final entry in [
      sheetItem,
      if (raw is Map) Map<String, dynamic>.from(raw),
    ]) {
      for (final k in keys) {
        final v = entry[k];
        final n = v is num
            ? v.toInt()
            : (v is String && RegExp(r'^\d+$').hasMatch(v)
                  ? int.tryParse(v)
                  : null);
        if (n != null && n > 0) return n;
      }
    }
    return null;
  }

  // ID 比对键并集（小写）：插件条目与宿主条目的标识字段形态不同，取双方常见字段
  List<String> _sheetSongIdKeys(dynamic item) {
    if (item is! Map) return const [];
    final raw = item['rawData'];
    return [
          item['id'],
          item['songmid'],
          item['songId'],
          item['song_id'],
          item['hash'],
          item['audioId'],
          item['audio_id'],
          item['musicId'],
          if (raw is Map) ...[
            raw['songmid'],
            raw['songId'],
            raw['hash'],
            raw['id'],
          ],
        ]
        .where((v) => v != null && v.toString().isNotEmpty)
        .map((v) => v.toString().toLowerCase())
        .toList();
  }

  // 截断检测与宿主补全（仅 page===1 调用）：
  // 1) 声明曲目数已知且 ≤ 插件首页 → 首页已完整；
  // 2) 插件未声称结尾（isEnd !== true）→ 交回常规分页循环；
  // 3) 插件声称结尾 → 探测第二页确认单页型后，依次试宿主全量；结果必须
  //    严格多于插件首页，且至少 1 首能与首页对上 ID（防纯数字 ID 跨平台撞车串单）。
  Future<List<PluginSearchResult>?> _hostFullSheetIfTruncated(
    PluginSource source,
    Map<String, dynamic> sheetItem,
    List<Map<String, dynamic>> page1List,
    bool? page1IsEnd,
  ) async {
    final declared = _sheetDeclaredCount(sheetItem);
    if (declared != null && declared <= page1List.length) return null;
    if (page1IsEnd != true) return null;

    var probeCount = 0;
    var probeFirstKeys = const <String>[];
    try {
      final probeRaw = await _tryCallRaw(source, 'getMusicSheetInfo', [
        sheetItem,
        2,
      ]);
      if (probeRaw != null) {
        final probeList = extractMfResultList(probeRaw);
        probeCount = probeList.length;
        probeFirstKeys = probeList.isNotEmpty
            ? _sheetSongIdKeys(probeList.first)
            : const [];
      }
    } catch (_) {
      // 第二页异常按「不翻页」处理
    }
    if (probeCount > 0) {
      // 单页型插件可能忽略 page 参数，第二页返回与首页相同的内容。
      // 首条 ID 对得上 → 视为未翻页，继续走宿主全量兜底；否则交回常规分页循环。
      final page1FirstKeys = _sheetSongIdKeys(page1List.first);
      final duplicated = probeFirstKeys.any(page1FirstKeys.contains);
      if (!duplicated) return null;
    }

    final rawId = sheetItem['rawData'] is Map
        ? (sheetItem['rawData'] as Map)['id']
        : null;
    final sheetId = (sheetItem['id'] ?? rawId ?? '').toString().trim();
    if (sheetId.isEmpty) return null;
    final page1Keys = <String>{
      for (final s in page1List) ..._sheetSongIdKeys(s),
    };

    final runners = <String, Future<HostSheetImportResult?> Function(String)>{
      'kg': KgSheetImport.import,
      'wy': WySheetImport.import,
      'tx': TxSheetImport.import,
      'kw': KwSheetImport.import,
      'mg': MgSheetImport.import,
    };
    for (final entry in runners.entries) {
      try {
        final result = await entry.value(sheetId);
        if (result == null ||
            result.tracks.isEmpty ||
            result.tracks.length <= page1List.length) {
          continue;
        }
        final overlapped = result.tracks.any(
          (s) => _sheetSongIdKeys(s).any(page1Keys.contains),
        );
        if (!overlapped) continue;
        AppLog.debug(
          'plugin',
          '[${source.name}] 歌单详情单页截断(${page1List.length}/${result.tracks.length})，'
              '宿主 ${entry.key} 全量兜底: $sheetId',
        );
        // 复用 _importedTracks 条目形状：播放链路与导入歌单一致
        return result.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
      } catch (e) {
        AppLog.warn('plugin', '[${source.name}] 宿主 ${entry.key} 歌单详情兜底失败: $e');
      }
    }
    return null;
  }

  List<Map<String, dynamic>>? _importedTracksOf(Map<String, dynamic> item) {
    final raw = item['_importedTracks'];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    return null;
  }

  Future<bool> supportsSheetImport(PluginSource source) => _availableMethods(
    source,
  ).then((m) => m.contains('importMusicSheet') || m.contains('importPlaylist'));

  Future<List<Map<String, dynamic>>> _importSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('importMusicSheet')) return const [];
    return _tryCallRawList(source, 'importMusicSheet', [urlLike]);
  }

  Future<List<PluginSearchResult>> importMusicSheet(
    PluginSource source,
    String urlLike,
  ) async {
    final raw = await _importSheetRaw(source, urlLike);
    if (raw.isEmpty) return const [];
    final songs = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .take(2000)
        .toList();
    return _maybeFillQqDurations(source, songs);
  }

  Future<PluginSearchResult?> importMusicItem(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('importMusicItem')) return null;
    final raw = await _tryCallRaw(source, 'importMusicItem', [urlLike]);
    if (raw == null) return null;
    Map<String, dynamic>? item;
    if (raw is Map && (raw['id'] != null || raw['songmid'] != null)) {
      item = raw.cast<String, dynamic>();
    } else {
      final list = extractMfResultList(raw);
      if (list.isNotEmpty) item = list.first;
    }
    if (item == null) return null;
    final r = mfItemToSearchResult(item, source);
    return r.name.isEmpty ? null : r;
  }

  /// 链接/歌单 ID 精确导入：am importPlaylist → 插件 importMusicSheet →
  /// 五平台宿主兜底。返回 null 表示该音源无法精确导入此输入。
  /// 供 searchSheets 与导入页「自动识别」遍历音源使用（不落公开搜索）。
  Future<MfSheetItem?> importSheetExact(
    PluginSource source,
    String keyword,
  ) async {
    // am 插件（animemusic/1）歌单导入：importPlaylist 返回真实歌单
    // 名/封面/创建者，优先走它
    final methods = await _availableMethods(source);
    if (methods.contains('importPlaylist')) {
      final raw = await _tryCallRaw(source, 'importPlaylist', [keyword]);
      final sheet = _sheetFromAnimeImport(source, keyword, raw);
      if (sheet != null) return sheet;
    }
    // 先规范化成纯歌单 ID 再传插件（部分插件 URL 正则有缺陷，见
    // normalizeSheetLinkKeyword 注释）；对象返回（带真实歌单名）优先用其名
    final importKeyword = await PluginCatalogService.normalizeSheetLinkKeyword(
      keyword,
    );
    // QQ 分享页缺歌单 id（实测：n3/taoge 页无 id 参数时 hosteuin 换不出
    // disstid）：跳过插件直传，避免插件把 URL 当搜索词导入到无关歌单；
    // 先试宿主 QQ 抓取（taoge 短链 302 后带 id 的形态可命中），仍失败
    // 即终止该音源精确导入（调用方回退搜索链路）。
    if (PluginCatalogService.qqShareLinkMissingId(keyword)) {
      final txSheet = await _txFallbackSheet(source, keyword);
      if (txSheet != null) return txSheet;
      return null;
    }
    final directRaw = await _tryCallRaw(source, 'importMusicSheet', [
      importKeyword,
    ]);
    final directTracks = <Map<String, dynamic>>[];
    var directTitle = '';
    if (directRaw is List) {
      directTracks.addAll(extractMfResultList(directRaw));
    } else if (directRaw is Map) {
      directTitle = directRaw['title']?.toString() ?? '';
      final ml = directRaw['musicList'];
      if (ml is List) {
        directTracks.addAll(extractMfResultList(ml));
      }
    }
    if (directTracks.isNotEmpty) {
      final sheet = _sheetFromImportedTracks(
        source,
        importKeyword,
        directTracks,
      ).first;
      if (directTitle.trim().isEmpty) return sheet;
      return MfSheetItem(
        id: sheet.id,
        title: directTitle,
        coverUrl: sheet.coverUrl,
        trackCount: sheet.trackCount,
        artist: sheet.artist,
        platform: sheet.platform,
        pluginId: sheet.pluginId,
        raw: sheet.raw,
      );
    }
    // 插件对部分平台歌单解析失败或返回空：宿主兜底
    final kgSheet = await _kgFallbackSheet(source, keyword);
    if (kgSheet != null) return kgSheet;
    final qsSheet = await _qsFallbackSheet(source, keyword);
    if (qsSheet != null) return qsSheet;
    final wySheet = await _wyFallbackSheet(source, keyword);
    if (wySheet != null) return wySheet;
    final txSheet = await _txFallbackSheet(source, keyword);
    if (txSheet != null) return txSheet;
    final kwSheet = await _kwFallbackSheet(source, keyword);
    if (kwSheet != null) return kwSheet;
    final mgSheet = await _mgFallbackSheet(source, keyword);
    if (mgSheet != null) return mgSheet;
    return null;
  }

  List<MfSheetItem> _sheetFromImportedTracks(
    PluginSource source,
    String keyword,
    List<Map<String, dynamic>> tracks,
  ) {
    final title = tr('{name}收藏夹', {'name': source.name});
    return [
      MfSheetItem(
        id: keyword,
        title: title,
        coverUrl: _extractCover(tracks.first),
        trackCount: tracks.length,
        platform: source.name,
        pluginId: source.id,
        raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
      ),
    ];
  }

  Future<MfSheetItem> _hostImportSheetItem(
    PluginSource source,
    String keyword,
    HostSheetImportResult result,
  ) async {
    final songs = result.tracks
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    final title = result.name.isNotEmpty
        ? result.name
        : tr('{name}收藏夹', {'name': source.name});
    return MfSheetItem(
      id: keyword,
      title: title,
      artist: result.author,
      coverUrl: result.cover.isNotEmpty
          ? result.cover
          : (result.tracks.isNotEmpty
                ? _extractCover(result.tracks.first)
                : null),
      trackCount: songs.isNotEmpty ? songs.length : result.tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': result.tracks},
    );
  }

  /// 宿主侧歌单兜底导入（歌单源更新链路用）：
  /// 酷狗→汽水→网易云→QQ→酷我→咪咕依次尝试（新四平台按来源门槛收敛数字 ID 歧义）。
  /// 返回原始曲目 map。
  Future<List<Map<String, dynamic>>> importHostSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    // 内置 lx 兜底仅在对应平台有启用插件时可用（无插件不兜底）
    final kg = hasEnabledLxPluginFor(sources, 'kg')
        ? await KgSheetImport.import(urlLike)
        : null;
    if (kg != null && kg.tracks.isNotEmpty) {
      final songs = kg.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return kg.tracks;
    }
    final qs = hasEnabledLxPluginFor(sources, 'qishui')
        ? await QishuiSheetImport.import(urlLike)
        : null;
    if (qs != null && qs.tracks.isNotEmpty) {
      final songs = qs.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return qs.tracks;
    }
    if ((WySheetImport.isWyKeyword(urlLike) ||
            WySheetImport.isWySource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'wy')) {
      final wy = await WySheetImport.import(urlLike);
      if (wy != null && wy.tracks.isNotEmpty) {
        final songs = wy.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return wy.tracks;
      }
    }
    if ((TxSheetImport.isTxKeyword(urlLike) ||
            TxSheetImport.isTxSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'tx')) {
      final tx = await TxSheetImport.import(urlLike);
      if (tx != null && tx.tracks.isNotEmpty) {
        final songs = tx.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return tx.tracks;
      }
    }
    if ((KwSheetImport.isKwKeyword(urlLike) ||
            KwSheetImport.isKwSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'kw')) {
      final kw = await KwSheetImport.import(urlLike);
      if (kw != null && kw.tracks.isNotEmpty) {
        final songs = kw.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return kw.tracks;
      }
    }
    if ((MgSheetImport.isMgKeyword(urlLike) ||
            MgSheetImport.isMgSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'mg')) {
      final mg = await MgSheetImport.import(urlLike);
      if (mg != null && mg.tracks.isNotEmpty) {
        final songs = mg.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return mg.tracks;
      }
    }
    return const [];
  }

  /// am importPlaylist 返回 {id,title,cover,creator,desc,total,list}，
  /// 曲目结构同 search；用真实歌单元数据包成单一导入结果
  MfSheetItem? _sheetFromAnimeImport(
    PluginSource source,
    String keyword,
    dynamic raw,
  ) {
    if (raw is! Map) return null;
    final list = raw['list'];
    if (list is! List || list.isEmpty) return null;
    final tracks = list
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final title = (raw['title'] ?? '').toString().trim();
    final total = _toInt(raw['total']) ?? 0;
    return MfSheetItem(
      id: keyword,
      title: title.isNotEmpty ? title : tr('{name}歌单', {'name': source.name}),
      artist: (raw['creator'] ?? '').toString(),
      coverUrl: (raw['cover'] ?? '').toString(),
      trackCount: total > 0 ? total : tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
    );
  }

  // ==================== 歌手 ====================

  Future<List<MfArtistItem>> searchArtists(
    PluginSource source,
    String keyword,
  ) async {
    final list = await _tryCallRawList(source, 'search', [
      keyword,
      1,
      'artist',
    ]);
    return list
        .map((m) => _toArtist(m, source))
        .where((a) => a.name.isNotEmpty)
        .toList();
  }

  Future<List<PluginSearchResult>> getArtistWorks(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final methods = await _availableMethods(source);
    if (methods.contains('getArtistWorks')) {
      final list = await _tryCallList(source, 'getArtistWorks', [
        item,
        page,
        'music',
      ]);
      if (list.isNotEmpty) return _maybeFillQqDurations(source, list);
    }
    if (page == 1 && methods.contains('search')) {
      final name = _stripHtml(
        item['name'] ?? item['title'] ?? item['artist'] ?? '',
      );
      if (name.isNotEmpty) {
        return _tryCallList(source, 'search', [name, 1, 'music']);
      }
    }
    return const [];
  }

  Future<List<MfAlbumItem>> getArtistAlbums(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final list = await _tryCallRawList(source, 'getArtistWorks', [
      item,
      page,
      'album',
    ]);
    return list
        .map((m) => _toAlbum(m, source))
        .where((a) => a.name.isNotEmpty)
        .toList();
  }

  Future<String> getArtistInfo(
    PluginSource source,
    Map<String, dynamic> item,
  ) async {
    try {
      final methods = await _availableMethods(source);
      if (!methods.contains('getArtistInfo')) return '';
      final info = await _call(source, 'getArtistInfo', [item]);
      if (info is! Map) return '';
      return _extractDescription(info.cast<String, dynamic>());
    } catch (_) {
      return '';
    }
  }

  // ==================== 专辑 ====================

  Future<List<MfAlbumItem>> searchAlbums(
    PluginSource source,
    String keyword,
  ) async {
    var list = await _tryCallRawList(source, 'search', [keyword, 1, 'album']);
    var albums = list.map((m) => _toAlbum(m, source)).toList();
    if (albums.isEmpty && isQqMusicPluginSource(source, _platformOf(source))) {
      final fb = await qqHostAlbumSearchFallback(source, keyword);
      albums = fb.map((m) => _toAlbum(m, source)).toList();
    }
    return albums.where((a) => a.name.isNotEmpty).toList();
  }

  /// 专辑曲目。不截断数量（小说类专辑可达数千条），isEnd 取插件返回值，
  /// 插件未返回时为 null，由调用方按页大小兜底。
  Future<({List<PluginSearchResult> songs, bool? isEnd})> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('getAlbumInfo')) {
      if (methods.contains('search')) {
        final title = _stripHtml(
          item['title'] ?? item['name'] ?? item['album'] ?? '',
        );
        if (title.isNotEmpty) {
          final songs = await _tryCallList(source, 'search', [
            title,
            1,
            'music',
          ]);
          return (songs: songs, isEnd: true);
        }
      }
      return (songs: const <PluginSearchResult>[], isEnd: true);
    }
    final req = Map<String, dynamic>.from(item);
    final albumMid = req['albumMID'] ?? req['albummid'] ?? req['albumMid'];
    if (albumMid != null && req['albumMID'] == null) {
      req['albumMID'] = albumMid;
    }
    final raw = await _tryCallRaw(source, 'getAlbumInfo', [req, page]);
    var songs = const <PluginSearchResult>[];
    bool? isEnd;
    if (raw != null) {
      final rawList = extractMfResultList(raw);
      if (rawList.isNotEmpty) {
        songs = rawList
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        isEnd = extractMfIsEnd(raw);
      }
    }
    if (songs.isEmpty && isQqMusicPluginSource(source, _platformOf(source))) {
      final mid = (albumMid ?? '').toString();
      if (mid.isNotEmpty) {
        songs = await qqHostAlbumSongsFallback(source, mid, page: page);
        isEnd = songs.length < 30;
      }
    }
    return (songs: await _maybeFillQqDurations(source, songs), isEnd: isEnd);
  }

  // ==================== 单曲搜索（MusicFree） ====================

  String? _platformOf(PluginSource source) {
    final meta = engine.metadataOf(source.id);
    final p = meta?['platform'];
    return p is String && p.isNotEmpty ? p : null;
  }

  Future<List<PluginSearchResult>> _maybeFillQqDurations(
    PluginSource source,
    List<PluginSearchResult> list,
  ) async => qqFillSongDurations(source, _platformOf(source), list);

  Future<List<PluginSearchResult>> searchMusic(
    PluginSource source,
    String keyword, {
    int limit = 30,
  }) async {
    // MusicFree 插件 search(keyword, page) 单页约 30 条且无翻页入口：
    // 按页序并行拉取（初始 3 页；加载更多传入更大 limit，页数随 limit 增长，
    // 上限 10 页）拼取去重（部分插件忽略 page 返回全量，去重后即收敛），
    // 避免只显示第一页
    final pageCount = ((limit / 30).ceil()).clamp(1, 10);
    final pages = await Future.wait([
      for (var p = 1; p <= pageCount; p++)
        _tryCallList(source, 'search', [keyword, p, 'music'], limit: limit),
    ]);
    final seen = <String>{};
    final results = <PluginSearchResult>[];
    for (final page in pages) {
      for (final r in page) {
        final key = r.songmid.isNotEmpty
            ? '${r.source}:${r.songmid}'
            : '${r.source}:${r.name}:${r.singer}';
        if (seen.add(key)) results.add(r);
      }
    }
    if (results.isNotEmpty) return results;
    if (isQqMusicPluginSource(source, _platformOf(source))) {
      return qqHostSearchFallback(source, keyword, limit: limit);
    }
    return results;
  }

  // ==================== 内部工具 ====================

  Future<List<PluginSearchResult>> _tryCallList(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int limit = 100,
  }) async {
    final raw = await _tryCallRawList(source, method, args);
    final mapped = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    return mapped.length > limit ? mapped.sublist(0, limit) : mapped;
  }

  Future<dynamic> _tryCallRaw(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      return await _call(source, method, args);
    } catch (e) {
      AppLog.warn('plugin', '[catalog] ${source.name} $method 调用失败: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _tryCallRawList(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      final result = await _call(source, method, args);
      final list = extractMfResultList(result);
      AppLog.debug(
        'plugin',
        '[catalog] ${source.name} $method 返回 ${list.length} 条',
      );
      return list;
    } catch (e) {
      AppLog.warn('plugin', '[catalog] ${source.name} $method 调用失败: $e');
      return const [];
    }
  }

  MfSheetItem _toSheet(
    Map<String, dynamic> m,
    PluginSource source, {
    dynamic categoryTitle,
  }) {
    final id = (m['id'] ?? m['albumId'] ?? m['songId'] ?? m['musicId'] ?? '')
        .toString();
    return MfSheetItem(
      id: id,
      title: _stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: _stripHtml(
        categoryTitle ?? m['artist'] ?? m['author'] ?? m['singer'] ?? '',
      ),
      coverUrl: _extractCover(m),
      playCount: _toInt(m['playCount'] ?? m['playcount'] ?? m['play_count']),
      trackCount: _toInt(
        m['trackCount'] ?? m['trackcount'] ?? m['track_count'],
      ),
      platform: source.name,
      pluginId: source.id,
      isTopList: m['_isTopList'] == true,
      isAlbum: m['_isAlbum'] == true,
      raw: m,
    );
  }

  MfArtistItem _toArtist(Map<String, dynamic> m, PluginSource source) {
    final id = (m['id'] ?? m['artistId'] ?? '').toString();
    return MfArtistItem(
      id: id,
      name: _stripHtml(m['name'] ?? m['title'] ?? m['artist'] ?? ''),
      avatarUrl: _extractAvatar(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }

  MfAlbumItem _toAlbum(Map<String, dynamic> m, PluginSource source) {
    final id = (m['id'] ?? m['albumId'] ?? m['albumMid'] ?? '').toString();
    return MfAlbumItem(
      id: id,
      name: _stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: _extractArtistText(m),
      coverUrl: _extractCover(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }
}
