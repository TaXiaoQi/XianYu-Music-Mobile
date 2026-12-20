part of 'remote_library_page.dart';

class _SourceCard extends ConsumerWidget {
  const _SourceCard({required this.source});
  final RemoteSourceInfo source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(remoteLibraryProvider);
    final syncing = state.syncingSourceId == source.id;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.cloud_outlined,
                  size: 22,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${source.baseUrl}${source.rootPath == '/' ? '' : source.rootPath}',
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
              if (source.enabled)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    tr('已启用'),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.outline.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    tr('已停用'),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              PressableScale(
                pressScale: 0.88,
                child: PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  onSelected: (v) => _onMenu(context, ref, v),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'edit', child: Text(tr('编辑'))),
                    PopupMenuItem(value: 'remove', child: Text(tr('删除'))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (source.lastSyncError != null &&
              source.lastSyncError!.isNotEmpty) ...[
            Text(
              '上次同步失败：${source.lastSyncError}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: scheme.error),
            ),
            const SizedBox(height: 4),
          ] else
            Text(
              source.lastSyncText,
              style: TextStyle(fontSize: 11.5, color: scheme.outline),
            ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              PressableScale(
                pressScale: 0.92,
                child: TextButton.icon(
                  onPressed: syncing ? null : () => _sync(context, ref),
                  icon: syncing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_outlined, size: 18),
                  label: Text(syncing ? tr('同步中…') : tr('同步')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _onMenu(
    BuildContext context,
    WidgetRef ref,
    String action,
  ) async {
    if (action == 'edit') {
      await showSheetDialog<void>(
        context,
        (_) => _SourceEditorSheet(editing: source),
      );
    } else if (action == 'remove') {
      final ok = await showPredictiveDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('删除远程源')),
          content: Text('将删除「${source.name}」及其在曲库中的全部远程歌曲（不删除服务器上的文件）。'),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('取消')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('删除')),
              ),
            ),
          ],
        ),
      );
      if (ok != true) return;
      try {
        await ref.read(remoteLibraryProvider.notifier).remove(source.id);
        ref.read(libraryProvider.notifier).load();
        if (context.mounted) {
          showXianYuToast(context, tr('远程源已删除'));
        }
      } catch (e) {
        if (context.mounted) {
          showXianYuToast(context, tr('删除失败：{e}', {'e': e}));
        }
      }
    }
  }

  Future<void> _sync(BuildContext context, WidgetRef ref) async {
    // WebDAV 同步耗时较长：await 后 WidgetRef 可能已失效（页面被销毁），
    // 这里提前抓 notifier，回调里不再依赖 ref
    final remote = ref.read(remoteLibraryProvider.notifier);
    final library = ref.read(libraryProvider.notifier);
    try {
      final message = await remote.sync(source.id);
      library.load();
      if (context.mounted) showXianYuToast(context, message);
    } catch (e) {
      remote.refresh();
      if (context.mounted) showXianYuToast(context, tr('同步失败：{e}', {'e': e}));
    }
  }
}
