import 'dart:async';
import 'dart:collection';

import '../core/app_http.dart' show appRequest;
import '../core/application_logger.dart';
import 'media_url.dart';
import '../core/network_policy.dart';

const List<String> kQualityLadder = [
  'mgg',
  '128k',
  '192k',
  '320k',
  'flac',
  'flac24bit',
  'hires',
  'vinyl',
  'dolby',
  'dts',
  'atmos',
  'atmos_plus',
  'atmos_pro',
  'master',
];

const int _losslessStart = 4;

const Duration kProbeFailCooldown = Duration(milliseconds: 3000);

final RegExp _rateLimitPattern = RegExp(
  r'请求过于频繁|访问过于频繁|频率限制|请求太频繁|rate.?limit|too many requests|频繁|frequent',
  caseSensitive: false,
);

int _rankOf(String q, List<String> ladder) {
  final i = ladder.indexOf(q);
  return i < 0 ? -1 : i;
}

bool isLosslessQuality(String q) =>
    _rankOf(q, kQualityLadder) >= _losslessStart;

const Set<String> _lossyHints = {
  '.mp3',
  '.m4a',
  '.aac',
  '.ogg',
  '.wma',
  '.wmv',
  '.opus',
  '.webm',
};

bool isDegradedLossless(String quality, String url) {
  if (!isLosslessQuality(quality)) return false;
  final u = url.toLowerCase().split('?').first;
  return _lossyHints.any(u.contains);
}

bool isViperEncodedStream(String url) {
  final u = url.toLowerCase().split('?').first;
  return u.contains('quviper_atmos_') || u.contains('quviper_clear_');
}

String resolveActualQuality(String quality, String url) {
  if (!isDegradedLossless(quality, url)) return quality;
  final idx = _rankOf(quality, kQualityLadder);
  if (idx <= 0) return quality;
  for (var i = idx - 1; i >= 0; i--) {
    if (!isLosslessQuality(kQualityLadder[i])) return kQualityLadder[i];
  }
  return quality;
}

class QualityProbeResult {
  const QualityProbeResult({
    required this.url,
    required this.quality,
    this.requested,
    this.headers,
    this.ekey,
    this.cek,
  });
  final String url;
  final String quality;
  final Map<String, String>? headers;

  final String? requested;

  final String? ekey;

  final String? cek;
}

class QualitySizeInfo {
  const QualitySizeInfo({required this.url, required this.bytes});
  final String url;
  final int bytes;
}

class SongQualityProbe {
  SongQualityProbe({
    required Future<ResolvedMediaUrl?> Function(String quality) resolveQuality,
    this.maxConcurrency = 3,
  }) : _resolveQuality = resolveQuality;

  Future<ResolvedMediaUrl?> Function(String quality) _resolveQuality;
  Future<ResolvedMediaUrl?> Function(String quality) get resolveQuality =>
      _resolveQuality;
  final int maxConcurrency;

  final Map<String, Future<QualityProbeResult?>> _perQuality = {};

  /// 档位级失败冷却：失败结果不永久缓存，冷却后允许重试
  /// （冷启动解析超时等瞬时失败不应把整首歌钉死在低音质档）
  final Map<String, DateTime> _failCooldownUntil = {};
  final List<QualityProbeResult> _done = [];

  String? lastFailureReason;
  List<String> _trustedDeclared = const [];
  final ListQueue<Future<void> Function()> _queue = ListQueue();
  int _active = 0;
  bool _disposed = false;
  DateTime? _cooldownUntil;
  bool _rateLimited = false;
  bool _seeded = false;

  /// 最近活跃时刻（probe/seed 触碰）：注册表 TTL 清理依据——非在途且
  /// 超时未用的探针废弃（桌面端 prune 同款）
  DateTime _lastActivity = DateTime.now();

  DateTime get lastActivityAt => _lastActivity;

  void _touch() => _lastActivity = DateTime.now();

  void attachResolver(
    Future<ResolvedMediaUrl?> Function(String quality) resolve,
  ) {
    _resolveQuality = resolve;
  }

  void markFailed() {
    if (_done.isNotEmpty || _rateLimited) return;
    _cooldownUntil = DateTime.now().add(kProbeFailCooldown);
  }

  bool get failedRecently {
    final t = _cooldownUntil;
    return t != null && DateTime.now().isBefore(t);
  }

  bool get rateLimited => _rateLimited;

  bool get seeded => _seeded;

  void seed(
    String quality,
    String url, {
    Map<String, String>? headers,
    String? ekey,
    String? cek,
  }) {
    if (_seeded || _done.isNotEmpty || _rateLimited || url.isEmpty) return;
    _seeded = true;
    _touch();
    final result = QualityProbeResult(
      url: url,
      quality: quality,
      requested: quality,
      headers: headers,
      ekey: ekey,
      cek: cek,
    );
    _done.add(result);
    _perQuality[quality] = Future.value(result);
  }

  void trustDeclared(List<String> declared) {
    final listed = kQualityLadder.reversed.where(declared.contains).toList();
    if (listed.isEmpty) return;
    _trustedDeclared = listed;
  }

  bool get probing => _disposed ? false : _active > 0 || _queue.isNotEmpty;

  /// 直链存活预检缓存（url → 可播）；进程内复用，容量超限整体清空
  static final Map<String, bool> _urlHealth = <String, bool>{};

  /// 直链存活预检：Range GET 验证状态码与内容类型。
  /// 插件返回失效直链（404/HTML 错误页，如 haitangw 下线接口）时立即判
  /// 无效并降级下一品质，避免交给播放器白等 10s 起播超时。
  static Future<bool> _checkUrlAlive(
    String url,
    Map<String, String>? headers,
  ) async {
    final cached = _urlHealth[url];
    if (cached != null) return cached;
    if (_urlHealth.length > 500) _urlHealth.clear();
    try {
      final h = <String, String>{};
      headers?.forEach((k, v) {
        final lower = k.toLowerCase();
        if (lower == 'range' || lower == 'host' || lower == 'content-length') {
          return;
        }
        h[k] = v;
      });
      h['Range'] = 'bytes=0-1';
      final res = await appRequest(
        'GET',
        Uri.parse(url),
        headers: h,
      ).timeout(NetworkPolicy.probeResponseTimeout);
      final status = res.statusCode;
      final type = res.headers.contentType?.toString() ?? '';
      try {
        await res.drain<void>().timeout(NetworkPolicy.probeReadTimeout);
      } catch (e) {
        AppLog.debug('app', 'online_quality_probe 忽略异常: $e');
      }
      final ok = status < 400 && !type.contains('text/html');
      if (!ok) {
        AppLog.warn('quality', '直链预检不可播 status=$status type=$type url=$url');
      }
      _urlHealth[url] = ok;
      return ok;
    } catch (_) {
      // 连接失败/超时按不可播处理：该直链在播放器侧同样会超时
      _urlHealth[url] = false;
      return false;
    }
  }

  Future<QualityProbeResult?> probe(String quality) {
    final existing = _perQuality[quality];
    if (existing != null) return existing;
    if (_disposed) return Future.value(null);
    if (failedRecently || _rateLimited) return Future.value(null);
    final failAt = _failCooldownUntil[quality];
    if (failAt != null) {
      if (DateTime.now().isBefore(failAt)) return Future.value(null);
      _failCooldownUntil.remove(quality);
    }
    _touch();

    final future = _runInSlot(() async {
      if (_disposed) return null;
      if (failedRecently || _rateLimited) return null;
      final ResolvedMediaUrl? res;
      try {
        res = await _resolveQuality(quality);
      } catch (e) {
        lastFailureReason = '$quality: ${e.toString()}';
        if (_rateLimitPattern.hasMatch(e.toString())) {
          _rateLimited = true;
          _queue.clear();
          _cooldownUntil = DateTime.now().add(kProbeFailCooldown);
        }
        return null;
      }
      // 中止语义（桌面端 abort 同款）：探针已被废弃（切歌中止/TTL 清理）
      // 时，在途插件请求完成后的结果一律丢弃，不污染已废弃实例
      if (_disposed) return null;
      if (res == null || res.url.isEmpty) {
        lastFailureReason ??= '$quality: 无结果';
        return null;
      }
      if (res.url.startsWith('http') &&
          !await _checkUrlAlive(res.url, res.headers)) {
        lastFailureReason = '$quality: 直链预检不可播';
        return null;
      }
      if (_disposed) return null;
      final actual = resolveActualQuality(res.quality ?? quality, res.url);
      _done.add(
        QualityProbeResult(
          url: res.url,
          quality: actual,
          requested: quality,
          headers: res.headers,
          ekey: res.ekey,
          cek: res.cek,
        ),
      );
      _dedupeSameUrl();
      return QualityProbeResult(
        url: res.url,
        quality: actual,
        requested: quality,
        headers: res.headers,
        ekey: res.ekey,
        cek: res.cek,
      );
    });
    final wrapped = future.then((res) {
      if (res == null && !_disposed) {
        // 失败只冷却不钉死：移除缓存条目，冷却期后可重试
        _perQuality.remove(quality);
        _failCooldownUntil[quality] = DateTime.now().add(kProbeFailCooldown);
      }
      return res;
    });
    _perQuality[quality] = wrapped;
    return wrapped;
  }

  int _rankOrMax(String q) {
    final r = _rankOf(q, kQualityLadder);
    return r < 0 ? 1 << 30 : r;
  }

  void _dedupeSameUrl() {
    final byUrl = <String, List<int>>{};
    for (var i = 0; i < _done.length; i++) {
      byUrl.putIfAbsent(_done[i].url, () => []).add(i);
    }
    for (final indices in byUrl.values) {
      if (indices.length < 2) continue;
      var bestIdx = indices.first;
      var bestRank = _rankOrMax(_done[bestIdx].quality);
      for (final i in indices.skip(1)) {
        final r = _rankOrMax(_done[i].quality);
        if (r < bestRank) {
          bestRank = r;
          bestIdx = i;
        }
      }
      for (final i in indices) {
        if (i == bestIdx) continue;
        if (_done[i].quality != _done[bestIdx].quality) {
          _done[i] = QualityProbeResult(
            url: _done[i].url,
            quality: _done[bestIdx].quality,
            requested: _done[i].requested,
            headers: _done[i].headers,
            ekey: _done[i].ekey,
            cek: _done[i].cek,
          );
        }
      }
    }
  }

  Future<T> _runInSlot<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue.add(() async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _pump();
    return completer.future;
  }

  void _pump() {
    while (_active < maxConcurrency && _queue.isNotEmpty) {
      _active++;
      final task = _queue.removeFirst();
      task().whenComplete(() {
        _active--;
        _pump();
      });
    }
  }

  List<String> get availableQualities {
    final seen = <String>{};
    final out = <String>[];
    for (final q in _trustedDeclared) {
      if (seen.add(q)) out.add(q);
    }
    for (final r in _done.reversed) {
      if (seen.add(r.quality)) out.add(r.quality);
    }
    return out;
  }

  List<QualityProbeResult> get resolved => List.unmodifiable(_done);

  Future<QualityProbeResult?> startBest(
    String preferred,
    List<String> candidateChain, {
    int burst = 3,
  }) async {
    final chain = <String>[
      if (_rankOf(preferred, kQualityLadder) >= 0) preferred,
      ...candidateChain.where((q) => q != preferred),
    ];
    if (burst > 1) chain.take(burst).map(probe).toList();
    for (final q in chain) {
      final res = await probe(q);
      if (res != null && res.url.isNotEmpty) {
        if (isViperEncodedStream(res.url)) {
          AppLog.debug('quality', '跳过蝰蛇音效流 q=$q（VIPER 编码不可解）');
          continue;
        }
        return res;
      }
    }
    markFailed();
    return null;
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
  }
}

final class OnlineQualityProbeRegistry {
  OnlineQualityProbeRegistry({this.maxConcurrency = 3});

  final int maxConcurrency;
  final Map<String, SongQualityProbe> _registry = {};

  /// 空闲探针 TTL：非在途且超时未用的探针在下次 ensure 时废弃
  ///（桌面端 prune 同款；探针持解析结果直链，回收即省内存，过期后
  /// 重访音质菜单会重新解析——10 分钟足够覆盖回听场景）
  static const Duration _probeIdleTtl = Duration(minutes: 10);

  SongQualityProbe ensure(
    String songKey,
    Future<ResolvedMediaUrl?> Function(String q) resolve,
  ) {
    _prune();
    final existing = _registry[songKey];
    if (existing != null) {
      if (existing.probing ||
          existing.resolved.isNotEmpty ||
          existing.seeded ||
          existing.failedRecently) {
        if (existing.seeded) existing.attachResolver(resolve);
        return existing;
      }
      _registry.remove(songKey);
      existing.dispose();
    }
    final probe = SongQualityProbe(
      resolveQuality: resolve,
      maxConcurrency: maxConcurrency,
    );
    _registry[songKey] = probe;
    return probe;
  }

  void seed(
    String songKey,
    String quality,
    String url, {
    Map<String, String>? headers,
    String? ekey,
    String? cek,
  }) {
    final probe = _registry[songKey];
    if (probe == null) {
      _registry[songKey] = SongQualityProbe(
        resolveQuality: (_) async => null,
        maxConcurrency: maxConcurrency,
      )..seed(quality, url, headers: headers, ekey: ekey, cek: cek);
      return;
    }
    probe.seed(quality, url, headers: headers, ekey: ekey, cek: cek);
  }

  SongQualityProbe? peek(String songKey) => _registry[songKey];

  /// 切歌中止（桌面端 abort 同款语义）：保留 [currentKey] 的探针，废弃
  /// 其余在途探针——排队任务立即丢弃、在途插件请求完成后结果同样丢弃
  ///（probe 任务的 _disposed 守卫）。非在途探针（done 缓存）保留，回听
  /// 直接命中；预缓存目标随 OnlinePrecache 下次 schedule 重新 ensure 重建
  void abortOthers(String currentKey) {
    for (final entry in _registry.entries.toList()) {
      if (entry.key == currentKey) continue;
      final p = entry.value;
      if (p.probing) {
        _registry.remove(entry.key);
        p.dispose();
      }
    }
  }

  /// TTL 清理（ensure 顺带执行）：非在途且超时未用的探针废弃
  void _prune() {
    final now = DateTime.now();
    final stale = <String>[];
    for (final e in _registry.entries) {
      final p = e.value;
      if (!p.probing && now.difference(p.lastActivityAt) > _probeIdleTtl) {
        stale.add(e.key);
      }
    }
    for (final k in stale) {
      final p = _registry.remove(k);
      p?.dispose();
    }
  }

  void invalidate(String songKey) {
    final probe = _registry.remove(songKey);
    probe?.dispose();
  }

  void clear() {
    for (final p in _registry.values) {
      p.dispose();
    }
    _registry.clear();
  }
}

final OnlineQualityProbeRegistry onlineQualityProbeRegistry =
    OnlineQualityProbeRegistry(maxConcurrency: 3);
