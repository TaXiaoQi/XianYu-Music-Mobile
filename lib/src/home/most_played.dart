import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/listen_stats.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/queue_item.dart';
import '../library/library_provider.dart';
import '../online/online_meta_store.dart';
import '../rust/api.dart';

class MostPlayedEntry {
  final Song? song;
  final QueueItem? onlineItem;
  final int playCount;
  const MostPlayedEntry({this.song, this.onlineItem, required this.playCount});

  QueueItem? toQueueItem() => song?.toQueueItem() ?? onlineItem;
}

bool isOnlineSongPath(String p) =>
    p.startsWith('lx://') || p.startsWith('plugin://');

final mostPlayedProvider = FutureProvider<List<MostPlayedEntry>>((ref) async {
  // 作为听歌统计的派生视图：统计刷新后自动重算，无需由 player 反向依赖本文件。
  ref.watch(listenStatsProvider);
  final dbPath = await ref.read(dbPathProvider.future);
  final json = await statsGetBehaviorStats(
    dbPath: dbPath,
    timeRangeJson: '{"type":"All"}',
  );
  final j = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
  final top = jsonMapList(j['top_songs']);
  final songsByPath = {
    for (final s in ref.watch(libraryProvider.select((st) => st.songs)))
      s.path: s,
  };
  final onlinePaths = [
    for (final e in top)
      if (isOnlineSongPath(jsonString(e['song_path'])))
        jsonString(e['song_path']),
  ];
  final onlineMeta = onlinePaths.isEmpty
      ? const <String, QueueItem>{}
      : await ref.read(onlineMetaStoreProvider).getAll(onlinePaths);
  final entries = <MostPlayedEntry>[];
  for (final e in top) {
    final m = e;
    final path = jsonString(m['song_path']);
    final song = songsByPath[path];
    if (song != null) {
      entries.add(
        MostPlayedEntry(song: song, playCount: (jsonInt(m['play_count']))),
      );
      continue;
    }
    if (isOnlineSongPath(path)) {
      final item = onlineMeta[path];
      if (item != null) {
        entries.add(
          MostPlayedEntry(
            onlineItem: item,
            playCount: (jsonInt(m['play_count'])),
          ),
        );
      }
    }
  }
  return entries;
});
