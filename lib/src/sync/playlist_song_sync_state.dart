import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

abstract final class PlaylistSongSyncState {
  static const _cloudKeepKey = 'playlist_song_cloud_keep';
  static const _localOnlyKey = 'playlist_song_local_only';
  static const _pendingDeletedKey = 'playlist_song_pending_deleted';
  static const _downloadSkipKey = 'playlist_download_skip';

  /// 读取 JSON map。必须返回可变副本：调用方（clearTombstones/add* 等）
  /// 会原地 remove/赋值。const {} 会让 Dart ImmutableMap 的 remove 抛
  /// "Cannot modify unmodifiable map"（键不存在也抛），歌单下载因此全挂。
  static Future<Map<String, dynamic>> _readMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return {};
    try {
      final v = jsonDecode(raw);
      return v is Map ? Map<String, dynamic>.from(v) : {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeMap(String key, Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    if (map.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(map));
    }
  }

  // ==================== 仅删本地墓碑 ====================

  static Future<Map<String, String>> cloudKeepSongs(String cloudId) async {
    if (cloudId.isEmpty) return const {};
    final bucket = (await _readMap(_cloudKeepKey))[cloudId];
    if (bucket is! Map) return const {};
    return bucket.cast<String, dynamic>().map(
      (k, v) => MapEntry(k, v is String ? v : jsonEncode(v)),
    );
  }

  /// 批量读取全部 cloudId 的仅删本地墓碑（v2 下载 ops 应用前预载，
  /// 避免逐歌查询反复 jsonDecode）。
  static Future<Map<String, Map<String, String>>> allCloudKeepSongs() async {
    final map = await _readMap(_cloudKeepKey);
    return map.map(
      (cloudId, bucket) => MapEntry(
        cloudId,
        bucket is Map
            ? bucket.cast<String, dynamic>().map(
                (k, v) => MapEntry(k, v is String ? v : jsonEncode(v)),
              )
            : const <String, String>{},
      ),
    );
  }

  /// 批量读取全部 cloudId 的待上报删除墓碑。
  static Future<Map<String, Set<String>>> allPendingDeletedSongs() async {
    final map = await _readMap(_pendingDeletedKey);
    return map.map(
      (cloudId, list) => MapEntry(
        cloudId,
        list is List ? list.whereType<String>().toSet() : const <String>{},
      ),
    );
  }

  static Future<void> addCloudKeepSongs(
    String cloudId,
    Map<String, String> payloadByPath,
  ) async {
    if (cloudId.isEmpty || payloadByPath.isEmpty) return;
    final map = await _readMap(_cloudKeepKey);
    final bucket =
        ((map[cloudId] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{})
          ..addAll(payloadByPath);
    map[cloudId] = bucket;
    await _writeMap(_cloudKeepKey, map);
  }

  static Future<void> pruneCloudKeepSongs(
    String cloudId,
    Set<String> localPaths,
  ) async {
    if (cloudId.isEmpty) return;
    final map = await _readMap(_cloudKeepKey);
    final bucket = (map[cloudId] as Map?)?.cast<String, dynamic>();
    if (bucket == null || bucket.isEmpty) return;
    bucket.removeWhere((p, _) => localPaths.contains(p));
    if (bucket.isEmpty) {
      map.remove(cloudId);
    } else {
      map[cloudId] = bucket;
    }
    await _writeMap(_cloudKeepKey, map);
  }

  // ==================== 仅保留本地墓碑 ====================

  static Future<Set<String>> localOnlySongs(String cloudId) async {
    if (cloudId.isEmpty) return const {};
    final list = (await _readMap(_localOnlyKey))[cloudId];
    if (list is! List) return const {};
    return list.whereType<String>().toSet();
  }

  static Future<void> addLocalOnlySongs(
    String cloudId,
    Iterable<String> paths,
  ) async {
    if (cloudId.isEmpty) return;
    final set = await localOnlySongs(cloudId);
    final before = set.length;
    set.addAll(paths.where((p) => p.isNotEmpty));
    if (set.length == before) return;
    final map = await _readMap(_localOnlyKey);
    map[cloudId] = set.toList();
    await _writeMap(_localOnlyKey, map);
  }

  static Future<void> pruneLocalOnlySongs(
    String cloudId,
    Set<String> localPaths,
  ) async {
    if (cloudId.isEmpty) return;
    final list = (await _readMap(_localOnlyKey))[cloudId];
    if (list is! List) return;
    final next = list.whereType<String>().where(localPaths.contains).toList();
    final map = await _readMap(_localOnlyKey);
    if (next.isEmpty) {
      map.remove(cloudId);
    } else {
      map[cloudId] = next;
    }
    await _writeMap(_localOnlyKey, map);
  }

  // ==================== 待上报删除墓碑 ====================

  static Future<Set<String>> pendingDeletedSongs(String cloudId) async {
    if (cloudId.isEmpty) return const {};
    final list = (await _readMap(_pendingDeletedKey))[cloudId];
    if (list is! List) return const {};
    return list.whereType<String>().toSet();
  }

  static Future<void> addPendingDeletedSongs(
    String cloudId,
    Iterable<String> paths,
  ) async {
    if (cloudId.isEmpty) return;
    final set = await pendingDeletedSongs(cloudId);
    final before = set.length;
    set.addAll(paths.where((p) => p.isNotEmpty));
    if (set.length == before) return;
    final map = await _readMap(_pendingDeletedKey);
    map[cloudId] = set.toList();
    await _writeMap(_pendingDeletedKey, map);
  }

  static Future<void> prunePendingDeletedSongs(
    String cloudId,
    Iterable<String> paths,
  ) async {
    if (cloudId.isEmpty) return;
    final list = (await _readMap(_pendingDeletedKey))[cloudId];
    if (list is! List) return;
    final remove = paths.toSet();
    final next = list
        .whereType<String>()
        .where((p) => !remove.contains(p))
        .toList();
    final map = await _readMap(_pendingDeletedKey);
    if (next.isEmpty) {
      map.remove(cloudId);
    } else {
      map[cloudId] = next;
    }
    await _writeMap(_pendingDeletedKey, map);
  }

  // ==================== 整单清理 ====================

  static Future<void> clearTombstones(String cloudId) async {
    if (cloudId.isEmpty) return;
    for (final key in [_cloudKeepKey, _localOnlyKey, _pendingDeletedKey]) {
      final map = await _readMap(key);
      if (map.remove(cloudId) != null) {
        await _writeMap(key, map);
      }
    }
  }

  // ==================== 歌单下载跳过（"仅删本地"防回拉） ====================
  // "删除本地（云端保留）"后，云端快照仍在；若无跳过记录，下次下载 diff 会因
  // 本地无匹配而 create_playlist 把歌单拉回来，用户感知为删除无效。

  static Future<Set<String>> downloadSkipPlaylistIds() async {
    final list = (await _readMap(_downloadSkipKey))['ids'];
    if (list is! List) return const {};
    return list.whereType<String>().toSet();
  }

  static Future<void> addDownloadSkipPlaylistIds(Iterable<String> ids) async {
    final set = await downloadSkipPlaylistIds();
    final next = {...set, ...ids.where((p) => p.isNotEmpty)};
    if (next.length == set.length) return;
    await _writeMap(_downloadSkipKey, {'ids': next.toList()});
  }

  static Future<void> removeDownloadSkipPlaylistIds(
    Iterable<String> ids,
  ) async {
    final remove = ids.toSet();
    if (remove.isEmpty) return;
    final set = await downloadSkipPlaylistIds();
    final next = set.where((p) => !remove.contains(p)).toSet();
    if (next.length == set.length) return;
    await _writeMap(_downloadSkipKey, {'ids': next.toList()});
  }
}
