part of 'library_page.dart';

class _AllSongsTab extends ConsumerStatefulWidget {
  const _AllSongsTab({
    required this.topInset,
    required this.sort,
    required this.ascending,
    required this.hideDuplicates,
    required this.result,
    required this.batch,
    required this.inPane,
    required this.onToggleDedup,
    required this.onSortChanged,
    required this.onShowStats,
  });

  final double topInset;

  final _SongSort sort;
  final bool ascending;
  final bool hideDuplicates;

  final List<Song>? result;

  final SongBatchController batch;

  final bool inPane;

  final VoidCallback onToggleDedup;
  final void Function(_SongSort type, bool asc) onSortChanged;
  final void Function(BuildContext, LibraryState) onShowStats;

  @override
  ConsumerState<_AllSongsTab> createState() => _AllSongsTabState();
}

class _AllSongsTabState extends ConsumerState<_AllSongsTab> {
  /// 从曲库移除（长按单曲 / 批量栏共用）。
  /// 三段式：仅出库（默认，可恢复）、移入回收站（可恢复）、彻底删除
  /// （需设置开关 + 二次确认，Android 11+ 还有系统确认框）。
  Future<void> _removeSongs(List<Song> target) async {
    if (target.isEmpty) return;
    final hasSaf = target.any((s) => SafChannel.isSafPath(s.path));
    final hasReal = target.any((s) => !SafChannel.isSafPath(s.path));
    final mode = await chooseSongRemovalMode(
      context,
      ref,
      count: target.length,
      hasSaf: hasSaf,
      hasRealFile: hasReal,
    );
    if (mode == null || !mounted) return;
    final paths = target.map((s) => s.path).toList();
    final currentPath = ref.read(playerProvider).current?.path;
    if (currentPath != null && paths.contains(currentPath)) {
      try {
        await ref.read(playerProvider.notifier).next();
        await ref
            .read(playerProvider.notifier)
            .pauseFromSystem(origin: 'song_removal');
      } catch (e) {
        AppLog.warn('library', '删除前暂停播放失败: $e');
      }
    }
    final outcome = await ref.read(songRemovalProvider).apply(target, mode);
    if (!mounted) return;
    widget.batch.exit();
    _notifyRemoval(outcome);
  }

  void _notifyRemoval(SongRemovalOutcome outcome) {
    final n = outcome.removed.length;
    final failed = outcome.failed.length;
    final base = switch (outcome.mode) {
      SongRemovalMode.hideOnly => tr('已从曲库移除 {n} 首', {'n': n}),
      SongRemovalMode.moveToTrash => tr('已移入回收站 {n} 首', {'n': n}),
      SongRemovalMode.deleteFile => tr('已删除 {n} 首', {'n': n}),
    };
    final msg = failed > 0 ? '$base · ${tr('{n} 首失败', {'n': failed})}' : base;
    final note = outcome.note;
    showXianYuToast(context, note == null ? msg : '$msg\n$note');
    // 彻底删除不可撤销，不给撤销入口（避免误导）；其余两档给 Snackbar 撤销
    if (outcome.mode == SongRemovalMode.deleteFile) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Snackbar 可能比页面活得久（切页/横屏面板关闭后仍可点撤销），
    // 这里提前抓容器，撤销时不再依赖可能已销毁的 WidgetRef
    final container = ProviderScope.containerOf(context, listen: false);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(msg),
        action: SnackBarAction(
          label: tr('撤销'),
          onPressed: () {
            container.read(songRemovalProvider).undo(outcome);
          },
        ),
      ),
    );
  }

  /// 曲库页「更多」：删除开关 + 已隐藏歌曲 + 回收站入口。
  /// 删除开关默认关闭——不打开时移除流程里不会出现「彻底删除文件」。
  Future<void> _showLibraryMore(BuildContext context) async {
    var allow =
        ref.read(settingsProvider).valueOrNull?.removeFileOnDelete ?? false;
    await showSheetDialog<void>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.delete_forever_outlined),
                title: Text(tr('允许删除本地文件')),
                subtitle: Text(tr('开启后，移除歌曲时可选择彻底删除文件（会再次确认）')),
                value: allow,
                onChanged: (v) async {
                  setLocal(() => allow = v);
                  await ref
                      .read(settingsProvider.notifier)
                      .setRemoveFileOnDelete(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: Text(tr('已隐藏的歌曲')),
                subtitle: Text(tr('从曲库移除但文件仍保留的条目')),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    coverPageRoute<void>(
                      context,
                      (_) => const HiddenSongsPage(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(tr('回收站')),
                subtitle: Text(tr('移入回收站的歌曲文件，可恢复或永久删除')),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    coverPageRoute<void>(context, (_) => const SongTrashPage()),
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _batchPlay(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final items = sel.map((s) => s.toQueueItem()).toList();
    await ref.read(playerProvider.notifier).playQueue(items, startIndex: 0);
    widget.batch.exit();
  }

  Future<void> _batchAddToFavorites(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final fav = ref.read(favoritesProvider.notifier);
    await fav.addAll(sel.map((s) => s.toQueueItem()).toList());
    if (!mounted) return;
    showXianYuToast(context, tr('已收藏 {n} 首歌曲', {'n': sel.length}));
    widget.batch.exit();
  }

  Future<void> _batchAddToPlaylist(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final imported = sel.map(importedSongFromLocal).toList();
    await showAddToPlaylistSheet(context, ref, imported);
    widget.batch.exit();
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final songs = widget.result ?? lib.songs;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: widget.batch,
      builder: (context, _) {
        final inBatch = widget.batch.batchMode;
        final bottomPad =
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.paddingOf(context).bottom +
            (inBatch ? 140 : 0);

        final topPad = widget.topInset + (widget.inPane ? 8 : 54);

        final list = songs.isEmpty
            ? Center(child: Text(tr('没有匹配的歌曲')))
            : widget.sort == _SongSort.none
            ? SongsListView(
                themeSlot: 'ls-lib.row',
                songs: songs,
                staggerEnter: true,
                enableScrollFabs: true,
                batch: widget.batch,
                padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
                onRemoveSong: (s) => _removeSongs([s]),
                onPlay: (list, i) => ref
                    .read(playerProvider.notifier)
                    .playQueue(
                      list.map((s) => s.toQueueItem()).toList(),
                      startIndex: i,
                    ),
                onReorder: (oldIndex, newIndex) {
                  if (newIndex < 0 ||
                      newIndex >= songs.length ||
                      newIndex == oldIndex) {
                    return;
                  }
                  final paths = [for (final s in songs) s.path];
                  final moved = paths.removeAt(oldIndex);
                  paths.insert(newIndex.clamp(0, paths.length), moved);
                  ref.read(libraryProvider.notifier).reorderLocalSongs(paths);
                },
              )
            : LetterIndexSongList(
                songs: songs,
                staggerEnter: true,
                indexField: switch (widget.sort) {
                  _SongSort.title => (Song s) => s.title,
                  _SongSort.artist => (Song s) => s.artist,
                  _SongSort.album => (Song s) => s.album,
                  _SongSort.none || _SongSort.addedAt => null,
                },
                enableScrollFabs: true,
                batch: widget.batch,
                padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
                onRemoveSong: (s) => _removeSongs([s]),
                onPlay: (list, i) => ref
                    .read(playerProvider.notifier)
                    .playQueue(
                      list.map((s) => s.toQueueItem()).toList(),
                      startIndex: i,
                    ),
              );

        return Stack(
          children: [
            Positioned.fill(child: list),
            if (!widget.inPane)
              Positioned(
                top: widget.topInset,
                left: 0,
                right: 0,
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                    child: Row(
                      children: [
                        Expanded(
                          // 桌面端同款锚定排序下拉（非居中弹窗）
                          child: SortMenuButton<_SongSort>(
                            options: [
                              for (final s in _SongSort.values)
                                SortOption(value: s, label: _songSortLabel(s)),
                            ],
                            current: widget.sort,
                            ascending: widget.ascending,
                            isDirectional: _songSortDirectional,
                            defaultAscending: _songSortDefaultAsc,
                            onChanged: widget.onSortChanged,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 11,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.sort,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      _songSortLabel(widget.sort),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.arrow_drop_down,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: widget.hideDuplicates
                              ? tr('已隐藏重复歌曲')
                              : tr('隐藏重复歌曲'),
                          child: IconButton(
                            icon: Icon(
                              widget.hideDuplicates
                                  ? Icons.flip_to_front
                                  : Icons.flip_to_back,
                              color: widget.hideDuplicates
                                  ? scheme.primary
                                  : null,
                            ),
                            onPressed: widget.onToggleDedup,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.bar_chart),
                          tooltip: tr('曲库统计'),
                          onPressed: () => widget.onShowStats(context, lib),
                        ),
                        IconButton(
                          icon: Icon(
                            inBatch
                                ? Icons.check_rounded
                                : Icons.library_add_check_outlined,
                            size: 22,
                            color: inBatch ? scheme.primary : null,
                          ),
                          tooltip: inBatch ? tr('完成') : tr('批量'),
                          onPressed: () => inBatch
                              ? widget.batch.exit()
                              : widget.batch.enter(),
                        ),
                        IconButton(
                          icon: const Icon(Icons.more_vert, size: 22),
                          tooltip: tr('更多'),
                          onPressed: () => _showLibraryMore(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (inBatch)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: BatchActionBar(
                  selectedCount: widget.batch.selectedCount,
                  totalCount: songs.length,
                  showPlay: true,
                  showFavorite: true,
                  showPlaylist: true,
                  showDownload: false,
                  showRemove: true,
                  onSelectAll: () => widget.batch.toggleSelectAll({
                    for (final s in songs) s.path,
                  }),
                  onPlay: () => _batchPlay(songs),
                  onFavorite: () => _batchAddToFavorites(songs),
                  onPlaylist: () => _batchAddToPlaylist(songs),
                  onRemove: () => _removeSongs(
                    songs
                        .where((s) => widget.batch.selected.contains(s.path))
                        .toList(),
                  ),
                  onDone: widget.batch.exit,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 有方向语义的排序类型（默认排序 = 库序，降序即倒序展示；按添加时间
/// 沿用库序无方向）
bool _songSortDirectional(_SongSort s) => s != _SongSort.addedAt;

bool _songSortDefaultAsc(_SongSort s) => true;

enum _SongSort { none, title, artist, album, addedAt }

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13.5)),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistsTab extends ConsumerWidget {
  const _ArtistsTab({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref.watch(libraryProvider.select((s) => s.artists));
    if (artists.isEmpty) return Center(child: Text(tr('暂无歌手')));
    final m = ListMetrics.ofRef(ref);
    return ListView.builder(
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.paddingOf(context).bottom,
      ),
      itemExtent: m.artistCover + 2 * m.vPad,
      addAutomaticKeepAlives: false,
      itemCount: artists.length,
      itemBuilder: (context, i) {
        final a = artists[i];
        final scheme = Theme.of(context).colorScheme;
        return RepaintBoundary(
          key: ValueKey('artist_${a.name}'),
          child: CoverRow(
            cover: CoverImage(
              songPath: a.firstSongPath,
              width: m.artistCover,
              height: m.artistCover,
              radius: m.artistCover / 2,
              icon: Icons.person,
              placeholder: _letterAvatar(context, a.name, scheme),
            ),
            title: Text(
              a.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.titleSize,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '${a.count} 首',
              style: TextStyle(
                fontSize: m.subtitleSize,
                color: scheme.onSurfaceVariant,
              ),
            ),
            verticalPadding: m.vPad,
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () {
              Future<List<Song>> loader() =>
                  ref.read(libraryProvider.notifier).songsByArtist(a.name);
              // 横屏：下钻内嵌右容器二级面板；竖屏走原路由
              if (useLandscape(ref)) {
                ref.read(landscapeDetailProvider.notifier).state =
                    LandscapeSongListDetail(title: a.name, loader: loader);
                return;
              }
              context.push(
                '/song-list',
                extra: SongListArgs(title: a.name, loader: loader),
              );
            },
          ),
        );
      },
    );
  }
}

Widget _letterAvatar(BuildContext context, String name, ColorScheme scheme) {
  return DecoratedBox(
    decoration: BoxDecoration(
      color: scheme.primaryContainer,
      shape: BoxShape.circle,
    ),
    child: Center(
      child: Text(
        name.isEmpty ? '?' : String.fromCharCode(name.runes.first),
        style: TextStyle(color: scheme.onPrimaryContainer),
      ),
    ),
  );
}

class _AlbumsTab extends ConsumerWidget {
  const _AlbumsTab({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(libraryProvider.select((s) => s.albums));
    if (albums.isEmpty) return Center(child: Text(tr('暂无专辑')));
    final m = ListMetrics.ofRef(ref);
    return ListView.builder(
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.paddingOf(context).bottom,
      ),
      itemExtent: m.songCover + 2 * m.vPad,
      addAutomaticKeepAlives: false,
      itemCount: albums.length,
      itemBuilder: (context, i) {
        final a = albums[i];
        final scheme = Theme.of(context).colorScheme;
        return RepaintBoundary(
          key: ValueKey('album_${a.key}'),
          child: CoverRow(
            cover: CoverImage(
              songPath: a.firstSongPath,
              width: m.songCover,
              height: m.songCover,
              radius: m.songRadius,
              icon: Icons.album,
            ),
            title: Text(
              a.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.titleSize,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '${a.artist} · ${a.count} 首',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.subtitleSize,
                color: scheme.onSurfaceVariant,
              ),
            ),
            verticalPadding: m.vPad,
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () {
              Future<List<Song>> loader() =>
                  ref.read(libraryProvider.notifier).songsByAlbum(a.key);
              // 横屏：下钻内嵌右容器二级面板；竖屏走原路由
              if (useLandscape(ref)) {
                ref.read(landscapeDetailProvider.notifier).state =
                    LandscapeSongListDetail(title: a.name, loader: loader);
                return;
              }
              context.push(
                '/song-list',
                extra: SongListArgs(title: a.name, loader: loader),
              );
            },
          ),
        );
      },
    );
  }
}
