import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/library_platform.dart' show hostPlatformId;
import '../core/settings.dart';
import '../device/device_info.dart' show fetchDeviceInfo;
import '../rust/api.dart' as frb;
import 'auth_provider.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
import '../sync/settings_section_map.generated.dart'
    show kCoreCommonSettingKeys;

part 'account_api.content.dart';
part 'account_api.sync.dart';
part 'account_api.stats.dart';
part 'account_api.settings_sync.mobileExtrasCodec1.dart';
part 'account_api.settings_sync.mobileExtrasCodec2.dart';
part 'account_api.settings_sync.extras.dart';
part 'account_api.settings_sync.sections.dart';

const appVersion = '2.0.6';

/// 已验签内测资格响应的本地缓存键（fail-closed：断网凭缓存放行，无缓存/过期则锁）。
const _betaAccessCacheKey = 'beta_access_signed_payload_v1';

class HotSearchItem {
  final String keyword;
  final int count;
  const HotSearchItem({required this.keyword, required this.count});

  factory HotSearchItem.fromJson(Map<String, dynamic> j) => HotSearchItem(
    keyword: (j['keyword'] ?? '').toString(),
    count: (jsonInt(j['count'])),
  );
}

class AccountApi {
  AccountApi(this._ref);
  final Ref _ref;

  AuthNotifier get _auth => _ref.read(authProvider.notifier);

  Future<Map<String, dynamic>> _action(
    String action,
    Map<String, dynamic> body, {
    int? fetchTimeoutMs,
  }) => _auth.requestAction(action, body, fetchTimeoutMs: fetchTimeoutMs);

  String? get _ciyuanxiId =>
      _auth.currentState.user?.ciyuanxiId ?? _auth.currentState.user?.id;

  String? get ciyuanxiId => _ciyuanxiId;

  Future<Map<String, dynamic>> _deviceInfo() async {
    final dev = await fetchDeviceInfo();
    return {
      'device_id': await _auth.deviceId(),
      'app_version': appVersion,
      'os_version': dev.osVersion,
      'device_model': dev.model,
      'device_name': dev.marketName,
      'device_brand': dev.brand,
      'device_manufacturer': dev.manufacturer,
    };
  }

  Future<void> _fireAndForget(String action, Map<String, dynamic> body) async {
    try {
      await _action(action, body);
    } catch (e) {
      AppLog.debug('auth', '后台请求 $action 失败: $e');
    }
  }
}

final accountApiProvider = Provider<AccountApi>((ref) => AccountApi(ref));

extension AccountApiFeedback on AccountApi {
  Future<int> submitFeedback({
    required String title,
    required String content,
    String feedbackType = 'problem',
    String? errorLogs,
    String? allLogs,
    List<String>? images,
  }) async {
    final user = _auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再提交反馈'));
    }
    final payload = <String, dynamic>{
      'ciyuanxi_id': ciyuanxiId,
      'nickname': user?.nickname.trim() ?? '',
      'title': title.trim(),
      'content': content.trim(),
      'feedback_type': feedbackType,
      'platform': 'mobile',
      'app_version': appVersion,
      ...await _deviceInfo(),
      if (errorLogs != null && errorLogs.isNotEmpty) 'error_logs': errorLogs,
      if (allLogs != null && allLogs.isNotEmpty) 'all_logs': allLogs,
      if (images != null && images.isNotEmpty) 'images': images,
    };
    final data = await _action('submit_feedback', payload);
    return (jsonInt(data['id']));
  }

  Future<List<FeedbackItem>> getMyFeedback() async {
    final user = _auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再查看反馈'));
    }
    final data = await _action('list_my_feedback', {'ciyuanxi_id': ciyuanxiId});
    final list = jsonList(data['list']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(FeedbackItem.fromJson)
        .toList();
  }

  Future<int> submitAppeal({
    required String ciyuanxiId,
    required String nickname,
    required String content,
  }) async {
    final data = await _action('submit_appeal', {
      'ciyuanxi_id': ciyuanxiId,
      'nickname': nickname.trim(),
      'content': content.trim(),
      'device_id': await _auth.deviceId(),
    });
    return (jsonInt(data['id']));
  }

  Future<List<FeedbackNotification>> getMyFeedbackNotifications() async {
    final user = _auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return const [];
    try {
      final data = await _action('get_my_feedback_notifications', {
        'ciyuanxi_id': ciyuanxiId,
        'device_id': await _auth.deviceId(),
      }, fetchTimeoutMs: 15000);
      final list = jsonList(data['list']);
      return list
          .whereType<Map<String, dynamic>>()
          .map(FeedbackNotification.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> confirmFeedbackNotification(int id) async {
    final user = _auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim() ?? '';
    try {
      await _action('confirm_feedback_notification', {
        'id': id,
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
    } catch (e) {
      AppLog.debug('auth', '上报反馈通知确认失败: $e');
    }
  }

  Future<List<NicknameChangeNotice>> getNicknameChangeNotices() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return const [];
    try {
      final data = await _action('get_nickname_change_notices', {
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
      final list = jsonList(data['list']);
      return list
          .whereType<Map<String, dynamic>>()
          .map(NicknameChangeNotice.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> confirmNicknameChangeNotice(int id) async {
    final ciyuanxiId = _ciyuanxiId ?? '';
    if (id <= 0) return;
    try {
      await _action('confirm_nickname_change_notice', {
        'id': id,
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
    } catch (e) {
      AppLog.debug('auth', '上报昵称变更确认失败: $e');
    }
  }
}

// ==================== 设置同步三层模型 ====================
//
//   1) 公共层 settings_common.json：三端共有设置，canonical 键逐字段 LWW；
//   2) 平台层 settings_mobile.json：移动端特有设置（端内多设备同步）；
//   3) 设备本地：不同步。
//
// canonical 键定义见腕上端 settings_sync.dart 的 kCommonSettingKeys 注释；
// 移动端字段映射：onlineQuality ↔ AppSettings.onlineDefaultQuality，
// 其余键名与 AppSettings 字段一致。

const List<String> kCommonSettingKeys = [
  'volume',
  'playMode',
  'keepScreenOn',
  'onlineQuality',
  'libraryMinDurationSeconds',
  'libraryMinFileSizeMb',
  'showLyricsTranslation',
  'lyricFontSize',
  'lyricOffsetMs',
  'streamCacheSizeMB',
  'autoResumeAfterInterruption',
  'showRealQualitySizes',
];

/// Core 单点路由（settings_sync::section_ledger_layer）：公共 canonical 键
/// 判定收敛到 Core 生成的 kCoreCommonSettingKeys（settings_section_map.generated.dart，
/// fixture 锁 test/settings_section_map_test.dart）；kCommonSettingKeys 原表
/// 保留作 fallback 数据源，测试锁定两者一致。
bool isCommonSettingKey(String key) => kCoreCommonSettingKeys.contains(key);

/// 公共层载荷（canonical 键）
Map<String, dynamic> commonSettingsToSyncMap(AppSettings s) => {
  'volume': s.volume,
  'playMode': s.playMode,
  'keepScreenOn': s.keepScreenOn,
  'onlineQuality': s.onlineDefaultQuality,
  'libraryMinDurationSeconds': s.libraryMinDurationSeconds,
  'libraryMinFileSizeMb': s.libraryMinFileSizeMb,
  'showLyricsTranslation': s.showLyricsTranslation,
  'lyricFontSize': s.lyricFontSize,
  'lyricOffsetMs': s.lyricOffsetMs,
  'streamCacheSizeMB': s.streamCacheSizeMB,
  'autoResumeAfterInterruption': s.autoResumeAfterInterruption,
  'showRealQualitySizes': s.showRealQualitySizes,
};

/// 公共层落地（缺失/非法字段回落本地值，clamp 对齐加载器/构造器）
AppSettings applyCommonSettings(AppSettings local, Map<String, dynamic> cloud) {
  Object? pick(String key) => cloud[key];
  return local.copyWith(
    volume: jsonNullableDouble(pick('volume')) ?? local.volume,
    playMode: jsonNullableInt(pick('playMode')) ?? local.playMode,
    keepScreenOn: jsonNullableBool(pick('keepScreenOn')) ?? local.keepScreenOn,
    onlineDefaultQuality:
        jsonNullableString(pick('onlineQuality')) ?? local.onlineDefaultQuality,
    libraryMinDurationSeconds:
        jsonNullableInt(pick('libraryMinDurationSeconds')) ??
        local.libraryMinDurationSeconds,
    libraryMinFileSizeMb:
        jsonNullableDouble(pick('libraryMinFileSizeMb')) ??
        local.libraryMinFileSizeMb,
    showLyricsTranslation:
        jsonNullableBool(pick('showLyricsTranslation')) ??
        local.showLyricsTranslation,
    lyricFontSize:
        jsonNullableInt(pick('lyricFontSize'))?.clamp(0, 3) ??
        local.lyricFontSize,
    lyricOffsetMs:
        jsonNullableInt(pick('lyricOffsetMs'))?.clamp(-100, 100) ??
        local.lyricOffsetMs,
    streamCacheSizeMB:
        jsonNullableInt(pick('streamCacheSizeMB'))?.clamp(0, 2000) ??
        local.streamCacheSizeMB,
    autoResumeAfterInterruption:
        jsonNullableBool(pick('autoResumeAfterInterruption')) ??
        local.autoResumeAfterInterruption,
    showRealQualitySizes:
        jsonNullableBool(pick('showRealQualitySizes')) ??
        local.showRealQualitySizes,
  );
}

/// 对比两次快照，返回实际变更的公共字段（供本地变更打点）
List<String> changedCommonSettingKeys(AppSettings prev, AppSettings next) {
  final a = commonSettingsToSyncMap(prev);
  final b = commonSettingsToSyncMap(next);
  return [
    for (final entry in a.entries)
      if (b[entry.key] != entry.value) entry.key,
  ];
}

Map<String, dynamic> settingsToSyncMap(AppSettings s) => {
  // 平台层：移动端特有设置（公共 12 字段走 settings_common.json）
  'lyricsKeepScreenOn': s.lyricsKeepScreenOn,
  'themeMode': s.themeMode.index,
  'accentColor': s.accentColor,
  'showQualityBadges': s.showQualityBadges,
  'enableWordEffect': s.enableWordEffect,
  'downloadQuality': s.downloadQuality,
  'downloadLyrics': s.downloadLyrics,
  'organizeRule': s.organizeRule,
  // 播放引擎字段以嵌套 audio 分节上云，对齐桌面端 AppSettings.audio 的
  // 分节 LWW 粒度（桌面按顶层 section 整体合并）；mobile 本地恢复时经
  // [normalizeCloudSettingsMap] 拍平回扁平键。
  'audio': {
    'crossfadeEnabled': s.crossfadeEnabled,
    'crossfadeSeconds': s.crossfadeSeconds,
    'gaplessEnabled': s.gaplessEnabled,
    'skipSilenceEnabled': s.skipSilenceEnabled,
    'skipSilenceThresholdDb': s.skipSilenceThresholdDb,
    'skipSilenceKeepMs': s.skipSilenceKeepMs,
  },
  'sharePlaybackFailureBehavior': s.sharePlaybackFailureBehavior,
  // 移动端其余可同步设置打包成一个嵌套分节（桌面端按不透明 section
  // 处理，不影响其自身 LWW）；设备本地字段见 [_mobileExtrasCodec] 注释。
  'mobileExtras': mobileExtrasToSyncMap(s),
};
