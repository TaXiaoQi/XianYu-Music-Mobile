import '../core/json_safe.dart';
import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'dart:convert';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_provider.dart';
import '../home/daily_recommend.dart';
import '../library/library_provider.dart';
import '../player/player_provider.dart';
import '../playlist/playlist_delete.dart';
import '../playlist/playlist_provider.dart';
import '../playlist/playlist_store.dart';
import '../plugin/plugin_backup_import.dart';
import 'sheet_dialog.dart';
import 'app_toast.dart';
import 'press_scale.dart';
import '../i18n/i18n.dart';
import '../core/async_guard.dart';

ImportedSong importedSongFromQueueItem(QueueItem item) {
  Map<String, dynamic>? musicInfo;
  String? pluginId;
  String? source;
  String? format;
  final infoJson = item.onlineSongJson;
  if (infoJson != null && infoJson.isNotEmpty) {
    try {
      final j = (jsonMap(jsonDecode(infoJson)) ?? const <String, dynamic>{});
      musicInfo = j['musicInfo'] is Map
          ? (jsonMap(j['musicInfo']) ?? const <String, dynamic>{})
          : null;
      pluginId = jsonNullableString(j['pluginId']);
      source = jsonNullableString(j['source']);
      format = jsonNullableString(j['format']);
    } catch (_) {
      // 解析失败按默认值处理
    }
  }
  // 网盘条目：path 是 cloud:// 播放标识，不能当本地文件存（isLocal 会让
  // 播放走本地管线失败）；localPath 置空，歌单重建时按 cloud:// 分支还原
  final isCloudPath = item.path.startsWith('cloud://');
  final isLocal = !isCloudPath && (infoJson == null || infoJson.isEmpty);
  return ImportedSong(
    title: item.title,
    artist: item.artist,
    album: item.album,
    duration: (item.durationMs ~/ 1000),
    coverUrl: item.coverUrl,
    coverThumbPath: item.coverPath,
    localPath: isLocal ? item.path : null,
    pluginId: pluginId,
    source: source,
    format: format,
    musicInfo: musicInfo,
    path: item.path,
  );
}

ImportedSong importedSongFromLocal(Song song) => ImportedSong(
  title: song.title,
  artist: song.artist,
  album: song.album,
  duration: song.duration,
  coverThumbPath: song.coverThumbPath,
  localPath: song.path,
  path: song.path,
);

Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  List<ImportedSong> songs,
) async {
  final scheme = Theme.of(context).colorScheme;
  final manager = ref.read(playlistManagerProvider.notifier);
  await manager.refresh();
  if (!context.mounted) return;

  await showSheetDialog<void>(
    context,
    (_) => Consumer(
      builder: (context, ref, _) {
        final state = ref.watch(playlistManagerProvider);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: [
                    Text(
                      tr('添加到歌单'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      tr('{n} 首', {'n': songs.length}),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              // 外层 showSheetDialog 已统一包滚动：这里不能再套 Flexible
              // （无界 Column 下 flex 会抛异常），shrinkWrap 直接铺开即可
              ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                children: [
                  PressableScale(
                    child: ListTile(
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.add, color: scheme.primary, size: 22),
                      ),
                      title: Text(
                        tr('新建歌单'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      onTap: () async {
                        final name = await _promptName(context, tr('新建歌单'));
                        if (name == null || name.trim().isEmpty) return;
                        await manager.create(name.trim());
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        showXianYuToast(
                          context,
                          tr('已创建歌单「{name}」', {'name': name.trim()}),
                        );
                      },
                    ),
                  ),
                  for (final p in state.playlists)
                    PressableScale(
                      child: ListTile(
                        leading: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.queue_music,
                            size: 20,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        title: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          tr('{n} 首', {'n': p.songs.length}),
                          style: const TextStyle(fontSize: 12),
                        ),
                        onTap: () async {
                          final marked = songs
                              .map((s) => s.copyWith(addedInApp: true))
                              .toList();
                          await manager.addSongs(p.id, marked);
                          unawaited(
                            guardFuture(
                              reportDailyLikeSignals(
                                ref.read(authProvider.notifier),
                                ref
                                        .read(authProvider)
                                        .user
                                        ?.ciyuanxiId
                                        ?.trim() ??
                                    '',
                                signalType: 'playlist',
                                songs: [
                                  for (final s in songs)
                                    (songName: s.title, singer: s.artist),
                                ],
                              ),
                              tag:
                                  'lib/src/widgets/add_to_playlist_sheet.dart:177',
                            ),
                          );
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                          showXianYuToast(
                            context,
                            tr('已添加到「{name}」({n} 首)', {
                              'name': p.name,
                              'n': songs.length,
                            }),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<String?> _promptName(
  BuildContext context,
  String title, {
  String initial = '',
}) {
  return showPredictiveDialog<String>(
    context: context,
    builder: (_) => _PlaylistNamePromptDialog(title: title, initial: initial),
  );
}

/// 歌单命名弹窗：controller 由 State 持有并在 dispose 释放。
/// 不在 show*Dialog 的 finally 里释放——路由 Future 早于退场动画完成，
/// 提前 dispose 会让退场帧里的 TextField 访问已释放 controller。
class _PlaylistNamePromptDialog extends StatefulWidget {
  const _PlaylistNamePromptDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_PlaylistNamePromptDialog> createState() =>
      _PlaylistNamePromptDialogState();
}

class _PlaylistNamePromptDialogState extends State<_PlaylistNamePromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontSize: 16)),
      content: ConstrainedBox(
        // 撑到标准弹窗宽（与 Dialog 系弹窗一致，防内容短时收缩）
        constraints: const BoxConstraints(minWidth: double.infinity),
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 30,
          decoration: InputDecoration(hintText: tr('歌单名称')),
        ),
      ),
      actions: [
        PressableScale(
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('取消')),
          ),
        ),
        PressableScale(
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(_controller.text),
            child: Text(tr('确定')),
          ),
        ),
      ],
    );
  }
}

Future<void> showPlaylistActionsSheet(
  BuildContext context,
  WidgetRef ref,
  ImportedPlaylist playlist,
) async {
  final manager = ref.read(playlistManagerProvider.notifier);
  final scheme = Theme.of(context).colorScheme;
  await showSheetDialog<void>(
    context,
    (_) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            child: Text(
              playlist.name,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(Icons.edit_outlined, color: scheme.primary),
              title: Text(tr('重命名歌单')),
              onTap: () async {
                final name = await _promptName(
                  context,
                  tr('重命名歌单'),
                  initial: playlist.name,
                );
                if (name == null || name.trim().isEmpty) return;
                await manager.rename(playlist.id, name.trim());
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(Icons.delete_outline, color: scheme.error),
              title: Text(tr('删除歌单'), style: TextStyle(color: scheme.error)),
              onTap: () {
                Navigator.of(context).pop();
                confirmRemovePlaylist(context, ref, playlist);
              },
            ),
          ),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );
}
