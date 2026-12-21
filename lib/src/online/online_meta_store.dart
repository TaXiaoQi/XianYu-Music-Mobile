import '../core/json_safe.dart';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/player_provider.dart';

class OnlineMetaStore {
  static const _key = 'xianyu_recent_online_meta_v1';
  static const maxEntries = 500;

  Map<String, Map<String, dynamic>> _cache = {};
  bool _loaded = false;

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = (jsonMap(jsonDecode(raw)) ?? const <String, dynamic>{});
        _cache = map.map(
          (k, v) => MapEntry(
            jsonString(k),
            (jsonMap(v) ?? const <String, dynamic>{}),
          ),
        );
      } catch (_) {
        _cache = {};
      }
    }
    _loaded = true;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_cache));
  }

  Future<QueueItem?> get(String path) async {
    final map = await getAll([path]);
    return map[path];
  }

  Future<Map<String, QueueItem>> getAll(Iterable<String> paths) async {
    await _ensureLoaded();
    final out = <String, QueueItem>{};
    for (final path in paths) {
      final meta = _cache[path];
      if (meta == null) continue;
      out[path] = QueueItem(
        path: jsonNullableString(meta['path']) ?? path,
        title: jsonString(meta['title']),
        artist: jsonString(meta['artist']),
        album: jsonString(meta['album']),
        durationMs: (jsonInt(meta['durationMs'])),
        coverUrl: jsonNullableString(meta['coverUrl']),
        coverPath: jsonNullableString(meta['coverPath']),
        source: jsonNullableString(meta['source']),
        onlineSongJson: jsonNullableString(meta['onlineSongJson']),
        onlineQuality: jsonNullableString(meta['onlineQuality']),
        onlineInfoJson: jsonNullableString(meta['onlineInfoJson']),
        cloudInfoJson: jsonNullableString(meta['cloudInfoJson']),
      );
    }
    return out;
  }

  Future<void> put(QueueItem item) async {
    await _ensureLoaded();
    _cache[item.path] = {
      'path': item.path,
      'title': item.title,
      'artist': item.artist,
      'album': item.album,
      'durationMs': item.durationMs,
      'coverUrl': item.coverUrl,
      'coverPath': item.coverPath,
      'source': item.source,
      'onlineSongJson': item.onlineSongJson,
      'onlineQuality': item.onlineQuality,
      'onlineInfoJson': item.onlineInfoJson,
      // 网盘上下文：最近播放恢复后可回放（QueueItem.isCloud 依赖它）
      'cloudInfoJson': item.cloudInfoJson,
      '_updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    while (_cache.length > maxEntries) {
      String? oldestKey;
      int oldest = DateTime.now().millisecondsSinceEpoch + 1;
      for (final e in _cache.entries) {
        final t = (jsonInt(e.value['_updatedAt']));
        if (t < oldest) {
          oldest = t;
          oldestKey = e.key;
        }
      }
      if (oldestKey == null) break;
      _cache.remove(oldestKey);
    }
    await _save();
  }

  Future<void> remove(List<String> paths) async {
    if (paths.isEmpty) return;
    await _ensureLoaded();
    final changed = paths.any(_cache.containsKey);
    if (!changed) return;
    for (final p in paths) {
      _cache.remove(p);
    }
    await _save();
  }

  Future<void> clear() async {
    await _ensureLoaded();
    if (_cache.isEmpty) return;
    _cache = {};
    await _save();
  }
}

final onlineMetaStoreProvider = Provider<OnlineMetaStore>(
  (ref) => OnlineMetaStore(),
);
