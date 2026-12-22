import '../../src/core/json_safe.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../src/core/application_logger.dart';
import '../../src/library/library_provider.dart';
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/plugin/plugin_catalog.dart';
import '../../src/plugin/plugin_host_fallback.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/playlist/playlist_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/ui/cover_image.dart';
import '../../src/widgets/stagger_in.dart';
import '../../src/ui/online_cover.dart';
import '../../src/ui/press_scale.dart';
import '../home/online_detail_page.dart';
import '../library/song_list_page.dart';
import '../../src/i18n/i18n.dart';
import 'search_page.dart';

// ==================== 歌手/专辑/歌单 tab ====================

class CatalogTab extends ConsumerStatefulWidget {
  final CatalogKind kind;
  final String keyword;
  final SourceItem source;

  const CatalogTab({
    super.key,
    required this.kind,
    required this.keyword,
    required this.source,
  });

  @override
  ConsumerState<CatalogTab> createState() => _CatalogTabState();
}

class _CatalogTabState extends ConsumerState<CatalogTab>
    with AutomaticKeepAliveClientMixin {
  void pageSetState(VoidCallback fn) => setState(fn);
  List<CatalogItem> _items = const [];
  bool loading = false;
  String searchedHash = '';
  CatalogKind? _searchedKind;
  int _page = 1;
  bool hasMore = false;
  bool loadingMore = false;

  /// 歌手/专辑/歌单网格：桌面端搜索目录网格同款按行入场（base 200ms / 行 140ms / 600ms）
  late final StaggerWindow _gridStagger = StaggerWindow(
    baseDelayMs: 200,
    staggerMs: 140,
    rowMs: 600,
    durationMs: 600,
    maxRows: 7,
    onClosed: () {
      if (mounted) pageSetState(() {});
    },
  );

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.keyword.trim().isNotEmpty) {
      final q = widget.keyword.trim();
      search(q, '${widget.source.id}|${widget.kind.name}|$q');
    }
  }

  @override
  void didUpdateWidget(covariant CatalogTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final q = widget.keyword.trim();
    if (q.isEmpty) return;
    final hash = '${widget.source.id}|${widget.kind.name}|$q';
    if (hash != searchedHash) search(q, hash);
  }

  @override
  void dispose() {
    _gridStagger.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final q = widget.keyword.trim();
    final name = _kindName(widget.kind);

    if (q.isEmpty) {
      return emptyHint(
        tr('输入关键词搜索{name}', {'name': name}),
        scheme,
        source: widget.source.name,
      );
    }
    if (loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return emptyHint(
        tr('没有找到相关{name}', {'name': name}),
        scheme,
        source: widget.source.name,
      );
    }

    // 歌手/专辑/歌单统一网格（与桌面端搜索目录网格对齐）：歌手圆形头像居中，
    // 专辑/歌单方形封面卡片，与榜单页同款
    return _buildCatalogGrid(
      scheme,
      bottomInset: 92.0 + MediaQuery.paddingOf(context).bottom,
      showMore: _isLxPlaylist && loadingMore,
    );
  }

  /// 搜索目录网格：歌手圆形头像居中，专辑/歌单方形封面卡片，与榜单页同款
  Widget _buildCatalogGrid(
    ColorScheme scheme, {
    required double bottomInset,
    required bool showMore,
  }) {
    final isArtist = widget.kind == CatalogKind.artist;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth == 0) {
          // 滚动立即关掉入场窗口（桌面端同款），避免滚动中段的卡片带延迟闪现
          _gridStagger.stop();
          if (n.metrics.axis == Axis.vertical) _maybeLoadMore(n.metrics);
        }
        return false;
      },
      child: LayoutBuilder(
        builder: (context, cons) {
          // 竖屏固定 3 列；横屏列数动态（与榜单页嵌入模式同款 92 上限）
          final landscape =
              MediaQuery.orientationOf(context) == Orientation.landscape;
          final cols = landscape ? (cons.maxWidth / 92).ceil().clamp(1, 8) : 3;
          return GridView.builder(
            // 水平 14 的页边距与榜单页一致，保证 3 列下卡片宽度和间距相同
            padding: EdgeInsets.fromLTRB(
              14,
              ContentTopInsetScope.of(context),
              14,
              bottomInset,
            ),
            gridDelegate: landscape
                ? (isArtist
                      ? const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 92,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.8,
                        )
                      : const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 92,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.7,
                        ))
                : (isArtist
                      ? const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.8,
                        )
                      : const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.72,
                        )),
            itemCount: _items.length + (showMore ? 1 : 0),
            itemBuilder: (context, i) {
              if (i >= _items.length) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }
              final item = _items[i];
              return _gridStagger.wrap(
                i ~/ cols,
                isArtist
                    ? _artistGridCard(item, compact: landscape)
                    : _catalogGridCard(item, compact: landscape),
              );
            },
          );
        },
      ),
    );
  }

  Widget _catalogGridCard(CatalogItem item, {required bool compact}) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      item.subtitle,
      item.sourceTag,
    ].where((x) => x.isNotEmpty).join(' · ');
    return PressableScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(compact ? 10 : 12),
        onTap: () => _open(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(compact ? 10 : 12),
                child: _catalogGridCover(item, compact: compact),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }

  Widget _catalogGridCover(CatalogItem item, {required bool compact}) {
    final scheme = Theme.of(context).colorScheme;
    final size = compact ? 92.0 : 200.0;
    final radius = compact ? 10.0 : 12.0;
    if (item.localAlbum != null) {
      return CoverImage(
        songPath: item.localAlbum!.firstSongPath,
        width: size,
        height: size,
        radius: radius,
        icon: Icons.album,
      );
    }
    if (item.localPlaylist != null) {
      return Container(
        color: scheme.secondaryContainer,
        alignment: Alignment.center,
        child: Icon(Icons.queue_music, size: size * 0.4, color: scheme.primary),
      );
    }
    return OnlineCover(url: item.coverUrl, size: size, radius: radius);
  }

  /// 歌手网格卡片：圆形头像 + 居中标题/副标题（桌面端搜索目录网格同款）
  Widget _artistGridCard(CatalogItem item, {required bool compact}) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      item.subtitle,
      item.sourceTag,
    ].where((x) => x.isNotEmpty).join(' · ');
    return PressableScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _open(item),
        child: Column(
          children: [
            SizedBox(
              width: compact ? 72 : 88,
              height: compact ? 72 : 88,
              child: _artistGridAvatar(item),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }

  Widget _artistGridAvatar(CatalogItem item) {
    const size = 88.0;
    final a = item.localArtist;
    if (a != null) {
      return CoverImage(
        songPath: a.firstSongPath,
        width: size,
        height: size,
        radius: size / 2,
        icon: Icons.person,
        placeholder: letterLeading(a.name, Theme.of(context).colorScheme),
      );
    }
    return OnlineCover(url: item.coverUrl, size: size, radius: size / 2);
  }
}

extension _CatalogTabSearch on _CatalogTabState {
  bool get _isLxPlaylist =>
      widget.source.type == SourceType.lx &&
      widget.kind == CatalogKind.playlist;

  String _kindName(CatalogKind k) => switch (k) {
    CatalogKind.artist => tr('歌手'),
    CatalogKind.album => tr('专辑'),
    CatalogKind.playlist => tr('歌单'),
  };

  List<PluginSource> plugins() => ref.read(pluginManagerProvider).sources;

  Future<void> search(String q, String hash) async {
    final src = widget.source;
    pageSetState(() {
      searchedHash = hash;
      loading = q.isNotEmpty;
      // 新搜索发起时先清上一轮结果，避免旧关键词/旧源的内容在新搜索期间
      // 被误点播或误显示「已加载全部」
      if (q.isNotEmpty || _searchedKind != widget.kind) _items = const [];
      _page = 1;
      hasMore = false;
      loadingMore = false;
    });
    if (q.isEmpty) return;

    final List<CatalogItem> out = [];
    try {
      if (src.isLocal) {
        out.addAll(_searchLocal(q));
      } else if (src.type == SourceType.musicfree) {
        out.addAll(await _searchMusicFree(q));
      } else {
        if (widget.kind == CatalogKind.playlist) {
          final sheets = await _fetchLxSheets(q, 1);
          hasMore = sheets.length >= 30;
          out.addAll(_lxSheetsItems(sheets));
        } else {
          out.addAll(await _searchLxDerive(q));
        }
      }
    } catch (e) {
      AppLog.warn('plugin', '[search] ${widget.source.name} 搜索异常: $e');
      if (!mounted) return;
      if (searchedHash != hash) return;
      pageSetState(() {
        searchedHash = '';
        _items = const [];
        loading = false;
      });
      return;
    }
    if (!mounted) return;
    if (searchedHash != hash) return;
    _gridStagger.start();
    pageSetState(() {
      _items = out;
      _searchedKind = widget.kind;
      loading = false;
    });
  }

  List<CatalogItem> _searchLocal(String q) {
    final lower = q.toLowerCase();
    final tag = tr('本地');
    final out = <CatalogItem>[];
    try {
      switch (widget.kind) {
        case CatalogKind.artist:
          final artists = ref.read(libraryProvider).artists;
          for (final a in artists) {
            if (a.name.toLowerCase().contains(lower)) {
              out.add(
                CatalogItem(
                  kind: 'artist',
                  title: a.name,
                  subtitle: tr('{n} 首', {'n': a.count}),
                  sourceTag: tag,
                  localArtist: a,
                ),
              );
            }
          }
        case CatalogKind.album:
          final albums = ref.read(libraryProvider).albums;
          for (final a in albums) {
            if (a.name.toLowerCase().contains(lower) ||
                a.artist.toLowerCase().contains(lower)) {
              out.add(
                CatalogItem(
                  kind: 'album',
                  title: a.name,
                  subtitle: tr('{artist} · {n} 首', {
                    'artist': a.artist,
                    'n': a.count,
                  }),
                  sourceTag: tag,
                  localAlbum: a,
                ),
              );
            }
          }
        case CatalogKind.playlist:
          final playlists = ref.read(playlistManagerProvider).playlists;
          for (final p in playlists) {
            if (p.name.toLowerCase().contains(lower)) {
              out.add(
                CatalogItem(
                  kind: 'playlist',
                  title: p.name,
                  subtitle: tr('{n} 首', {'n': p.songs.length}),
                  sourceTag: tag,
                  localPlaylist: p,
                ),
              );
            }
          }
      }
    } catch (e) {
      AppLog.warn('search', '本地目录搜索失败: $e');
    }
    return out;
  }

  Future<List<CatalogItem>> _searchMusicFree(String q) async {
    final engine = await ref.read(pluginEngineProvider.future);
    final source = widget.source;
    final catalog = PluginCatalogService(engine, plugins());
    final out = <CatalogItem>[];
    final tag = source.name;
    try {
      switch (widget.kind) {
        case CatalogKind.artist:
          final list = await catalog.searchArtists(source.plugin!, q);
          for (final a in list) {
            out.add(
              CatalogItem(
                kind: 'artist',
                title: a.name,
                coverUrl: a.avatarUrl,
                sourceTag: tag,
                onlinePlugin: source.plugin,
                onlineRaw: a.raw,
              ),
            );
          }
        case CatalogKind.album:
          final list = await catalog.searchAlbums(source.plugin!, q);
          for (final a in list) {
            out.add(
              CatalogItem(
                kind: 'album',
                title: a.name,
                subtitle: a.artist,
                coverUrl: a.coverUrl,
                sourceTag: tag,
                onlinePlugin: source.plugin,
                onlineRaw: a.raw,
              ),
            );
          }
        case CatalogKind.playlist:
          final list = await catalog.searchSheets(source.plugin!, q);
          for (final s in list) {
            out.add(
              CatalogItem(
                kind: 'playlist',
                title: s.title,
                subtitle: s.subtitle,
                coverUrl: s.coverUrl,
                sourceTag: tag,
                onlinePlugin: source.plugin,
                onlineRaw: s.raw,
              ),
            );
          }
      }
    } catch (e) {
      AppLog.warn('search', 'MusicFree 目录搜索失败: $e');
    }
    return out;
  }

  Future<List<CatalogItem>> _searchLxDerive(String q) async {
    final engine = await ref.read(pluginEngineProvider.future);
    final source = widget.source;
    final songs = await engine.searchInPlugin(
      source.plugin!,
      source.lxKey ?? '',
      q,
      limit: 60,
    );
    final isArtist = widget.kind == CatalogKind.artist;
    final map = <String, CatalogItem>{};
    for (final s in songs) {
      final key = isArtist ? s.singer.trim() : s.albumName.trim();
      if (key.isEmpty) continue;
      final existing = map[key];
      if (existing != null) {
        existing.directSongs.add(s);
        continue;
      }
      map[key] = CatalogItem(
        kind: isArtist ? 'artist' : 'album',
        title: key,
        subtitle: isArtist ? '' : s.singer,
        coverUrl: s.img,
        sourceTag: source.name,
        directSource: source.plugin,
        directSongs: [s],
      );
    }
    return map.values.toList();
  }

  Future<List<Map<String, dynamic>>> _fetchLxSheets(String q, int page) async {
    final source = widget.source;
    return lxHostPlaylistSearchFallback(
      source.plugin!,
      source.lxKey ?? '',
      q,
      page: page,
      limit: 30,
    );
  }

  List<CatalogItem> _lxSheetsItems(List<Map<String, dynamic>> sheets) {
    final source = widget.source;
    final out = <CatalogItem>[];
    for (final s in sheets) {
      final trackCount = s['trackCount'];
      final playCount = s['playCount'];
      final parts = <String>[
        if ((jsonNullableString(s['artist']))?.isNotEmpty == true)
          jsonString(s['artist']),
        if (trackCount is num && trackCount > 0)
          tr('{n} 首', {'n': trackCount.toInt()}),
        if (playCount is num && playCount > 0) formatPlayCount(playCount),
      ];
      out.add(
        CatalogItem(
          kind: 'playlist',
          title: jsonString(s['title']),
          subtitle: parts.join(' · '),
          coverUrl: jsonNullableString(s['coverUrl']),
          sourceTag: source.name,
          onlinePlugin: source.plugin,
          onlineRaw: s,
        ),
      );
    }
    return out;
  }

  Future<void> _loadNextLxPage() async {
    if (loading || loadingMore || !hasMore) return;
    final q = widget.keyword.trim();
    if (q.isEmpty) return;
    pageSetState(() => loadingMore = true);
    final next = _page + 1;
    try {
      final sheets = await _fetchLxSheets(q, next);
      if (!mounted) return;
      final add = _lxSheetsItems(sheets);
      pageSetState(() {
        if (add.isNotEmpty) {
          _items = [..._items, ...add];
          _page = next;
        }
        hasMore = sheets.length >= 30;
        loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      pageSetState(() {
        hasMore = false;
        loadingMore = false;
      });
    }
  }

  void _maybeLoadMore(ScrollMetrics metrics) {
    if (!_isLxPlaylist) return;
    if (metrics.extentAfter > 320) return;
    _loadNextLxPage();
  }

  Future<void> _open(CatalogItem item) async {
    FocusScope.of(context).unfocus();
    final landscape = useLandscape(ref);
    if (item.localArtist != null) {
      final a = item.localArtist!;
      Future<List<Song>> loader() =>
          ref.read(libraryProvider.notifier).songsByArtist(a.name);
      // 横屏：下钻内嵌右容器二级面板；竖屏走原路由
      if (landscape) {
        ref.read(landscapeDetailProvider.notifier).state =
            LandscapeSongListDetail(title: a.name, loader: loader);
        return;
      }
      context.push(
        '/song-list',
        extra: SongListArgs(title: a.name, loader: loader),
      );
      return;
    }
    if (item.localAlbum != null) {
      final a = item.localAlbum!;
      Future<List<Song>> loader() =>
          ref.read(libraryProvider.notifier).songsByAlbum(a.key);
      if (landscape) {
        ref.read(landscapeDetailProvider.notifier).state =
            LandscapeSongListDetail(title: a.name, loader: loader);
        return;
      }
      context.push(
        '/song-list',
        extra: SongListArgs(title: a.name, loader: loader),
      );
      return;
    }
    if (item.localPlaylist != null) {
      final playlist = item.localPlaylist!;
      final items = playlist.songs.map(importedSongToQueueItem).toList();
      if (items.isNotEmpty) {
        await ref.read(playerProvider.notifier).playQueue(items, startIndex: 0);
      }
      return;
    }
    final engine = ref.read(pluginEngineProvider).valueOrNull;
    if (engine == null) return;
    if (item.isDirectPlay) {
      final source = item.directSource!;
      final first = item.directSongs.first;
      final isAlbum = item.kind == 'album';
      final lxKey = first.source;
      final raw = <String, dynamic>{
        '_lxSource': lxKey,
        'name': item.title,
        if (isAlbum) ...{
          'id': first.albumId ?? first.albumMid ?? item.title,
          'albumId': first.albumId,
          'albumMid': first.albumMid,
        },
      };
      final args = OnlineDetailArgs(
        type: isAlbum ? OnlineDetailType.album : OnlineDetailType.artist,
        pluginId: source.id,
        title: item.title,
        subtitle: item.subtitle,
        coverUrl: item.coverUrl,
        raw: raw,
      );
      if (landscape) {
        ref.read(landscapeDetailProvider.notifier).state =
            LandscapeOnlineDetail(args);
        return;
      }
      context.push('/online-detail', extra: args);
      return;
    }
    final args = OnlineDetailArgs(
      type: switch (item.kind) {
        'artist' => OnlineDetailType.artist,
        'album' => OnlineDetailType.album,
        _ => OnlineDetailType.playlist,
      },
      pluginId: item.onlinePlugin?.id ?? '',
      title: item.title,
      subtitle: item.subtitle,
      coverUrl: item.coverUrl,
      raw: item.onlineRaw ?? const {},
    );
    if (landscape) {
      ref.read(landscapeDetailProvider.notifier).state = LandscapeOnlineDetail(
        args,
      );
      return;
    }
    context.push('/online-detail', extra: args);
  }
}
