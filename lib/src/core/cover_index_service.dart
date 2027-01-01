import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../rust/api.dart' as frb;
import 'app_paths.dart';
import 'application_logger.dart';

/// 封面路径索引客户端（Rust 侧内存 HashMap 的同步窗口）。
///
/// 热路径约定：
/// - [lookupSync] 同步查表：命中返回路径/无图哨兵，绝不触发磁盘或 FFI 等待；
/// - 缩略图未命中进入「当前帧批处理队列」，同一帧内列表可视项合并成一次
///   `coverPrewarm` FFI，解析结果通过 [ValueNotifier] 推回对应控件；
/// - 高清封面（播放页/飞行封面）单次 [resolveFull] 解析并回写持久索引。
class CoverIndexService {
  CoverIndexService._();

  static final CoverIndexService instance = CoverIndexService._();
  static const String _entrySep = '\u001f';
  static const int _batchLimit = 96;
  static const int _maxWatchers = 512;

  bool _ready = false;
  bool get ready => _ready;
  bool _bridgeReady = false;
  final ValueNotifier<bool> readyListenable = ValueNotifier<bool>(false);
  Future<void>? _warmFuture;

  @visibleForTesting
  static Future<void> Function(String dbPath, String cacheRoot)? debugInitFn;
  @visibleForTesting
  static String? Function(String dbPath, String song, bool hq)? debugLookupFn;
  @visibleForTesting
  static Future<List<String>> Function(String dbPath, List<String> paths)?
  debugPrewarmFn;

  @visibleForTesting
  static void debugMarkRustReady() {
    instance._bridgeReady = true;
  }

  final Map<String, ValueNotifier<String?>> _thumbWatchers = {};
  final List<String> _pendingThumb = <String>[];
  final Set<String> _pendingThumbSet = <String>{};
  bool _flushScheduled = false;

  /// 启动预热：加载持久化索引到 Rust 内存（一次 SELECT，幂等）。
  Future<void> warmUp() {
    if (_ready) return Future<void>.value();
    if (!_bridgeReady) return Future<void>.value();
    return _warmFuture ??= _warmUp();
  }

  /// 由 `rust_init` 在 `RustLib.init()` 完成后调用：保证 FRB 已就绪才发 FFI。
  void markRustReady() {
    _bridgeReady = true;
    unawaited(
      guardFuture(warmUp(), tag: 'lib/src/core/cover_index_service.dart:60'),
    );
  }

  Future<void> _warmUp() async {
    try {
      await AppPaths.ensureInitialized();
      final initFn = debugInitFn;
      if (initFn != null) {
        await initFn(AppPaths.dbPath!, AppPaths.coverCacheRoot!);
      } else {
        await frb.coverIndexInit(
          dbPath: AppPaths.dbPath!,
          cacheRoot: AppPaths.coverCacheRoot!,
        );
      }
      _ready = true;
      readyListenable.value = true;
    } catch (e) {
      AppLog.warn('cover', '封面索引预热失败: $e');
      _warmFuture = null;
    }
  }

  /// 同步查表：非空=命中路径；空串=无图负缓存有效；null=未知/未热。
  String? lookupSync(String songPath, {required bool highQuality}) {
    if (!_ready || !AppPaths.ready) return null;
    try {
      final lookupFn = debugLookupFn;
      if (lookupFn != null) {
        return lookupFn(AppPaths.dbPath!, songPath, highQuality);
      }
      return frb.coverLookup(
        dbPath: AppPaths.dbPath!,
        songPath: songPath,
        highQuality: highQuality,
      );
    } catch (e) {
      AppLog.debug('cover', '封面索引同步查表失败: $e');
      return null;
    }
  }

  /// 解析高清封面（单首）；返回空串表示确认无图。
  Future<String> resolveFull(String songPath) async {
    await warmUp();
    final hit = lookupSync(songPath, highQuality: true);
    if (hit != null) return hit;
    await AppPaths.ensureInitialized();
    return frb.coverResolve(
      dbPath: AppPaths.dbPath!,
      cacheRoot: AppPaths.coverCacheRoot!,
      songPath: songPath,
      highQuality: true,
    );
  }

  /// 强制走异步缩略图解析（用于缓存文件外部丢失后的自愈重试）。
  Future<String> resolveThumbForce(String songPath) async {
    await AppPaths.ensureInitialized();
    return frb.coverResolve(
      dbPath: AppPaths.dbPath!,
      cacheRoot: AppPaths.coverCacheRoot!,
      songPath: songPath,
      highQuality: false,
    );
  }

  /// 请求缩略图解析（未命中时进入批处理队列）。返回的 notifier：
  /// null=处理中；''=确认无图；非空=封面缓存路径。
  ValueNotifier<String?> requestThumb(String songPath) {
    final existing = _thumbWatchers[songPath];
    if (existing != null) {
      if (existing.value == null && _pendingThumbSet.add(songPath)) {
        _pendingThumb.add(songPath);
        _scheduleFlush();
      }
      return existing;
    }
    if (_thumbWatchers.length >= _maxWatchers) {
      _thumbWatchers.removeWhere((_, n) => n.value != null);
    }
    final notifier = ValueNotifier<String?>(null);
    _thumbWatchers[songPath] = notifier;
    if (_pendingThumbSet.add(songPath)) {
      _pendingThumb.add(songPath);
      _scheduleFlush();
    }
    return notifier;
  }

  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _flushScheduled = false;
      if (_pendingThumb.isEmpty) return;
      unawaited(
        guardFuture(
          _flushThumbBatch(),
          tag: 'lib/src/core/cover_index_service.dart:158',
        ),
      );
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Future<void> _flushThumbBatch() async {
    if (!_ready) {
      await warmUp();
      if (!_ready) return;
    }
    while (_pendingThumb.isNotEmpty) {
      final take = _pendingThumb.take(_batchLimit).toList(growable: false);
      _pendingThumb.removeRange(0, take.length);
      for (final song in take) {
        _pendingThumbSet.remove(song);
      }
      try {
        final prewarmFn = debugPrewarmFn;
        final rows = prewarmFn != null
            ? await prewarmFn(AppPaths.dbPath!, take)
            : await frb.coverPrewarm(dbPath: AppPaths.dbPath!, songPaths: take);
        final got = <String>{};
        for (final row in rows) {
          final idx = row.indexOf(_entrySep);
          if (idx <= 0) continue;
          final song = row.substring(0, idx);
          final path = row.substring(idx + 1);
          got.add(song);
          _thumbWatchers[song]?.value = path;
        }
        for (final song in take) {
          if (!got.contains(song)) {
            final watcher = _thumbWatchers[song];
            if (watcher != null && watcher.value == null) watcher.value = '';
          }
        }
      } catch (e) {
        AppLog.warn('cover', '封面批量预取失败: $e');
        // 失败时保留 null，控件继续显示占位，下次重建可重新入队。
        for (final song in take) {
          _pendingThumbSet.remove(song);
        }
      }
    }
  }

  /// 封面磁盘缓存被整体清理后调用：丢弃已指向旧磁盘文件的 watcher 映射与待批队列。
  /// 不主动 dispose notifier——控件 ValueListenableBuilder 仍在监听并在卸载时自行移除。
  void invalidateAll() {
    _thumbWatchers.clear();
    _pendingThumb.clear();
    _pendingThumbSet.clear();
  }

  /// 清空内存 watcher（测试用）。
  @visibleForTesting
  void debugReset() {
    _ready = false;
    _bridgeReady = false;
    readyListenable.value = false;
    _warmFuture = null;
    _thumbWatchers.clear();
    _pendingThumb.clear();
    _pendingThumbSet.clear();
    _flushScheduled = false;
    debugInitFn = null;
    debugLookupFn = null;
    debugPrewarmFn = null;
  }
}
