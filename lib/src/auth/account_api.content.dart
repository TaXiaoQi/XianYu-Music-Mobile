import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../rust/api.dart' as frb;
import 'auth_provider.dart';
import 'server_models.dart';
import 'account_api.dart';

extension AccountApiContent on AccountApi {
  Future<Announcement?> fetchAnnouncement() async {
    try {
      final data = await actionRequest('get_announcement', {
        'ciyuanxi_id': currentCiyuanxiId ?? '',
        'device_id': await auth.deviceId(),
        'platform': 'mobile',
      }, fetchTimeoutMs: 15000);
      if (data['id'] == null ||
          data['title'] == null ||
          data['content'] == null) {
        return null;
      }
      return Announcement.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<void> confirmAnnouncement(Announcement ann) async {
    await actionRequest('confirm_announcement', {
      'announcement_id': ann.id,
      'announcement_updated_at': ann.updatedAt,
      'ciyuanxi_id': currentCiyuanxiId ?? '',
      'device_id': await auth.deviceId(),
    }, fetchTimeoutMs: 15000);
  }

  Future<PrivacyPolicyRemote?> fetchPrivacyPolicy() async {
    try {
      final data = await actionRequest('get_privacy_policy', {
        'ciyuanxi_id': currentCiyuanxiId ?? '',
        'device_id': await auth.deviceId(),
        'platform': 'mobile',
      }, fetchTimeoutMs: 6000);
      final id = (data['id'] ?? '').toString();
      final content = (data['content'] ?? '').toString();
      final updatedAt = (data['updatedAt'] ?? '').toString();
      if (id.isEmpty || content.isEmpty || updatedAt.isEmpty) return null;
      return PrivacyPolicyRemote(
        id: id,
        content: content,
        updatedAt: updatedAt,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> confirmPrivacyPolicy(PrivacyPolicyRemote policy) async {
    try {
      await actionRequest('confirm_privacy_policy', {
        'policy_id': policy.id,
        'policy_updated_at': policy.updatedAt,
        'ciyuanxi_id': currentCiyuanxiId ?? '',
        'device_id': await auth.deviceId(),
      }, fetchTimeoutMs: 6000);
    } catch (e) {
      AppLog.debug('auth', '上报隐私政策确认失败: $e');
    }
  }

  Future<AboutConfig> fetchAboutConfig() async {
    try {
      final data = await actionRequest('get_about_config', {
        'platform': 'mobile',
      }, fetchTimeoutMs: 8000);
      return AboutConfig.fromJson(data);
    } catch (_) {
      return const AboutConfig();
    }
  }

  Future<LatestVersion?> fetchServerUpdate() async {
    final data = await auth.requestActionList('get_latest_version', {
      'platform': 'mobile',
      'device_id': await auth.deviceId(),
    }, fetchTimeoutMs: 15000);
    if (data is! Map || data['version'] == null) return null;
    return LatestVersion.fromJson(Map<String, dynamic>.from(data));
  }

  /// 内测资格查询（feedback 页使用）：复用启动锁的签名验证链路
  /// （ed25519 验签 + device_id 绑定 + 过期校验 + 本地缓存兜底）。
  /// 不可信时 fail-closed 返回 (false, false)——修复点：旧实现直接读未签名
  /// 响应且 `data is! Map` 时放行（fail-open），构成 UI 旁路。
  Future<(bool, bool)> checkBetaAccess() async =>
      await verifyBetaAccess() ?? (false, false);

  /// 内测资格验证（fail-closed，供启动锁使用）：
  /// 1) 联网请求 check_beta_access 并验签（ed25519，绑定 device_id + 过期时间），
  ///    验签通过则更新本地缓存；
  /// 2) 网络失败或响应不可信（无签名/验签失败/设备不匹配/已过期）时回退本地缓存，
  ///    缓存同样经完整验签；
  /// 3) 两者皆不可用返回 null，调用方应锁定（无法验证 ≠ 放行）。
  /// 返回 (allowed, pending)。
  Future<(bool, bool)?> verifyBetaAccess() async {
    final deviceId = (await auth.deviceId()).trim();
    try {
      final data = await auth.requestActionList('check_beta_access', {
        'device_id': deviceId,
        // 账号维度判定：携带登录 token（服务端按账号白名单 + 活跃设备数上限校验；
        // 未登录/旧客户端为空，服务端回退设备白名单，向后兼容）
        'token': auth.authToken ?? '',
      }, fetchTimeoutMs: 15000);
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final parsed = await _parseSignedBetaAccess(payload, deviceId);
        if (parsed != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(betaAccessCacheKey, jsonEncode(payload));
          return parsed;
        }
      }
    } catch (e) {
      AppLog.warn('auth', '检查 Beta 资格失败，回退本地缓存: $e');
    }
    return _readCachedBetaAccess(deviceId);
  }

  /// 解析并验签一份 check_beta_access 响应。不可信返回 null。
  Future<(bool, bool)?> _parseSignedBetaAccess(
    Map<String, dynamic> payload,
    String deviceId,
  ) async {
    final payloadDevice = (payload['device_id'] ?? '').toString().trim();
    if (payloadDevice.isEmpty || payloadDevice != deviceId) return null;
    final exp = (jsonInt(payload['exp']));
    if (exp <= DateTime.now().millisecondsSinceEpoch ~/ 1000) return null;
    final signature = (payload['sig'] ?? '').toString();
    if (signature.isEmpty) return null;
    final allowed = payload['allowed'] == true;
    final pending = payload['pending'] == true;
    try {
      final ok = await frb.verifyBetaAccessSignature(
        deviceId: deviceId,
        allowed: allowed,
        pending: pending,
        exp: exp,
        signature: signature,
      );
      if (ok) return (allowed, pending);
    } catch (e) {
      AppLog.debug('auth', '验签 Beta 资格失败: $e');
    }
    return null;
  }

  Future<(bool, bool)?> _readCachedBetaAccess(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(betaAccessCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return await _parseSignedBetaAccess(
        Map<String, dynamic>.from(decoded),
        deviceId,
      );
    } catch (_) {
      return null;
    }
  }

  Future<UserAgreement> getUserAgreement() async {
    final data = await actionRequest('get_user_agreement', {});
    return UserAgreement.fromJson(data);
  }

  Future<List<HotSearchItem>> fetchHotSearch({int limit = 10}) async {
    try {
      final data = await actionRequest('get_hot_search', {
        'limit': limit,
      }, fetchTimeoutMs: 8000);
      final list = jsonList(data['list']);
      return list
          .whereType<Map<String, dynamic>>()
          .map(HotSearchItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 拉取服务端下发的兜底行为配置（签名配置 JSON，无可执行代码）
  Future<Map<String, dynamic>> fetchFallbackModules() =>
      actionRequest('get_fallback_modules', {}, fetchTimeoutMs: 15000);
}
