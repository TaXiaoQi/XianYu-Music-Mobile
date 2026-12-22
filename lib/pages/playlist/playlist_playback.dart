import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/player/player_provider.dart';
import '../../src/playlist/playlist_provider.dart';
import '../../src/playlist/playlist_store.dart';

/// 播放整张导入歌单（不激活失效条目，与原 PlaylistManager.play 语义一致）。
Future<void> playImportedPlaylist(
  WidgetRef ref,
  ImportedPlaylist playlist,
  int index,
) async {
  final items = playlist.songs.map(importedSongToQueueItem).toList();
  if (items.isEmpty) return;
  await ref
      .read(playerProvider.notifier)
      .playQueue(items, startIndex: index.clamp(0, items.length - 1));
}

/// 点播歌单条目：失效条目先尝试插件转在线并持久化，再起播。
Future<bool> playImportedPlaylistEntry(
  WidgetRef ref,
  PlaylistManager manager,
  ImportedPlaylist playlist,
  int index,
) async {
  final updated = await manager.activateStaleAt(playlist, index);
  if (updated == null) return false;
  final items = updated.songs.map(importedSongToQueueItem).toList();
  if (items.isEmpty) return false;
  await ref.read(playerProvider.notifier).playQueue(items, startIndex: index);
  return true;
}
