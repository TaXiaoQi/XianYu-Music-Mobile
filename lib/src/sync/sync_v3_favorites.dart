/// 移动端 Sync V3 收藏域：记录级增量同步，复用统一设备/状态持久化与协调器。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../favorites/favorites_provider.dart';
import '../library/library_provider.dart';
import '../player/player_provider.types.dart';
import 'sync_provider.dart';
import 'sync_v3_coordinator.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.favorites;

/// 收藏歌曲 → 跨设备稳定记录 ID（在线按 path，本地按 title|artist|local）。
String favoriteV3RecordId(String path, String title, String artist) {
  if (syncV3IsOnlinePath(path)) return 'fav_${syncV3Md5Hex(path)}';
  final name = title.trim();
  final singer = artist.trim();
  if (name.isNotEmpty || singer.isNotEmpty) {
    return 'fav_${syncV3Md5Hex('$name|$singer|local')}';
  }
  return 'fav_${syncV3Md5Hex(path)}';
}

Map<String, Object?> favoriteV3Payload(FavoriteEntry e) => <String, Object?>{
  'title': e.title,
  'name': e.title,
  'path': e.path,
  'artist': e.artist,
  'album': e.album,
  'duration': e.durationMs,
  'coverUrl': e.coverUrl,
  'source': e.source,
  'onlineSongJson': e.onlineSongJson,
  'onlineQuality': e.onlineQuality,
  'onlineInfoJson': e.onlineInfoJson,
  'addedAt': e.addedAt,
};

Map<String, String> _favoriteSnapshotOf(List<FavoriteEntry> entries) {
  final map = <String, String>{};
  for (final e in entries) {
    final id = favoriteV3RecordId(e.path, e.title, e.artist);
    map[id] = syncV3PayloadHash(favoriteV3Payload(e));
  }
  return map;
}

Future<Map<String, String>> favoritesV3LocalSnapshot(Ref ref) async =>
    _favoriteSnapshotOf(ref.read(favoritesProvider).entries);

Future<void> stageFavoritesV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  final synced = await support.readSnapshot(_domain);
  final entries = ref.read(favoritesProvider).entries;
  final current = _favoriteSnapshotOf(entries);
  for (final e in entries) {
    final id = favoriteV3RecordId(e.path, e.title, e.artist);
    final payload = favoriteV3Payload(e);
    final hash = current[id]!;
    if (!overwrite && synced[id] == hash) continue;
    final baseRev = engine.state.revOf(_domain, id);
    engine.stageMutation(
      mutationId: syncV3MutationId('f', id, baseRev, hash),
      domain: _domain,
      recordId: id,
      op: 'upsert',
      payload: payload,
      baseRev: baseRev,
    );
  }
  for (final oldId in synced.keys) {
    if (current.containsKey(oldId)) continue;
    final baseRev = engine.state.revOf(_domain, oldId);
    engine.stageMutation(
      mutationId: syncV3MutationId('f', oldId, baseRev, 'del'),
      domain: _domain,
      recordId: oldId,
      op: 'delete',
      baseRev: baseRev,
    );
  }
}

Future<void> applyFavoritesV3Records(
  Ref ref,
  List<SyncV3Record> records,
) async {
  final favRecords = records.where((r) => r.domain == _domain).toList();
  if (favRecords.isEmpty) return;
  final library = ref.read(libraryProvider);
  if (library.loading) await ref.read(libraryProvider.notifier).load();
  final notifier = ref.read(favoritesProvider.notifier);
  final index = SyncNotifier.buildLibraryIndex(ref);
  for (final rec in favRecords) {
    final localEntries = ref.read(favoritesProvider).entries;
    FavoriteEntry? existing;
    for (final e in localEntries) {
      if (favoriteV3RecordId(e.path, e.title, e.artist) == rec.recordId) {
        existing = e;
        break;
      }
    }
    if (rec.deleted) {
      if (existing != null) await notifier.remove(existing.path);
      continue;
    }
    final payload = rec.payload;
    if (payload is! Map) {
      AppLog.warn('sync', '跳过非法收藏 v3 payload: ${rec.recordId}');
      continue;
    }
    final remoteHash = syncV3PayloadHash(payload);
    if (existing != null &&
        syncV3PayloadHash(favoriteV3Payload(existing)) == remoteHash) {
      continue;
    }
    final parsed = _parseFavoritePayload(payload, index);
    if (parsed == null) continue;
    if (existing != null) await notifier.remove(existing.path);
    await notifier.add(
      QueueItem(
        path: parsed.path,
        title: parsed.title,
        artist: parsed.artist,
        album: parsed.album,
        durationMs: parsed.durationMs,
        coverUrl: parsed.coverUrl,
        source: parsed.source,
        onlineSongJson: parsed.onlineSongJson,
        onlineQuality: parsed.onlineQuality,
        onlineInfoJson: parsed.onlineInfoJson,
      ),
    );
  }
}

/// 手动/兼容入口：收藏域 V3 同步（统一走协调器，避免 cursor 跨域误推进）。
Future<void> syncFavoritesV3(Ref ref, {bool overwrite = false}) => runSyncV3(
  ref,
  uploadDomains: const {SyncV3Domain.favorites},
  forceUpload: overwrite,
  resetPullDomains: overwrite ? const <String>{} : const <String>{},
);

FavoriteEntry? _parseFavoritePayload(
  Map<dynamic, dynamic> item,
  ({Map<String, Song> byPath, Map<String, List<Song>> byMeta}) index,
) {
  final path = jsonNullableString(item['path']);
  if (path == null || path.isEmpty) return null;
  final title = jsonString(
    item['title'] ?? item['name'] ?? path.split(RegExp(r'[\\/]')).last,
  );
  final artist = jsonString(item['artist']);
  final durationMs = jsonInt(item['duration']);
  final matched = SyncNotifier.matchLocalLibrarySong(
    index.byPath,
    index.byMeta,
    path,
    title,
    artist,
    (durationMs / 1000).round(),
  );
  final targetPath = matched?.path ?? path;
  return FavoriteEntry(
    path: targetPath,
    title: matched?.title ?? title,
    artist: matched?.artist ?? artist,
    album: matched?.album ?? jsonString(item['album']),
    durationMs: durationMs,
    coverUrl: jsonNullableString(item['coverUrl']),
    source: jsonNullableString(item['source']),
    onlineSongJson: jsonNullableString(item['onlineSongJson']),
    onlineQuality: jsonNullableString(item['onlineQuality']),
    onlineInfoJson: jsonNullableString(item['onlineInfoJson']),
    addedAt: jsonInt(item['addedAt']),
  );
}

/// 覆盖下载（云端为准）后清理本地：凡 record_id 不在云端全量 active 集合中的
/// 本地收藏都移除（含本地新增但未上传的项，用户已明确选择云端覆盖本地）。
Future<void> pruneFavoritesV3NotIn(Ref ref, Set<String> cloudActiveIds) async {
  final entries = List<FavoriteEntry>.of(ref.read(favoritesProvider).entries);
  final notifier = ref.read(favoritesProvider.notifier);
  var removed = 0;
  for (final e in entries) {
    final id = favoriteV3RecordId(e.path, e.title, e.artist);
    if (cloudActiveIds.contains(id)) continue;
    await notifier.remove(e.path);
    removed++;
  }
  if (removed > 0) {
    AppLog.info('sync', 'v3 覆盖下载已清理本地多余收藏 $removed 项');
  }
}
