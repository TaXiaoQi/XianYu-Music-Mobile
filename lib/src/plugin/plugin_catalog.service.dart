import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/json_safe.dart';
import '../core/application_logger.dart';
import 'host_sheet_import.dart';
import 'plugin_engine.dart';
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';
import 'plugin_catalog.dart';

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
    cache.removeWhere((k, v) => now - jsonInt(v['ts']) >= _topListCoverTtlMs);
    if (cache.length > 300) {
      final keys = cache.keys.toList()
        ..sort(
          (a, b) =>
              jsonInt(cache[a]!['ts']).compareTo(jsonInt(cache[b]!['ts'])),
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

  Future<Set<String>> availableMethods(PluginSource source) async {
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
    return (await availableMethods(source)).contains('getTopLists');
  }

  // ==================== 基础调用 ====================

  Future<dynamic> callPlugin(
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
      final result = await callPlugin(source, 'getTopLists', []);
      if (result is! List) return const [];
      final items = <MfSheetItem>[];
      for (final category in result) {
        if (category is! Map) continue;
        final cat = jsonMap(category) ?? const <String, dynamic>{};
        final data = cat['data'];
        if (data is List && data.isNotEmpty) {
          for (final e in data) {
            if (e is! Map) continue;
            final m = Map<String, dynamic>.from(e);
            m['_isTopList'] = true;
            items.add(toSheet(m, source, categoryTitle: cat['title']));
          }
        } else {
          cat['_isTopList'] = true;
          items.add(toSheet(cat, source));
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
      final cat = jsonMap(category) ?? const <String, dynamic>{};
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
        items.add(toSheet(m, source));
      }
    }
    return items;
  }

  Future<List<PluginSearchResult>> getTopListDetail(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final list = await tryCallList(source, 'getTopListDetail', [item, page]);
    return maybeFillQqDurations(source, list);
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
      if (hit != null && now - jsonInt(hit['ts']) < _topListCoverTtlMs) {
        final c = jsonNullableString(hit['cover']);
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
    return (await availableMethods(source)).contains('getRecommendSheetTags');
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
    final data = jsonList(tags['data']);
    final firstData = data.isNotEmpty ? jsonMap(data.first) : null;
    final candidates = <Object?>[
      ...jsonList(tags['pinned']),
      ...jsonList(firstData?['data']),
    ];
    for (final candidate in candidates) {
      final m = jsonMap(candidate);
      if (m != null && m['id'] != null) return m;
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
          await callPlugin(source, 'getRecommendSheetTags', []),
        );
      } catch (_) {
        // 标签接口异常不阻塞默认推荐，交由插件以 null 标签走自身默认逻辑
      }
      final result = await callPlugin(source, 'getRecommendSheetsByTag', [
        tag,
        1,
      ]);
      return extractMfResultList(result)
          .map((m) => toSheet(m, source))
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
        final first = jsonMap(pinned.first) ?? const <String, dynamic>{};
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
    return jsonMapList(data)
        .map((m) {
          // 条目缺 source 时回退请求的平台键
          final src = (m['source'] ?? '').toString();
          m['_lxSource'] = src.isNotEmpty ? src : fallbackSource;
          m['_lxPlaylistId'] = (m['id'] ?? '').toString();
          return m;
        })
        .map((m) => toSheet(m, source))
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
      return (songs: await maybeFillQqDurations(source, songs), isEnd: true);
    }
    final methods = await availableMethods(source);
    if (methods.contains('getMusicSheetInfo')) {
      final raw = await tryCallRaw(source, 'getMusicSheetInfo', [item, page]);
      if (raw != null) {
        final list = extractMfResultList(raw);
        if (list.isNotEmpty) {
          // MusicFree 宿主协议：插件把 trackIds 放在 result.sheetItem 里回传
          // （如网易云插件用模块级缓存 + sheetItem._trackIds 续页）。原样合并回
          // item（与调用方共享同一引用），下一页调用时插件可直接拿到全量 ID，
          // 不依赖其模块缓存在沙箱里存活。
          final resultSheet = jsonMap(raw)?['sheetItem'];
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
                songs: await maybeFillQqDurations(source, fullSheet),
                isEnd: true,
              );
            }
          }
          final songs = list
              .map((e) => mfItemToSearchResult(e, source))
              .where((r) => r.name.isNotEmpty)
              .toList();
          return (
            songs: await maybeFillQqDurations(source, songs),
            isEnd: extractMfIsEnd(raw),
          );
        }
      }
    }
    if (page == 1 && methods.contains('search')) {
      final title = stripHtml(item['title'] ?? item['name'] ?? '');
      if (title.isNotEmpty) {
        final songs = await tryCallList(source, 'search', [title, 1, 'music']);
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
      final probeRaw = await tryCallRaw(source, 'getMusicSheetInfo', [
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

    final rawId = jsonMap(sheetItem['rawData'])?['id'];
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
      return jsonMapList(raw);
    }
    return null;
  }

  Future<bool> supportsSheetImport(PluginSource source) => availableMethods(
    source,
  ).then((m) => m.contains('importMusicSheet') || m.contains('importPlaylist'));

  Future<List<Map<String, dynamic>>> importSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await availableMethods(source);
    if (!methods.contains('importMusicSheet')) return const [];
    return tryCallRawList(source, 'importMusicSheet', [urlLike]);
  }
}
