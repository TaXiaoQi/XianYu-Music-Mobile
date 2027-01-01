/// Sync V3 歌单歌曲域（playlist_songs）：按 song_hash 增量差异，复用 applySyncOps。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/playlist_song_sync_state.dart';
import '../library/library_provider.dart';
import '../playlist/playlist_provider.dart';
import '../playlist/playlist_store.dart';
import '../plugin/plugin_backup_import.dart';
import 'playlist_sync_ops.dart';
import 'sync_provider.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.playlistSongs;

/// 单首歌曲 v3 同步载荷（沿用现有歌单 song 字段口径）。
Map<String, Object?> playlistSongV3SongPayload(
  ImportedSong s,
  String songHash,
) => <String, Object?>{
  ...s.toJson(),
  'name': s.title,
  'duration': s.duration * 1000,
  'syncType': syncV3IsOnlinePath(s.path) ? 'online' : 'local',
  'song_hash': songHash,
};

Map<String, Object?> playlistSongV3Payload({
  required String playlistCloudId,
  required int pos,
  required Map<String, Object?> song,
}) => <String, Object?>{'playlist': playlistCloudId, 'pos': pos, 'song': song};

Future<Map<String, String>> playlistSongsV3Snapshot() async {
  final list = await PlaylistStore().loadAll();
  final out = <String, String>{};
  for (final p in list) {
    try {
      final hashes = await playlistSyncSongHashes(p.songs);
      final group = syncV3PlaylistGroupId(p.cloudId, p.id);
      for (var i = 0; i < p.songs.length; i++) {
        final payload = playlistSongV3Payload(
          playlistCloudId: group,
          pos: i,
          song: playlistSongV3SongPayload(p.songs[i], hashes[i]),
        );
        out[syncV3PlaylistSongRecordId(group, hashes[i])] = syncV3PayloadHash(
          payload,
        );
      }
    } catch (e) {
      AppLog.warn('sync', '计算歌单歌曲基线哈希失败(${p.id}): $e');
    }
  }
  return out;
}

/// 严格版 active record_id 集合：任一歌单哈希计算失败直接抛出，供覆盖上传的
/// delete_missing 计算 keep_ids（避免不完整集合误删云端记录）。
Future<Set<String>> playlistSongsV3LocalRecordIdsStrict() async {
  final list = await PlaylistStore().loadAll();
  final out = <String>{};
  for (final p in list) {
    final hashes = await playlistSyncSongHashes(p.songs);
    final group = syncV3PlaylistGroupId(p.cloudId, p.id);
    for (final hash in hashes) {
      out.add(syncV3PlaylistSongRecordId(group, hash));
    }
  }
  return out;
}

Future<void> stagePlaylistSongsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  final synced = await support.readSnapshot(_domain);
  final local = await PlaylistStore().loadAll();
  final current = <String, String>{};
  final failedGroups = <String>{};
  final stagedPayloads = <String, Map<String, Object?>>{};
  for (final p in local) {
    final group = syncV3PlaylistGroupId(p.cloudId, p.id);
    List<String> hashes;
    try {
      hashes = await playlistSyncSongHashes(p.songs);
    } catch (e) {
      AppLog.warn('sync', '计算歌单歌曲哈希失败(${p.id})，跳过该组删除判定: $e');
      failedGroups.add(group);
      continue;
    }
    for (var i = 0; i < p.songs.length; i++) {
      final songPayload = playlistSongV3SongPayload(p.songs[i], hashes[i]);
      final payload = playlistSongV3Payload(
        playlistCloudId: group,
        pos: i,
        song: songPayload,
      );
      final id = syncV3PlaylistSongRecordId(group, hashes[i]);
      current[id] = syncV3PayloadHash(payload);
      stagedPayloads[id] = payload;
    }
  }
  for (final entry in stagedPayloads.entries) {
    final id = entry.key;
    if (!overwrite && synced[id] == current[id]) continue;
    final baseRev = engine.state.revOf(_domain, id);
    engine.stageMutation(
      mutationId: syncV3MutationId('ps', id, baseRev, current[id]!),
      domain: _domain,
      recordId: id,
      op: 'upsert',
      payload: entry.value,
      baseRev: baseRev,
    );
  }
  for (final oldId in synced.keys) {
    if (current.containsKey(oldId)) continue;
    final colon = oldId.lastIndexOf(':');
    final group = oldId.startsWith('ps:') && colon > 3
        ? oldId.substring(3, colon)
        : '';
    if (failedGroups.contains(group)) continue;
    final baseRev = engine.state.revOf(_domain, oldId);
    engine.stageMutation(
      mutationId: syncV3MutationId('ps', oldId, baseRev, 'del'),
      domain: _domain,
      recordId: oldId,
      op: 'delete',
      baseRev: baseRev,
    );
  }
}

ImportedSong _songFromV3Payload(
  Map<String, dynamic> j,
  Map<String, Song> byPath,
  Map<String, List<Song>> byMeta,
) {
  final rawPath = jsonString(j['path']);
  final title = jsonString(j['title'] ?? j['name']);
  final artist = jsonString(j['artist']);
  final durationMs = jsonInt(j['duration']);
  final durationSec = durationMs > 1000
      ? (durationMs / 1000).round()
      : jsonInt(j['duration']);
  final isOnline =
      SyncNotifier.isOnlineSyncPath(rawPath) ||
      j['syncType'] == 'online' ||
      j['source_type'] == 'remote' ||
      j['source_type'] == 'plugin';
  if (isOnline) {
    return ImportedSong.fromJson({
      ...j,
      'title': title,
      'name': title,
      'artist': artist,
      'duration': durationSec,
      'path': rawPath,
    });
  }
  final matchPath = jsonNullableString(j['localPath']) ?? rawPath;
  final matched = SyncNotifier.isLocalFilePath(matchPath)
      ? SyncNotifier.matchLocalLibrarySong(
          byPath,
          byMeta,
          matchPath,
          title,
          artist,
          durationSec,
        )
      : null;
  final resolvedPath = matched?.path ?? matchPath;
  return ImportedSong.fromJson({
    ...j,
    'title': matched?.title ?? title,
    'artist': matched?.artist ?? artist,
    'album': matched?.album ?? j['album'] ?? '',
    'duration': durationSec,
    'coverThumbPath': matched?.coverThumbPath ?? j['coverThumbPath'],
    'localPath': resolvedPath,
    'path': resolvedPath,
  });
}

Future<void> applyPlaylistSongsV3Records(
  Ref ref,
  List<SyncV3Record> records,
) async {
  final items = records.where((r) => r.domain == _domain).toList()
    ..sort((a, b) {
      final c = a.seq.compareTo(b.seq);
      if (c != 0) return c;
      final pa = jsonMap(a.payload)?['pos'];
      final pb = jsonMap(b.payload)?['pos'];
      return (pa is num ? pa.toInt() : 0).compareTo(pb is num ? pb.toInt() : 0);
    });
  if (items.isEmpty) return;
  final library = ref.read(libraryProvider);
  if (library.loading) await ref.read(libraryProvider.notifier).load();
  final index = SyncNotifier.buildLibraryIndex(ref);
  final store = PlaylistStore();
  final working = List<ImportedPlaylist>.of(await store.loadAll());
  final keepAll = await PlaylistSongSyncState.allCloudKeepSongs();
  final pendingAll = await PlaylistSongSyncState.allPendingDeletedSongs();

  ImportedPlaylist ensurePlaylist(String group) {
    for (final p in working) {
      if ((p.cloudId ?? '') == group || p.id == group) return p;
    }
    final used = working.map((p) => p.id).toSet();
    final created = ImportedPlaylist(
      id: group.isNotEmpty && !used.contains(group)
          ? group
          : PlaylistStore.newId(used),
      name: '云端歌单',
      songs: const [],
      importedAt: DateTime.now().millisecondsSinceEpoch,
      cloudId: group.isNotEmpty ? group : null,
      isCloud: true,
    );
    working.add(created);
    return created;
  }

  final ops = <Map<String, dynamic>>[];
  final createdGroups = <String>{};
  for (final rec in items) {
    Map<String, dynamic> songMap;
    String group;
    if (rec.deleted) {
      group = _groupFromRecordId(rec.recordId);
      final target = working.cast<ImportedPlaylist?>().firstWhere(
        (p) => p != null && ((p.cloudId ?? '') == group || p.id == group),
        orElse: () => null,
      );
      if (target == null) continue;
      try {
        final hashes = await playlistSyncSongHashes(target.songs);
        final songHash = rec.recordId.substring(
          rec.recordId.lastIndexOf(':') + 1,
        );
        final paths = <String>[
          for (var i = 0; i < hashes.length; i++)
            if (hashes[i] == songHash) target.songs[i].path,
        ];
        if (paths.isNotEmpty) {
          ops.add({'type': 'remove_songs', 'cloudId': group, 'paths': paths});
        }
      } catch (e) {
        AppLog.warn('sync', '歌单歌曲墓碑哈希匹配失败($group): $e');
      }
      continue;
    }
    final payload = rec.payload is Map ? jsonMap(rec.payload) : null;
    if (payload == null) continue;
    group = jsonString(payload['playlist']);
    final songRaw = payload['song'];
    if (group.isEmpty || songRaw is! Map) {
      AppLog.warn(
        'sync',
        '跳过缺少 playlist/song 的 playlist_songs 记录: ${rec.recordId}',
      );
      continue;
    }
    songMap = Map<String, dynamic>.from(
      jsonMap(songRaw) ?? const <String, dynamic>{},
    );
    ensurePlaylist(group);
    if (working.any((p) => p.cloudId == group || p.id == group) &&
        working
            .firstWhere((p) => p.cloudId == group || p.id == group)
            .songs
            .isEmpty) {
      // 本地空歌单首次接歌用 create_playlist 走 Core 合并语义（幂等）。
      if (createdGroups.add(group)) {
        ops.add({
          'type': 'create_playlist',
          'playlist': {
            'id': group,
            'cloudId': group,
            'name': '',
            'songs': const <Map<String, Object?>>[],
          },
        });
      }
    }
    ops.add({
      'type': 'add_songs',
      'cloudId': group,
      'songs': [songMap],
    });
  }
  if (ops.isEmpty) return;
  final target = SyncOpsTarget(
    playlists: working,
    resolveSong: (payload) =>
        _songFromV3Payload(payload, index.byPath, index.byMeta),
    isSongKept: (cloudId, path) => keepAll[cloudId]?.containsKey(path) ?? false,
    isSongPendingDeleted: (cloudId, path) =>
        pendingAll[cloudId]?.contains(path) ?? false,
    librarySnapshot: [
      for (final s in index.byPath.values)
        {
          'path': s.path,
          'title': s.title,
          'artist': s.artist,
          'duration': s.duration,
        },
    ],
    cloudKeep: {for (final e in keepAll.entries) e.key: e.value.keys.toSet()},
    pendingDeleted: {
      for (final e in pendingAll.entries) e.key: e.value.toSet(),
    },
  );
  await applySyncOps(ops, target);
  await store.saveAll(target.playlists);
  await ref.read(playlistManagerProvider.notifier).refresh();
}

String _groupFromRecordId(String recordId) {
  final start = recordId.startsWith('ps:') ? 3 : 0;
  final end = recordId.lastIndexOf(':');
  return end > start ? recordId.substring(start, end) : '';
}

/// 覆盖下载（云端为准）后清理本地歌曲：只处理已绑定云端的歌单（isCloud/cloudId），
/// 纯本地未同步歌单不动；云歌单里云端全量 active 集合不存在的歌曲生成墓碑记录，
/// 复用 [applyPlaylistSongsV3Records] 的 songHash 匹配与 Core remove 逻辑删除。
Future<void> prunePlaylistSongsV3NotIn(
  Ref ref,
  Set<String> cloudActiveIds,
) async {
  final local = await PlaylistStore().loadAll();
  final tombstones = <SyncV3Record>[];
  for (final p in local) {
    if (!p.isCloud && (p.cloudId ?? '').isEmpty) continue;
    final group = syncV3PlaylistGroupId(p.cloudId, p.id);
    List<String> hashes;
    try {
      hashes = await playlistSyncSongHashes(p.songs);
    } catch (e) {
      AppLog.warn('sync', '覆盖下载计算歌单歌曲哈希失败(${p.id})，跳过清理: $e');
      continue;
    }
    for (final hash in hashes) {
      final id = syncV3PlaylistSongRecordId(group, hash);
      if (cloudActiveIds.contains(id)) continue;
      tombstones.add(
        SyncV3Record(
          domain: _domain,
          recordId: id,
          seq: 0,
          rev: 0,
          deleted: true,
          payload: null,
        ),
      );
    }
  }
  if (tombstones.isEmpty) return;
  await applyPlaylistSongsV3Records(ref, tombstones);
  AppLog.info('sync', 'v3 覆盖下载已清理本地多余歌单歌曲 ${tombstones.length} 项');
}
