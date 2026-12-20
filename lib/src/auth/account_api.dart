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
part 'account_api.feedback.dart';
part 'account_api.sync.dart';
part 'account_api.stats.dart';
part 'account_api.settings_sync.dart';

part 'account_api.settings_sync.mobileExtrasCodec1.dart';
part 'account_api.settings_sync.mobileExtrasCodec2.dart';
part 'account_api.settings_sync.mobileExtrasCodec3.dart';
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
    count: (j['count'] as num?)?.toInt() ?? 0,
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
