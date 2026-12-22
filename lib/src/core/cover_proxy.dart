import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart';

class CoverProxy {
  CoverProxy();

  static const _proxyDomains = <String>[
    'hdslb.com',
    'bilivideo.com',
    'y.gtimg.cn',
    'qpic.cn',
    'sycdn.kuwo.cn',
    'img3.kuwo.cn',
    'img4.kuwo.cn',
    'kwimg',
    'kwcdn.kuwo.cn',
    'music.126.net',
    '163.com',
    'musicapp.migu.cn',
    'migu.cn',
  ];

  static const _maxEntries = 48;
  static const _maxTotalBytes = 24 * 1024 * 1024;
  final Map<String, Uint8List> _cache = {};
  int _totalBytes = 0;

  final Map<String, DateTime> _failed = {};

  static const retryAfter = Duration(seconds: 20);

  bool needsProxy(String url) {
    if (url.isEmpty) return false;
    if (url.startsWith('data:')) return false;
    if (url.startsWith('http://')) return true;
    return _proxyDomains.any(url.contains);
  }

  Uint8List? cached(String url) {
    final hit = _cache.remove(url);
    if (hit == null) return null;
    _cache[url] = hit;
    return hit;
  }

  bool hasFailed(String url) {
    final t = _failed[url];
    if (t == null) return false;
    if (DateTime.now().difference(t) < retryAfter) return true;
    // 过期条目顺手清掉，避免长会话里失败 URL 无限累积
    _failed.remove(url);
    return false;
  }

  Future<Uint8List?> fetch(String url) async {
    if (url.isEmpty) return null;
    final hit = cached(url);
    if (hit != null) return hit;
    if (hasFailed(url)) return null;

    try {
      final dataUrl = await proxyImage(url: url);
      final bytes = _decodeDataUrl(dataUrl);
      if (bytes == null) {
        _failed[url] = DateTime.now();
        return null;
      }
      final old = _cache.remove(url);
      if (old != null) _totalBytes -= old.length;
      _cache[url] = bytes;
      _totalBytes += bytes.length;
      _evict();
      _failed.remove(url);
      return bytes;
    } catch (_) {
      _failed[url] = DateTime.now();
      return null;
    }
  }

  void _evict() {
    while (_cache.isNotEmpty &&
        (_cache.length > _maxEntries || _totalBytes > _maxTotalBytes)) {
      final oldest = _cache.keys.first;
      _totalBytes -= _cache.remove(oldest)!.length;
    }
  }

  Uint8List? _decodeDataUrl(String dataUrl) {
    final idx = dataUrl.indexOf(',');
    if (idx < 0 || !dataUrl.startsWith('data:')) return null;
    try {
      return base64Decode(dataUrl.substring(idx + 1));
    } catch (_) {
      return null;
    }
  }

  void clear() {
    _cache.clear();
    _totalBytes = 0;
    _failed.clear();
  }
}

final coverProxyProvider = Provider<CoverProxy>((ref) => CoverProxy());
