import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'application_logger.dart';

/// 网络封面 URL → 系统图片缓存文件路径的持久映射（P3）。
///
/// 网络封面实际文件由 `safeImageCacheManager` 落在磁盘；这里只记映射，
/// 让下次冷启动首帧可直接 `Image.file`，跳过 CachedNetworkImage 的异步
/// 查文件/解码链路。路径失效由调用方 errorBuilder 删除映射并回退重拉。
class NetworkCoverStore {
  NetworkCoverStore._();

  static final NetworkCoverStore instance = NetworkCoverStore._();
  static const String _prefsKey = 'networkCoverPathMapV1';
  static const int _maxEntries = 1200;

  final Map<String, String> _map = <String, String>{};
  bool _loaded = false;
  Future<void>? _loading;
  bool _dirty = false;
  bool _saving = false;

  bool get isLoaded => _loaded;

  Future<void> warmUp() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key.toString();
            final value = entry.value;
            if (key.isNotEmpty && value is String && value.isNotEmpty) {
              _map[key] = value;
            }
          }
        }
      }
    } catch (e) {
      AppLog.debug('cover', '网络封面路径映射读取失败: $e');
    }
    _loaded = true;
  }

  /// 同步查表（仅当 [warmUp] 已完成）：无记录返回 null。
  String? lookupSync(String url) {
    if (!_loaded || url.isEmpty) return null;
    return _map[url];
  }

  void record(String url, String path) {
    if (url.isEmpty || path.isEmpty) return;
    _map.remove(url);
    _map[url] = path;
    if (_map.length > _maxEntries) {
      final overflow = _map.length - _maxEntries;
      final keys = _map.keys.take(overflow).toList(growable: false);
      for (final key in keys) {
        _map.remove(key);
      }
    }
    _dirty = true;
    _scheduleSave();
  }

  void remove(String url) {
    if (_map.remove(url) != null) {
      _dirty = true;
      _scheduleSave();
    }
  }

  /// 清空全部映射（清理网络图片缓存后同步清理，避免命中已删除文件）。
  Future<void> clear() async {
    _map.clear();
    _dirty = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (e) {
      AppLog.debug('cover', '清理网络封面路径映射失败: $e');
    }
  }

  void _scheduleSave() {
    if (_saving) return;
    _saving = true;
    unawaited(
      guardFuture(_persist(), tag: 'lib/src/core/network_cover_store.dart:100'),
    );
  }

  Future<void> _persist() async {
    try {
      while (_dirty) {
        _dirty = false;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsKey, jsonEncode(_map));
      }
    } catch (e) {
      AppLog.debug('cover', '网络封面路径映射写入失败: $e');
    } finally {
      _saving = false;
      if (_dirty) _scheduleSave();
    }
  }

  @visibleForTesting
  void debugReset() {
    _map.clear();
    _loaded = false;
    _loading = null;
    _dirty = false;
    _saving = false;
  }
}
