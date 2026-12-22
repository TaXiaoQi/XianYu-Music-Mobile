part of 'playlists_page.dart';

class _AlbumHeader extends StatelessWidget {
  const _AlbumHeader({
    required this.name,
    required this.song,
    required this.count,
    required this.onPlayAll,
    this.onUpdate,
    this.updating = false,
    this.favoriteLabel,
    this.isFavorite = false,
    this.onToggleFavorite,
    this.currentSort,
    this.onSelectSort,
    this.trailing,
  });

  final String name;
  final ImportedSong? song;
  final int count;
  final VoidCallback? onPlayAll;
  final VoidCallback? onUpdate;
  final bool updating;
  final String? favoriteLabel;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;
  final _PlaylistSort? currentSort;
  final ValueChanged<_PlaylistSort>? onSelectSort;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = song;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          s == null
              ? Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.queue_music,
                    size: 30,
                    color: scheme.primary,
                  ),
                )
              : CoverImage(
                  songPath: s.path,
                  networkUrl: s.coverUrl,
                  thumbPath: s.coverThumbPath,
                  width: 76,
                  height: 76,
                  radius: 12,
                ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr('{n} 首', {'n': count}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: onPlayAll,
                      icon: const Icon(Icons.play_arrow, size: 18),
                      label: Text(
                        tr('播放全部'),
                        style: const TextStyle(fontSize: 13),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        minimumSize: const Size(0, 34),
                      ),
                    ),
                    if (onUpdate != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: tr('从源端更新'),
                        child: IconButton.filledTonal(
                          onPressed: updating ? null : onUpdate,
                          icon: updating
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  Icons.sync,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(38, 34),
                          ),
                        ),
                      ),
                    ],
                    if (onToggleFavorite != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: favoriteLabel ?? '',
                        child: IconButton.filledTonal(
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite ? Icons.favorite : Icons.favorite_border,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(38, 34),
                          ),
                        ),
                      ),
                    ],
                    if (onSelectSort != null) ...[
                      const SizedBox(width: 8),
                      PopupMenuButton<_PlaylistSort>(
                        tooltip: tr('排序方式'),
                        onSelected: onSelectSort,
                        // 实底：scaffoldBackground 是全局透明，不能作菜单底
                        color: Theme.of(context).dialogTheme.backgroundColor,
                        surfaceTintColor: Colors.transparent,
                        shadowColor: Colors.black26,
                        elevation: 8,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        icon: Icon(
                          Icons.swap_vert,
                          size: 18,
                          color: scheme.primary,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(38, 34),
                        ),
                        itemBuilder: (context) => [
                          _sortDimensionItem(
                            context,
                            asc: _PlaylistSort.titleAsc,
                            desc: _PlaylistSort.titleDesc,
                            label: '歌曲名',
                            current: currentSort,
                          ),
                          _sortDimensionItem(
                            context,
                            asc: _PlaylistSort.nameAsc,
                            desc: _PlaylistSort.nameDesc,
                            label: '文件名',
                            current: currentSort,
                          ),
                          _sortDimensionItem(
                            context,
                            asc: _PlaylistSort.artistAsc,
                            desc: _PlaylistSort.artistDesc,
                            label: '歌手',
                            current: currentSort,
                          ),
                          _sortDimensionItem(
                            context,
                            asc: _PlaylistSort.addedAtAsc,
                            desc: _PlaylistSort.addedAtDesc,
                            label: '添加时间',
                            current: currentSort,
                            descDefault: true,
                          ),
                          _playlistSortItem(
                            context,
                            value: _PlaylistSort.custom,
                            label: '自定义',
                            current: currentSort,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
