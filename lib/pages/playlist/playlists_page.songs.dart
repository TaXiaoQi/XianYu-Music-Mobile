part of 'playlists_page.dart';

/// 歌单歌曲排序：对齐桌面端歌单页（歌曲名/文件名/歌手/添加时间/自定义），
/// 全档带方向——点击未选中的档进入默认向（文本档升序、添加时间新→旧），
/// 再点同档反向；「添加时间」依赖 ImportedSong.addedAt（store 入库层自动
/// 补时间戳），旧数据无时间戳沉底
class _PlaylistSongs extends ConsumerStatefulWidget {
  const _PlaylistSongs({
    required this.playlist,
    required this.manager,
    required this.onRemove,
    required this.batch,
    required this.sort,
    this.filter = '',
  });

  final ImportedPlaylist playlist;
  final PlaylistManager manager;
  final void Function(int index) onRemove;
  final SongBatchController batch;
  final _PlaylistSort sort;
  final String filter;

  @override
  ConsumerState<_PlaylistSongs> createState() => _PlaylistSongsState();
}

class _PlaylistSongsState extends ConsumerState<_PlaylistSongs> {
  final ScrollController _controller = ScrollController();
  final ScrollController _batchController = ScrollController();

  /// 与本地音乐列表同款入场错峰动画（40ms/行，最多 14 行）
  late final StaggerWindow _stagger = StaggerWindow(
    onClosed: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _stagger.start();
  }

  @override
  void dispose() {
    _stagger.dispose();
    _controller.dispose();
    _batchController.dispose();
    super.dispose();
  }

  List<ImportedSong> _selected(List<ImportedSong> songs) =>
      songs.where((s) => widget.batch.selected.contains(s.path)).toList();

  Future<void> _batchPlay(List<ImportedSong> songs) async {
    final sel = _selected(songs);
    if (sel.isEmpty) return;
    final items = sel.map(_queueItemFromImported).toList();
    await ref.read(playerProvider.notifier).playQueue(items, startIndex: 0);
    widget.batch.exit();
  }

  Future<void> _batchAddToFavorites(List<ImportedSong> songs) async {
    final sel = _selected(songs);
    if (sel.isEmpty) return;
    final fav = ref.read(favoritesProvider.notifier);
    await fav.addAll(sel.map(_queueItemFromImported).toList());
    if (!mounted) return;
    showXianYuToast(context, tr('已收藏 {n} 首歌曲', {'n': sel.length}));
    widget.batch.exit();
  }

  Future<void> _batchAddToPlaylist(List<ImportedSong> songs) async {
    final sel = _selected(songs);
    if (sel.isEmpty) return;
    await showAddToPlaylistSheet(context, ref, sel);
    widget.batch.exit();
  }

  Future<void> _batchDownload(List<ImportedSong> songs) async {
    final selected = _selected(songs);
    if (selected.isEmpty) return;
    final dn = ref.read(downloadProvider.notifier);
    if (!await dn.requireDownloadDir(context)) return;
    final localSkipped = selected.where((s) => s.isLocal).length;
    var downloadedSkipped = 0;
    final toDownload = <ImportedSong>[];
    for (final s in selected.where((s) => !s.isLocal)) {
      if (await dn.isAlreadyDownloaded(s.path)) {
        downloadedSkipped++;
      } else {
        toDownload.add(s);
      }
    }
    if (!mounted) return;
    if (localSkipped > 0) {
      showXianYuToast(context, tr('已跳过 {n} 首本地歌曲', {'n': localSkipped}));
    }
    if (downloadedSkipped > 0) {
      showXianYuToast(context, tr('已跳过 {n} 首已下载歌曲', {'n': downloadedSkipped}));
    }
    if (toDownload.isEmpty) {
      showXianYuToast(context, tr('没有可下载的在线歌曲'));
      return;
    }
    for (final s in toDownload) {
      dn.download(_queueItemFromImported(s));
    }
    showXianYuToast(context, tr('开始下载 {n} 首歌曲', {'n': toDownload.length}));
    widget.batch.exit();
  }

  /// 从歌单移除（多选批量与长按单首共用）：同步歌单先解析删除 scope
  /// （云端/本地双删语义），本地歌单弹确认框后逐首删除。
  /// 返回是否实际执行了移除（取消/无选中返回 false）。
  Future<bool> _removeFromPlaylist(List<ImportedSong> sel) async {
    if (sel.isEmpty) return false;
    final loggedIn = (ref.read(accountApiProvider).ciyuanxiId ?? '').isNotEmpty;
    final synced = loggedIn && (widget.playlist.cloudId ?? '').isNotEmpty;
    if (synced) {
      return removePlaylistSongsWithScope(context, ref, widget.playlist, sel);
    }
    final ok = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('从歌单移除')),
        content: Text(tr('确定要从歌单移除选中的 {n} 首歌曲吗？', {'n': sel.length})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('移除')),
          ),
        ],
      ),
    );
    if (ok != true) return false;
    for (final s in sel) {
      await widget.manager.removeSong(widget.playlist.id, s.path);
    }
    return true;
  }

  Future<void> _confirmBatchRemove(List<ImportedSong> songs) async {
    final sel = _selected(songs);
    if (sel.isEmpty) return;
    final removed = await _removeFromPlaylist(sel);
    if (removed) widget.batch.exit();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.batch,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final m = ListMetrics.ofRef(ref);
        final hasSong = ref.watch(
          playerProvider.select((s) => s.current != null),
        );
        final songs = widget.playlist.songs;
        final inBatch = widget.batch.batchMode;
        final batch = widget.batch;

        final q = widget.filter.trim().toLowerCase();
        final filtered = q.isEmpty
            ? null
            : <int>[
                for (var i = 0; i < songs.length; i++)
                  if (songs[i].title.toLowerCase().contains(q) ||
                      songs[i].artist.toLowerCase().contains(q))
                    i,
              ];
        final indices = filtered ?? List<int>.generate(songs.length, (i) => i);
        // 视图排序只重排显示索引（orig 映射不变，播放/移除仍按原位置）；
        // 自定义序即歌单本体顺序，仅在自定义档下可拖拽重排
        if (widget.sort != _PlaylistSort.custom) {
          indices.sort((a, b) {
            final c = _playlistSortCompare(widget.sort, songs[a], songs[b]);
            return c != 0 ? c : a.compareTo(b);
          });
        }
        final sortable =
            widget.sort != _PlaylistSort.custom || filtered != null;
        final visSongs = indices.map((i) => songs[i]).toList();

        void onReorder(int oldIndex, int newIndex) {
          // 拖拽落点按最新歌单计算：背景重扫/同步可能在拖拽期间换血，
          // 用 build 期快照会算出错序或漏项
          final playlists = ref.read(playlistManagerProvider).playlists;
          final currentPlaylist = playlists.firstWhere(
            (p) => p.id == widget.playlist.id,
            orElse: () => widget.playlist,
          );
          final currentSongs = currentPlaylist.songs;
          if (newIndex < 0 ||
              newIndex >= currentSongs.length ||
              newIndex == oldIndex) {
            return;
          }
          final paths = currentSongs.map((s) => s.path).toList();
          final moved = paths.removeAt(oldIndex);
          paths.insert(newIndex.clamp(0, paths.length), moved);
          widget.manager.reorderSongs(widget.playlist.id, paths);
        }

        final rowExtent = m.songCover + 2 * m.vPad;
        final bottomPad =
            (hasSong ? 92.0 : 150.0) +
            MediaQuery.paddingOf(context).bottom +
            (inBatch ? 140 : 0);

        Widget batchRow(int display) {
          final song = songs[indices[display]];
          final row = Opacity(
            opacity: song.stale ? 0.45 : 1.0,
            child: CoverRow(
              cover: CoverImage(
                songPath: song.path,
                networkUrl: song.coverUrl,
                thumbPath: song.coverThumbPath,
                width: m.songCover,
                height: m.songCover,
                radius: m.songRadius,
                icon: Icons.music_note,
              ),
              onTap: () => batch.toggle(song.path),
              verticalPadding: m.vPad,
              horizontalPadding: 0,
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: m.titleSize,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '${song.artist} · ${song.album}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: m.subtitleSize,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              trailing: SourceTag(
                path: song.path,
                isOnline: !song.isLocal,
                source: song.source,
                pluginId: song.pluginId,
                stale: song.stale,
              ),
            ),
          );
          return wrapBatchRow(
            context,
            row: row,
            selected: batch.isSelected(song.path),
            onToggle: () => batch.toggle(song.path),
          );
        }

        Widget songRow(int display, {bool draggable = false}) {
          final orig = indices[display];
          final song = songs[orig];
          return RepaintBoundary(
            key: ValueKey('${song.path}_$orig'),
            child: _stagger.wrap(
              display,
              Builder(
                builder: (rowContext) {
                  BuildContext? coverCtx;
                  final g = songRowPlay(
                    ref,
                    onPlay: () async {
                      final ok = await launchFlyCover(
                        rowContext,
                        coverContext: coverCtx,
                        coverSize: m.songCover,
                        vPad: m.vPad,
                        songPath: song.path,
                        networkUrl: song.coverUrl,
                        thumbPath: song.coverThumbPath,
                        radius: m.songRadius,
                      );
                      if (!ok) return;
                      // 失效本地条目点播：插件转在线激活后播放；无插件/未命中提示
                      final started = await playImportedPlaylistEntry(
                        ref,
                        widget.manager,
                        widget.playlist,
                        orig,
                      );
                      if (started || !rowContext.mounted) return;
                      showXianYuToast(rowContext, tr('本地文件已失效，未找到可替代音源'));
                    },
                  );
                  final favRow = ref
                      .watch(favoritesProvider)
                      .contains(song.path);
                  final row = g.wrap(
                    // 失效条目整行标灰（QQ 音乐同款），仍可点按尝试插件转在线
                    Opacity(
                      opacity: song.stale ? 0.45 : 1.0,
                      child: CoverRow(
                        cover: Builder(
                          builder: (c) {
                            coverCtx = c;
                            return CoverImage(
                              songPath: song.path,
                              networkUrl: song.coverUrl,
                              thumbPath: song.coverThumbPath,
                              width: m.songCover,
                              height: m.songCover,
                              radius: m.songRadius,
                            );
                          },
                        ),
                        onTap: g.onTap,
                        verticalPadding: m.vPad,
                        horizontalPadding: 0,
                        title: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: m.titleSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${song.artist} · ${song.album}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: m.subtitleSize,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: Icon(
                                favRow ? Icons.favorite : Icons.favorite_border,
                                size: 20,
                                color: favRow
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              tooltip: tr('收藏'),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => ref
                                  .read(favoritesProvider.notifier)
                                  .toggle(_queueItemFromImported(song)),
                            ),
                            IconButton(
                              icon: const Icon(Icons.more_vert, size: 22),
                              color: scheme.onSurfaceVariant,
                              tooltip: tr('更多'),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => showSongActionsSheet(
                                context,
                                ref: ref,
                                item: _queueItemFromImported(song),
                                // 长按菜单「移除」：与多选栏移除同流程
                                // （同步歌单走 scope 解析，本地歌单确认后删除）
                                onRemove: () {
                                  _removeFromPlaylist([song]);
                                },
                              ),
                            ),
                            // 来源标与时长上下叠放（收藏页同款行尾）
                            SongTrailingMeta(
                              path: song.path,
                              isOnline: !song.isLocal,
                              source: song.source,
                              pluginId: song.pluginId,
                              durationText: song.duration > 0
                                  ? _fmtPlaylistDuration(song.duration)
                                  : null,
                              fontSize: m.subtitleSize,
                              stale: song.stale,
                            ),
                            // 本页 CoverRow horizontalPadding=0（配合左侧绝对
                            // 定位序号），行尾需自补与收藏页一致的右边距
                            const SizedBox(width: 12),
                          ],
                        ),
                      ),
                    ),
                  );
                  return Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 34),
                        child: row,
                      ),
                      Positioned(
                        left: 8,
                        top: 0,
                        bottom: 0,
                        width: 36,
                        child: Center(
                          child: SongRowLeading(
                            index: display,
                            songPath: song.path,
                            draggable: draggable,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        }

        return Stack(
          children: [
            if (inBatch)
              ListView.builder(
                controller: _batchController,
                padding: EdgeInsets.only(bottom: bottomPad),
                itemExtent: rowExtent,
                addAutomaticKeepAlives: false,
                itemCount: indices.length,
                itemBuilder: (context, display) => RepaintBoundary(
                  key: ValueKey(
                    'batch_${songs[indices[display]].path}_${indices[display]}',
                  ),
                  child: _stagger.wrap(display, batchRow(display)),
                ),
              )
            else if (sortable)
              ListView.builder(
                controller: _controller,
                padding: EdgeInsets.only(bottom: bottomPad),
                itemExtent: rowExtent,
                addAutomaticKeepAlives: false,
                itemCount: indices.length,
                itemBuilder: (context, index) => songRow(index),
              )
            else
              ReorderableListView.builder(
                scrollController: _controller,
                padding: EdgeInsets.only(bottom: bottomPad),
                buildDefaultDragHandles: false,
                proxyDecorator: (child, index, animation) =>
                    Material(type: MaterialType.transparency, child: child),
                itemCount: songs.length,
                onReorderItem: onReorder,
                itemBuilder: (context, index) =>
                    songRow(index, draggable: true),
              ),
            if (inBatch)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: BatchActionBar(
                  selectedCount: batch.selectedCount,
                  totalCount: indices.length,
                  showPlay: true,
                  showFavorite: true,
                  showPlaylist: true,
                  showDownload: true,
                  showRemove: true,
                  onSelectAll: () =>
                      batch.toggleSelectAll({for (final s in visSongs) s.path}),
                  onPlay: () => _batchPlay(visSongs),
                  onFavorite: () => _batchAddToFavorites(visSongs),
                  onPlaylist: () => _batchAddToPlaylist(visSongs),
                  onDownload: () => _batchDownload(visSongs),
                  onRemove: () => _confirmBatchRemove(visSongs),
                  onDone: batch.exit,
                ),
              ),
            if (!inBatch)
              SongListScrollFabs(
                controller: _controller,
                // 按显示顺序传 paths：排序/过滤模式下 indices 已重排，
                // rowTopOf(i) 以第 i 行为准，定位才落在屏幕上的真实行
                paths: visSongs.map((s) => s.path).toList(),
                rowTopOf: (i) => i * rowExtent,
                itemExtent: rowExtent,
                bottom: bottomPad + 8,
                right: 12,
              ),
          ],
        );
      },
    );
  }
}
