part of 'favorites_page.dart';

class _CollectionsTab extends ConsumerWidget {
  const _CollectionsTab({
    required this.fav,
    required this.kind,
    this.filter = '',
    this.topInset = 0,
  });

  final FavoritesState fav;
  final String kind;

  final String filter;

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hasSong = ref.watch(playerProvider.select((s) => s.current != null));
    final filter = this.filter;
    final items = fav.collections
        .where(
          (c) =>
              c.kind == kind &&
              (filter.isEmpty ||
                  c.title.toLowerCase().contains(filter) ||
                  c.subtitle.toLowerCase().contains(filter)),
        )
        .toList();
    if (items.isEmpty) {
      final kindName = kind == 'album' ? tr('专辑') : tr('歌单');
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              kind == 'album'
                  ? Icons.album_outlined
                  : Icons.queue_music_outlined,
              size: 48,
              color: scheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              filter.isNotEmpty
                  ? tr('没有找到相关{kind}', {'kind': kindName})
                  : tr('暂无收藏{kind}', {'kind': kindName}),
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            if (!filter.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                tr('在在线详情页点击收藏按钮'),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      );
    }
    final m = ListMetrics.ofRef(ref);
    return ListView.builder(
      padding: EdgeInsets.only(
        top: topInset,
        bottom: (hasSong ? 92.0 : 24.0) + MediaQuery.of(context).padding.bottom,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final c = items[i];
        final type = c.kind == 'album'
            ? OnlineDetailType.album
            : OnlineDetailType.playlist;
        return CoverRow(
          cover: OnlineCover(
            url: c.coverUrl,
            size: m.songCover,
            radius: m.songRadius,
          ),
          title: Text(
            c.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: m.titleSize,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            [
              if (c.subtitle.isNotEmpty) c.subtitle,
              _pluginName(ref, c.pluginId),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: m.subtitleSize,
              color: scheme.onSurfaceVariant,
            ),
          ),
          verticalPadding: m.vPad,
          trailing: IconButton(
            icon: Icon(Icons.favorite, size: 20, color: scheme.primary),
            tooltip: tr('取消收藏'),
            onPressed: () => ref
                .read(favoritesProvider.notifier)
                .toggleCollection(
                  kind: c.kind,
                  pluginId: c.pluginId,
                  title: c.title,
                  subtitle: c.subtitle,
                  coverUrl: c.coverUrl,
                  raw: c.raw,
                ),
          ),
          onTap: () => _openCollection(context, c, type),
        );
      },
    );
  }

  void _openCollection(
    BuildContext context,
    FavoriteCollection c,
    OnlineDetailType type,
  ) {
    if (c.pluginId.startsWith('local:')) {
      final id = c.pluginId.substring('local:'.length);
      context.push('/playlist/$id');
      return;
    }
    context.push(
      '/online-detail',
      extra: OnlineDetailArgs(
        type: type,
        pluginId: c.pluginId,
        title: c.title,
        subtitle: c.subtitle,
        coverUrl: c.coverUrl,
        raw: c.raw,
      ),
    );
  }

  String _pluginName(WidgetRef ref, String id) {
    final source = ref
        .read(pluginManagerProvider)
        .sources
        .where((s) => s.id == id)
        .firstOrNull;
    return source?.name ?? '';
  }
}

class _FavoriteTile extends ConsumerWidget {
  const _FavoriteTile({
    required this.entry,
    required this.onPlay,
    required this.onRemove,
  });

  final FavoriteEntry entry;

  /// 异步点播（失效条目插件转在线在 notifier 内完成），false 表示
  /// 失效且无插件可替代，由调用方提示
  final Future<void> Function() onPlay;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final m = ListMetrics.ofRef(ref);
    BuildContext? coverCtx;
    Future<void> play() async {
      final ok = await launchFlyCover(
        context,
        coverContext: coverCtx,
        coverSize: m.songCover,
        vPad: m.vPad,
        songPath: entry.path,
        networkUrl: entry.coverUrl,
        radius: m.songRadius,
      );
      if (ok) await onPlay();
    }

    final g = songRowPlay(ref, onPlay: play);
    void openActions() => showSongActionsSheet(
      context,
      ref: ref,
      item: entry.toQueueItem(),
      onPlay: play,
    );
    return g.wrap(
      // 失效条目整行标灰（QQ 音乐同款），仍可点按尝试插件转在线/长按操作
      Opacity(
        opacity: entry.stale ? 0.45 : 1.0,
        child: CoverRow(
          cover: Builder(
            builder: (c) {
              coverCtx = c;
              return CoverImage(
                songPath: entry.path,
                networkUrl: entry.coverUrl,
                width: m.songCover,
                height: m.songCover,
                radius: m.songRadius,
                icon: Icons.music_note,
              );
            },
          ),
          onTap: g.onTap,
          onLongPress: openActions,
          title: ScrollingText(
            text: entry.title,
            style: TextStyle(
              fontSize: m.titleSize,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: ScrollingText(
            text: entry.artist,
            style: TextStyle(
              fontSize: m.subtitleSize,
              color: scheme.onSurfaceVariant,
            ),
          ),
          verticalPadding: m.vPad,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(Icons.favorite, size: 20, color: scheme.primary),
                tooltip: tr('取消收藏'),
                // 紧凑触摸区：两按钮贴邻，行尾真正省宽
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                visualDensity: VisualDensity.compact,
                onPressed: onRemove,
              ),
              IconButton(
                icon: const Icon(Icons.more_vert, size: 22),
                color: scheme.onSurfaceVariant,
                tooltip: tr('更多'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                visualDensity: VisualDensity.compact,
                onPressed: openActions,
              ),
              // 来源标与时长上下叠放（行内居中对齐），置于行尾
              SongTrailingMeta(
                path: entry.path,
                isOnline: entry.isOnline,
                source: entry.source,
                onlineSongJson: entry.onlineSongJson,
                durationText: entry.durationMs > 0
                    ? _fmtDuration(entry.durationMs)
                    : null,
                fontSize: m.subtitleSize,
                stale: entry.stale,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 收藏行时长显示（mm:ss；durationMs 存的是毫秒）。
String _fmtDuration(int durationMs) {
  final total = durationMs <= 0 ? 0 : (durationMs / 1000).round();
  return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
}
