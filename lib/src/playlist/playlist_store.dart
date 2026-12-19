import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../plugin/plugin_backup_import.dart';
import '../i18n/i18n.dart';

class ImportedPlaylist {
  final String id;
  final String name;
  final List<ImportedSong> songs;
  final int importedAt;
  final String? cloudId;
  final bool isCloud;
  final String? sourcePluginId;
  final String? sourceUrl;
  final Map<String, dynamic>? sourceRaw;
  /// 最近一次本地改名时间戳（毫秒）：改名 LWW 依据，0 表示从未改名
  final int renamedAt;

  ImportedPlaylist({
    required this.id,
    required this.name,
    required this.songs,
    required this.importedAt,
    this.cloudId,
    this.isCloud = false,
    this.sourcePluginId,
    this.sourceUrl,
    this.sourceRaw,
    this.renamedAt = 0,
  });

  bool get hasSource =>
      (sourcePluginId ?? '').isNotEmpty ||
      (sourceUrl ?? '').isNotEmpty ||
      (sourceRaw ?? const {}).isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'songs': songs.map((s) => s.toJson()).toList(),
    'importedAt': importedAt,
    if (cloudId != null) 'cloudId': cloudId,
    if (isCloud) 'isCloud': true,
    if (sourcePluginId != null) 'sourcePluginId': sourcePluginId,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (sourceRaw != null) 'sourceRaw': sourceRaw,
    if (renamedAt > 0) 'renamedAt': renamedAt,
  };

  factory ImportedPlaylist.fromJson(Map<String, dynamic> j) => ImportedPlaylist(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? tr('未命名歌单'),
    songs: (j['songs'] as List? ?? [])
        .whereType<Map>()
        .map((e) => ImportedSong.fromJson(e.cast<String, dynamic>()))
        .toList(),
    importedAt: (j['importedAt'] as num?)?.toInt() ?? 0,
    cloudId: j['cloudId'] as String?,
    isCloud: j['isCloud'] == true,
    sourcePluginId: j['sourcePluginId'] as String?,
    sourceUrl: j['sourceUrl'] as String?,
    sourceRaw: j['sourceRaw'] is Map
        ? (j['sourceRaw'] as Map).cast<String, dynamic>()
        : null,
    renamedAt: (j['renamedAt'] as num?)?.toInt() ?? 0,
  );

  ImportedPlaylist copyWith({
    String? id,
    String? name,
    List<ImportedSong>? songs,
    String? cloudId,
    bool? isCloud,
    String? sourcePluginId,
    String? sourceUrl,
    Map<String, dynamic>? sourceRaw,
    int? renamedAt,
  }) => ImportedPlaylist(
    id: id ?? this.id,
    name: name ?? this.name,
    songs: songs ?? this.songs,
    importedAt: importedAt,
    cloudId: cloudId ?? this.cloudId,
    isCloud: isCloud ?? this.isCloud,
    sourcePluginId: sourcePluginId ?? this.sourcePluginId,
    sourceUrl: sourceUrl ?? this.sourceUrl,
    sourceRaw: sourceRaw ?? this.sourceRaw,
    renamedAt: renamedAt ?? this.renamedAt,
  );
}

class PlaylistStore {
  static const _key = 'xianyu_imported_playlists_v1';

  // 串行化所有「读改写」型操作：多个入口（重扫对账、备份导入、拖拽排序、
  // 新建歌单等）并发执行时，后写者会用旧的 loadAll 结果覆盖前者的新增，
  // 造成歌单或歌曲丢失
  Future<void> _queue = Future.value();

  Future<T> _runSerialized<T>(Future<T> Function() task) {
    final result = _queue.then((_) => task());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  static String newId(Set<String> usedIds) {
    final base = DateTime.now().microsecondsSinceEpoch.toString();
    var id = base;
    var suffix = 1;
    while (usedIds.contains(id)) {
      id = '$base-${suffix++}';
    }
    usedIds.add(id);
    return id;
  }

  Future<List<ImportedPlaylist>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      final playlists = list
          .whereType<Map>()
          .map((e) => ImportedPlaylist.fromJson(e.cast<String, dynamic>()))
          .toList();
      final usedIds = <String>{};
      var repaired = false;
      final normalized = playlists.map((playlist) {
        if (playlist.id.isNotEmpty && usedIds.add(playlist.id)) return playlist;
        repaired = true;
        return playlist.copyWith(id: newId(usedIds));
      }).toList();
      if (repaired) await saveAll(normalized);
      return normalized;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveAll(List<ImportedPlaylist> playlists) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(playlists.map((p) => p.toJson()).toList()),
    );
  }

  Future<List<ImportedPlaylist>> addPlaylists(
    List<PluginBackupPlaylist> playlists,
  ) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = [...all];
      final usedIds = all.map((playlist) => playlist.id).toSet();
      for (final pl in playlists) {
        if (pl.songs.isEmpty) continue;
        final existingIndex = result.indexWhere((p) => p.name == pl.name);
        if (existingIndex >= 0) {
          final existing = result[existingIndex];
          final merged = <String, ImportedSong>{};
          for (final s in existing.songs) {
            merged[s.path] = s;
          }
          for (final s in pl.songs) {
            // 新入库歌曲补添加时间（源自带时间则保留）；同 path 重新导入
            // 时覆盖旧条目，添加时间随之刷新
            merged[s.path] = s.copyWith(addedAt: s.addedAt ?? DateTime.now());
          }
          // 改名 LWW：云端改名时间戳不小于本地才采纳（按 name 匹配时名称本就
          // 相同，实际效果是把云端 renamedAt 写回本地账本；旧端快照缺省 0
          // 不会清掉本地已打点的改名记录）
          final adoptRename = pl.renamedAt >= existing.renamedAt;
          result[existingIndex] = existing.copyWith(
            name: adoptRename ? pl.name : null,
            songs: merged.values.toList(),
            cloudId: existing.cloudId ?? pl.cloudId,
            isCloud: existing.isCloud || pl.isCloud,
            sourcePluginId: existing.sourcePluginId ?? pl.sourcePluginId,
            sourceUrl: existing.sourceUrl ?? pl.sourceUrl,
            sourceRaw: existing.sourceRaw ?? pl.sourceRaw,
            renamedAt: adoptRename ? pl.renamedAt : null,
          );
        } else {
          result.add(
            ImportedPlaylist(
              id: newId(usedIds),
              name: pl.name,
              songs: pl.songs
                  .map((s) => s.copyWith(addedAt: s.addedAt ?? DateTime.now()))
                  .toList(),
              importedAt: DateTime.now().millisecondsSinceEpoch,
              cloudId: pl.cloudId,
              isCloud: pl.isCloud,
              sourcePluginId: pl.sourcePluginId,
              sourceUrl: pl.sourceUrl,
              sourceRaw: pl.sourceRaw,
              renamedAt: pl.renamedAt,
            ),
          );
        }
      }
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> removePlaylist(String id) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = all.where((p) => p.id != id).toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> setCloudId(String id, String? cloudId) {
    return _runSerialized(() async {
      final all = await loadAll();
      final next = cloudId == null || cloudId.isEmpty ? null : cloudId;
      final result = all
          .map(
            (p) => p.id == id && p.cloudId != next
                ? ImportedPlaylist(
                    id: p.id,
                    name: p.name,
                    songs: p.songs,
                    importedAt: p.importedAt,
                    cloudId: next,
                    isCloud: p.isCloud,
                    sourcePluginId: p.sourcePluginId,
                    sourceUrl: p.sourceUrl,
                    sourceRaw: p.sourceRaw,
                  )
                : p,
          )
          .toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> createPlaylist(String name) {
    return _runSerialized(() async {
      final all = await loadAll();
      final usedIds = all.map((playlist) => playlist.id).toSet();
      final result = [
        ...all,
        ImportedPlaylist(
          id: newId(usedIds),
          name: name,
          songs: const [],
          importedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ];
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> renamePlaylist(String id, String name) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = all.map((p) {
        // 名称未实际变更不打点，避免空改把本地改名时间戳刷新反向覆盖他端
        if (p.id != id || p.name == name) return p;
        return p.copyWith(
          name: name,
          renamedAt: DateTime.now().millisecondsSinceEpoch,
        );
      }).toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> addSongsTo(
    String id,
    List<ImportedSong> songs,
  ) {
    return _runSerialized(() async {
      if (songs.isEmpty) {
        return await loadAll();
      }
      final all = await loadAll();
      final result = all.map((p) {
        if (p.id != id) return p;
        final merged = <String, ImportedSong>{};
        for (final s in p.songs) {
          merged[s.path] = s;
        }
        for (final s in songs) {
          // 新添加的歌曲补添加时间；同 path 重新添加时刷新为最新时间
          merged[s.path] = s.copyWith(addedAt: s.addedAt ?? DateTime.now());
        }
        return p.copyWith(songs: merged.values.toList());
      }).toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> removeSong(String id, String path) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = all.map((p) {
        if (p.id != id) return p;
        return p.copyWith(songs: p.songs.where((s) => s.path != path).toList());
      }).toList();
      await saveAll(result);
      return result;
    });
  }

  /// 整表替换单歌单（重扫对账/失效条目转在线专用）：不合并不去重，
  /// 直接以给定歌单覆盖同 id 条目
  Future<List<ImportedPlaylist>> updatePlaylist(
    ImportedPlaylist updated,
  ) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = [for (final p in all) p.id == updated.id ? updated : p];
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> reorderSongs(
    String id,
    List<String> orderedPaths,
  ) {
    return _runSerialized(() async {
      final all = await loadAll();
      final pathSet = orderedPaths.toSet();
      final result = all.map((p) {
        if (p.id != id) return p;
        final byPath = {for (final s in p.songs) s.path: s};
        final next = <ImportedSong>[
          for (final path in orderedPaths)
            if (byPath.containsKey(path)) byPath[path]!,
          for (final s in p.songs)
            if (!pathSet.contains(s.path)) s,
        ];
        return p.copyWith(songs: next);
      }).toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> setSource(
    String id, {
    required String sourcePluginId,
    String? sourceUrl,
    Map<String, dynamic>? sourceRaw,
  }) {
    return _runSerialized(() async {
      final all = await loadAll();
      final result = all.map((p) {
        if (p.id != id) return p;
        return ImportedPlaylist(
          id: p.id,
          name: p.name,
          songs: p.songs,
          importedAt: p.importedAt,
          cloudId: p.cloudId,
          isCloud: p.isCloud,
          sourcePluginId: sourcePluginId,
          sourceUrl: sourceUrl,
          sourceRaw: sourceRaw,
        );
      }).toList();
      await saveAll(result);
      return result;
    });
  }

  Future<List<ImportedPlaylist>> applySourceSync(
    String id, {
    required List<ImportedSong> sourceSongs,
    required bool fullSync,
  }) {
    return _runSerialized(() async {
      final all = await loadAll();
      final index = all.indexWhere((p) => p.id == id);
      if (index < 0) return all;
      final p = all[index];
      final localKeys = p.songs.map((s) => s.path).toSet();
      final additions = sourceSongs
          .where((s) => !localKeys.contains(s.path))
          .toList();
      var nextSongs = [...p.songs, ...additions];
      if (fullSync) {
        final sourceKeys = sourceSongs.map((s) => s.path).toSet();
        nextSongs = p.songs
            .where((s) => s.addedInApp || sourceKeys.contains(s.path))
            .toList();
        final keptKeys = nextSongs.map((s) => s.path).toSet();
        nextSongs = [
          ...nextSongs,
          ...sourceSongs.where((s) => !keptKeys.contains(s.path)),
        ];
      }
      if (nextSongs.length == p.songs.length &&
          nextSongs.every((s) => localKeys.contains(s.path))) {
        return all;
      }
      final result = [...all];
      result[index] = p.copyWith(songs: nextSongs);
      await saveAll(result);
      return result;
    });
  }

  Future<void> clearAll() {
    return _runSerialized(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    });
  }
}
