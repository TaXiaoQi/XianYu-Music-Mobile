import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/account_api.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../analytics/listen_stats.dart' show pullListenServerSnapshot;
import 'sync_provider.dart';
import '../core/sync_trigger.dart';

class AutoSyncService {
  AutoSyncService(this._ref);
  final Ref _ref;

  Timer? _timer;
  Timer? _debounceTimer;
  final Set<String> _dirty = {};
  bool _syncing = false;
  int _delayedCount = 0;
  int _nextSyncAt = 0;

  AccountApi get _api => _ref.read(accountApiProvider);

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 60), (_) => _tick());
    SyncTrigger.register(_onDirty);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    SyncTrigger.register(null);
  }

  Future<AutoSyncConfig> getConfig() async =>
      _ref.read(syncProvider).autoSyncConfig;

  Future<void> setConfig(AutoSyncConfig config) async {
    await _ref.read(syncProvider.notifier).updateAutoSyncConfig(config);
    _delayedCount = 0;
    _nextSyncAt = 0;
  }

  Future<void> _tick() async {
    if (_syncing) return;
    // 占用即声明：避免下方 await 期间被 `_flushDirty` 抢占造成并发同步
    _syncing = true;
    try {
      // 听歌统计纯快照拉取：挂在既有 60s 心跳上（不受自动同步开关/间隔约束），
      // 本机不播放时也能追平多端聚合值，与排行榜保持一致；播放中 50s 内有过
      // 成功 delta 回执（自带最新快照）则由门控跳过，不重复请求
      if (_ref.read(authProvider).isLoggedIn) {
        await pullListenServerSnapshot(_ref, skipIfFresh: true);
      }
      final config = await getConfig();
      if (!config.enabled) return;
      final auth = _ref.read(authProvider);
      if (!auth.isLoggedIn) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (_nextSyncAt > 0 && now < _nextSyncAt) return;
      if (_nextSyncAt == 0) {
        // 启动/登录后的首个 tick 立即执行一轮先拉后推：其他设备在登录期间
        // 推上云的变更（尤其网盘绑定）启动即拉取应用，不等一个完整周期
        await _attemptSync(config);
        return;
      }
      await _attemptSync(config);
    } finally {
      _syncing = false;
      _ref.read(bgSyncSourceProvider.notifier).state = null;
    }
  }

  int _intervalMs(AutoSyncConfig config) {
    final seconds = config.syncIntervalSeconds <= 0
        ? 60
        : config.syncIntervalSeconds;
    return seconds * 1000;
  }

  // ==================== 数据变更驱动（对齐桌面端） ====================

  // 业务域（歌单/收藏/插件）数据修改后触发；8 秒防抖合并连续变更
  void _onDirty(Set<String> domains) {
    _dirty.addAll(domains);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 8), _flushDirty);
  }

  Future<void> _flushDirty() async {
    if (_dirty.isEmpty) return;
    if (_syncing) {
      // 同步进行中：稍后重试，期间新变更继续并入 _dirty
      _debounceTimer?.cancel();
      _debounceTimer = Timer(const Duration(seconds: 15), _flushDirty);
      return;
    }
    _syncing = true;
    try {
      final config = await getConfig();
      if (!config.enabled) {
        _dirty.clear();
        return;
      }
      final auth = _ref.read(authProvider);
      if (!auth.isLoggedIn) return;
      final domains = Set<String>.from(_dirty);
      _dirty.clear();
      _ref.read(bgSyncSourceProvider.notifier).state = '自动同步';
      try {
        final load = await _api.getServerLoad();
        if (load != null && load.busy) {
          // 服务器繁忙：还回待同步域，交给定时轮询兜底
          _dirty.addAll(domains);
          return;
        }
        await _syncDomains(domains);
        _delayedCount = 0;
        _nextSyncAt =
            DateTime.now().millisecondsSinceEpoch + _intervalMs(config);
      } catch (e) {
        // 失败还回待同步域，定时轮询兜底重试；记录原因便于线上定位持续失败
        AppLog.warn('sync', '自动同步执行失败，已还回待同步域: $e');
        _dirty.addAll(domains);
      }
    } finally {
      _syncing = false;
      _ref.read(bgSyncSourceProvider.notifier).state = null;
    }
  }

  Future<void> _syncDomains(Set<String> domains) async {
    final upload = _ref.read(syncProvider).uploadConfig;
    final notifier = _ref.read(syncProvider.notifier);
    if (domains.contains(SyncTrigger.playlists) && upload.playlists) {
      await notifier.syncPlaylistsUpload();
    }
    if (domains.contains(SyncTrigger.plugins) && upload.plugins) {
      await notifier.syncPluginsUpload();
    }
    if (domains.contains(SyncTrigger.favorites) && upload.favorites) {
      await notifier.syncFavoritesUpload();
    }
  }

  Future<void> _attemptSync(AutoSyncConfig config) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final intervalMinutes =
        (config.syncIntervalSeconds <= 0 ? 60 : config.syncIntervalSeconds) ~/
        60;
    final maxIntervalMinutes = intervalMinutes < 1 ? 1 : intervalMinutes;
    if (_delayedCount * maxIntervalMinutes >= config.maxDelayMinutes) {
      _delayedCount = 0;
      _nextSyncAt = now + _intervalMs(config);
      return;
    }
    final load = await _api.getServerLoad();
    if (load != null && load.busy) {
      _delayedCount++;
      final delay = load.suggestedDelaySeconds <= 0
          ? 60
          : load.suggestedDelaySeconds;
      _nextSyncAt = now + delay * 1000;
      return;
    }
    _ref.read(bgSyncSourceProvider.notifier).state = '自动同步';
    try {
      await _syncAll();
      _delayedCount = 0;
      _nextSyncAt = now + _intervalMs(config);
    } catch (e) {
      AppLog.warn('sync', '自动同步周期执行失败: $e');
      _nextSyncAt = now + _intervalMs(config);
    }
  }

  Future<void> _syncAll() async {
    final upload = _ref.read(syncProvider).uploadConfig;
    final notifier = _ref.read(syncProvider.notifier);
    // 统一「先拉后推」：其他设备推上云的变更（含网盘绑定/凭据轮换）在本设备
    // 的自动同步周期内即可到达，不再依赖仅登录时执行一次的登录同步；
    // 各域 download 内部有内容对比，无变化不落盘，成本可控。
    if (upload.playlists) {
      await notifier.syncPlaylistsDownload();
      await notifier.syncPlaylistsUpload();
    }
    if (upload.plugins) {
      await notifier.syncPluginsDownload();
      await notifier.syncPluginsUpload();
    }
    if (upload.favorites) {
      await notifier.syncFavoritesDownload();
      await notifier.syncFavoritesUpload();
    }
    // 网盘绑定不受上传开关约束（对齐桌面端）：A 端绑定/轮换 → B 端下个周期即拉取应用
    await notifier.syncCloudCredsDownload();
    await notifier.syncCloudCredsUpload();
    await notifier.syncListenStats();
    if (upload.settings) {
      // 设置 upload 为对称双向同步（先下载云端再按分节 LWW 决策），无需单独下载步骤
      await notifier.syncSettingsUpload();
    }
  }
}

final autoSyncProvider = Provider<AutoSyncService>((ref) {
  final service = AutoSyncService(ref);
  ref.onDispose(service.dispose);
  return service;
});
