/// Sync V3 移动端协调器：统一共享状态上的 outbox 暂存、全量增量拉取分发、冲突合并与基线提交。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../core/application_logger.dart';
import '../core/settings_sync_sections.dart';
import 'sync_v3_cloud_creds.dart';
import 'sync_v3_favorites.dart';
import 'sync_v3_history.dart';
import 'sync_v3_playlist_songs.dart';
import 'sync_v3_playlists.dart';
import 'sync_v3_plugins.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_settings.dart';
import 'sync_v3_subscriptions.dart';
import 'sync_v3_support.dart';

/// 移动端已接入的 V3 域（服务端 8 域全集）。
const Set<String> mobileSyncV3AllDomains = <String>{
  SyncV3Domain.favorites,
  SyncV3Domain.playlists,
  SyncV3Domain.playlistSongs,
  SyncV3Domain.plugins,
  SyncV3Domain.subscriptions,
  SyncV3Domain.settings,
  SyncV3Domain.history,
  SyncV3Domain.cloudCreds,
};

/// 执行一轮 V3：先按 [uploadDomains] 把本地差异写 outbox，再由 Core 引擎
/// 统一 manifest/pull/push；拉到的记录按域增量应用到本地（绝不清空未返回项）。
Future<void> runSyncV3(
  Ref ref, {
  Set<String> uploadDomains = mobileSyncV3AllDomains,
  bool forceUpload = false,
  Set<String> resetPullDomains = const <String>{},
}) async {
  final userId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
  if (userId.isEmpty) return;
  if (forceUpload && resetPullDomains.isNotEmpty) {
    throw StateError('覆盖上传与覆盖下载不能在同一次同步中同时执行');
  }
  final support = await SyncV3Support.load();
  for (final d in resetPullDomains) {
    support.state.cursors.remove(d);
  }

  // 1) 本地变更暂存到共享 outbox（仅 uploadDomains 允许上行）
  if (uploadDomains.contains(SyncV3Domain.playlists)) {
    await stagePlaylistsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.playlistSongs)) {
    await stagePlaylistSongsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.favorites)) {
    await stageFavoritesV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.plugins)) {
    await stagePluginsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.subscriptions) ||
      uploadDomains.contains(SyncV3Domain.plugins)) {
    await stageSubscriptionsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.settings)) {
    await stageSettingsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  if (uploadDomains.contains(SyncV3Domain.history)) {
    await stageHistoryV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  // cloud_creds 不受上传开关约束：只有显式调用方排除时才跳过（自动全量总是包含）
  if (uploadDomains.contains(SyncV3Domain.cloudCreds)) {
    await stageCloudCredsV3(
      ref,
      support.createEngine(ref, userId),
      support,
      overwrite: forceUpload,
    );
  }
  await support.save();

  if (forceUpload) {
    await _runOverwriteUpload(
      ref,
      support,
      userId,
      uploadDomains: uploadDomains,
    );
    return;
  }
  if (resetPullDomains.isNotEmpty) {
    await _runOverwriteDownload(ref, support, userId, resetPullDomains);
    return;
  }

  // 2) 引擎推/拉 + 冲突协调（最多两轮，限制 rebase 重推收敛）
  var unresolvedConflicts = 0;
  for (var round = 0; round < 2; round++) {
    final engine = support.createEngine(ref, userId);
    final outcome = await engine.syncOnce(
      userId: userId,
      deviceId: support.deviceId,
      pullLimit: 200,
      onApplyRecords: (records) async {
        try {
          await _applyPulledRecords(ref, records, userId);
          for (final r in records) {
            support.touchRemote(r.domain, r.recordId);
          }
        } catch (e) {
          AppLog.warn('sync', '应用 v3 拉取记录失败: $e');
          rethrow;
        }
      },
    );
    final conflicts = outcome.conflicts;
    unresolvedConflicts = conflicts.length;
    if (conflicts.isNotEmpty) {
      final rebased = await _resolveConflicts(ref, support, userId, conflicts);
      await support.save();
      if (!rebased || round == 1) break;
      continue;
    }
    break;
  }

  await support.save();
  if (support.state.outbox.isEmpty && unresolvedConflicts == 0) {
    await _commitBaselines(ref, support, userId);
  }
}

/// 覆盖上传（本地为准）：强制把本地当前记录 upsert 进 outbox 并推到清空，
/// 冲突时始终保留本地 payload 重推；全部成功后调用 sync_v3_delete_missing
/// 删除云端该域多余的 active records，最后以本地当前状态刷新同步基线。
Future<void> _runOverwriteUpload(
  Ref ref,
  SyncV3Support support,
  String userId, {
  required Set<String> uploadDomains,
}) async {
  const maxRounds = 8;
  for (var round = 0; round < maxRounds; round++) {
    if (support.state.outbox.isEmpty) break;
    final engine = support.createEngine(ref, userId);
    // 覆盖上传期间不应用拉回的云端记录（否则本地刚被作为覆盖源的记录会被污染）。
    final outcome = await engine.syncOnce(
      userId: userId,
      deviceId: support.deviceId,
      pullLimit: 200,
      onApplyRecords: (_) async {},
    );
    await support.save();
    if (support.state.outbox.isEmpty && outcome.conflicts.isEmpty) break;
    if (round == maxRounds - 1) {
      AppLog.warn(
        'sync',
        '覆盖上传推送未收敛：outbox=${support.state.outbox.length}, '
            'conflicts=${outcome.conflicts.length}',
      );
      throw StateError('覆盖上传失败：本地变更未能全部推送成功');
    }
  }
  if (support.state.outbox.length > 0) {
    throw StateError('覆盖上传失败：仍有未推送的本地变更');
  }

  final engine = support.createEngine(ref, userId);
  for (final domain in SyncV3Domain.all) {
    if (!uploadDomains.contains(domain)) continue;
    final keepIds = await _localActiveV3RecordIds(ref, support, userId, domain);
    await engine.request('sync_v3_delete_missing', <String, Object?>{
      'user_id': userId,
      'domain': domain,
      'keep_ids': keepIds.toList()..sort(),
    });
    AppLog.info(
      'sync',
      '覆盖上传 delete_missing 完成: $domain keep=${keepIds.length}',
    );
  }
  await _commitBaselines(ref, support, userId);
  await support.save();
}

/// 覆盖下载（云端为准）：丢弃目标域未推送 outbox、cursor 归零后分页拉全量
/// V3 records，应用记录并按“本地有、云端全量 active 集合没有”清理本地残留，
/// 最后刷新目标域基线。歌单仅清理同步基线跟踪项，保护外部只读歌单。
Future<void> _runOverwriteDownload(
  Ref ref,
  SyncV3Support support,
  String userId,
  Set<String> resetDomains,
) async {
  support.replaceOutbox(
    support.state.outbox.items.where((m) => !resetDomains.contains(m.domain)),
  );
  for (final d in resetDomains) {
    support.state.cursors.remove(d);
  }
  final pulled = <SyncV3Record>[];
  const limit = 200;
  const maxPages = 500;
  var pages = 0;
  while (true) {
    final resp = await support
        .createEngine(ref, userId)
        .request('sync_v3_pull', <String, Object?>{
          'user_id': userId,
          'cursors': Map<String, Object?>.from(support.state.cursors),
          'limit': limit,
        });
    final rawRecords = resp?['records'];
    if (rawRecords is List) {
      final page = <SyncV3Record>[];
      for (final raw in rawRecords) {
        final rec = SyncV3Record.tryParse(raw);
        if (rec != null) page.add(rec);
      }
      pulled.addAll(page);
      if (page.isNotEmpty) {
        await _applyPulledRecords(ref, page, userId);
        for (final rec in page) {
          for (final d in resetDomains) {
            if (rec.domain == d) support.touchRemote(d, rec.recordId);
          }
          if (rec.seq > (support.state.cursors[rec.domain] ?? 0)) {
            support.state.cursors[rec.domain] = rec.seq;
          }
          support.state.setRev(rec.domain, rec.recordId, rec.rev);
        }
      }
    }
    final next = resp?['next_cursors'];
    if (next is Map) {
      next.forEach((k, v) {
        if (k is String &&
            v is num &&
            v.toInt() > (support.state.cursors[k] ?? 0)) {
          support.state.cursors[k] = v.toInt();
        }
      });
    }
    await support.save();
    pages++;
    if (resp?['has_more'] != true) break;
    if (pages >= maxPages) {
      throw StateError('覆盖下载失败：云端记录分页超过上限');
    }
  }

  final activeByDomain = syncV3ActiveIdsByDomain(pulled);
  Set<String> activeOf(String domain) =>
      activeByDomain[domain] ?? const <String>{};

  if (resetDomains.contains(SyncV3Domain.playlists)) {
    final baseline = await support.readSnapshot(SyncV3Domain.playlists);
    await prunePlaylistsV3NotIn(
      ref,
      activeOf(SyncV3Domain.playlists),
      baseline.keys.toSet(),
    );
  }
  if (resetDomains.contains(SyncV3Domain.playlistSongs)) {
    await prunePlaylistSongsV3NotIn(ref, activeOf(SyncV3Domain.playlistSongs));
  }
  if (resetDomains.contains(SyncV3Domain.favorites)) {
    await pruneFavoritesV3NotIn(ref, activeOf(SyncV3Domain.favorites));
  }
  if (resetDomains.contains(SyncV3Domain.plugins)) {
    await prunePluginsV3NotIn(ref, activeOf(SyncV3Domain.plugins));
  }
  if (resetDomains.contains(SyncV3Domain.subscriptions)) {
    await pruneSubscriptionsV3NotIn(ref, activeOf(SyncV3Domain.subscriptions));
  }
  for (final d in resetDomains) {
    await _commitDomainBaseline(ref, support, userId, d);
  }
  await support.save();
}

Future<Set<String>> _localActiveV3RecordIds(
  Ref ref,
  SyncV3Support support,
  String userId,
  String domain,
) async {
  if (domain == SyncV3Domain.playlistSongs) {
    return playlistSongsV3LocalRecordIdsStrict();
  }
  final snapshot = await _domainSnapshot(ref, userId, domain);
  return snapshot.keys.toSet();
}

/// 按脏域触发 V3（推送只限脏域且受 uploadConfig 约束；拉取增量覆盖全部已接入域，
/// 由引擎 manifest/cursor 保证空增量低成本）。cloud_creds 始终参与上行。
/// 页面层 WidgetRef 通过该 Provider 调用协调器（保持 WidgetRef 与 Ref 分层）。
final syncV3RunProvider =
    Provider<
      Future<void> Function({
        Set<String> uploadDomains,
        bool forceUpload,
        Set<String> resetPullDomains,
      })
    >(
      (ref) =>
          ({
            uploadDomains = mobileSyncV3AllDomains,
            forceUpload = false,
            resetPullDomains = const <String>{},
          }) => runSyncV3(
            ref,
            uploadDomains: uploadDomains,
            forceUpload: forceUpload,
            resetPullDomains: resetPullDomains,
          ),
    );

Future<void> runSyncV3ForDirtyDomains(
  Ref ref,
  Set<String> dirtyDomains, {
  required bool uploadPlaylists,
  required bool uploadPlugins,
  required bool uploadFavorites,
  required bool uploadSettings,
  required bool uploadHistory,
}) async {
  final targets = <String>{SyncV3Domain.cloudCreds};
  if (dirtyDomains.contains(SyncV3Domain.playlists) && uploadPlaylists) {
    targets.addAll(const [SyncV3Domain.playlists, SyncV3Domain.playlistSongs]);
  }
  if (dirtyDomains.contains(SyncV3Domain.plugins) && uploadPlugins) {
    targets.addAll(const [SyncV3Domain.plugins, SyncV3Domain.subscriptions]);
  }
  if (dirtyDomains.contains(SyncV3Domain.favorites) && uploadFavorites) {
    targets.add(SyncV3Domain.favorites);
  }
  if (dirtyDomains.contains(SyncV3Domain.settings) && uploadSettings) {
    targets.add(SyncV3Domain.settings);
  }
  if (dirtyDomains.contains(SyncV3Domain.history) && uploadHistory) {
    targets.add(SyncV3Domain.history);
  }
  await runSyncV3(ref, uploadDomains: targets);
}

Future<void> _applyPulledRecords(
  Ref ref,
  List<SyncV3Record> records,
  String userId,
) async {
  if (records.isEmpty) return;
  // 固定顺序：歌单元数据先于歌单歌曲；订阅/收藏/插件互无依赖但保持确定性。
  await applyPlaylistsV3Records(ref, records);
  await applyPlaylistSongsV3Records(ref, records);
  await applyFavoritesV3Records(ref, records);
  await applySubscriptionsV3Records(ref, records);
  await applyPluginsV3Records(ref, records, userId);
  await applySettingsV3Records(ref, records);
  await applyHistoryV3Records(ref, records);
  await applyCloudCredsV3Records(ref, records, userId);
}

Future<bool> _resolveConflicts(
  Ref ref,
  SyncV3Support support,
  String userId,
  List<SyncV3PushResult> conflicts,
) async {
  await flushPendingSectionMarks();
  final platformTs = await readSettingsSectionTs();
  final commonTs = await readCommonSectionTs();
  final settingsTs = <String, int>{...platformTs, ...commonTs};
  final mutations = <String, SyncV3Mutation>{
    for (final m in support.state.outbox.items) m.mutationId: m,
  };
  final dropIds = <String>{};
  final fallbackRecords = <SyncV3Record>[];
  var shouldRetry = false;

  for (final result in conflicts) {
    final m = mutations[result.mutationId];
    final current = result.current;
    if (m == null) continue;
    final localMs = m.domain == SyncV3Domain.settings
        ? (settingsTs[m.recordId] ?? m.createdAtMs)
        : m.createdAtMs;
    final lastRemoteMs = support.lastRemoteOf(m.domain, m.recordId);
    final rebase = syncV3ShouldRebaseLocal(
      localMs: localMs,
      lastRemoteMs: lastRemoteMs,
    );
    if (rebase || current == null) {
      // 引擎已把 baseRev 更新为服务端 current.rev，保留在 outbox 下轮重推
      shouldRetry = true;
      support.touchRemote(m.domain, m.recordId);
      AppLog.info('sync', 'v3 冲突本端较新，rebase 重推: ${m.domain}/${m.recordId}');
      continue;
    }
    // 服务端较新：丢弃本地旧 mutation，并采纳服务端 current（增量写回）
    dropIds.add(m.mutationId);
    support.state.setRev(m.domain, m.recordId, current.rev);
    support.touchRemote(m.domain, m.recordId);
    fallbackRecords.add(
      SyncV3Record(
        domain: m.domain,
        recordId: m.recordId,
        seq: 0,
        rev: current.rev,
        deleted: current.deleted,
        payload: current.payload,
      ),
    );
  }
  if (dropIds.isNotEmpty) {
    support.replaceOutbox(
      support.state.outbox.items.where((m) => !dropIds.contains(m.mutationId)),
    );
    if (fallbackRecords.isNotEmpty) {
      await _applyPulledRecords(ref, fallbackRecords, userId);
    }
  }
  return shouldRetry;
}

Future<void> _commitBaselines(
  Ref ref,
  SyncV3Support support,
  String userId,
) async {
  try {
    for (final d in SyncV3Domain.all) {
      await _commitDomainBaseline(ref, support, userId, d);
    }
    final store = ref.read(cloudCredentialsStoreProvider);
    await store.ensureLoaded();
    await store.markSynced();
  } catch (e) {
    AppLog.warn('sync', '更新 v3 同步基线失败: $e');
  }
}

Future<Map<String, String>> _domainSnapshot(
  Ref ref,
  String userId,
  String domain,
) async {
  switch (domain) {
    case SyncV3Domain.favorites:
      return favoritesV3LocalSnapshot(ref);
    case SyncV3Domain.playlists:
      return playlistsV3Snapshot();
    case SyncV3Domain.playlistSongs:
      return playlistSongsV3Snapshot();
    case SyncV3Domain.plugins:
      return pluginsV3Snapshot(ref);
    case SyncV3Domain.subscriptions:
      return subscriptionsV3Snapshot(ref);
    case SyncV3Domain.settings:
      return settingsV3Snapshot(ref);
    case SyncV3Domain.history:
      return historyV3LocalSnapshot(ref);
    case SyncV3Domain.cloudCreds:
      return cloudCredsV3Snapshot(ref, userId);
  }
  throw StateError('未知的 Sync V3 域: $domain');
}

Future<void> _commitDomainBaseline(
  Ref ref,
  SyncV3Support support,
  String userId,
  String domain,
) async {
  final snapshot = await _domainSnapshot(ref, userId, domain);
  await support.writeSnapshot(domain, snapshot);
}
