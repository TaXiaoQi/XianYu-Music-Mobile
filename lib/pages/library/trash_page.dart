import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/db_path.dart';
import '../../src/i18n/i18n.dart';
import '../../src/library/library_provider.dart';
import '../../src/library/song_removal.dart';
import '../../src/rust/api.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';

/// 回收站：曲库「移入回收站」删除的歌曲副本，可恢复或永久清空。
/// 目录布局、配额、恢复冲突策略全部在共享核心（`music::removal::trash`），
/// 本页只负责展示与触发。
class SongTrashPage extends ConsumerStatefulWidget {
  const SongTrashPage({super.key});

  @override
  ConsumerState<SongTrashPage> createState() => _SongTrashPageState();
}

class _SongTrashPageState extends ConsumerState<SongTrashPage> {
  bool _busy = false;

  Future<void> _restore(List<TrashEntry> entries) async {
    if (entries.isEmpty || _busy) return;
    setState(() => _busy = true);
    final root = await songTrashRoot();
    var ok = 0;
    for (final entry in entries) {
      try {
        final raw = await removalTrashRestore(
          trashRoot: root,
          slot: entry.slot,
        );
        if (raw.contains('restored')) ok++;
      } catch (e) {
        AppLog.warn('library', '恢复回收站条目失败 ${entry.sourcePath}: $e');
      }
    }
    try {
      if (ok > 0) {
        // 记录层可能已被扫描清掉：恢复文件后重扫才能回到曲库
        final dbPath = await ref.read(dbPathProvider.future);
        await removalSetHidden(
          dbPath: dbPath,
          paths: entries.map((e) => e.sourcePath).toList(),
          hidden: false,
        );
        await ref.read(libraryProvider.notifier).scanAllFolders();
        if (!mounted) return;
      }
    } catch (e) {
      if (mounted) showXianYuToast(context, tr('恢复后重扫失败：{e}', {'e': '$e'}));
    }
    if (!mounted) return;
    ref.invalidate(trashEntriesProvider);
    setState(() => _busy = false);
    showXianYuToast(
      context,
      ok == entries.length
          ? tr('已恢复 {n} 首', {'n': ok})
          : tr('已恢复 {n} 首，其余文件已不存在', {'n': ok}),
    );
  }

  Future<void> _purge(List<TrashEntry> entries) async {
    if (entries.isEmpty || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('清空回收站？')),
        content: Text(
          entries.length == 1
              ? tr('这份文件将被永久删除，无法恢复。')
              : tr('这 {n} 个文件将被永久删除，无法恢复。', {'n': entries.length}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              tr('永久删除'),
              style: TextStyle(color: Theme.of(ctx).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final root = await songTrashRoot();
    final n = await removalTrashPurge(
      trashRoot: root,
      slots: entries.map((e) => e.slot).toList(),
    );
    ref.invalidate(trashEntriesProvider);
    if (mounted) {
      setState(() => _busy = false);
      showXianYuToast(context, tr('已永久删除 {n} 个文件', {'n': n}));
    }
  }

  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(trashEntriesProvider);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(GlassTopBar.height(context)),
        child: GlassTopBar(
          leading: const BackButton(),
          title: Text(tr('回收站')),
          actions: [
            async.maybeWhen(
              data: (entries) => entries.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: tr('清空回收站'),
                      icon: Icon(Icons.delete_forever, color: scheme.error),
                      onPressed: _busy ? null : () => _purge(entries),
                    ),
              orElse: () => const SizedBox.shrink(),
            ),
          ],
        ),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(tr('读取失败：{e}', {'e': '$e'}))),
        data: (entries) {
          if (entries.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline, size: 44, color: scheme.outline),
                    const SizedBox(height: 12),
                    Text(
                      tr('回收站是空的'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('在曲库移除歌曲时选择「移入回收站」会出现在这里，30 天后自动清理'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: scheme.outline),
                    ),
                  ],
                ),
              ),
            );
          }
          final total = entries.fold<int>(0, (s, e) => s + e.size);
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('{n} 个文件 · {size}', {
                          'n': entries.length,
                          'size': _sizeLabel(total),
                        }),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _restore(entries),
                      child: Text(tr('全部恢复')),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    final e = entries[i];
                    return ListTile(
                      leading: Icon(Icons.audiotrack, color: scheme.primary),
                      title: Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${e.sourcePath}\n'
                        '${_sizeLabel(e.size)} · ${_formatTime(e.trashedAt)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _restore([e]),
                            child: Text(tr('恢复')),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: scheme.error,
                            ),
                            tooltip: tr('永久删除'),
                            onPressed: _busy ? null : () => _purge([e]),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _formatTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }
}
