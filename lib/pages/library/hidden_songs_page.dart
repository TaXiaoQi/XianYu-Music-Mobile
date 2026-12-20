import 'dart:io';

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

/// 「已隐藏的歌曲」：从曲库移除但文件仍在磁盘上的条目。
/// 恢复 = 取消 excluded_by_user 标记，下一次读库即回到列表。
class HiddenSongsPage extends ConsumerStatefulWidget {
  const HiddenSongsPage({super.key});

  @override
  ConsumerState<HiddenSongsPage> createState() => _HiddenSongsPageState();
}

class _HiddenSongsPageState extends ConsumerState<HiddenSongsPage> {
  bool _busy = false;

  Future<void> _restore(List<Song> songs) async {
    if (songs.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      await setLibrarySongsHidden(
        dbPath: dbPath,
        paths: songs.map((s) => s.path).toList(),
        hidden: false,
      );
      if (!mounted) return;
      ref.invalidate(hiddenSongsProvider);
      await ref.read(libraryProvider.notifier).load();
      if (mounted) {
        showXianYuToast(context, tr('已恢复 {n} 首', {'n': songs.length}));
      }
    } catch (e) {
      if (mounted) showXianYuToast(context, tr('恢复失败：{e}', {'e': '$e'}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(hiddenSongsProvider);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(GlassTopBar.height(context)),
        child: GlassTopBar(
          leading: const BackButton(),
          title: Text(tr('已隐藏的歌曲')),
        ),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(tr('读取失败：{e}', {'e': '$e'}))),
        data: (songs) {
          if (songs.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_off_outlined,
                      size: 44,
                      color: scheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr('没有已隐藏的歌曲'),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('在曲库长按歌曲选择「从曲库移除」后会出现在这里，文件不会被删除'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: scheme.outline),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            itemCount: songs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, i) {
              final s = songs[i];
              return _HiddenSongTile(
                song: s,
                busy: _busy,
                onRestore: () => _restore([s]),
              );
            },
          );
        },
      ),
    );
  }
}

class _HiddenSongTile extends StatefulWidget {
  const _HiddenSongTile({
    required this.song,
    required this.busy,
    required this.onRestore,
  });

  final Song song;
  final bool busy;
  final VoidCallback onRestore;

  @override
  State<_HiddenSongTile> createState() => _HiddenSongTileState();
}

class _HiddenSongTileState extends State<_HiddenSongTile> {
  bool _exists = true;

  @override
  void initState() {
    super.initState();
    _checkExists();
  }

  @override
  void didUpdateWidget(covariant _HiddenSongTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.path != widget.song.path) _checkExists();
  }

  Future<void> _checkExists() async {
    final path = widget.song.path;
    var exists = false;
    try {
      exists = await File(path).exists();
    } catch (e) {
      AppLog.debug('ui', '检查隐藏歌曲文件失败: $e');
    }
    if (!mounted || widget.song.path != path || exists == _exists) return;
    setState(() => _exists = exists);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = widget.song;
    final exists = _exists;
    return ListTile(
      leading: Icon(
        exists ? Icons.audiotrack : Icons.error_outline,
        color: exists ? scheme.primary : scheme.error,
      ),
      title: Text(
        s.title.isEmpty ? s.path.split(RegExp(r'[\\/]')).last : s.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${s.artist.isEmpty ? tr('未知歌手') : s.artist}'
        '${exists ? '' : ' · ${tr('文件已不存在')}'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
      ),
      trailing: TextButton(
        onPressed: widget.busy ? null : widget.onRestore,
        child: Text(tr('恢复')),
      ),
    );
  }
}
