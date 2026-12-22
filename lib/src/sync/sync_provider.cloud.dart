import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/account_api.dart';
import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../recent/recent_provider.dart';
import '../rust/api.dart' as rust;
import '../i18n/i18n.dart';
import 'sync_provider.dart';

/// 网盘凭据云同步（v2 对比流程）。
///
/// 服务端只见 `xy1:` 密文。绑定/解绑/凭据轮换/目录勾选经 store.onPersisted
/// 钩子触发防抖自动上传，登录后与手动同步走 upload/download 全量路径：
/// - 上传仅在本地向变化未同步（changeAt != syncedAt）时执行，无变化跳过；
/// - 下载带时间戳（`__ts__`）的串时云端较新才整体替换应用，本地较新跳过，
///   防止轮换类盘（阿里 refresh_token 单次有效）新凭据被云端旧包打回；
/// - 旧格式串（无时间戳）回退并集合并。
class CloudCredsSyncService {
  CloudCredsSyncService(this.stateRef, this.lens);

  final Ref stateRef;
  final SyncDomainLens lens;

  AccountApi get api => stateRef.read(accountApiProvider);

  String get _ciyuanxiId => stateRef.read(authProvider).user?.ciyuanxiId ?? '';

  Future<void> upload() async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      final uid = _ciyuanxiId;
      if (uid.isEmpty) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('未登录，跳过上传'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }
      final store = stateRef.read(cloudCredentialsStoreProvider);
      await store.ensureLoaded();
      if (!store.needsUpload) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('网盘账号无变化，跳过上传'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }
      final sealed = await store.exportForSync(uid);
      if (sealed == null) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('未绑定网盘账号，跳过上传'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }
      await api.uploadCloudCreds(sealed);
      await store.markSynced();
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: tr('网盘账号已上传'),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '网盘凭据上传失败: $e');
      fail(e is AuthException ? e.message : tr('上传失败: {e}', {'e': e}));
    }
  }

  Future<void> download() async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      final sealed = await api.downloadCloudCreds();
      if (sealed == null) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('云端暂无网盘账号'),
          lastTime: DateTime.now(),
        );
        return;
      }
      final r = await stateRef
          .read(cloudCredentialsStoreProvider)
          .importFromSync(sealed, _ciyuanxiId);
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: r.applied
            ? (r.changed ? tr('已应用云端网盘账号') : tr('网盘账号与云端一致'))
            : tr('本地较新，跳过云端下发'),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '网盘凭据下载失败: $e');
      fail(e is AuthException ? e.message : tr('下载失败: {e}', {'e': e}));
    }
  }

  void fail(String err) {
    lens.item = lens.item.copyWith(syncing: false, errors: [err]);
  }
}

/// 播放历史同步服务：由 [SyncNotifier] 装配，状态经 [SyncDomainLens] 读写。
class HistorySyncService {
  HistorySyncService(this.stateRef, this.lens);

  final Ref stateRef;
  final SyncDomainLens lens;

  AccountApi get api => stateRef.read(accountApiProvider);

  // ==================== 播放历史同步 ====================

  Future<void> upload() async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      final dbPath = await stateRef.read(dbPathProvider.future);
      final json = await rust.statsGetRecentHistory(
        dbPath: dbPath,
        limit: BigInt.from(200),
      );
      final list = jsonMapList(jsonDecode(json));
      if (list.isEmpty) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('本地暂无播放历史'),
          lastTime: DateTime.now(),
        );
        return;
      }
      final payload = list
          .map(
            (e) => {
              'songPath': e['songPath'] ?? '',
              'playedAt': jsonInt(e['playedAt']),
            },
          )
          .where((e) => jsonString(e['songPath']).isNotEmpty)
          .toList();
      final count = await api.uploadHistory(payload);
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: tr('已上传 {n} 条播放记录', {'n': count}),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '播放历史上传失败: $e');
      fail(e is AuthException ? e.message : tr('上传失败: {e}', {'e': e}));
    }
  }

  Future<void> download() async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      final history = await api.downloadHistory();
      if (history.isEmpty) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('云端暂无播放历史'),
          lastTime: DateTime.now(),
        );
        return;
      }
      final dbPath = await stateRef.read(dbPathProvider.future);
      // 恢复历史前先看本地时间：本地已有记录且不早于云端时间则跳过，
      // 避免 statsAddToHistory 把旧记录的 playedAt 重置为当前时刻
      final existingJson = await rust.statsGetRecentHistory(
        dbPath: dbPath,
        limit: BigInt.from(5000),
      );
      final existing = <String, int>{};
      for (final e in jsonMapList(jsonDecode(existingJson))) {
        final p = jsonString(e['songPath'], '');
        if (p.isNotEmpty) existing[p] = jsonInt(e['playedAt']);
      }
      var added = 0;
      for (final item in history) {
        final path = jsonNullableString(item['songPath'])?.trim() ?? '';
        if (path.isEmpty) continue;
        if ((existing[path] ?? 0) >= ((jsonInt(item['playedAt'])))) {
          continue;
        }
        await rust.statsAddToHistory(dbPath: dbPath, songPath: path);
        added++;
      }
      await stateRef.read(recentProvider.notifier).refresh();
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: tr('已恢复 {n} 条播放历史', {'n': added}),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '播放历史下载失败: $e');
      fail(e is AuthException ? e.message : tr('下载失败: {e}', {'e': e}));
    }
  }

  void fail(String err) {
    lens.item = lens.item.copyWith(syncing: false, errors: [err]);
  }
}
