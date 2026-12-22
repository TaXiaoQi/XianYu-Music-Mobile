import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../device/device_info.dart' show fetchDeviceInfo;
import 'auth_provider.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
export 'account_api.content.dart';
export '../core/settings_sync.dart';
export 'account_api.stats.dart';
export 'account_api.sync.dart';

const appVersion = '2.0.6';

/// 已验签内测资格响应的本地缓存键（fail-closed：断网凭缓存放行，无缓存/过期则锁）。
const betaAccessCacheKey = 'beta_access_signed_payload_v1';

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

  AuthNotifier get auth => _ref.read(authProvider.notifier);

  Future<Map<String, dynamic>> actionRequest(
    String action,
    Map<String, dynamic> body, {
    int? fetchTimeoutMs,
  }) => auth.requestAction(action, body, fetchTimeoutMs: fetchTimeoutMs);

  String? get currentCiyuanxiId =>
      auth.currentState.user?.ciyuanxiId ?? auth.currentState.user?.id;

  String? get ciyuanxiId => currentCiyuanxiId;

  Future<Map<String, dynamic>> deviceInfo() async {
    final dev = await fetchDeviceInfo();
    return {
      'device_id': await auth.deviceId(),
      'app_version': appVersion,
      'os_version': dev.osVersion,
      'device_model': dev.model,
      'device_name': dev.marketName,
      'device_brand': dev.brand,
      'device_manufacturer': dev.manufacturer,
    };
  }

  Future<void> fireAndForget(String action, Map<String, dynamic> body) async {
    try {
      await actionRequest(action, body);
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
    final user = auth.currentState.user;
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
      ...await deviceInfo(),
      if (errorLogs != null && errorLogs.isNotEmpty) 'error_logs': errorLogs,
      if (allLogs != null && allLogs.isNotEmpty) 'all_logs': allLogs,
      if (images != null && images.isNotEmpty) 'images': images,
    };
    final data = await actionRequest('submit_feedback', payload);
    return (jsonInt(data['id']));
  }

  Future<List<FeedbackItem>> getMyFeedback() async {
    final user = auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再查看反馈'));
    }
    final data = await actionRequest('list_my_feedback', {
      'ciyuanxi_id': ciyuanxiId,
    });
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
    final data = await actionRequest('submit_appeal', {
      'ciyuanxi_id': ciyuanxiId,
      'nickname': nickname.trim(),
      'content': content.trim(),
      'device_id': await auth.deviceId(),
    });
    return (jsonInt(data['id']));
  }

  Future<List<FeedbackNotification>> getMyFeedbackNotifications() async {
    final user = auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return const [];
    try {
      final data = await actionRequest('get_my_feedback_notifications', {
        'ciyuanxi_id': ciyuanxiId,
        'device_id': await auth.deviceId(),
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
    final user = auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim() ?? '';
    try {
      await actionRequest('confirm_feedback_notification', {
        'id': id,
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
    } catch (e) {
      AppLog.debug('auth', '上报反馈通知确认失败: $e');
    }
  }

  Future<List<NicknameChangeNotice>> getNicknameChangeNotices() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return const [];
    try {
      final data = await actionRequest('get_nickname_change_notices', {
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
    final ciyuanxiId = currentCiyuanxiId ?? '';
    if (id <= 0) return;
    try {
      await actionRequest('confirm_nickname_change_notice', {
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
