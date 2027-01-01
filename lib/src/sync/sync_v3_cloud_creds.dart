/// Sync V3 网盘凭据域：record_id = default，payload = {'sealed': xy1:...}。
/// 复用 CloudCredentialsStore 的密封/时间戳合并逻辑，本地较新不被旧密文覆盖。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.cloudCreds;
const cloudCredsV3RecordId = 'default';

Future<Map<String, String>> cloudCredsV3Snapshot(Ref ref, String userId) async {
  try {
    final store = ref.read(cloudCredentialsStoreProvider);
    await store.ensureLoaded();
    final sealed = await store.exportForSync(userId);
    if (sealed == null) return const <String, String>{};
    return <String, String>{
      cloudCredsV3RecordId: syncV3PayloadHash(<String, Object?>{
        'sealed': sealed,
      }),
    };
  } catch (e) {
    AppLog.warn('sync', '导出 v3 网盘凭据基线失败: $e');
    return const <String, String>{};
  }
}

Future<void> stageCloudCredsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  try {
    final uid = userIdOf(ref);
    if (uid.isEmpty) return;
    final store = ref.read(cloudCredentialsStoreProvider);
    await store.ensureLoaded();
    final sealed = await store.exportForSync(uid);
    if (sealed == null) return; // 无凭据且无历史变更：绝不推空删除覆盖云端
    final payload = <String, Object?>{'sealed': sealed};
    final hash = syncV3PayloadHash(payload);
    // 密封串每次随机 IV，不能用密文哈希判变更；以 store 的 __ts__ 同步时钟为准，
    // 避免每次轮询重复推送相同明文的重新密封副本。
    if (!overwrite && !store.needsUpload) return;
    final baseRev = engine.state.revOf(_domain, cloudCredsV3RecordId);
    engine.stageMutation(
      mutationId: syncV3MutationId('cc', cloudCredsV3RecordId, baseRev, hash),
      domain: _domain,
      recordId: cloudCredsV3RecordId,
      op: 'upsert',
      payload: payload,
      baseRev: baseRev,
    );
  } catch (e) {
    AppLog.warn('sync', '暂存 v3 网盘凭据失败: $e');
  }
}

String userIdOf(Ref ref) =>
    ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';

Future<void> applyCloudCredsV3Records(
  Ref ref,
  List<SyncV3Record> records,
  String userId,
) async {
  final store = ref.read(cloudCredentialsStoreProvider);
  for (final rec in records) {
    if (rec.domain != _domain || rec.deleted) continue;
    final map = rec.payload is Map ? jsonMap(rec.payload) : null;
    final sealed = jsonNullableString(map?['sealed']);
    if (sealed == null || sealed.isEmpty) continue;
    try {
      await store.ensureLoaded();
      final result = await store.importFromSync(sealed, userId);
      if (result.applied) await store.markSynced();
      if (!result.applied) {
        AppLog.info('sync', '本地网盘凭据较新，跳过服务端旧密文并等待重推');
      }
    } catch (e) {
      AppLog.warn('sync', '导入 v3 网盘凭据失败: $e');
    }
  }
}
