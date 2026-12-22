import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../library/library_provider.dart';
import '../remote/remote_library_service.dart';

class RemoteAutoSyncService {
  static const _interval = Duration(hours: 24);
  static const _keyPrefix = 'xianyu_remote_auto_sync_at:';
  final Ref _ref;
  Timer? _timer;
  bool _running = false;

  RemoteAutoSyncService(this._ref) {
    _ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });
  }

  void start() {
    if (_timer != null) return;
    unawaited(
      guardFuture(_check(), tag: 'lib/src/sync/remote_auto_sync.dart:27'),
    );
    _timer = Timer.periodic(const Duration(hours: 1), (_) => _check());
  }

  Future<void> _check() async {
    if (_running) return;
    _running = true;
    var synced = false;
    try {
      final sources = await _ref
          .read(remoteLibraryServiceProvider)
          .listSources();
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final source in sources) {
        if (!source.enabled) continue;
        final last = prefs.getInt('$_keyPrefix${source.id}') ?? 0;
        if (now - last < _interval.inMilliseconds) continue;
        try {
          if (_ref.read(remoteLibraryProvider).syncingSourceId != null) break;
          await _ref.read(remoteLibraryServiceProvider).syncSource(source.id);
          await prefs.setInt(
            '$_keyPrefix${source.id}',
            DateTime.now().millisecondsSinceEpoch,
          );
          synced = true;
        } catch (e) {
          AppLog.warn('remote', '自动同步远程音源失败: $e');
        }
      }
    } catch (e) {
      AppLog.warn('remote', '自动同步检查失败: $e');
    } finally {
      _running = false;
    }
    if (synced) {
      _ref.read(remoteLibraryProvider.notifier).refresh();
      _ref.read(libraryProvider.notifier).load();
    }
  }
}

final remoteAutoSyncProvider = Provider<RemoteAutoSyncService>(
  (ref) => RemoteAutoSyncService(ref),
);
