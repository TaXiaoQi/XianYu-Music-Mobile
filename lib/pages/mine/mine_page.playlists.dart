part of 'mine_page.dart';

class _ReorderCard extends ConsumerWidget {
  const _ReorderCard({
    required this.itemCount,
    required this.onReorder,
    required this.itemKey,
    required this.itemBuilder,
  });

  final int itemCount;
  final ReorderCallback onReorder;

  final Key Function(int index) itemKey;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final reorderCard = Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const SquircleBorder(radius: 16),
      child: ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        itemCount: itemCount,
        onReorderItem: onReorder,
        proxyDecorator: (child, index, animation) =>
            Material(type: MaterialType.transparency, child: child),
        itemBuilder: (ctx, i) {
          final row = itemBuilder(ctx, i);
          final isLast = i == itemCount - 1;
          return RepaintBoundary(
            key: itemKey(i),
            child: Column(
              children: [
                row,
                if (!isLast)
                  Divider(
                    height: 1,
                    indent: 100,
                    endIndent: 12,
                    thickness: 0.5,
                    color: scheme.onSurface.withValues(alpha: 0.06),
                  ),
              ],
            ),
          );
        },
      ),
    );
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: reorderCard,
      themeSlot: 'mine.sheet',
    );
  }
}

class _MyPlaylistsSection extends ConsumerWidget {
  const _MyPlaylistsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playlistManagerProvider);
    final manager = ref.read(playlistManagerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final playlists = state.playlists;

    void onReorder(int oldIndex, int newIndex) {
      if (newIndex < 0 ||
          newIndex >= playlists.length ||
          newIndex == oldIndex) {
        return;
      }
      final ids = playlists.map((p) => p.id).toList();
      final moved = ids.removeAt(oldIndex);
      ids.insert(newIndex.clamp(0, ids.length), moved);
      manager.reorder(ids);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: tr('自建歌单'),
          count: playlists.length,
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _pillButton(
                context,
                ref,
                scheme,
                Icons.add,
                '新建',
                () => _promptCreate(context, manager),
              ),
              const SizedBox(width: 8),
              _pillButton(
                context,
                ref,
                scheme,
                Icons.file_download_outlined,
                '导入',
                () => openPlaylistImport(context),
                themeSlot: 'entry.import',
              ),
            ],
          ),
        ),
        // 空歌单不渲染玻璃卡：0 项时 _ReorderCard 仍会画一块空白
        // 卡片表面（毛玻璃下读作白边）；标题行的新建/导入入口保留
        if (playlists.isNotEmpty)
          _ReorderCard(
            itemCount: playlists.length,
            onReorder: onReorder,
            itemKey: (i) => ValueKey(playlists[i].id),
            itemBuilder: (ctx, i) => _PlaylistRow(
              playlist: playlists[i],
              index: i,
              dragEnabled: true,
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _pillButton(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
    IconData icon,
    String label,
    VoidCallback onTap, {
    String? themeSlot,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: themeSlotIcon(ref, themeSlot, fallback: icon, size: 15),
      label: Text(tr(label), style: const TextStyle(fontSize: 13)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
        minimumSize: const Size(0, 32),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    );
  }

  Future<void> _promptCreate(
    BuildContext context,
    PlaylistManager manager,
  ) async {
    final name = await _promptPlaylistName(context, tr('新建歌单'));
    if (name == null || name.trim().isEmpty) return;
    await manager.create(name.trim());
    if (!context.mounted) return;
    showXianYuToast(context, tr('已创建歌单「{name}」', {'name': name.trim()}));
  }
}

Future<String?> _promptPlaylistName(BuildContext context, String title) {
  return showPredictiveDialog<String>(
    context: context,
    builder: (_) => _PlaylistNameDialog(title: title),
  );
}

/// 歌单命名弹窗：controller 由 State 持有并在 dispose 释放（不能放在
/// show*Dialog 的 finally 里——路由 Future 早于退场动画完成，提前释放
/// 会让退场帧里的 TextField 访问已释放 controller）。
class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({required this.title});

  final String title;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: ConstrainedBox(
        // 撑到标准弹窗宽（与 Dialog 系弹窗一致，防内容短时收缩）
        constraints: const BoxConstraints(minWidth: double.infinity),
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(hintText: tr('歌单名称')),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(tr('确定')),
        ),
      ],
    );
  }
}

class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.index,
    this.dragEnabled = true,
  });

  final ImportedPlaylist playlist;
  final int index;
  final bool dragEnabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final first = playlist.songs.firstOrNull;

    final row = InkWell(
      onTap: () => context.push('/playlist/${playlist.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            first == null
                ? Container(
                    width: 56,
                    height: 56,
                    decoration: ShapeDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      shape: const SquircleBorder(radius: 12),
                    ),
                    child: Icon(
                      Icons.queue_music,
                      color: scheme.primary,
                      size: 24,
                    ),
                  )
                : CoverImage(
                    songPath: first.path,
                    networkUrl: first.coverUrl,
                    thumbPath: first.coverThumbPath,
                    width: 56,
                    height: 56,
                    radius: 12,
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('共{n}首歌', {'n': playlist.songs.length}),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.more_vert, size: 20, color: scheme.outline),
              tooltip: tr('歌单操作'),
              onPressed: () => _sheetActions(context, ref),
            ),
          ],
        ),
      ),
    );
    return dragEnabled
        ? ReorderableRowDragStart(index: index, child: row)
        : row;
  }

  void _sheetActions(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final manager = ref.read(playlistManagerProvider.notifier);

    showSheetDialog<void>(
      context,
      (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Icons.edit_outlined,
                  color: scheme.primary,
                  size: 22,
                ),
                title: Text(tr('重命名歌单')),
                onTap: () async {
                  Navigator.pop(ctx);
                  final name = await _promptPlaylistName(context, tr('重命名歌单'));
                  if (name == null || name.trim().isEmpty) return;
                  await manager.rename(playlist.id, name.trim());
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: Color(0xFFEC4141),
                  size: 22,
                ),
                title: Text(tr('删除歌单')),
                onTap: () {
                  Navigator.pop(ctx);
                  confirmRemovePlaylist(context, ref, playlist);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FavoriteCollectionsSection extends ConsumerWidget {
  const _FavoriteCollectionsSection({required this.kind, required this.title});

  final String kind;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fav = ref.watch(favoritesProvider);
    final items = fav.collections.where((c) => c.kind == kind).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final manager = ref.read(favoritesProvider.notifier);

    void onReorder(int oldIndex, int newIndex) {
      if (newIndex < 0 || newIndex >= items.length || newIndex == oldIndex) {
        return;
      }
      final moved = items[oldIndex];
      final next = List.of(items)..removeAt(oldIndex);
      next.insert(newIndex.clamp(0, next.length), moved);
      manager.reorderCollections(next.map((c) => c.key).toList());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(title: title, count: items.length),
        _ReorderCard(
          itemCount: items.length,
          onReorder: onReorder,
          itemKey: (i) => ValueKey(items[i].key),
          itemBuilder: (ctx, i) =>
              _CollectionRow(collection: items[i], index: i),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _CollectionRow extends ConsumerWidget {
  const _CollectionRow({required this.collection, required this.index});

  final FavoriteCollection collection;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final type = collection.kind == 'album'
        ? OnlineDetailType.album
        : OnlineDetailType.playlist;

    final row = InkWell(
      onTap: () => context.push(
        '/online-detail',
        extra: OnlineDetailArgs(
          type: type,
          pluginId: collection.pluginId,
          title: collection.title,
          subtitle: collection.subtitle,
          coverUrl: collection.coverUrl,
          raw: collection.raw,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            DragHandle(index: index),
            OnlineCover(url: collection.coverUrl, size: 56, radius: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    collection.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (collection.subtitle.isNotEmpty) collection.subtitle,
                      _pluginName(ref, collection.pluginId),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.favorite,
                size: 20,
                color: Color(0xFFEC4141),
              ),
              tooltip: tr('取消收藏'),
              onPressed: () => ref
                  .read(favoritesProvider.notifier)
                  .toggleCollection(
                    kind: collection.kind,
                    pluginId: collection.pluginId,
                    title: collection.title,
                    subtitle: collection.subtitle,
                    coverUrl: collection.coverUrl,
                    raw: collection.raw,
                  ),
            ),
          ],
        ),
      ),
    );
    // 行主体可点；拖拽仅由行内 DragHandle 发起，缩放不影响其手势
    return PressableScale(child: row);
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
