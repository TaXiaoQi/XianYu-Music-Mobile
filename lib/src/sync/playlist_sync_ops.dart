import 'dart:convert';

import '../plugin/plugin_backup_import.dart';
import '../playlist/playlist_store.dart';
import '../rust/api.dart' as rust;

// ==================== v2 歌单同步 ops 应用（纯函数，对齐桌面端 playlistOpsApply） ====================
// diff 计算在服务端（file_sync_v2_download_ops），本模块把返回的 ops 幂等应用到
// 本地歌单列表。匹配既有歌单时 cloudId 优先、云端快照 id 兜底（消除跨设备重复建单）。

/// v2 协议 song_hash 分类：在线路径（协议头判定）带 path，本地传 null。
/// 哈希本体在 Rust Core `host_crypto::playlist_song_hash`（协议单点实现，
/// 与桌面端 host_playlist_song_hashes、服务端 song_diff_key 回退口径一致）。
bool _isOnlineSyncPath(String path) =>
    path.startsWith('lx://') ||
    path.startsWith('plugin://') ||
    path.startsWith('http://') ||
    path.startsWith('https://');

/// 构建 song_hash 计算入参（分类逻辑；hash 本体在 Core，纯函数便于测试）。
Map<String, dynamic> buildSyncSongHashEntry(ImportedSong song) => {
  'path': _isOnlineSyncPath(song.path) && song.path.isNotEmpty
      ? song.path
      : null,
  'name': song.title,
  'artist': song.artist,
};

/// 批量计算 v2 协议 song_hash，返回与 [songs] 等长的数组。
Future<List<String>> playlistSyncSongHashes(List<ImportedSong> songs) async {
  if (songs.isEmpty) return const [];
  final entries = songs.map(buildSyncSongHashEntry).toList();
  final result = await rust.playlistSongHashes(
    entriesJson: jsonEncode(entries),
  );
  return (jsonDecode(result) as List).cast<String>();
}

/// 应用 ops 时的可变工作集：playlists 为调用方持有的工作副本，
/// applySyncOps 原地增改，持久化由调用方负责。
class SyncOpsTarget {
  SyncOpsTarget({
    required this.playlists,
    required this.resolveSong,
    required this.isSongKept,
    required this.isSongPendingDeleted,
    this.librarySnapshot,
    this.cloudKeep,
    this.pendingDeleted,
  });

  final List<ImportedPlaylist> playlists;

  /// 云端歌曲载荷 → 本地歌曲（含本地曲库路径解析，对齐 v1 _songFromSyncPayload）
  final ImportedSong Function(Map<String, dynamic> payload) resolveSong;

  /// 仅删本地墓碑（与 v1 下载 songKeepMap 语义一致）
  final bool Function(String cloudId, String path) isSongKept;

  /// 待上报删除墓碑
  final bool Function(String cloudId, String path) isSongPendingDeleted;

  /// 本地曲库快照（Core 路径入参 state.library：{path,title,artist,duration}）。
  /// 三项快照齐备时优先走 Rust Core apply_sync_ops（Core=桌面口径），
  /// 任一缺失则保守走 Dart 本地实现。
  final List<Map<String, dynamic>>? librarySnapshot;

  /// 客户端 keep 墓碑集（cloudId → 云端路径集合，与 isSongKept 同源）。
  final Map<String, Set<String>>? cloudKeep;

  /// 待上报删除墓碑集（cloudId → 云端路径集合，与 isSongPendingDeleted 同源）。
  final Map<String, Set<String>>? pendingDeleted;
}

class SyncOpsOutcome {
  final int createdPlaylists;
  final int mergedPlaylists;

  /// 可见云歌曲总数（与 v1 downloadedSongs 口径一致，非净新增）
  final int addedSongs;
  final int removedSongs;

  const SyncOpsOutcome({
    this.createdPlaylists = 0,
    this.mergedPlaylists = 0,
    this.addedSongs = 0,
    this.removedSongs = 0,
  });
}

class _MetaPatch {
  final String? cloudId;
  final String? sourcePluginId;
  final String? sourceUrl;
  final Map<String, dynamic>? sourceRaw;

  /// 改名 LWW 命中时才写入：null 表示不改名
  final String? name;
  final int? renamedAt;

  const _MetaPatch({
    this.cloudId,
    this.sourcePluginId,
    this.sourceUrl,
    this.sourceRaw,
    this.name,
    this.renamedAt,
  });
}

Map<String, dynamic> _asMap(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};

String? _nonEmptyStr(Object? v) {
  final s = v?.toString() ?? '';
  return s.isEmpty ? null : s;
}

bool _hasCloudId(ImportedPlaylist p) =>
    p.cloudId != null && p.cloudId!.isNotEmpty;

/// 改名 LWW：云端 renamedAt 不小于本地（缺省 0）时才采纳云端 name，
/// 旧端/旧服务端快照缺省视为 0，不会覆盖本端未同步的改名。
_MetaPatch _applyRenameLww(
  _MetaPatch meta,
  ImportedPlaylist existing,
  String? cloudName,
  int? cloudRenamedAt,
) {
  if (cloudRenamedAt == null || cloudRenamedAt < existing.renamedAt) {
    return meta;
  }
  return _MetaPatch(
    cloudId: meta.cloudId,
    sourcePluginId: meta.sourcePluginId,
    sourceUrl: meta.sourceUrl,
    sourceRaw: meta.sourceRaw,
    name: cloudName ?? meta.name,
    renamedAt: cloudRenamedAt,
  );
}

ImportedPlaylist? _findExisting(
  SyncOpsTarget target,
  String cloudId,
  String? localId,
) {
  if (cloudId.isNotEmpty) {
    for (final p in target.playlists) {
      if (p.cloudId == cloudId) return p;
    }
  }
  if (localId != null && localId.isNotEmpty) {
    for (final p in target.playlists) {
      if (p.id == localId) return p;
    }
  }
  return null;
}

/// 与 v1 下载一致：展开墓碑（含云歌曲元数据可解析出的本地路径）并过滤 keep/pending。
({List<ImportedSong> songs, Set<String> expandedDeleted}) _visibleLocalSongs(
  List<Map<String, dynamic>> cloudSongs,
  String cloudId,
  Set<String> deletedPaths,
  SyncOpsTarget target,
) {
  final expandedDeleted = <String>{...deletedPaths};
  if (deletedPaths.isNotEmpty) {
    for (final raw in cloudSongs) {
      final p = raw['path'] as String?;
      if (p != null && deletedPaths.contains(p)) {
        expandedDeleted.add(target.resolveSong(raw).path);
      }
    }
  }
  final songs = <ImportedSong>[];
  for (final raw in cloudSongs) {
    final p = raw['path'] as String?;
    if (p != null) {
      if (expandedDeleted.contains(p) ||
          target.isSongPendingDeleted(cloudId, p) ||
          target.isSongKept(cloudId, p)) {
        continue;
      }
    }
    songs.add(target.resolveSong(raw));
  }
  return (songs: songs, expandedDeleted: expandedDeleted);
}

/// 把云端歌曲增量并入既有歌单（墓碑过滤/按 path 去重追加），返回净增歌曲数。
int _mergeIntoExisting(
  ImportedPlaylist existing,
  List<ImportedSong> incoming,
  Set<String> expandedDeleted,
  _MetaPatch meta,
  SyncOpsTarget target,
) {
  var songs = expandedDeleted.isEmpty
      ? [...existing.songs]
      : existing.songs.where((s) => !expandedDeleted.contains(s.path)).toList();
  final afterTombstone = songs.length;
  final knownPaths = songs.map((s) => s.path).toSet();
  for (final s in incoming) {
    if (knownPaths.add(s.path)) songs = [...songs, s];
  }
  final netAdded = songs.length - afterTombstone;
  final index = target.playlists.indexWhere((p) => p.id == existing.id);
  if (index >= 0) {
    target.playlists[index] = existing.copyWith(
      songs: songs,
      cloudId: meta.cloudId,
      isCloud: true,
      sourcePluginId: meta.sourcePluginId,
      sourceUrl: meta.sourceUrl,
      sourceRaw: meta.sourceRaw,
      name: meta.name,
      renamedAt: meta.renamedAt,
    );
  }
  return netAdded;
}

ImportedPlaylist _buildNewPlaylist(
  Map<String, dynamic> cloudPl,
  List<ImportedSong> songs,
  SyncOpsTarget target,
) {
  final usedIds = target.playlists.map((p) => p.id).toSet();
  // 采用云端快照 id（不冲突时），便于下一轮 v2 按服务端 by_local 兜底匹配
  final cloudLocalId = _nonEmptyStr(cloudPl['id']);
  final id = cloudLocalId != null && !usedIds.contains(cloudLocalId)
      ? cloudLocalId
      : PlaylistStore.newId(usedIds);
  return ImportedPlaylist(
    id: id,
    name: (cloudPl['name'] as String?) ?? '',
    songs: songs,
    importedAt: DateTime.now().millisecondsSinceEpoch,
    cloudId: _nonEmptyStr(cloudPl['cloudId']),
    isCloud: true,
    sourcePluginId: _nonEmptyStr(cloudPl['sourcePluginId']),
    sourceUrl: _nonEmptyStr(cloudPl['sourceUrl']),
    sourceRaw: cloudPl['sourceRaw'] is Map
        ? (cloudPl['sourceRaw'] as Map).cast<String, dynamic>()
        : null,
    renamedAt: (cloudPl['renamedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 应用 v2 歌单同步 ops：Rust Core（playlist_sync_ops，对齐桌面口径）优先，
/// Core 不可用（快照未提供 / FRB 失败 / 返回异常）时回退 Dart 本地实现。
/// 原地更新 [target].playlists，返回计数。
Future<SyncOpsOutcome> applySyncOps(
  List<Map<String, dynamic>> ops,
  SyncOpsTarget target,
) async {
  final viaCore = await _applySyncOpsViaCore(ops, target);
  if (viaCore != null) return viaCore;
  return _applySyncOpsDart(ops, target);
}

/// Core 路径：把工作集序列化为 state JSON（playlists + library/cloudKeep/
/// pendingDeleted），调 Rust apply_sync_ops，再把 new_state.playlists 重建回
/// [SyncOpsTarget.playlists]。返回 null 表示走 Dart 回退。
///
/// resolveSong 回调 → Core 入参映射：
/// - 本地曲库解析 → `state.library` 快照（Core 内部按 path 直查 + title|artist
///   元数据兜底匹配，与 Dart byPath/byMeta 同构）；
/// - isSongKept/isSongPendingDeleted → `state.cloudKeep` / `pendingDeleted`
///   （cloudId → 云端路径集合）；
/// - 云端载荷字段覆写（path/title/artist/duration、plugin:// → lx:// 转换）由
///   Core payload_to_song 完成，结果经 ImportedSong.fromJson 重建，未识别字段
///   原样丢弃（与 Dart resolveSong 展开载荷一致）。
Future<SyncOpsOutcome?> _applySyncOpsViaCore(
  List<Map<String, dynamic>> ops,
  SyncOpsTarget target,
) async {
  final library = target.librarySnapshot;
  final cloudKeep = target.cloudKeep;
  final pendingDeleted = target.pendingDeleted;
  if (library == null || cloudKeep == null || pendingDeleted == null) {
    return null;
  }
  final originals = List<ImportedPlaylist>.of(target.playlists);
  try {
    final state = {
      'playlists': [
        for (final p in originals)
          {...p.toJson(), 'songPaths': p.songs.map((s) => s.path).toList()},
      ],
      'library': library,
      'cloudKeep': {for (final e in cloudKeep.entries) e.key: e.value.toList()},
      'pendingDeleted': {
        for (final e in pendingDeleted.entries) e.key: e.value.toList(),
      },
    };
    final resultJson = await rust.applySyncOps(
      stateJson: jsonEncode(state),
      opsJson: jsonEncode(ops),
    );
    if (resultJson == null) return null;
    final result = jsonDecode(resultJson) as Map;
    final newState = result['newState'];
    if (newState is! Map) return null;
    final playlistsJson = ((newState['playlists'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    // Core 不重排既有歌单：前 originals.length 项一一对应原工作集，
    // 其后为 create_playlist 新建歌单（id 可能缺省/冲突，按 Dart 规则补齐）
    final rebuilt = <ImportedPlaylist>[];
    final usedIds = originals.map((p) => p.id).toSet();
    for (var i = 0; i < playlistsJson.length; i++) {
      final raw = playlistsJson[i].cast<String, dynamic>();
      final fallback = i < originals.length ? originals[i] : null;
      final pl = _playlistFromCoreJson(raw, fallback, usedIds);
      usedIds.add(pl.id);
      rebuilt.add(pl);
    }
    target.playlists
      ..clear()
      ..addAll(rebuilt);
    int count(String key) => (result[key] as num?)?.toInt() ?? 0;
    return SyncOpsOutcome(
      createdPlaylists: count('createdPlaylists'),
      mergedPlaylists: count('mergedPlaylists'),
      addedSongs: count('addedSongs'),
      removedSongs: count('removedSongs'),
    );
  } catch (_) {
    // Core 桥异常：回退 Dart 实现（originals 未被改动，直接丢弃残局）
    return null;
  }
}

/// Core 输出歌单 JSON → ImportedPlaylist。existing 非空表示原有歌单
/// （id 信任原值，避免 Core 直采云端 id 导致的重复）；新建歌单 id 缺省或与
/// 既有冲突时用 PlaylistStore.newId 补齐（loadAll 侧仍有重复修复兜底）。
/// importedAt 缺省（Core 新建歌单不带该字段）时取当前时间，对齐 Dart 原行为。
ImportedPlaylist _playlistFromCoreJson(
  Map<String, dynamic> j,
  ImportedPlaylist? existing,
  Set<String> usedIds,
) {
  var id = existing?.id ?? (j['id'] as String?) ?? '';
  if (id.isEmpty || (existing == null && usedIds.contains(id))) {
    id = PlaylistStore.newId(usedIds);
  }
  final songs = ((j['songs'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => ImportedSong.fromJson(e.cast<String, dynamic>()))
      .toList();
  return ImportedPlaylist(
    id: id,
    name: (j['name'] as String?) ?? existing?.name ?? '',
    songs: songs,
    importedAt:
        (j['importedAt'] as num?)?.toInt() ??
        existing?.importedAt ??
        DateTime.now().millisecondsSinceEpoch,
    cloudId: (j['cloudId'] as String?) ?? existing?.cloudId,
    isCloud: j['isCloud'] == true || (existing?.isCloud ?? false),
    sourcePluginId:
        (j['sourcePluginId'] as String?) ?? existing?.sourcePluginId,
    sourceUrl: (j['sourceUrl'] as String?) ?? existing?.sourceUrl,
    sourceRaw: j['sourceRaw'] is Map
        ? (j['sourceRaw'] as Map).cast<String, dynamic>()
        : existing?.sourceRaw,
    renamedAt: (j['renamedAt'] as num?)?.toInt() ?? existing?.renamedAt ?? 0,
  );
}

SyncOpsOutcome _applySyncOpsDart(
  List<Map<String, dynamic>> ops,
  SyncOpsTarget target,
) {
  var created = 0;
  var merged = 0;
  var added = 0;
  var removed = 0;

  for (final op in ops) {
    switch (op['type'] as String?) {
      case 'create_playlist':
        final cloudPl = _asMap(op['playlist']);
        if (cloudPl.isEmpty) break;
        final cloudId = _nonEmptyStr(cloudPl['cloudId']) ?? '';
        final existing = _findExisting(
          target,
          cloudId,
          _nonEmptyStr(cloudPl['id']),
        );
        final cloudSongs = ((cloudPl['songs'] as List?) ?? const [])
            .whereType<Map>()
            .map(_asMap)
            .toList();
        final deletedPaths =
            ((cloudPl['deletedSongPaths'] as List?) ?? const [])
                .whereType<String>()
                .toSet();
        final visible = _visibleLocalSongs(
          cloudSongs,
          cloudId,
          deletedPaths,
          target,
        );
        if (existing != null) {
          // 跨设备重复建单防护：已匹配到本地歌单 → 走合并语义
          final meta = _applyRenameLww(
            _MetaPatch(
              cloudId: _hasCloudId(existing) ? null : cloudId,
              sourcePluginId: _nonEmptyStr(cloudPl['sourcePluginId']),
              sourceUrl: _nonEmptyStr(cloudPl['sourceUrl']),
              sourceRaw: cloudPl['sourceRaw'] is Map
                  ? (cloudPl['sourceRaw'] as Map).cast<String, dynamic>()
                  : null,
            ),
            existing,
            _nonEmptyStr(cloudPl['name']),
            (cloudPl['renamedAt'] as num?)?.toInt(),
          );
          _mergeIntoExisting(
            existing,
            visible.songs,
            visible.expandedDeleted,
            meta,
            target,
          );
          merged++;
          added += visible.songs.length;
        } else {
          target.playlists.add(
            _buildNewPlaylist(cloudPl, visible.songs, target),
          );
          created++;
          added += visible.songs.length;
        }
        break;

      case 'add_songs':
        final cloudId = _nonEmptyStr(op['cloudId']) ?? '';
        final existing = _findExisting(target, cloudId, _nonEmptyStr(op['id']));
        if (existing == null) break;
        merged++;
        // id 兜底命中的歌单回写 cloudId（对齐 v1 按 id 合并时的行为）
        final meta = _hasCloudId(existing)
            ? const _MetaPatch()
            : _MetaPatch(cloudId: cloudId);
        final effCloudId = _hasCloudId(existing) ? existing.cloudId! : cloudId;
        final visible = <ImportedSong>[];
        for (final raw
            in ((op['songs'] as List?) ?? const []).whereType<Map>()) {
          final payload = _asMap(raw);
          final p = payload['path'] as String?;
          if (p != null &&
              (target.isSongPendingDeleted(effCloudId, p) ||
                  target.isSongKept(effCloudId, p))) {
            continue;
          }
          visible.add(target.resolveSong(payload));
        }
        added += _mergeIntoExisting(existing, visible, const {}, meta, target);
        break;

      case 'remove_songs':
        final cloudId = _nonEmptyStr(op['cloudId']) ?? '';
        final existing = _findExisting(target, cloudId, _nonEmptyStr(op['id']));
        if (existing == null) break;
        final tombstones = ((op['paths'] as List?) ?? const [])
            .whereType<String>()
            .toSet();
        if (tombstones.isEmpty) break;
        final afterFilter = existing.songs
            .where((s) => !tombstones.contains(s.path))
            .length;
        removed += existing.songs.length - afterFilter;
        _mergeIntoExisting(
          existing,
          const [],
          tombstones,
          _hasCloudId(existing)
              ? const _MetaPatch()
              : _MetaPatch(cloudId: cloudId),
          target,
        );
        break;

      case 'update_playlist_meta':
        final cloudId = _nonEmptyStr(op['cloudId']) ?? '';
        final existing = _findExisting(target, cloudId, _nonEmptyStr(op['id']));
        if (existing == null) break;
        final meta = _applyRenameLww(
          _MetaPatch(
            cloudId: _hasCloudId(existing) ? null : cloudId,
            sourcePluginId: _nonEmptyStr(op['sourcePluginId']),
            sourceUrl: _nonEmptyStr(op['sourceUrl']),
          ),
          existing,
          _nonEmptyStr(op['name']),
          (op['renamedAt'] as num?)?.toInt(),
        );
        _mergeIntoExisting(existing, const [], const {}, meta, target);
        break;
    }
  }

  return SyncOpsOutcome(
    createdPlaylists: created,
    mergedPlaylists: merged,
    addedSongs: added,
    removedSongs: removed,
  );
}
