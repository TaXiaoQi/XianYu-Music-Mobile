import '../core/json_safe.dart';
import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import 'host_sheet_import.dart';
import 'lx_plugin_gate.dart';
import 'plugin_engine.dart';
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';
import 'plugin_catalog.dart';

extension PluginCatalogServiceMethodsPart2 on PluginCatalogService {
  Future<List<PluginSearchResult>> importMusicSheet(
    PluginSource source,
    String urlLike,
  ) async {
    final raw = await importSheetRaw(source, urlLike);
    if (raw.isEmpty) return const [];
    final songs = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .take(2000)
        .toList();
    return maybeFillQqDurations(source, songs);
  }

  Future<PluginSearchResult?> importMusicItem(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await availableMethods(source);
    if (!methods.contains('importMusicItem')) return null;
    final raw = await tryCallRaw(source, 'importMusicItem', [urlLike]);
    if (raw == null) return null;
    Map<String, dynamic>? item;
    if (raw is Map && (raw['id'] != null || raw['songmid'] != null)) {
      item = jsonMap(raw);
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
    final methods = await availableMethods(source);
    if (methods.contains('importPlaylist')) {
      final raw = await tryCallRaw(source, 'importPlaylist', [keyword]);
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
      final txSheet = await txFallbackSheet(source, keyword);
      if (txSheet != null) return txSheet;
      return null;
    }
    final directRaw = await tryCallRaw(source, 'importMusicSheet', [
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
      final sheet = sheetFromImportedTracks(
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
    final kgSheet = await kgFallbackSheet(source, keyword);
    if (kgSheet != null) return kgSheet;
    final qsSheet = await qsFallbackSheet(source, keyword);
    if (qsSheet != null) return qsSheet;
    final wySheet = await wyFallbackSheet(source, keyword);
    if (wySheet != null) return wySheet;
    final txSheet = await txFallbackSheet(source, keyword);
    if (txSheet != null) return txSheet;
    final kwSheet = await kwFallbackSheet(source, keyword);
    if (kwSheet != null) return kwSheet;
    final mgSheet = await mgFallbackSheet(source, keyword);
    if (mgSheet != null) return mgSheet;
    return null;
  }

  List<MfSheetItem> sheetFromImportedTracks(
    PluginSource source,
    String keyword,
    List<Map<String, dynamic>> tracks,
  ) {
    final title = tr('{name}收藏夹', {'name': source.name});
    return [
      MfSheetItem(
        id: keyword,
        title: title,
        coverUrl: extractCover(tracks.first),
        trackCount: tracks.length,
        platform: source.name,
        pluginId: source.id,
        raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
      ),
    ];
  }

  Future<MfSheetItem> hostImportSheetItem(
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
                ? extractCover(result.tracks.first)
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
    Object? raw,
  ) {
    if (raw is! Map) return null;
    final list = raw['list'];
    if (list is! List || list.isEmpty) return null;
    final tracks = jsonMapList(list);
    final title = (raw['title'] ?? '').toString().trim();
    final total = toInt(raw['total']) ?? 0;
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
    final list = await tryCallRawList(source, 'search', [keyword, 1, 'artist']);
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
    final methods = await availableMethods(source);
    if (methods.contains('getArtistWorks')) {
      final list = await tryCallList(source, 'getArtistWorks', [
        item,
        page,
        'music',
      ]);
      if (list.isNotEmpty) return maybeFillQqDurations(source, list);
    }
    if (page == 1 && methods.contains('search')) {
      final name = stripHtml(
        item['name'] ?? item['title'] ?? item['artist'] ?? '',
      );
      if (name.isNotEmpty) {
        return tryCallList(source, 'search', [name, 1, 'music']);
      }
    }
    return const [];
  }

  Future<List<MfAlbumItem>> getArtistAlbums(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final list = await tryCallRawList(source, 'getArtistWorks', [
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
      final methods = await availableMethods(source);
      if (!methods.contains('getArtistInfo')) return '';
      final info = await callPlugin(source, 'getArtistInfo', [item]);
      if (info is! Map) return '';
      return extractDescription(jsonMap(info) ?? const <String, dynamic>{});
    } catch (_) {
      return '';
    }
  }

  // ==================== 专辑 ====================

  Future<List<MfAlbumItem>> searchAlbums(
    PluginSource source,
    String keyword,
  ) async {
    var list = await tryCallRawList(source, 'search', [keyword, 1, 'album']);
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
    final methods = await availableMethods(source);
    if (!methods.contains('getAlbumInfo')) {
      if (methods.contains('search')) {
        final title = stripHtml(
          item['title'] ?? item['name'] ?? item['album'] ?? '',
        );
        if (title.isNotEmpty) {
          final songs = await tryCallList(source, 'search', [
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
    final raw = await tryCallRaw(source, 'getAlbumInfo', [req, page]);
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
    return (songs: await maybeFillQqDurations(source, songs), isEnd: isEnd);
  }

  // ==================== 单曲搜索（MusicFree） ====================

  String? _platformOf(PluginSource source) {
    final meta = engine.metadataOf(source.id);
    final p = meta?['platform'];
    return p is String && p.isNotEmpty ? p : null;
  }

  Future<List<PluginSearchResult>> maybeFillQqDurations(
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
        tryCallList(source, 'search', [keyword, p, 'music'], limit: limit),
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

  Future<List<PluginSearchResult>> tryCallList(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int limit = 100,
  }) async {
    final raw = await tryCallRawList(source, method, args);
    final mapped = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    return mapped.length > limit ? mapped.sublist(0, limit) : mapped;
  }

  Future<dynamic> tryCallRaw(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      return await callPlugin(source, method, args);
    } catch (e) {
      AppLog.warn('plugin', '[catalog] ${source.name} $method 调用失败: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> tryCallRawList(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      final result = await callPlugin(source, method, args);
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

  MfSheetItem toSheet(
    Map<String, dynamic> m,
    PluginSource source, {
    dynamic categoryTitle,
  }) {
    final id = (m['id'] ?? m['albumId'] ?? m['songId'] ?? m['musicId'] ?? '')
        .toString();
    return MfSheetItem(
      id: id,
      title: stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: stripHtml(
        categoryTitle ?? m['artist'] ?? m['author'] ?? m['singer'] ?? '',
      ),
      coverUrl: extractCover(m),
      playCount: toInt(m['playCount'] ?? m['playcount'] ?? m['play_count']),
      trackCount: toInt(m['trackCount'] ?? m['trackcount'] ?? m['track_count']),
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
      name: stripHtml(m['name'] ?? m['title'] ?? m['artist'] ?? ''),
      avatarUrl: extractAvatar(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }

  MfAlbumItem _toAlbum(Map<String, dynamic> m, PluginSource source) {
    final id = (m['id'] ?? m['albumId'] ?? m['albumMid'] ?? '').toString();
    return MfAlbumItem(
      id: id,
      name: stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: extractArtistText(m),
      coverUrl: extractCover(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }
}
