part of 'online_detail_page.dart';

extension _OnlineDetailPageStatePart1 on _OnlineDetailPageState {
  Future<void> _init() async {
    // 任何 await 之后都可能组件已卸载，这里提前抓容器，后续读 provider
    // 统一走容器，避免 ref 在 dispose 后抛错
    final container = ProviderScope.containerOf(context, listen: false);
    // 缓存优先（不依赖引擎/网络）：收藏歌单先展示上次结果再后台刷新
    if (widget.args.type == OnlineDetailType.playlist) {
      _cacheKey = SheetCache.keyFor(
        pluginId: widget.args.pluginId,
        title: widget.args.title,
        raw: widget.args.raw,
      );
      final cached = await SheetCache.load(_cacheKey);
      if (cached != null && cached.isNotEmpty && mounted) {
        _setState(() {
          _songs = cached;
          _loading = false;
          _stagger.start();
        });
      }
    }
    final engine = await container.read(pluginEngineProvider.future);
    final sources = container.read(pluginManagerProvider).sources;
    var source = sources.where((s) => s.id == widget.args.pluginId).toList();
    // 收藏歌单绑定的插件可能已被删除/换 id；LX host 取数只依赖 lxKey，
    // 回退到任一启用的同源 LX 插件
    if (source.isEmpty) {
      final lxKey = widget.args.raw['_lxSource'];
      if (lxKey is String && lxKey.isNotEmpty) {
        source = sources
            .where(
              (s) =>
                  s.enabled &&
                  s.format == PluginFormat.lx &&
                  s.sources.contains(lxKey),
            )
            .toList();
      }
    }
    if (source.isEmpty || !mounted) {
      if (_songs.isEmpty) {
        _setState(() {
          _loading = false;
          _sourceMissing = true;
        });
      }
      return;
    }
    _source = source.first;
    _catalog = PluginCatalogService(engine, sources);
    _searchService = PluginSearchService(engine, sources);
    final rawLxSource = widget.args.raw['_lxSource'];
    _lxSource = rawLxSource is String ? rawLxSource : null;
    await _loadSongs(reset: true, silent: _songs.isNotEmpty);
    if (widget.args.type == OnlineDetailType.artist) {
      await _loadAlbums();
    }
  }

  /// reset+silent（缓存命中后的后台刷新）：以最新第一页覆盖头部，
  /// 保留缓存中已翻到的后续内容；非 silent 的 reset 直接用最新结果。
  void _applySongs(
    List<PluginSearchResult> list, {
    required int page,
    required bool reset,
    bool silent = false,
    bool? pluginIsEnd,
  }) {
    final before = _songs.length;
    final merged = reset
        ? (silent && _songs.isNotEmpty
              ? [...list, ..._songs.skip(list.length)]
              : list)
        : () {
            final seen = _songs.map((s) => '${s.source}:${s.songmid}').toSet();
            return [
              ..._songs,
              ...list.where((s) => seen.add('${s.source}:${s.songmid}')),
            ];
          }();
    _setState(() {
      _songs = merged;
      if (reset) {
        if (!silent) _loading = false;
        if (!silent) _stagger.start();
      }
      // 歌手/专辑一次取全，首屏后即到底；榜单支持分页（MF 插件
      // getTopListDetail(item, page) / LX 分页链路），保持可加载更多，
      // 由下方「不足 30 条 / 零新增」判定收尾
      if (reset &&
          (widget.args.type == OnlineDetailType.artist ||
              widget.args.type == OnlineDetailType.album)) {
        _isEnd = true;
      }
      if (pluginIsEnd ?? list.length < 30) _isEnd = true;
      // 加载更多零新增（重复数据）说明已到底，防止触底反复拉取
      if (!reset && merged.length == before) _isEnd = true;
      _page = page;
      _loadingMore = false;
    });
    if (_cacheKey.isNotEmpty) {
      SheetCache.save(_cacheKey, _songs);
    }
  }

  Future<void> _loadSongs({bool reset = false, bool silent = false}) async {
    final catalog = _catalog;
    final source = _source;
    if (catalog == null || source == null) return;
    if (reset) {
      if (!silent) _loading = true;
      _page = 1;
      _isEnd = false;
    } else {
      if (_isEnd || _loadingMore) return;
      _setState(() => _loadingMore = true);
    }
    final page = reset ? 1 : _page + 1;
    final raw = widget.args.raw;
    final List<PluginSearchResult> list;
    bool? pluginIsEnd;
    if (_lxSource != null) {
      list = await _loadLxSongs(raw, page: page, reset: reset);
      if (!mounted) return;
      _applySongs(list, page: page, reset: reset, silent: silent);
      _backfillCovers();
      return;
    }
    switch (widget.args.type) {
      case OnlineDetailType.artist:
        list = await catalog.getArtistWorks(source, raw, page: page);
      case OnlineDetailType.album:
        final r = await catalog.getAlbumSongs(source, raw, page: page);
        list = r.songs;
        pluginIsEnd = r.isEnd;
      case OnlineDetailType.toplist:
        list = await catalog.getTopListDetail(source, raw, page: page);
      case OnlineDetailType.playlist:
        final item = Map<String, dynamic>.from(raw);
        if (item['_isAlbum'] == true) {
          item.remove('_isAlbum');
          final r = await catalog.getAlbumSongs(source, item, page: page);
          list = r.songs;
          pluginIsEnd = r.isEnd;
        } else {
          final r = await catalog.getMusicSheetInfoWithEnd(
            source,
            raw,
            page: page,
          );
          list = r.songs;
          pluginIsEnd = r.isEnd;
        }
    }
    if (!mounted) return;
    _applySongs(
      list,
      page: page,
      reset: reset,
      silent: silent,
      pluginIsEnd: pluginIsEnd,
    );
    _backfillCovers();
  }

  Future<List<PluginSearchResult>> _loadLxSongs(
    Map<String, dynamic> raw, {
    required int page,
    required bool reset,
  }) async {
    final source = _source!;
    final lxKey = _lxSource!;
    switch (widget.args.type) {
      case OnlineDetailType.artist:
        return lxHostSearchFallback(
          source,
          lxKey,
          widget.args.title,
          limit: 60,
        );
      case OnlineDetailType.album:
        var results = <PluginSearchResult>[];
        final albumId = (raw['albumMid'] ?? raw['albumId'] ?? '').toString();
        if (albumId.isNotEmpty) {
          try {
            final json = await ref
                .read(pluginNativeServiceProvider)
                .lxAlbumSongs(
                  source: lxKey,
                  albumId: albumId,
                  page: page,
                  limit: 60,
                );
            final list = jsonDecode(json);
            if (list is List) {
              results = jsonMapList(list)
                  .where(
                    (m) => (m['songmid'] ?? m['song_id'] ?? '')
                        .toString()
                        .isNotEmpty,
                  )
                  .map((m) => lxSearchItemToResult(lxKey, m))
                  .toList();
            }
          } catch (e, st) {
            AppLog.warn(
              'plugin',
              '[lxAlbumSongs] $lxKey album=$albumId EXCEPTION: $e\n$st',
            );
          }
        }
        if (results.isEmpty && reset) {
          final searchResult = await lxHostSearchFallback(
            source,
            lxKey,
            widget.args.title,
            limit: 60,
          );
          final nameNorm = widget.args.title.trim().toLowerCase();
          results = searchResult.where((s) {
            final albumNorm = s.albumName.trim().toLowerCase();
            return albumNorm == nameNorm ||
                albumNorm.contains(nameNorm) ||
                nameNorm.contains(albumNorm);
          }).toList();
          if (results.isEmpty) results = searchResult;
        }
        return results;
      case OnlineDetailType.playlist:
        final playlistId = (raw['_lxPlaylistId'] ?? '').toString();
        return lxHostPlaylistTracksFallback(
          source,
          lxKey,
          playlistId,
          page: page,
        );
      case OnlineDetailType.toplist:
        final boardId = (raw['id'] ?? '').toString();
        final songs = await lxToplistBoardSongsFallback(
          lxKey,
          boardId,
          page: page,
        );
        return songs.map((m) => lxSearchItemToResult(lxKey, m)).toList();
    }
  }

  Future<List<MfAlbumItem>> _deriveLxAlbums() async {
    final source = _source!;
    final songs = await lxHostSearchFallback(
      source,
      _lxSource!,
      widget.args.title,
      limit: 60,
    );
    final map = <String, MfAlbumItem>{};
    for (final s in songs) {
      final name = s.albumName.trim();
      if (name.isEmpty) continue;
      final id = s.albumId ?? s.albumMid ?? name;
      final key = '${s.source}:$id';
      final existing = map[key];
      if (existing != null) {
        if ((existing.coverUrl == null || existing.coverUrl!.isEmpty) &&
            (s.img != null && s.img!.isNotEmpty)) {
          map[key] = MfAlbumItem(
            id: existing.id,
            name: existing.name,
            artist: existing.artist,
            coverUrl: s.img,
            platform: existing.platform,
            pluginId: existing.pluginId,
            raw: existing.raw,
          );
        }
        continue;
      }
      map[key] = MfAlbumItem(
        id: id,
        name: name,
        artist: s.singer,
        coverUrl: s.img,
        platform: s.source,
        pluginId: source.id,
        raw: <String, dynamic>{
          '_lxSource': _lxSource!,
          'id': id,
          'name': name,
          'albumId': s.albumId,
          'albumMid': s.albumMid,
        },
      );
    }
    return map.values.toList();
  }

  void _backfillCovers() {
    final source = _source;
    if (source == null) return;
    if (lxPlatformCodeOf(source) == null) return;
    final version = ++_coverFetchVersion;
    final pending = <int>[];
    for (var i = 0; i < _songs.length; i++) {
      final r = _songs[i];
      if ((r.img == null || r.img!.isEmpty) && r.songmid.isNotEmpty) {
        pending.add(i);
      }
    }
    if (pending.isEmpty) return;
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < pending.length) {
        final idx = pending[cursor++];
        if (version != _coverFetchVersion || !mounted) return;
        final r = _songs[idx];
        final cover = await fetchLxCoverForSong(source, r);
        if (cover == null || version != _coverFetchVersion || !mounted) return;
        if (idx >= _songs.length) continue;
        _setState(() => _songs[idx] = _songs[idx].copyWith(img: cover));
      }
    }

    final n = pending.length < 3 ? pending.length : 3;
    for (var i = 0; i < n; i++) {
      unawaited(
        guardFuture(
          worker(),
          tag: 'lib/pages/home/online_detail_page.ext1.dart:328',
        ),
      );
    }
  }

  Future<void> _loadAlbums() async {
    final catalog = _catalog;
    final source = _source;
    if (catalog == null || source == null) return;
    final List<MfAlbumItem> albums;
    if (_lxSource != null) {
      albums = await _deriveLxAlbums();
    } else {
      albums = await catalog.getArtistAlbums(source, widget.args.raw);
    }
    if (!mounted) return;
    _setState(() => _albums = albums);
  }

  Future<void> _loadIntro() async {
    final catalog = _catalog;
    final source = _source;
    if (catalog == null || source == null) return;
    if (_lxSource != null) {
      if (!mounted) return;
      _setState(() {
        _intro = '';
        _introLoaded = true;
      });
      return;
    }
    final intro = await catalog.getArtistInfo(source, widget.args.raw);
    if (!mounted) return;
    _setState(() {
      _intro = intro;
      _introLoaded = true;
    });
  }

  void _playAll() => _play(0);

  QueueItem _queueItemOf(PluginSearchResult r) {
    final source = _source!;
    if (_lxSource != null && _searchService != null) {
      return _searchService!.toQueueItem(source, r);
    }
    return PluginCatalogService.toQueueItem(source, r);
  }

  void _play(int index) {
    final source = _source;
    if (source == null) return;
    final queue = _songs.map(_queueItemOf).toList();
    if (queue.isEmpty) return;
    ref.read(playerProvider.notifier).playQueue(queue, startIndex: index);
  }

  QueueItem? _queueItem(int index) {
    final source = _source;
    if (source == null) return null;
    return _queueItemOf(_songs[index]);
  }

  void _toggleFavorite(int index) {
    final item = _queueItem(index);
    if (item == null) return;
    final wasFav = ref.read(favoritesProvider).contains(item.path);
    ref.read(favoritesProvider.notifier).toggle(item);
    showXianYuToast(
      context,
      wasFav
          ? tr('已取消收藏：{t}', {'t': item.title})
          : tr('已收藏：{t}', {'t': item.title}),
    );
  }

  void _toggleCollectionFavorite() {
    final a = widget.args;
    ref
        .read(favoritesProvider.notifier)
        .toggleCollection(
          kind: a.type.name,
          pluginId: a.pluginId,
          title: a.title,
          subtitle: a.subtitle,
          coverUrl: a.coverUrl,
          raw: a.raw,
        );
  }
}
