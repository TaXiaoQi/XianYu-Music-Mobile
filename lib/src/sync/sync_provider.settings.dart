import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/account_api.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../rust/api.dart' as rust;
import 'settings_conflict_dialog.dart';
import '../i18n/i18n.dart';
import 'sync_provider.dart';

/// 设置同步服务：由 [SyncNotifier] 装配，状态经 [SyncDomainLens] 读写；
/// 冲突解决流程中的歌单/插件同步经注入的服务实例编排。
class SettingsSyncService {
  SettingsSyncService(
    this.stateRef,
    this.lens, {
    required this.uploadConfig,
    required this.playlists,
    required this.plugins,
  });

  final Ref stateRef;
  final SyncDomainLens lens;
  final UploadConfig Function() uploadConfig;
  final PlaylistSyncService playlists;
  final PluginsSyncService plugins;

  AccountApi get api => stateRef.read(accountApiProvider);

  // ==================== 设置同步 ====================

  /// 公共层：canonical 字段逐字段 LWW（settings_common.json）。
  /// 云端较新字段落地本地，本端较新字段与云端缺失字段随合并视图上传。
  Future<void> _syncCommonSettings() async {
    final local = await stateRef.read(settingsProvider.future);
    // 防抖窗口内的打点先落账本再读，避免同步周期漏掉刚变更的分节
    await flushPendingSectionMarks();
    final localTs = await readCommonSectionTs();
    final (snap, at, _) = await api.downloadSettingsCrossPlatform();
    final now = DateTime.now().millisecondsSinceEpoch;

    Map<String, dynamic> cloudPayload = const {};
    Map<String, int> cloudTs = {};
    if (snap != null && snap.isNotEmpty) {
      cloudPayload = Map<String, dynamic>.from(snap)..remove('__sectionTs__');
      final table = sanitizeSectionTs(snap['__sectionTs__']);
      cloudTs = {
        for (final k in kCommonSettingKeys)
          k: table?[k] ?? at?.millisecondsSinceEpoch ?? 0,
      };
    }

    var merged = local;
    final uploadTs = Map<String, int>.from(localTs);
    final uploadPayload = <String, dynamic>{};
    for (final key in kCommonSettingKeys) {
      final cts = cloudTs[key] ?? 0;
      final lts = localTs[key] ?? 0;
      final cloudHas = cloudPayload.containsKey(key);
      if (cts > lts && cloudHas) {
        merged = applyCommonSettings(merged, {key: cloudPayload[key]});
        uploadTs[key] = cts;
      } else {
        uploadTs[key] = lts;
        if (lts > cts || !cloudHas) {
          // 本端较新，或云端缺失该字段（公共层首次入网）：推本端值
          uploadPayload[key] = commonSettingsToSyncMap(merged)[key];
          if (lts <= 0) uploadTs[key] = now;
        }
      }
    }

    if (!identical(merged, local)) {
      await stateRef.read(settingsProvider.notifier).saveAll(merged);
    }
    await writeCommonSectionTs(uploadTs);
    if (uploadPayload.isEmpty) return;
    await api.uploadCommonSettings(uploadPayload, sectionTs: uploadTs);
  }

  /// 对称双向同步（自动同步/手动上传入口）：先下载云端再做分节 LWW 决策，
  /// 对齐桌面端 uploadSettingsOnly。下载失败必须中止——不能当作「云端无数据」
  /// 把本地全量推上去覆盖云端。先走公共层（可能更新本地设置），再走平台层。
  Future<void> upload() async {
    await _syncCommonSettings();
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      final local = stateRef.read(settingsProvider).valueOrNull;
      if (local == null) {
        fail(tr('本地设置尚未加载完成'));
        return;
      }
      final (cloud, cloudAt, cloudSectionTs) = await api
          .downloadSettingsCrossPlatform();
      if (cloud == null || cloud.isEmpty) {
        // 云端无数据：全量上传并携带分节时间戳账本
        final ts = await buildFullSettingsSectionTs(local);
        await api.uploadSettings(local, sectionTs: ts);
        await writeSettingsSectionTs(ts);
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('已上传偏好设置'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }
      if (cloudSectionTs == null) {
        // 云端快照未携带分节账本（旧版端上传）：无法判定分节新旧，
        // 维持旧行为以上传为准，并落一份本端账本供后续 LWW
        final ts = await buildFullSettingsSectionTs(local);
        await api.uploadSettings(local, sectionTs: ts);
        await writeSettingsSectionTs(ts);
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('已上传偏好设置'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }

      // 云端有分节账本：按分节 LWW 合并（云端较新落地本地，本地较新上传云端）。
      // 合并核心在 Rust core（settings_sync::merge_settings_by_section，语义
      // 对齐桌面 settingsSync.ts）；两条流程层差异留在 Dart：
      // 1) 云端账本缺失的分节回退整包 uploaded_at（Core 侧缺失按 0，因此
      //    传入前先补齐 cloudTs）；
      // 2) 时间戳持平但内容有差异时整体重打点上传（下方流程保留）。
      final cloudAtMs = cloudAt?.millisecondsSinceEpoch ?? 0;
      await flushPendingSectionMarks();
      final localTs = await readSettingsSectionTs();
      final localMap = settingsToSyncMap(local);
      final m = normalizeCloudSettingsMap(cloud);
      final cloudTsForCore = <String, dynamic>{
        for (final key in localMap.keys) key: cloudSectionTs[key] ?? cloudAtMs,
      };
      final cloudWon = <String, dynamic>{};
      final localWon = <String>[];
      var mergedTs = <String, int>{};
      final r = mergeSettingsSectionLww(
        localTs: {for (final key in localMap.keys) key: localTs[key] ?? 0},
        cloudTs: cloudTsForCore,
        localPayload: localMap,
        cloudPayload: m,
        sectionKeys: localMap.keys.toList(),
      );
      cloudWon.addAll(r.cloudWon);
      localWon.addAll(r.localWon);
      mergedTs.addAll(r.mergedTs);
      if (cloudWon.isEmpty &&
          localWon.isEmpty &&
          !areSettingsEqual(local, cloud)) {
        // 时间戳持平但内容有差异（多见于账本刚启用）：以本端为准整体上传
        // 并全部重新打点，避免永久停滞
        final now = DateTime.now().millisecondsSinceEpoch;
        for (final key in mergedTs.keys) {
          mergedTs[key] = now;
        }
        localWon.addAll(mergedTs.keys);
      }

      // 云端较新分节先落地本地（applySyncedSettings 对缺失字段回落本地值）
      if (cloudWon.isNotEmpty) {
        await stateRef
            .read(settingsProvider.notifier)
            .saveAll(applySyncedSettings(local, cloudWon));
      }
      // 账本全量对齐（云端较新分节记云端时刻，其余保持本地时刻）
      await writeSettingsSectionTs(mergedTs);

      var uploaded = false;
      if (localWon.isNotEmpty) {
        // 上传合并后的设置（含云端已落地部分），账本随载荷上云
        final merged = stateRef.read(settingsProvider).valueOrNull ?? local;
        await api.uploadSettings(merged, sectionTs: mergedTs);
        uploaded = true;
      }
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: uploaded && cloudWon.isNotEmpty
            ? tr('设置已双向合并同步')
            : uploaded
            ? tr('已上传偏好设置')
            : cloudWon.isNotEmpty
            ? tr('设置已从云端更新')
            : tr('本地与云端设置一致，无需同步'),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '设置上传失败: $e');
      fail(e is AuthException ? e.message : tr('上传失败: {e}', {'e': e}));
    }
  }

  Future<void> download() async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    // 公共层先行（逐字段 LWW 自带上传侧，失败不阻断平台层下载）
    try {
      await _syncCommonSettings();
    } catch (e) {
      AppLog.warn('sync', '公共设置同步失败: $e');
    }
    try {
      final (cloud, cloudAt, cloudSectionTs) = await api
          .downloadSettingsCrossPlatform();
      if (cloud == null || cloud.isEmpty) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('云端暂无设置'),
          lastTime: DateTime.now(),
        );
        return;
      }
      final local = stateRef.read(settingsProvider).valueOrNull;
      if (local == null) {
        fail(tr('本地设置尚未加载完成'));
        return;
      }
      final merged = applySyncedSettings(local, cloud);
      await stateRef.read(settingsProvider.notifier).saveAll(merged);
      // 全量落地：全部分节记云端时刻（账本缺失回落整包 uploaded_at），
      // 避免下次自动同步把云端内容又推回去
      final cloudAtMs = cloudAt?.millisecondsSinceEpoch ?? 0;
      await writeSettingsSectionTs({
        for (final key in settingsToSyncMap(local).keys)
          key: cloudSectionTs?[key] ?? cloudAtMs,
      });
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: tr('已应用云端设置'),
        lastTime: DateTime.now(),
        errors: [],
      );
    } catch (e) {
      AppLog.warn('sync', '设置下载失败: $e');
      fail(e is AuthException ? e.message : tr('下载失败: {e}', {'e': e}));
    }
  }

  void fail(String err) {
    lens.item = lens.item.copyWith(syncing: false, errors: [err]);
  }

  Future<void> sync(BuildContext context) async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    // 公共层先行静默 LWW（失败不阻断平台层冲突流程）
    try {
      await _syncCommonSettings();
    } catch (e) {
      AppLog.warn('sync', '公共设置同步失败: $e');
    }
    try {
      final local = stateRef.read(settingsProvider).valueOrNull;
      if (local == null) {
        fail(tr('本地设置尚未加载完成'));
        return;
      }
      final (cloud, cloudTime, cloudSectionTs) = await api
          .downloadSettingsCrossPlatform();
      final upload = uploadConfig();

      if (cloud == null || cloud.isEmpty) {
        if (upload.settings) {
          await api.uploadSettings(local);
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('已上传偏好设置'),
            lastTime: DateTime.now(),
            errors: [],
          );
        } else {
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('云端暂无设置'),
            lastTime: DateTime.now(),
            errors: [],
          );
        }
        return;
      }

      if (areSettingsEqual(local, cloud)) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('本地与云端设置一致，无需同步'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }

      if (!context.mounted) return;
      final choices = await showSettingsConflictDialog(
        context: context,
        localTime: DateTime.now(),
        cloudTime: cloudTime ?? DateTime.now(),
        diffLabels: diffSyncedSettingsLabels(local, cloud),
      );
      if (choices == null) {
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: tr('已取消设置同步'),
          lastTime: DateTime.now(),
          errors: [],
        );
        return;
      }

      final errors = <String>[];

      // --- 设置 ---
      if (choices.settings == SyncDirection.local) {
        if (upload.settings) {
          try {
            // 保留本地 = 本端成为全部分节的最新持有者，先对齐账本再上传
            final ts = await buildFullSettingsSectionTs(local);
            await writeSettingsSectionTs(ts);
            await api.uploadSettings(local, sectionTs: ts);
          } catch (e) {
            errors.add(tr('设置上传失败: {e}', {'e': e}));
          }
        }
      } else {
        try {
          final merged = applySyncedSettings(local, cloud);
          await stateRef.read(settingsProvider.notifier).saveAll(merged);
          // 全量落地：全部分节记云端时刻，避免下次自动同步把云端内容又推回去
          final cloudAtMs = cloudTime?.millisecondsSinceEpoch ?? 0;
          await writeSettingsSectionTs({
            for (final key in settingsToSyncMap(local).keys)
              key: cloudSectionTs?[key] ?? cloudAtMs,
          });
        } catch (e) {
          errors.add(tr('设置下载失败: {e}', {'e': e}));
        }
      }

      // --- 歌单 ---
      if (choices.playlists == SyncDirection.local) {
        if (upload.playlists) {
          await playlists.upload();
        }
      } else {
        await playlists.download();
      }

      // --- 插件 ---
      if (choices.plugins == SyncDirection.local) {
        if (upload.plugins) {
          await plugins.upload();
        }
      } else {
        await plugins.download();
      }

      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: errors.isEmpty ? tr('同步完成') : '同步完成（${errors.length} 个错误）',
        lastTime: DateTime.now(),
        errors: errors,
      );
    } catch (e) {
      AppLog.warn('sync', '设置同步失败: $e');
      fail(e is AuthException ? e.message : tr('同步失败: {e}', {'e': e}));
    }
  }
}

/// 对比本地与云端（平台层）设置，返回不一致项的中文名列表（用于冲突弹窗
/// 展示具体冲突）。与 [areSettingsEqual] 同规则：云端缺失的字段不算冲突。
List<String> diffSyncedSettingsLabels(
  AppSettings local,
  Map<String, dynamic> cloud,
) {
  const labels = {
    'volume': '音量',
    'playMode': '播放模式',
    'keepScreenOn': '屏幕常亮',
    'lyricsKeepScreenOn': '歌词界面常亮',
    'themeMode': '主题模式',
    'accentColor': '主题色',
    'showQualityBadges': '音质标识',
    'onlineDefaultQuality': '在线默认音质',
    'libraryMinDurationSeconds': '曲库最短时长',
    'libraryMinFileSizeMb': '曲库最小文件大小',
    'showLyricsTranslation': '歌词翻译',
    'enableWordEffect': '逐字歌词效果',
    'downloadQuality': '下载音质',
    'downloadLyrics': '下载歌词',
    'organizeRule': '整理规则',
    'crossfadeEnabled': '曲间淡入淡出',
    'crossfadeSeconds': '淡入淡出时长',
    'skipSilenceEnabled': '跳过静音',
    'skipSilenceThresholdDb': '跳过静音阈值',
    'skipSilenceKeepMs': '跳过静音保留时长',
    'sharePlaybackFailureBehavior': '分享链接播放失败行为',
    'mobileExtras': '移动端扩展设置',
  };
  final localMap = settingsToSyncMap(local);
  final m = normalizeCloudSettingsMap(cloud);
  final out = <String>[];
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  for (final e in localMap.entries) {
    final cv = m[e.key];
    if (cv == null || sameValue(cv, e.value)) continue;
    out.add(labels[e.key] ?? e.key);
  }
  return out;
}

/// 分节 LWW 合并结果（合并核心单点化后的 Dart 侧产物）。
class SettingsSectionLwwResult {
  /// 云端较新分节 → 云端 payload 值（落地本地用）。
  final Map<String, dynamic> cloudWon;

  /// 本端较新的分节键（待上传云端）。
  final List<String> localWon;

  /// 合并后各分节的时间戳账本。
  final Map<String, int> mergedTs;
  const SettingsSectionLwwResult({
    required this.cloudWon,
    required this.localWon,
    required this.mergedTs,
  });
}

/// 分节 LWW 合并（Core `settings_sync::merge_settings_by_section` 优先，
/// 语义对齐桌面 settingsSync.ts；native 库未加载或合并失败时回退与 Core
/// 对齐的本地实现）。时间戳缺失按 0 处理（流程层的 uploaded_at 回退由
/// 调用方补齐 `cloudTs` 后传入，见 [SettingsSyncService.upload]）。
SettingsSectionLwwResult mergeSettingsSectionLww({
  required Map<String, dynamic> localTs,
  required Map<String, dynamic> cloudTs,
  required Map<String, dynamic> localPayload,
  required Map<String, dynamic> cloudPayload,
  required List<String> sectionKeys,
}) {
  // Core 优先
  try {
    final rJson = rust.mergeSettingsBySection(
      localTsJson: jsonEncode(localTs),
      cloudTsJson: jsonEncode(cloudTs),
      localPayloadJson: jsonEncode(localPayload),
      cloudPayloadJson: jsonEncode(cloudPayload),
      sectionKeys: sectionKeys,
    );
    if (rJson != null) {
      final r = (jsonMap(jsonDecode(rJson)) ?? const <String, dynamic>{});
      final mergedMap = jsonMap(r['merged']) ?? const <String, dynamic>{};
      final cloudWon = <String, dynamic>{};
      for (final key in jsonList(r['cloudWonKeys'])) {
        final k = key.toString();
        if (mergedMap[k] != null) cloudWon[k] = mergedMap[k];
      }
      final mergedTs = jsonMap(r['mergedTs']) ?? const <String, dynamic>{};
      return SettingsSectionLwwResult(
        cloudWon: cloudWon,
        localWon: [for (final e in jsonList(r['localWonKeys'])) e.toString()],
        mergedTs: {for (final e in mergedTs.entries) e.key: jsonInt(e.value)},
      );
    }
  } catch (_) {
    // native 库未加载或 Core 合并失败：走本地 fallback
  }
  // Dart fallback：与 Core merge_settings_by_section 语义对齐的原始实现
  //（云端 payload 缺失该分节不采纳；持平保持本端值且不记入任一侧）。
  final cloudWon = <String, dynamic>{};
  final localWon = <String>[];
  final mergedTs = <String, int>{};
  for (final key in sectionKeys) {
    final cts = jsonInt(cloudTs[key]);
    final lts = jsonInt(localTs[key]);
    if (cts > lts && cloudPayload[key] != null) {
      cloudWon[key] = cloudPayload[key];
      mergedTs[key] = cts;
    } else {
      mergedTs[key] = lts;
      if (lts > cts) localWon.add(key);
    }
  }
  return SettingsSectionLwwResult(
    cloudWon: cloudWon,
    localWon: localWon,
    mergedTs: mergedTs,
  );
}
