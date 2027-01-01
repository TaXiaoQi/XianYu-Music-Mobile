/// Sync V3 歌单元数据域（playlists）：不含 songs 的歌单元数据 + 删除墓碑。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../playlist/playlist_provider.dart';
import '../playlist/playlist_store.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.playlists;

String playlistV3CoverUrl(ImportedPlaylist p) {
  for (final s in p.songs) {
    final cover = s.coverUrl ?? '';
    if (cover.startsWith('http://') || cover.startsWith('https://')) {
      return cover;
    }
  }
  return '';
}

Map<String, Object?> playlistV3Payload(ImportedPlaylist p) => <String, Object?>{
  'id': p.id,
  'cloudId': ?p.cloudId,
  'name': p.name,
  'coverUrl': playlistV3CoverUrl(p),
  'cloudCoverUrl': playlistV3CoverUrl(p),
  'createdAt': p.importedAt,
  if (p.renamedAt > 0) 'renamedAt': p.renamedAt,
  if (p.sourcePluginId != null) 'sourcePluginId': p.sourcePluginId,
  if (p.sourceUrl != null) 'sourceUrl': p.sourceUrl,
  if (p.sourceRaw != null) 'sourceRaw': p.sourceRaw,
};

String playlistV3IdOf(ImportedPlaylist p) =>
    syncV3PlaylistRecordId(p.cloudId, p.id);

Future<Map<String, String>> playlistsV3Snapshot() async {
  final list = await PlaylistStore().loadAll();
  return <String, String>{
    for (final p in list)
      playlistV3IdOf(p): syncV3PayloadHash(playlistV3Payload(p)),
  };
}

Future<void> stagePlaylistsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  final synced = await support.readSnapshot(_domain);
  final local = await PlaylistStore().loadAll();
  final current = <String, String>{
    for (final p in local)
      playlistV3IdOf(p): syncV3PayloadHash(playlistV3Payload(p)),
  };
  for (final p in local) {
    final id = playlistV3IdOf(p);
    final hash = current[id]!;
    if (!overwrite && synced[id] == hash) continue;
    final baseRev = engine.state.revOf(_domain, id);
    engine.stageMutation(
      mutationId: syncV3MutationId('pl', id, baseRev, hash),
      domain: _domain,
      recordId: id,
      op: 'upsert',
      payload: playlistV3Payload(p),
      baseRev: baseRev,
    );
  }
  for (final oldId in synced.keys) {
    if (current.containsKey(oldId)) continue;
    final baseRev = engine.state.revOf(_domain, oldId);
    engine.stageMutation(
      mutationId: syncV3MutationId('pl', oldId, baseRev, 'del'),
      domain: _domain,
      recordId: oldId,
      op: 'delete',
      baseRev: baseRev,
    );
  }
}

Future<void> applyPlaylistsV3Records(
  Ref ref,
  List<SyncV3Record> records,
) async {
  final items = records.where((r) => r.domain == _domain).toList()
    ..sort((a, b) => a.seq.compareTo(b.seq));
  if (items.isEmpty) return;
  final store = PlaylistStore();
  final working = List<ImportedPlaylist>.of(await store.loadAll());
  final deletedIds = <String>{};
  for (final rec in items) {
    ImportedPlaylist? existing;
    final existingIndex = working.indexWhere(
      (p) => playlistV3IdOf(p) == rec.recordId,
    );
    if (existingIndex >= 0) existing = working[existingIndex];
    if (rec.deleted) {
      deletedIds.add(rec.recordId);
      working.removeWhere((p) => playlistV3IdOf(p) == rec.recordId);
      continue;
    }
    final payload = rec.payload;
    if (payload is! Map) {
      AppLog.warn('sync', '跳过非法歌单 v3 payload: ${rec.recordId}');
      continue;
    }
    final name = jsonNullableString(payload['name']);
    final rawCloudId = jsonNullableString(payload['cloudId']);
    final cloudId = rawCloudId != null && rawCloudId.isNotEmpty
        ? rawCloudId
        : rec.recordId;
    final payloadId = jsonNullableString(payload['id']) ?? rec.recordId;
    if (existing != null) {
      final idx = working.indexWhere((p) => p.id == existing!.id);
      if (idx >= 0) {
        working[idx] = existing.copyWith(
          name: (name != null && name.isNotEmpty) ? name : existing.name,
          cloudId: existing.cloudId ?? cloudId,
          isCloud: true,
          sourcePluginId: jsonNullableString(payload['sourcePluginId']),
          sourceUrl: jsonNullableString(payload['sourceUrl']),
          sourceRaw: payload['sourceRaw'] is Map
              ? jsonMap(payload['sourceRaw'])
              : existing.sourceRaw,
          renamedAt: jsonInt(payload['renamedAt']),
        );
      }
    } else {
      final used = working.map((p) => p.id).toSet();
      final id = used.contains(payloadId)
          ? PlaylistStore.newId(used)
          : payloadId;
      working.add(
        ImportedPlaylist(
          id: id,
          name: (name != null && name.isNotEmpty) ? name : '未命名歌单',
          songs: const [],
          importedAt: jsonInt(payload['createdAt']) > 0
              ? jsonInt(payload['createdAt'])
              : DateTime.now().millisecondsSinceEpoch,
          cloudId: cloudId,
          isCloud: true,
          sourcePluginId: jsonNullableString(payload['sourcePluginId']),
          sourceUrl: jsonNullableString(payload['sourceUrl']),
          sourceRaw: payload['sourceRaw'] is Map
              ? jsonMap(payload['sourceRaw'])
              : null,
          renamedAt: jsonInt(payload['renamedAt']),
        ),
      );
    }
  }
  await store.saveAll(working);
  await ref.read(playlistManagerProvider.notifier).refresh();
  if (deletedIds.isNotEmpty) {
    AppLog.debug('sync', 'v3 歌单墓碑已删除 ${deletedIds.length} 项');
  }
}

/// 覆盖下载（云端为准）后清理本地歌单：仅删除本地同步基线跟踪过、但本次云端
/// 全量 active 集合里已不存在的歌单，避免误删未参与同步的外部只读歌单。
Future<void> prunePlaylistsV3NotIn(
  Ref ref,
  Set<String> cloudActiveIds,
  Set<String> baselineIds,
) async {
  final store = PlaylistStore();
  final local = await store.loadAll();
  final victims = syncV3IdsToDeleteOnDownload(
    localIds: local.map(playlistV3IdOf),
    cloudActiveIds: cloudActiveIds,
    onlyIds: baselineIds,
  );
  if (victims.isEmpty) return;
  final next = local
      .where((p) => !victims.contains(playlistV3IdOf(p)))
      .toList();
  await store.saveAll(next);
  await ref.read(playlistManagerProvider.notifier).refresh();
  AppLog.info('sync', 'v3 覆盖下载已清理云端不存在的本地歌单 ${local.length - next.length} 项');
}
