import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_client_shared/sync_v3.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../core/application_logger.dart';
import '../core/text_norm.dart';
import '../core/json_safe.dart';
import '../favorites/favorites_provider.dart';
import '../analytics/listen_stats.dart' show pullListenServerSnapshot;
import '../library/library_provider.dart';
import '../notifications/notification_service.dart';
import '../playlist/playlist_provider.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/plugin_provider.dart';
import '../i18n/i18n.dart';
import '../player/player_provider.types.dart';
export 'sync_compat.dart';
import 'sync_v3_coordinator.dart';

class UploadConfig {
  final bool playlists;
  final bool favorites;
  final bool plugins;
  final bool settings;
  final bool history;

  const UploadConfig({
    this.playlists = true,
    this.favorites = true,
    this.plugins = true,
    this.settings = true,
    this.history = false,
  });

  UploadConfig copyWith({
    bool? playlists,
    bool? favorites,
    bool? plugins,
    bool? settings,
    bool? history,
  }) {
    return UploadConfig(
      playlists: playlists ?? this.playlists,
      favorites: favorites ?? this.favorites,
      plugins: plugins ?? this.plugins,
      settings: settings ?? this.settings,
      history: history ?? this.history,
    );
  }

  Map<String, dynamic> toJson() => {
    'playlists': playlists,
    'favorites': favorites,
    'plugins': plugins,
    'settings': settings,
    'history': history,
  };

  factory UploadConfig.fromJson(Map<String, dynamic> j) => UploadConfig(
    playlists: jsonBool(j['playlists'], true),
    favorites: jsonBool(j['favorites'], true),
    plugins: jsonBool(j['plugins'], true),
    settings: jsonBool(j['settings'], true),
    history: false,
  );
}

class AutoSyncConfig {
  final bool enabled;
  final int syncIntervalSeconds;
  final int maxDelayMinutes;

  const AutoSyncConfig({
    this.enabled = true,
    // 变更驱动的即时同步是主路径，轮询仅兜底（如设置类变更、上传失败重试）
    this.syncIntervalSeconds = 900,
    this.maxDelayMinutes = 30,
  });

  AutoSyncConfig copyWith({
    bool? enabled,
    int? syncIntervalSeconds,
    int? maxDelayMinutes,
  }) {
    return AutoSyncConfig(
      enabled: enabled ?? this.enabled,
      syncIntervalSeconds: syncIntervalSeconds ?? this.syncIntervalSeconds,
      maxDelayMinutes: maxDelayMinutes ?? this.maxDelayMinutes,
    );
  }
}

class SyncItemState {
  final bool syncing;
  final String? progress;
  final String? lastSummary;
  final DateTime? lastTime;
  final List<String> errors;

  const SyncItemState({
    this.syncing = false,
    this.progress,
    this.lastSummary,
    this.lastTime,
    this.errors = const [],
  });

  SyncItemState copyWith({
    bool? syncing,
    String? progress,
    String? lastSummary,
    DateTime? lastTime,
    List<String>? errors,
  }) {
    return SyncItemState(
      syncing: syncing ?? this.syncing,
      progress: progress,
      lastSummary: lastSummary ?? this.lastSummary,
      lastTime: lastTime ?? this.lastTime,
      errors: errors ?? this.errors,
    );
  }
}

class SyncState {
  final UploadConfig uploadConfig;
  final AutoSyncConfig autoSyncConfig;
  final SyncItemState playlistSync;
  final SyncItemState favoritesSync;
  final SyncItemState pluginSync;
  final SyncItemState settingsSync;
  final SyncItemState historySync;
  final SyncItemState cloudCredsSync;

  const SyncState({
    this.uploadConfig = const UploadConfig(),
    this.autoSyncConfig = const AutoSyncConfig(),
    this.playlistSync = const SyncItemState(),
    this.favoritesSync = const SyncItemState(),
    this.pluginSync = const SyncItemState(),
    this.settingsSync = const SyncItemState(),
    this.historySync = const SyncItemState(),
    this.cloudCredsSync = const SyncItemState(),
  });

  SyncState copyWith({
    UploadConfig? uploadConfig,
    AutoSyncConfig? autoSyncConfig,
    SyncItemState? playlistSync,
    SyncItemState? favoritesSync,
    SyncItemState? pluginSync,
    SyncItemState? settingsSync,
    SyncItemState? historySync,
    SyncItemState? cloudCredsSync,
  }) {
    return SyncState(
      uploadConfig: uploadConfig ?? this.uploadConfig,
      autoSyncConfig: autoSyncConfig ?? this.autoSyncConfig,
      playlistSync: playlistSync ?? this.playlistSync,
      favoritesSync: favoritesSync ?? this.favoritesSync,
      pluginSync: pluginSync ?? this.pluginSync,
      settingsSync: settingsSync ?? this.settingsSync,
      historySync: historySync ?? this.historySync,
      cloudCredsSync: cloudCredsSync ?? this.cloudCredsSync,
    );
  }
}

/// 当前后台同步来源标签（'登录同步'/'自动同步'），null=空闲；账号页据此区分进度文案
final bgSyncSourceProvider = StateProvider<String?>((_) => null);

/// 手动同步上下文：仅手动入口由 UI 层创建传入，用于逐项进度上报与取消标志；
/// 自动同步/登录同步不传（保持原有静默行为）。取消语义为软取消——
/// 域服务在下一项边界检查后停止，已完成项与同步账本保持自洽
class SyncManualCtx {
  SyncManualCtx({this.onStep});

  /// 逐项进度回调：(已完成数, 总数, 当前项名称)
  final void Function(int done, int total, String label)? onStep;

  bool cancelled = false;
}

class SyncNotifier extends StateNotifier<SyncState> {
  SyncNotifier(this.stateRef) : super(const SyncState()) {
    _init();
    stateRef.listen<bool>(authProvider.select((s) => s.user != null), (
      prev,
      next,
    ) {
      if (prev == true && next == false) _resetLoginSyncFlag();
    });
    // 网盘凭据变更（绑定/解绑/轮换）→ 防抖后自动上传
    stateRef.read(cloudCredentialsStoreProvider).onPersisted =
        _scheduleCloudCredsUpload;
    // 网盘目录选择变更（勾选/取消勾选/同步合并）→ 随凭据密封串一并上传
    stateRef.read(cloudFolderSelectionStoreProvider).onPersisted =
        _scheduleCloudCredsUpload;
  }

  final Ref stateRef;
  static const _uploadKey = 'sync_upload_config';
  static const _autoSyncKey = 'sync_auto_config';
  static const _loginSyncKey = 'sync_login_synced';

  bool _loginSyncCompleted = false;
  bool _loginSyncInProgress = false;
  Timer? _cloudCredsUploadTimer;

  /// 凭据落盘触发：防抖 3s 合并短时间内的多次变更（如连续绑定多盘）。
  void _scheduleCloudCredsUpload() {
    if (_loginSyncInProgress) return; // 登录同步流程内会统一上传，避免重复
    _cloudCredsUploadTimer?.cancel();
    _cloudCredsUploadTimer = Timer(const Duration(seconds: 3), () {
      final loggedIn = stateRef.read(
        authProvider.select((s) => s.user != null),
      );
      if (!loggedIn) return;
      unawaited(
        guardFuture(
          runSyncV3(stateRef, uploadDomains: const {SyncV3Domain.cloudCreds}),
          tag: 'lib/src/sync/sync_provider.dart:229',
        ),
      );
    });
  }

  /// 听歌统计聚合同步入口：heartbeatPull 内部在 delta 队列非空时先 flush 入账，
  /// 再拉取服务端现算快照（时长/排行/云端重置都走该账本），不并入 V3 records。
  Future<void> syncListenStats() => pullListenServerSnapshot(stateRef);

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final uploadJsonStr = prefs.getString(_uploadKey);
    if (uploadJsonStr != null && uploadJsonStr.isNotEmpty) {
      try {
        final j =
            jsonMap(jsonDecode(uploadJsonStr)) ?? const <String, dynamic>{};
        state = state.copyWith(uploadConfig: UploadConfig.fromJson(j));
      } catch (_) {
        /* 解析失败按默认值处理 */
      }
    }

    final autoEnabled = prefs.getBool('${_autoSyncKey}_enabled') ?? true;
    final autoInterval =
        prefs.getInt('${_autoSyncKey}_interval_seconds') ?? 3600;
    final autoMaxDelay = prefs.getInt('${_autoSyncKey}_max_delay') ?? 30;
    _loginSyncCompleted = prefs.getBool(_loginSyncKey) ?? false;
    state = state.copyWith(
      autoSyncConfig: AutoSyncConfig(
        enabled: autoEnabled,
        syncIntervalSeconds: autoInterval,
        maxDelayMinutes: autoMaxDelay,
      ),
    );
  }

  Future<void> _resetLoginSyncFlag() async {
    _loginSyncCompleted = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_loginSyncKey, false);
    } catch (e) {
      AppLog.warn('sync', '重置登录同步标记失败: $e');
    }
  }

  Future<void> updateUploadConfig(UploadConfig next) async {
    state = state.copyWith(uploadConfig: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_uploadKey, jsonEncode(next.toJson()));
  }

  Future<void> syncOnLoginSuccess(BuildContext context) async {
    if (_loginSyncCompleted || _loginSyncInProgress) return;
    _loginSyncInProgress = true;
    stateRef.read(bgSyncSourceProvider.notifier).state = '登录同步';
    final upload = state.uploadConfig;
    try {
      // 登录同步与自动同步共用 V3：先在 outbox 暂存本地差异，再由引擎
      // 统一推拉与冲突收敛；网盘凭据不受上传开关约束。听歌统计仍为独立
      // 的纯快照拉取（delta 上报维护）。
      final targets = <String>{SyncV3Domain.cloudCreds};
      if (upload.playlists) {
        targets.addAll(const [
          SyncV3Domain.playlists,
          SyncV3Domain.playlistSongs,
        ]);
      }
      if (upload.plugins) {
        targets.addAll(const [
          SyncV3Domain.plugins,
          SyncV3Domain.subscriptions,
        ]);
      }
      if (upload.favorites) targets.add(SyncV3Domain.favorites);
      if (upload.settings) targets.add(SyncV3Domain.settings);
      if (upload.history) targets.add(SyncV3Domain.history);
      Future<void> guard(Future<void> Function() run) async {
        try {
          await run();
        } catch (e) {
          AppLog.warn('sync', '登录同步域执行失败: $e');
        }
      }

      await Future.wait([
        guard(() => runSyncV3(stateRef, uploadDomains: targets)),
        guard(syncListenStats),
      ]);
      if (context.mounted) {
        await stateRef
            .read(notificationServiceProvider)
            .showPendingListenResetNotice(context);
      }
    } finally {
      _loginSyncCompleted = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_loginSyncKey, true);
      } catch (e) {
        AppLog.warn('sync', '记录登录同步标记失败: $e');
      }
      _loginSyncInProgress = false;
      stateRef.read(bgSyncSourceProvider.notifier).state = null;
    }
  }

  Future<void> updateAutoSyncConfig(AutoSyncConfig next) async {
    state = state.copyWith(autoSyncConfig: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${_autoSyncKey}_enabled', next.enabled);
    await prefs.setInt(
      '${_autoSyncKey}_interval_seconds',
      next.syncIntervalSeconds,
    );
    await prefs.setInt('${_autoSyncKey}_max_delay', next.maxDelayMinutes);
  }

  Future<String> importLocalBackupFile() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'txt'],
      );
      if (files.isEmpty) return tr('未选择文件');
      final file = files.first;
      String jsonContent = '';
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) {
        jsonContent = utf8.decode(bytes);
      } else if (file.path != null && file.path!.isNotEmpty) {
        final ioFile = File(file.path!);
        if (await ioFile.exists()) {
          jsonContent = await ioFile.readAsString();
        }
      }
      if (jsonContent.trim().isEmpty) return tr('读取文件失败或文件为空');

      final Map<String, dynamic> data =
          jsonMap(jsonDecode(jsonContent)) ?? const <String, dynamic>{};
      final schema = jsonNullableString(data['schema']);

      if (schema == 'xianyu-music.app-backup') {
        final backupData = jsonMap(data['data']) ?? const <String, dynamic>{};
        final favorites = jsonList(backupData['favorites']);
        int importedFavs = 0;
        for (final item in favorites) {
          final p = item is Map ? jsonNullableString(item['path']) : null;
          final title = item is Map ? jsonNullableString(item['title']) : null;
          if (p != null && p.isNotEmpty) {
            await stateRef
                .read(favoritesProvider.notifier)
                .add(
                  QueueItem(
                    path: p,
                    title: title ?? p.split(RegExp(r'[\\/]')).last,
                    artist: item is Map ? jsonString(item['artist'], '') : '',
                    album: item is Map ? jsonString(item['album'], '') : '',
                  ),
                );
            importedFavs++;
          }
        }
        return tr('成功导入备份：包含 {n} 首收藏曲目', {'n': importedFavs});
      }

      final pluginSources = stateRef.read(pluginManagerProvider).sources;
      final prepared = preparePluginBackupImport(jsonContent, pluginSources);
      final importedPlaylists = await stateRef
          .read(playlistManagerProvider.notifier)
          .addFromBackup(prepared);

      final versionNote = describeBackupVersion(prepared);
      return tr('导入成功（{note}）：共新增 {pcount} 个歌单，包含 {scount} 首歌曲', {
        'note': versionNote,
        'pcount': importedPlaylists.length,
        'scount': prepared.importedSongCount,
      });
    } on FormatException catch (e) {
      return tr('文件格式不匹配或无法解析: {msg}', {'msg': e.message});
    } catch (e) {
      AppLog.warn('sync', '导入本地备份失败: $e');
      return tr('导入失败: {e}', {'e': e});
    }
  }

  static String classifySyncSong(ImportedSong s) {
    final path = s.path;
    if (path.startsWith('lx://') ||
        path.startsWith('plugin://') ||
        path.startsWith('http://') ||
        path.startsWith('https://')) {
      return 'online';
    }
    return 'local';
  }

  static bool isOnlineSyncPath(String path) =>
      path.startsWith('lx://') ||
      path.startsWith('plugin://') ||
      path.startsWith('http://') ||
      path.startsWith('https://');

  static String _normMeta(String s) => simpleMatchNorm(s);

  static Map<String, dynamic> asMap(Object? v) =>
      jsonMap(v) ?? const <String, dynamic>{};

  static String? httpCover(Object? v) {
    final s = v?.toString() ?? '';
    return s.startsWith('http://') || s.startsWith('https://') ? s : null;
  }

  static String? lxSourceOf(String path) {
    if (!path.startsWith('lx://')) return null;
    final rest = path.substring('lx://'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return null;
    return rest.substring(0, slash);
  }

  static String? lxSongmidOf(String path) {
    if (!path.startsWith('lx://')) return null;
    final rest = path.substring('lx://'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return null;
    final id = rest.substring(slash + 1);
    return id.isEmpty ? null : id;
  }

  static bool isLocalFilePath(String path) =>
      path.isNotEmpty &&
      !path.startsWith('lx://') &&
      !path.startsWith('plugin://') &&
      !path.startsWith('http://') &&
      !path.startsWith('https://');

  static ({Map<String, Song> byPath, Map<String, List<Song>> byMeta})
  buildLibraryIndex(Ref ref) {
    final library = ref.read(libraryProvider);
    final byPath = <String, Song>{};
    final byMeta = <String, List<Song>>{};
    for (final s in library.songs) {
      byPath[s.path] = s;
      final key = '${_normMeta(s.title)}|${_normMeta(s.artist)}';
      (byMeta[key] ??= []).add(s);
    }
    return (byPath: byPath, byMeta: byMeta);
  }

  static Song? matchLocalLibrarySong(
    Map<String, Song> byPath,
    Map<String, List<Song>> byMeta,
    String cloudPath,
    String title,
    String artist,
    int durationSec,
  ) {
    if (!isLocalFilePath(cloudPath)) return null;
    final direct = byPath[cloudPath];
    if (direct != null) return direct;
    final candidates =
        byMeta['${_normMeta(title)}|${_normMeta(artist)}'] ?? const [];
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;
    if (durationSec <= 0) return candidates.first;
    Song? best;
    var bestDiff = 5;
    for (final c in candidates) {
      final diff = (c.duration - durationSec).abs();
      if (diff <= bestDiff) {
        bestDiff = diff;
        best = c;
      }
    }
    return best;
  }
  // ==================== 插件同步 ====================

  static String encodeRevBase64(String s) =>
      String.fromCharCodes(base64Encode(utf8.encode(s)).codeUnits.reversed);

  static String decodeRevBase64(String s) =>
      utf8.decode(base64Decode(String.fromCharCodes(s.codeUnits.reversed)));
}

final syncProvider = StateNotifierProvider<SyncNotifier, SyncState>(
  (ref) => SyncNotifier(ref),
);
