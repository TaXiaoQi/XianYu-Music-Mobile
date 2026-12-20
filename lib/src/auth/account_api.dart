import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/library_platform.dart' show hostPlatformId;
import '../core/settings.dart';
import '../device/device_info.dart' show fetchDeviceInfo;
import '../rust/api.dart' as frb;
import 'auth_provider.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
import '../sync/settings_section_map.generated.dart'
    show kCoreCommonSettingKeys;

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

  Future<Announcement?> fetchAnnouncement() async {
    try {
      final data = await _action('get_announcement', {
        'ciyuanxi_id': _ciyuanxiId ?? '',
        'device_id': await _auth.deviceId(),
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
    await _action('confirm_announcement', {
      'announcement_id': ann.id,
      'announcement_updated_at': ann.updatedAt,
      'ciyuanxi_id': _ciyuanxiId ?? '',
      'device_id': await _auth.deviceId(),
    }, fetchTimeoutMs: 15000);
  }

  Future<PrivacyPolicyRemote?> fetchPrivacyPolicy() async {
    try {
      final data = await _action('get_privacy_policy', {
        'ciyuanxi_id': _ciyuanxiId ?? '',
        'device_id': await _auth.deviceId(),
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
      await _action('confirm_privacy_policy', {
        'policy_id': policy.id,
        'policy_updated_at': policy.updatedAt,
        'ciyuanxi_id': _ciyuanxiId ?? '',
        'device_id': await _auth.deviceId(),
      }, fetchTimeoutMs: 6000);
    } catch (e) {
      AppLog.debug('auth', '上报隐私政策确认失败: $e');
    }
  }

  Future<AboutConfig> fetchAboutConfig() async {
    try {
      final data = await _action('get_about_config', {
        'platform': 'mobile',
      }, fetchTimeoutMs: 8000);
      return AboutConfig.fromJson(data);
    } catch (_) {
      return const AboutConfig();
    }
  }

  Future<LatestVersion?> fetchServerUpdate() async {
    final data = await _auth.requestActionList('get_latest_version', {
      'platform': 'mobile',
      'device_id': await _auth.deviceId(),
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
    final deviceId = (await _auth.deviceId()).trim();
    try {
      final data = await _auth.requestActionList('check_beta_access', {
        'device_id': deviceId,
        // 账号维度判定：携带登录 token（服务端按账号白名单 + 活跃设备数上限校验；
        // 未登录/旧客户端为空，服务端回退设备白名单，向后兼容）
        'token': _auth.authToken ?? '',
      }, fetchTimeoutMs: 15000);
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final parsed = await _parseSignedBetaAccess(payload, deviceId);
        if (parsed != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_betaAccessCacheKey, jsonEncode(payload));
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
    final exp = (payload['exp'] as num?)?.toInt() ?? 0;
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
      final raw = prefs.getString(_betaAccessCacheKey);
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
    final data = await _action('get_user_agreement', {});
    return UserAgreement.fromJson(data);
  }

  Future<List<HotSearchItem>> fetchHotSearch({int limit = 10}) async {
    try {
      final data = await _action('get_hot_search', {
        'limit': limit,
      }, fetchTimeoutMs: 8000);
      final list = (data['list'] as List?) ?? const [];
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
      _action('get_fallback_modules', {}, fetchTimeoutMs: 15000);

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
    return (data['id'] as num?)?.toInt() ?? 0;
  }

  Future<List<FeedbackItem>> getMyFeedback() async {
    final user = _auth.currentState.user;
    final ciyuanxiId = user?.ciyuanxiId?.trim();
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再查看反馈'));
    }
    final data = await _action('list_my_feedback', {'ciyuanxi_id': ciyuanxiId});
    final list = (data['list'] as List?) ?? const [];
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
    return (data['id'] as num?)?.toInt() ?? 0;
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
      final list = (data['list'] as List?) ?? const [];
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
      final list = (data['list'] as List?) ?? const [];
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

  Future<void> uploadSettings(
    AppSettings settings, {
    Map<String, int>? sectionTs,
    String platform = 'mobile',
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    // 分节时间戳账本随载荷上云（服务端按不透明 JSON 存取），供其他端按分节 LWW
    await _action('settings_sync_upload', {
      'user_id': ciyuanxiId,
      'platform': platform,
      'settings': {
        ...settingsToSyncMap(settings),
        if (sectionTs != null && sectionTs.isNotEmpty)
          '__sectionTs__': sectionTs,
      },
    }, fetchTimeoutMs: 20000);
  }

  /// 上传公共层载荷（canonical 键 + 逐字段账本）
  Future<void> uploadCommonSettings(
    Map<String, dynamic> payload, {
    required Map<String, int> sectionTs,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    await _action('settings_sync_upload', {
      'user_id': ciyuanxiId,
      'platform': 'common',
      'settings': {...payload, '__sectionTs__': sectionTs},
    }, fetchTimeoutMs: 20000);
  }

  Future<Map<String, dynamic>?> downloadSettings() async =>
      (await downloadSettingsCrossPlatform()).$1;

  /// 下载移动端快照（同端闭环：移动端只读写 settings_mobile.json，
  /// 桌面/腕上端各自维护自己的快照文件，跨端设置不互通）
  Future<
    (
      Map<String, dynamic>? settings,
      DateTime? uploadedAt,
      Map<String, int>? sectionTs,
    )
  >
  downloadSettingsCrossPlatform() => _downloadSettingsSnapshot('mobile');

  Future<
    (
      Map<String, dynamic>? settings,
      DateTime? uploadedAt,
      Map<String, int>? sectionTs,
    )
  >
  _downloadSettingsSnapshot(String platform) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    final data = await _action('settings_sync_download', {
      'user_id': ciyuanxiId,
      'platform': platform,
    }, fetchTimeoutMs: 15000);
    final settings = data['settings'];
    DateTime? uploadedAt;
    final ts = data['timestamp'];
    if (ts is num && ts > 0) {
      uploadedAt = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
    } else {
      final uploadedAtStr = data['uploaded_at'];
      if (uploadedAtStr is String && uploadedAtStr.isNotEmpty) {
        uploadedAt = DateTime.tryParse(uploadedAtStr);
      }
    }
    if (settings is! Map<String, dynamic>) {
      return (null, uploadedAt, null);
    }
    // 云端快照可能携带其他端写入的分节时间戳账本（__sectionTs__），
    // 读取后剥离再交给合并/比较逻辑
    final sectionTs = sanitizeSectionTs(settings['__sectionTs__']);
    final filtered = Map<String, dynamic>.of(settings)..remove('__sectionTs__');
    return (filtered, uploadedAt, sectionTs);
  }

  Future<ServerLoadStatus?> getServerLoad() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return null;
    try {
      final data = await _action('get_server_load', {
        'user_id': ciyuanxiId,
      }, fetchTimeoutMs: 8000);
      return ServerLoadStatus.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<int> uploadFavorites(
    List<Map<String, dynamic>> favorites, {
    List<String> deletePaths = const [],
    // merge=false 为手动覆盖上传：服务端用本次上传全量替换（默认合并，自动同步不受影响）
    bool merge = true,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步收藏'));
    }
    final data = await _action('favorites_sync_upload', {
      'user_id': ciyuanxiId,
      'favorites': favorites,
      if (deletePaths.isNotEmpty) 'delete_paths': deletePaths,
      'merge': merge,
    }, fetchTimeoutMs: 15000);
    return (data['song_count'] as num?)?.toInt() ?? 0;
  }

  /// 下载云端收藏 + 删除广播账本：deletedPaths 为其他端「删除全部/删除云端」
  /// 的 path 列表，拉取端据此裁剪本地副本（向后兼容：旧服务端缺省为空）。
  Future<({List<Map<String, dynamic>> favorites, List<String> deletedPaths})>
  downloadFavorites() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步收藏'));
    }
    final data = await _action('favorites_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    return (
      favorites: ((data['favorites'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
      deletedPaths: ((data['deleted_paths'] as List?) ?? const [])
          .whereType<String>()
          .toList(),
    );
  }

  /// 上传本地密封的网盘凭据串（`xy1:<iv>:<密文>`，服务端只见密文）。
  Future<void> uploadCloudCreds(String sealed) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步网盘账号'));
    }
    await _action('cloud_creds_upload', {
      'user_id': ciyuanxiId,
      'sealed': sealed,
    }, fetchTimeoutMs: 20000);
  }

  /// 拉取云端网盘凭据串；云端无数据返回 null。
  Future<String?> downloadCloudCreds() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步网盘账号'));
    }
    final data = await _action('cloud_creds_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    final sealed = data['sealed'];
    if (sealed is String && sealed.isNotEmpty) return sealed;
    return null;
  }

  Future<int> uploadHistory(List<Map<String, dynamic>> history) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步播放历史'));
    }
    final data = await _action('history_sync_upload', {
      'user_id': ciyuanxiId,
      'history': history,
    }, fetchTimeoutMs: 30000);
    return (data['history_count'] as num?)?.toInt() ?? 0;
  }

  Future<List<Map<String, dynamic>>> downloadHistory() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步播放历史'));
    }
    final data = await _action('history_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    return ((data['history'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  Future<void> deleteCloudPlaylist(String playlistId) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    await _action('file_sync_delete_playlist', {
      'user_id': ciyuanxiId,
      'cloud_ids': [playlistId],
    }, fetchTimeoutMs: 15000);
  }

  Future<({int playlistCount, int songTotal, List<Map<String, dynamic>> idMap})>
  fileSyncUpload(
    List<Map<String, dynamic>> playlists, {
    /* merge=false 为手动覆盖上传：服务端用本次上传全量替换快照 */ bool merge = true,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    await _action('file_sync_upload_start', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 50000);
    const maxSongsPerChunk = 1500;
    final chunks = <List<Map<String, dynamic>>>[];
    var current = <Map<String, dynamic>>[];
    var currentSongs = 0;
    for (final p in playlists) {
      final songs = (p['songs'] as List?) ?? const [];
      if (current.isNotEmpty &&
          currentSongs + songs.length > maxSongsPerChunk) {
        chunks.add(current);
        current = [];
        currentSongs = 0;
      }
      current.add(p);
      currentSongs += songs.length;
    }
    if (current.isNotEmpty) chunks.add(current);
    for (var i = 0; i < chunks.length; i++) {
      await _action('file_sync_upload_chunk', {
        'user_id': ciyuanxiId,
        'chunk_index': i,
        'total_chunks': chunks.length,
        'chunk_data': chunks[i],
      }, fetchTimeoutMs: 65000);
    }
    final finish = await _action('file_sync_upload_finish', {
      'user_id': ciyuanxiId,
      'merge': merge,
    }, fetchTimeoutMs: 50000);
    final idMap = (finish['id_map'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    return (
      playlistCount: (finish['playlist_count'] as num?)?.toInt() ?? 0,
      songTotal: (finish['song_total'] as num?)?.toInt() ?? 0,
      idMap: idMap,
    );
  }

  Future<Map<String, dynamic>?> fileSyncDownload() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    final data = await _action('file_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 30000);
    return data.isEmpty ? null : data;
  }

  /// v2 下载协议：上报本地歌单概要（song_hashes），服务端算 diff 返回最小 ops。
  Future<Map<String, dynamic>> fileSyncV2DownloadOps(
    List<Map<String, dynamic>> localPlaylists,
  ) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    return _action('file_sync_v2_download_ops', {
      'user_id': ciyuanxiId,
      'local_playlists': localPlaylists,
    }, fetchTimeoutMs: 30000);
  }

  Future<void> uploadPlugin(
    Map<String, dynamic> plugin, {
    bool isFirst = false,
    List<Map<String, dynamic>>? subscriptions,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await _action('plugin_sync_upload_one', {
      'user_id': ciyuanxiId,
      'plugin': plugin,
      'is_first': isFirst,
      'subscriptions': ?subscriptions,
    }, fetchTimeoutMs: 60000);
  }

  /// 批量覆盖上传：一次请求把云端插件/订阅替换为所传全集
  ///（手动「同步至服务器」专用，替代「批量清理 + N 次 upload_one」）
  Future<void> uploadPluginsBatch(
    List<Map<String, dynamic>> plugins, {
    required List<Map<String, dynamic>> subscriptions,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await _action('plugin_sync_upload_batch', {
      'user_id': ciyuanxiId,
      'plugins': plugins,
      'subscriptions': subscriptions,
    }, fetchTimeoutMs: 115000);
  }

  Future<Map<String, dynamic>> downloadPluginSnapshot() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    return _action('plugin_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
  }

  // ==================== 插件服务（server commit 0787315） ====================
  // 统一外层 {code,msg,data} 已由 requestAction 解包，这里直接拿到 data。

  /// 脚本格式判定：data {format, name, version, author}。
  Future<Map<String, dynamic>> pluginFormatDetect(
    String script, {
    int? fetchTimeoutMs,
  }) async {
    return _action('plugin_format_detect', {
      'script': script,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 15000);
  }

  /// 订阅解析：data {isBakav2, items:[{name,version,url,platform,format,apiVersion}]}。
  Future<Map<String, dynamic>> pluginSubscriptionResolve(
    String url, {
    int? fetchTimeoutMs,
  }) async {
    return _action('plugin_subscription_resolve', {
      'url': url,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 20000);
  }

  /// 批量更新检查（1-50）：
  /// data {results:[{id,hasUpdate,newVersion,updateUrl,formatChanged,newFormat}]}。
  Future<Map<String, dynamic>> pluginUpdateCheck(
    List<Map<String, dynamic>> plugins, {
    int? fetchTimeoutMs,
  }) async {
    return _action('plugin_update_check', {
      'plugins': plugins,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 60000);
  }

  /// 格式判定规则下发：data {rulesVersion, lxPatterns, bakaV2Marker,
  /// songLevelErrorPatterns}。
  Future<Map<String, dynamic>> pluginFormatRules({int? fetchTimeoutMs}) async {
    return _action(
      'plugin_format_rules',
      {},
      fetchTimeoutMs: fetchTimeoutMs ?? 15000,
    );
  }

  Future<void> deleteCloudPlugins(List<String> pluginIds) async {
    if (pluginIds.isEmpty) return;
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await _action('plugin_sync_delete', {
      'user_id': ciyuanxiId,
      'plugin_ids': pluginIds,
    }, fetchTimeoutMs: 15000);
  }

  /// 云端订阅链接显式删除（url 维度）。云端订阅为各端并集，
  /// 本地移除时须调用否则会被其他端重新合并回来。
  Future<void> deleteCloudSubscriptions(List<String> urls) async {
    if (urls.isEmpty) return;
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await _action('plugin_sync_delete', {
      'user_id': ciyuanxiId,
      'subscription_urls': urls,
    }, fetchTimeoutMs: 15000);
  }

  static String _wallpaperString(dynamic v) => v == null ? '' : v.toString();

  static int _wallpaperInt(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) return num.tryParse(v)?.toInt() ?? 0;
    return 0;
  }

  static Map<String, dynamic> normalizeWallpaper(Map<dynamic, dynamic> w) {
    final status = w['status'];
    return {
      'id': _wallpaperInt(w['id']),
      'title': _wallpaperString(w['title']),
      'description': _wallpaperString(w['description']),
      'imageUrl': _wallpaperString(
        w['imageUrl'] ?? w['image_url'] ?? w['image'],
      ),
      'thumbnailUrl': _wallpaperString(
        w['thumbnailUrl'] ??
            w['thumbnail_url'] ??
            w['imageUrl'] ??
            w['image_url'] ??
            w['image'],
      ),
      'videoUrl': _wallpaperString(w['videoUrl'] ?? w['video_url']),
      'videoPoster': _wallpaperString(w['videoPoster'] ?? w['video_poster']),
      'videoSha256': _wallpaperString(w['videoSha256'] ?? w['video_sha256']),
      'videoDuration': _wallpaperInt(w['videoDuration'] ?? w['video_duration']),
      'videoSize': _wallpaperInt(w['videoSize'] ?? w['video_size']),
      'mediaType': _wallpaperString(w['mediaType'] ?? w['media_type']),
      'category': _wallpaperString(w['category']),
      'status': status == null ? 'pending' : _wallpaperString(status),
      'uploaderId': _wallpaperString(
        w['uploaderId'] ?? w['uploader_id'] ?? w['ciyuanxi_id'],
      ),
      'uploaderNickname': _wallpaperString(
        w['uploaderNickname'] ?? w['uploaded_by_nickname'] ?? w['nickname'],
      ),
      'createdAt': _wallpaperString(w['createdAt'] ?? w['created_at']),
    };
  }

  Future<List<Map<String, dynamic>>> fetchWallpapers() async {
    final data = await _auth.requestActionList('list_wallpapers', {
      'platform': 'mobile',
    }, fetchTimeoutMs: 15000);
    final list = data is List ? data : const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeWallpaper(m.cast<String, dynamic>()))
        .toList();
  }

  Future<List<Map<String, dynamic>>> fetchMyWallpapers() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录账号后再查看我的上传'));
    }
    final data = await _auth.requestActionList('my_wallpapers', {
      'ciyuanxi_id': ciyuanxiId,
      'platform': 'mobile',
    }, fetchTimeoutMs: 15000);
    final list = data is List ? data : const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeWallpaper(m.cast<String, dynamic>()))
        .toList();
  }

  Future<void> uploadWallpaper({
    required String title,
    required String description,
    required String category,
    required String imageData,
    String? videoData,
    int videoDuration = 0,
    String mediaType = 'video',
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录账号后再上传壁纸'));
    }
    final isVideo = videoData != null && videoData.isNotEmpty;
    await _action('upload_wallpaper', {
      'ciyuanxi_id': ciyuanxiId,
      'nickname': _auth.currentState.user?.nickname ?? '',
      'title': title,
      'description': description,
      'category': category.trim().isEmpty ? tr('用户上传') : category.trim(),
      'platform': 'mobile',
      'image_data': imageData,
      if (isVideo) 'video_data': videoData,
      if (isVideo) 'video_duration': videoDuration,
      if (isVideo) 'media_type': mediaType,
    }, fetchTimeoutMs: isVideo ? 600000 : 90000);
  }

  Future<LeaderboardData> fetchLeaderboard({
    int limit = 50,
    String period = 'total',
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    final data = await _action('get_leaderboard', {
      if (ciyuanxiId != null && ciyuanxiId.isNotEmpty)
        'ciyuanxi_id': ciyuanxiId,
      'limit': limit,
      'period': period,
    }, fetchTimeoutMs: 12000);
    // 归一化走统一后端（core leaderboard：nickname 回落、is_me 双保险、
    // total_users 回落），与桌面端共用同一语义单点
    final normalized = await frb.normalizeLeaderboard(
      payloadJson: jsonEncode(data),
      viewerCiyuanxiId: (ciyuanxiId != null && ciyuanxiId.isNotEmpty)
          ? ciyuanxiId
          : null,
    );
    return LeaderboardData.fromJson(
      jsonDecode(normalized) as Map<String, dynamic>,
    );
  }

  Future<Map<String, dynamic>> reportListenStatsDelta({
    required int deltaTotal,
    required int deltaDaily,
    int elapsedSecs = -1,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      return const {};
    }
    try {
      final data = await _action('report_listen_stats', {
        'ciyuanxi_id': ciyuanxiId,
        'stats_mode': 'delta',
        'delta_duration': deltaTotal.clamp(0, 1 << 31),
        'delta_daily_duration': deltaDaily.clamp(0, 1 << 31),
        'elapsed_secs': elapsedSecs,
        // 弱网（蜂窝信号差）下 8s 频繁超时导致回执拿不到、快照进不来，
        // 个人中心会退化为纯本地口径与排行榜脱节；放宽到与排行榜同级
      }, fetchTimeoutMs: 15000);
      final resetAt = data['reset_at'];
      if (resetAt is String && resetAt.isNotEmpty) {
        return {'resetAt': resetAt};
      }
      return {
        'total': (data['server_total_duration'] as num?)?.toInt() ?? 0,
        'daily': (data['server_daily_duration'] as num?)?.toInt() ?? 0,
        'weekly': (data['server_weekly_duration'] as num?)?.toInt() ?? 0,
        'acceptedTotal': (data['accepted_total'] as num?)?.toInt() ?? 0,
        'acceptedDaily': (data['accepted_daily'] as num?)?.toInt() ?? 0,
        'serverElapsedSecs':
            (data['server_elapsed_secs'] as num?)?.toInt() ?? -1,
      };
    } catch (_) {
      return const {};
    }
  }

  /// 听歌事件流水上报（v2：幂等事件，服务端唯一账本）。
  /// 与 reportListenStatsDelta 不同：失败直接抛异常——调用方必须区分
  /// 成功/失败来决定删不删事件队列（失败保留队列重试，幂等键保证不重报）。
  Future<Map<String, dynamic>> reportListenEvents({
    required String batchId,
    required List<Map<String, dynamic>> events,
  }) async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw StateError('未登录，听歌事件暂缓上报');
    }
    final data = await _action('report_listen_events', {
      'ciyuanxi_id': ciyuanxiId,
      'batch_id': batchId,
      'events': events,
      // 弱网（蜂窝信号差）下 8s 频繁超时导致回执拿不到、快照进不来，
      // 个人中心会退化为纯本地口径与排行榜脱节；放宽到与排行榜同级
    }, fetchTimeoutMs: 15000);
    return {
      'resetAt': (data['reset_at'] ?? '').toString(),
      'reason': (data['reason'] ?? '').toString(),
      'total': (data['server_total_duration'] as num?)?.toInt() ?? 0,
      'daily': (data['server_daily_duration'] as num?)?.toInt() ?? 0,
      'weekly': (data['server_weekly_duration'] as num?)?.toInt() ?? 0,
      'accepted': (data['accepted'] as num?)?.toInt() ?? 0,
    };
  }

  /// 纯快照拉取：零上报，云端现算值（总/今日/近七日）。失败返回空表。
  Future<Map<String, dynamic>> fetchListenStatsSummary() async {
    final ciyuanxiId = _ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      return const {};
    }
    try {
      final data = await _action('get_listen_stats_summary', {
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
      return {
        'resetAt': (data['reset_at'] ?? '').toString(),
        'total': (data['server_total_duration'] as num?)?.toInt() ?? 0,
        'daily': (data['server_daily_duration'] as num?)?.toInt() ?? 0,
        'weekly': (data['server_weekly_duration'] as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> reportAppOpen() async {
    final info = await _deviceInfo();
    await _fireAndForget('open', {
      ...info,
      'platform': 'mobile',
      'ciyuanxi_id': _ciyuanxiId ?? '',
    });
  }

  Future<void> reportSearch(
    String keyword,
    String source,
    int resultCount,
  ) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    final info = await _deviceInfo();
    await _fireAndForget('search', {
      'device_id': info['device_id'],
      'keyword': trimmed,
      'source': source,
      'result_count': resultCount,
    });
  }

  Future<void> reportInputStats(int charCount) async {
    if (charCount <= 0) return;
    final info = await _deviceInfo();
    await _fireAndForget('input_stats', {
      'device_id': info['device_id'],
      'char_count': charCount,
    });
  }

  Future<void> reportError({
    required String errorType,
    required String errorMessage,
    String errorStack = '',
    String page = '',
  }) async {
    final info = await _deviceInfo();
    await _fireAndForget('error', {
      ...info,
      'platform': hostPlatformId(),
      'error_type': errorType,
      'error_message': errorMessage,
      'error_stack': errorStack,
      'page': page,
    });
  }

  Future<void> reportUserBehavior({
    required String songId,
    required String songName,
    required String singer,
    required String songHash,
    required String source,
    required String action,
    required int listenDuration,
    required int playCount,
  }) async {
    final info = await _deviceInfo();
    await _fireAndForget('report_user_behavior', {
      ...info,
      'song_id': songId,
      'song_name': songName,
      'singer': singer,
      'song_hash': songHash,
      'source': source,
      'action': action,
      'listen_duration': listenDuration,
      'play_count': playCount,
    });
  }

  /// 主题广场：服务端只返回已过审（status=normal）的 mobile 主题。
  ///
  /// 必须走 [AuthNotifier.requestActionList]：该 action 的 `data` 是**数组**，
  /// 走 `requestAction` 会在把 `data` 转 `Map` 时抛类型错。
  Future<dynamic> listThemes({String platform = 'mobile'}) {
    return _auth.requestActionList('list_themes', {'platform': platform});
  }

  /// 我的上传：返回该弦予号上传的全部主题（服务端不过滤 status，含待审）。
  ///
  /// 同上，`data` 为数组，用 [AuthNotifier.requestActionList]。
  Future<dynamic> myThemes({
    required String ciyuanxiId,
    String platform = 'mobile',
  }) {
    return _auth.requestActionList('my_themes', {
      'ciyuanxi_id': ciyuanxiId,
      'platform': platform,
    });
  }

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
    volume: (pick('volume') as num?)?.toDouble() ?? local.volume,
    playMode: (pick('playMode') as num?)?.toInt() ?? local.playMode,
    keepScreenOn: (pick('keepScreenOn') as bool?) ?? local.keepScreenOn,
    onlineDefaultQuality:
        (pick('onlineQuality') as String?) ?? local.onlineDefaultQuality,
    libraryMinDurationSeconds:
        (pick('libraryMinDurationSeconds') as num?)?.toInt() ??
        local.libraryMinDurationSeconds,
    libraryMinFileSizeMb:
        (pick('libraryMinFileSizeMb') as num?)?.toDouble() ??
        local.libraryMinFileSizeMb,
    showLyricsTranslation:
        (pick('showLyricsTranslation') as bool?) ?? local.showLyricsTranslation,
    lyricFontSize:
        ((pick('lyricFontSize') as num?)?.toInt())?.clamp(0, 3) ??
        local.lyricFontSize,
    lyricOffsetMs:
        ((pick('lyricOffsetMs') as num?)?.toInt())?.clamp(-100, 100) ??
        local.lyricOffsetMs,
    streamCacheSizeMB:
        ((pick('streamCacheSizeMB') as num?)?.toInt())?.clamp(0, 2000) ??
        local.streamCacheSizeMB,
    autoResumeAfterInterruption:
        (pick('autoResumeAfterInterruption') as bool?) ??
        local.autoResumeAfterInterruption,
    showRealQualitySizes:
        (pick('showRealQualitySizes') as bool?) ?? local.showRealQualitySizes,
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

// ==================== mobileExtras 编解码 ====================
//
// 覆盖移动端 AppSettings 中除以下字段外的全部设置：
//   1) settingsToSyncMap 已有的扁平 15 字段 / audio 分节 / sharePlaybackFailureBehavior
//      （避免同一字段双份真值）；
//   2) 设备本地字段，恒以本端为准，刻意不同步：lastTab（会话状态）、
//      customBackground（本地资源）、downloadPath（设备目录）、
//      lyricFontName/lyricFontPath（本机文件）、usbExclusiveDeviceId（设备绑定）、
//      floatingLyricsX/Y（屏幕尺寸相关坐标）、appLockEnabled（本机生物识别）、
//      scanFormats（本机曲库）、watchLinkCloudKey（密钥不上云）、
//      watchLinkAskGranted（本机授权）。
// 枚举按 .name 编解码，解码失败回落本地值（copyWith 传 null 即保持原值）。

class _ExtraField {
  final String key;
  final Object? Function(AppSettings) get;
  final AppSettings Function(AppSettings base, Object? cloud) set;
  const _ExtraField(this.key, this.get, this.set);
}

bool? _bOf(Object? v) => v is bool ? v : null;
int? _iOf(Object? v) => v is num ? v.toInt() : null;
double? _dOf(Object? v) => v is num ? v.toDouble() : null;
String? _sOf(Object? v) => v is String ? v : null;
List<String>? _lOf(Object? v) =>
    v is List ? v.map((e) => e.toString()).toList() : null;

T _eOf<T extends Enum>(List<T> values, Object? v, T fallback) =>
    v is String ? (values.asNameMap()[v] ?? fallback) : fallback;

final List<_ExtraField> _mobileExtrasCodec = [
  // --- 通用 / 列表 ---
  _ExtraField(
    'enableScrollToTopButton',
    (s) => s.enableScrollToTopButton,
    (s, v) => s.copyWith(enableScrollToTopButton: _bOf(v)),
  ),
  _ExtraField(
    'showLyricsRomaji',
    (s) => s.showLyricsRomaji,
    (s, v) => s.copyWith(showLyricsRomaji: _bOf(v)),
  ),
  _ExtraField(
    'lyricBlur',
    (s) => s.lyricBlur,
    (s, v) => s.copyWith(lyricBlur: _bOf(v)),
  ),
  _ExtraField(
    'songClickAction',
    (s) => s.songClickAction,
    (s, v) => s.copyWith(songClickAction: _sOf(v)),
  ),
  _ExtraField(
    'enablePredictiveBack',
    (s) => s.enablePredictiveBack,
    (s, v) => s.copyWith(enablePredictiveBack: _bOf(v)),
  ),
  _ExtraField(
    'language',
    (s) => s.language.name,
    (s, v) =>
        s.copyWith(language: _eOf(AppLanguage.values, v, AppLanguage.system)),
  ),
  _ExtraField(
    'listSize',
    (s) => s.listSize.name,
    (s, v) => s.copyWith(listSize: _eOf(ListSize.values, v, ListSize.medium)),
  ),
  _ExtraField(
    'fontSize',
    (s) => s.fontSize.name,
    (s, v) =>
        s.copyWith(fontSize: _eOf(AppFontSize.values, v, AppFontSize.system)),
  ),
  _ExtraField(
    'uiScaleIndex',
    (s) => s.uiScaleIndex,
    (s, v) => s.copyWith(uiScaleIndex: _iOf(v)),
  ),
  _ExtraField(
    'uiScaleUnified',
    (s) => s.uiScaleUnified,
    (s, v) => s.copyWith(uiScaleUnified: _bOf(v)),
  ),
  _ExtraField(
    'uiScaleIndexLandscape',
    (s) => s.uiScaleIndexLandscape,
    (s, v) => s.copyWith(uiScaleIndexLandscape: _iOf(v)),
  ),
  _ExtraField(
    'hapticStrength',
    (s) => s.hapticStrength,
    (s, v) => s.copyWith(hapticStrength: _iOf(v)),
  ),
  _ExtraField(
    'performanceMode',
    (s) => s.performanceMode.name,
    (s, v) => s.copyWith(
      performanceMode: _eOf(PerformanceMode.values, v, PerformanceMode.auto),
    ),
  ),
  _ExtraField(
    'updateCheckMode',
    (s) => s.updateCheckMode,
    (s, v) => s.copyWith(updateCheckMode: _sOf(v)),
  ),
  // --- 外观 / 玻璃质感 ---
  _ExtraField(
    'liquidGlass',
    (s) => s.liquidGlass,
    (s, v) => s.copyWith(liquidGlass: _bOf(v)),
  ),
  _ExtraField(
    'playerLiquidGlass',
    (s) => s.playerLiquidGlass,
    (s, v) => s.copyWith(playerLiquidGlass: _bOf(v)),
  ),
  _ExtraField(
    'playerFlowingBackground',
    (s) => s.playerFlowingBackground,
    (s, v) => s.copyWith(playerFlowingBackground: _bOf(v)),
  ),
  _ExtraField(
    'frostedGlass',
    (s) => s.frostedGlass,
    (s, v) => s.copyWith(frostedGlass: _bOf(v)),
  ),
  _ExtraField(
    'frostedGlassLevel',
    (s) => s.frostedGlassLevel.name,
    (s, v) => s.copyWith(
      frostedGlassLevel: _eOf(
        FrostedGlassLevel.values,
        v,
        FrostedGlassLevel.medium,
      ),
    ),
  ),
  _ExtraField(
    'liquidGlassQuality',
    (s) => s.liquidGlassQuality.name,
    (s, v) => s.copyWith(
      liquidGlassQuality: _eOf(
        LiquidGlassQuality.values,
        v,
        LiquidGlassQuality.medium,
      ),
    ),
  ),
  _ExtraField(
    'playerStyle',
    (s) => s.playerStyle.name,
    (s, v) => s.copyWith(
      playerStyle: _eOf(PlayerStyle.values, v, PlayerStyle.traditional),
    ),
  ),
  _ExtraField(
    'immersiveCover',
    (s) => s.immersiveCover,
    (s, v) => s.copyWith(immersiveCover: _bOf(v)),
  ),
  // --- 导航 / 布局 ---
  _ExtraField(
    'floatingNavBar',
    (s) => s.floatingNavBar,
    (s, v) => s.copyWith(floatingNavBar: _bOf(v)),
  ),
  _ExtraField(
    'floatingSearchBar',
    (s) => s.floatingSearchBar,
    (s, v) => s.copyWith(floatingSearchBar: _bOf(v)),
  ),
  _ExtraField(
    'navShowPlugins',
    (s) => s.navShowPlugins,
    (s, v) => s.copyWith(navShowPlugins: _bOf(v)),
  ),
  _ExtraField(
    'navOrderPortrait',
    (s) => s.navOrderPortrait,
    (s, v) => s.copyWith(navOrderPortrait: _lOf(v)),
  ),
  _ExtraField(
    'navOrderLandscape',
    (s) => s.navOrderLandscape,
    (s, v) => s.copyWith(navOrderLandscape: _lOf(v)),
  ),
  _ExtraField(
    'navBarPosition',
    (s) => s.navBarPosition.name,
    (s, v) => s.copyWith(
      navBarPosition: _eOf(NavBarPosition.values, v, NavBarPosition.bottom),
    ),
  ),
  _ExtraField(
    'pageTransitionStyle',
    (s) => s.pageTransitionStyle.name,
    (s, v) => s.copyWith(
      pageTransitionStyle: _eOf(
        PageTransitionStyle.values,
        v,
        PageTransitionStyle.cover,
      ),
    ),
  ),
  _ExtraField(
    'landscapeTransitionEnabled',
    (s) => s.landscapeTransitionEnabled,
    (s, v) => s.copyWith(landscapeTransitionEnabled: _bOf(v)),
  ),
  _ExtraField(
    'sideBarExpandDirection',
    (s) => s.sideBarExpandDirection.name,
    (s, v) => s.copyWith(
      sideBarExpandDirection: _eOf(
        SideBarExpandDirection.values,
        v,
        SideBarExpandDirection.down,
      ),
    ),
  ),
  _ExtraField(
    'landscapeAutoHideChrome',
    (s) => s.landscapeAutoHideChrome,
    (s, v) => s.copyWith(landscapeAutoHideChrome: _bOf(v)),
  ),
  _ExtraField(
    'landscapeTapToHideChrome',
    (s) => s.landscapeTapToHideChrome,
    (s, v) => s.copyWith(landscapeTapToHideChrome: _bOf(v)),
  ),
  _ExtraField(
    'landscapeBarSize',
    (s) => s.landscapeBarSize,
    (s, v) => s.copyWith(landscapeBarSize: _iOf(v)),
  ),
  _ExtraField(
    'miniBarLockPortrait',
    (s) => s.miniBarLockPortrait,
    (s, v) => s.copyWith(miniBarLockPortrait: _bOf(v)),
  ),
  _ExtraField(
    'miniBarLockLandscape',
    (s) => s.miniBarLockLandscape,
    (s, v) => s.copyWith(miniBarLockLandscape: _bOf(v)),
  ),
  // --- 歌词 ---
  _ExtraField(
    'lyricAlignment',
    (s) => s.lyricAlignment,
    (s, v) => s.copyWith(lyricAlignment: _sOf(v)),
  ),
  // --- 桌面歌词 ---
  _ExtraField(
    'floatingLyricsEnabled',
    (s) => s.floatingLyricsEnabled,
    (s, v) => s.copyWith(floatingLyricsEnabled: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsLocked',
    (s) => s.floatingLyricsLocked,
    (s, v) => s.copyWith(floatingLyricsLocked: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsTextColor',
    (s) => s.floatingLyricsTextColor,
    (s, v) => s.copyWith(floatingLyricsTextColor: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsUnplayedColor',
    (s) => s.floatingLyricsUnplayedColor,
    (s, v) => s.copyWith(floatingLyricsUnplayedColor: _iOf(v)),
  ),
  _ExtraField(
    'lyricsPlayedColor',
    (s) => s.lyricsPlayedColor,
    (s, v) => s.copyWith(lyricsPlayedColor: _iOf(v)),
  ),
  _ExtraField(
    'lyricsUnplayedColor',
    (s) => s.lyricsUnplayedColor,
    (s, v) => s.copyWith(lyricsUnplayedColor: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsOpacity',
    (s) => s.floatingLyricsOpacity,
    (s, v) => s.copyWith(floatingLyricsOpacity: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsFontScale',
    (s) => s.floatingLyricsFontScale,
    (s, v) => s.copyWith(floatingLyricsFontScale: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsSecondaryScale',
    (s) => s.floatingLyricsSecondaryScale,
    (s, v) => s.copyWith(floatingLyricsSecondaryScale: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowTranslation',
    (s) => s.floatingLyricsShowTranslation,
    (s, v) => s.copyWith(floatingLyricsShowTranslation: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowNextLine',
    (s) => s.floatingLyricsShowNextLine,
    (s, v) => s.copyWith(floatingLyricsShowNextLine: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowRomanization',
    (s) => s.floatingLyricsShowRomanization,
    (s, v) => s.copyWith(floatingLyricsShowRomanization: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowBackground',
    (s) => s.floatingLyricsShowBackground,
    (s, v) => s.copyWith(floatingLyricsShowBackground: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsHideWhenPaused',
    (s) => s.floatingLyricsHideWhenPaused,
    (s, v) => s.copyWith(floatingLyricsHideWhenPaused: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsHideInLandscape',
    (s) => s.floatingLyricsHideInLandscape,
    (s, v) => s.copyWith(floatingLyricsHideInLandscape: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsWidthPercent',
    (s) => s.floatingLyricsWidthPercent,
    (s, v) => s.copyWith(floatingLyricsWidthPercent: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsUseLyricFont',
    (s) => s.floatingLyricsUseLyricFont,
    (s, v) => s.copyWith(floatingLyricsUseLyricFont: _bOf(v)),
  ),
  _ExtraField(
    'statusBarLyricsEnabled',
    (s) => s.statusBarLyricsEnabled,
    (s, v) => s.copyWith(statusBarLyricsEnabled: _bOf(v)),
  ),
  // --- 蓝牙 / 播放行为 ---
  _ExtraField(
    'bluetoothLyricsEnabled',
    (s) => s.bluetoothLyricsEnabled,
    (s, v) => s.copyWith(bluetoothLyricsEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bluetoothLyricsAutoEnabled',
    (s) => s.bluetoothLyricsAutoEnabled,
    (s, v) => s.copyWith(bluetoothLyricsAutoEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bluetoothAutoResumeEnabled',
    (s) => s.bluetoothAutoResumeEnabled,
    (s, v) => s.copyWith(bluetoothAutoResumeEnabled: _bOf(v)),
  ),
  _ExtraField(
    'autoPlayOnLaunch',
    (s) => s.autoPlayOnLaunch,
    (s, v) => s.copyWith(autoPlayOnLaunch: _bOf(v)),
  ),
  _ExtraField(
    'simultaneousPlaybackEnabled',
    (s) => s.simultaneousPlaybackEnabled,
    (s, v) => s.copyWith(simultaneousPlaybackEnabled: _bOf(v)),
  ),
  // --- 播放引擎（除 audio 分节已含字段外） ---
  _ExtraField(
    'usbExclusiveOutput',
    (s) => s.usbExclusiveOutput,
    (s, v) => s.copyWith(usbExclusiveOutput: _bOf(v)),
  ),
  _ExtraField(
    'dspEngineEnabled',
    (s) => s.dspEngineEnabled,
    (s, v) => s.copyWith(dspEngineEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bitPerfectOutput',
    (s) => s.bitPerfectOutput,
    (s, v) => s.copyWith(bitPerfectOutput: _bOf(v)),
  ),
  _ExtraField(
    'dsdNativePassthrough',
    (s) => s.dsdNativePassthrough,
    (s, v) => s.copyWith(dsdNativePassthrough: _bOf(v)),
  ),
  _ExtraField(
    'honorHiResEnabled',
    (s) => s.honorHiResEnabled,
    (s, v) => s.copyWith(honorHiResEnabled: _bOf(v)),
  ),
  _ExtraField(
    'volumeBalanceEnabled',
    (s) => s.volumeBalanceEnabled,
    (s, v) => s.copyWith(volumeBalanceEnabled: _bOf(v)),
  ),
  _ExtraField(
    'volumeBalanceGainOffsetDb',
    (s) => s.volumeBalanceGainOffsetDb,
    (s, v) => s.copyWith(volumeBalanceGainOffsetDb: _dOf(v)),
  ),
  _ExtraField(
    'volumeBalancePreventClipping',
    (s) => s.volumeBalancePreventClipping,
    (s, v) => s.copyWith(volumeBalancePreventClipping: _bOf(v)),
  ),
  // --- 在线播放 ---
  _ExtraField(
    'onlineFailureBehavior',
    (s) => s.onlineFailureBehavior,
    (s, v) => s.copyWith(onlineFailureBehavior: _sOf(v)),
  ),
  _ExtraField(
    'onlineQualityFallbackBehavior',
    (s) => s.onlineQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'preferredOnlineSource',
    (s) => s.preferredOnlineSource,
    (s, v) => s.copyWith(preferredOnlineSource: _sOf(v)),
  ),
  _ExtraField(
    'showRealSourceName',
    (s) => s.showRealSourceName,
    (s, v) => s.copyWith(showRealSourceName: _bOf(v)),
  ),
  // --- 下载 ---
  _ExtraField(
    'downloadConcurrency',
    (s) => s.downloadConcurrency,
    (s, v) => s.copyWith(downloadConcurrency: _iOf(v)),
  ),
  _ExtraField(
    'overwriteExisting',
    (s) => s.overwriteExisting,
    (s, v) => s.copyWith(overwriteExisting: _bOf(v)),
  ),
  _ExtraField(
    'downloadFileNameStyle',
    (s) => s.downloadFileNameStyle,
    (s, v) => s.copyWith(downloadFileNameStyle: _sOf(v)),
  ),
  _ExtraField(
    'embedDownloadMetadata',
    (s) => s.embedDownloadMetadata,
    (s, v) => s.copyWith(embedDownloadMetadata: _bOf(v)),
  ),
  _ExtraField(
    'embedDownloadLyrics',
    (s) => s.embedDownloadLyrics,
    (s, v) => s.copyWith(embedDownloadLyrics: _bOf(v)),
  ),
  _ExtraField(
    'embedDownloadCover',
    (s) => s.embedDownloadCover,
    (s, v) => s.copyWith(embedDownloadCover: _bOf(v)),
  ),
  _ExtraField(
    'downloadBehavior',
    (s) => s.downloadBehavior,
    (s, v) => s.copyWith(downloadBehavior: _sOf(v)),
  ),
  _ExtraField(
    'downloadQualityFallbackBehavior',
    (s) => s.downloadQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'onlineDefaultMvQuality',
    (s) => s.onlineDefaultMvQuality,
    (s, v) => s.copyWith(onlineDefaultMvQuality: _sOf(v)),
  ),
  _ExtraField(
    'onlineMvQualityFallbackBehavior',
    (s) => s.onlineMvQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineMvQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'downloadMvQuality',
    (s) => s.downloadMvQuality,
    (s, v) => s.copyWith(downloadMvQuality: _sOf(v)),
  ),
  _ExtraField(
    'downloadMvQualityFallbackBehavior',
    (s) => s.downloadMvQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadMvQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'keepSourceFilename',
    (s) => s.keepSourceFilename,
    (s, v) => s.copyWith(keepSourceFilename: _bOf(v)),
  ),
  _ExtraField(
    'downloadLyricsFormat',
    (s) => s.downloadLyricsFormat,
    (s, v) => s.copyWith(downloadLyricsFormat: _sOf(v)),
  ),
  _ExtraField(
    'downloadLyricsStyle',
    (s) => s.downloadLyricsStyle,
    (s, v) => s.copyWith(downloadLyricsStyle: _sOf(v)),
  ),
  // --- 缓存 / 分享 / 投放 ---
  _ExtraField(
    'shareLinkValidityMinutes',
    (s) => s.shareLinkValidityMinutes,
    (s, v) => s.copyWith(shareLinkValidityMinutes: _iOf(v)),
  ),
  _ExtraField(
    'dlnaRendererEnabled',
    (s) => s.dlnaRendererEnabled,
    (s, v) => s.copyWith(dlnaRendererEnabled: _bOf(v)),
  ),
  _ExtraField(
    'dlnaRendererName',
    (s) => s.dlnaRendererName,
    (s, v) => s.copyWith(dlnaRendererName: _sOf(v)),
  ),
  // --- 手表联动 ---
  _ExtraField(
    'watchLinkageEnabled',
    (s) => s.watchLinkageEnabled,
    (s, v) => s.copyWith(watchLinkageEnabled: _bOf(v)),
  ),
  _ExtraField(
    'watchLinkTransferMode',
    (s) => s.watchLinkTransferMode,
    (s, v) => s.copyWith(watchLinkTransferMode: _sOf(v)),
  ),
  _ExtraField(
    'watchLinkAutoTransfer',
    (s) => s.watchLinkAutoTransfer,
    (s, v) => s.copyWith(watchLinkAutoTransfer: _bOf(v)),
  ),
  _ExtraField(
    'watchLinkAskDate',
    (s) => s.watchLinkAskDate,
    (s, v) => s.copyWith(watchLinkAskDate: _sOf(v)),
  ),
  _ExtraField(
    'watchLinkCloudEnabled',
    (s) => s.watchLinkCloudEnabled,
    (s, v) => s.copyWith(watchLinkCloudEnabled: _bOf(v)),
  ),
];

/// mobileExtras 分节载荷（枚举按 .name 序列化）
Map<String, dynamic> mobileExtrasToSyncMap(AppSettings s) => {
  for (final f in _mobileExtrasCodec) f.key: f.get(s),
};

Map<String, Object?> normalizeCloudSettingsMap(Map<String, dynamic> cloud) {
  Object? pick(String flatKey, [String? nestedPath]) {
    final flat = cloud[flatKey];
    if (flat != null) return flat;
    if (nestedPath == null) return null;
    Object? cur = cloud;
    for (final p in nestedPath.split('.')) {
      if (cur is Map) {
        cur = cur[p];
      } else {
        return null;
      }
    }
    return cur;
  }

  int? accentColorOf(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) {
      var hex = v.trim().replaceFirst('#', '').replaceFirst('0x', '');
      if (hex.length == 6) hex = 'FF$hex';
      return int.tryParse(hex, radix: 16);
    }
    return null;
  }

  int? themeModeOf(Object? v) {
    if (v is int) return v;
    if (v is String) {
      return switch (v) {
        'light' => 1,
        'dark' => 2,
        'system' => 0,
        _ => null,
      };
    }
    return null;
  }

  bool? boolOf(Object? v) => v is bool ? v : null;
  String? strOf(Object? v) => v is String ? v : null;

  return {
    // 平台层字段（公共 12 字段走 settings_common.json，见 applyCommonSettings）
    'lyricsKeepScreenOn': boolOf(pick('lyricsKeepScreenOn')),
    'themeMode': themeModeOf(pick('themeMode', 'theme.mode')),
    'accentColor': accentColorOf(pick('accentColor', 'theme.accentColor')),
    'showQualityBadges': boolOf(pick('showQualityBadges')),
    'enableWordEffect': boolOf(
      pick('enableWordEffect', 'lyrics.enableWordEffect'),
    ),
    'downloadQuality': strOf(pick('downloadQuality', 'download.quality')),
    'downloadLyrics': boolOf(pick('downloadLyrics')),
    'organizeRule': strOf(pick('organizeRule')),
    'crossfadeEnabled': boolOf(
      pick('crossfadeEnabled', 'audio.crossfadeEnabled'),
    ),
    'crossfadeSeconds':
        (pick('crossfadeSeconds', 'audio.crossfadeSeconds') as num?)?.toInt(),
    'skipSilenceEnabled': boolOf(
      pick('skipSilenceEnabled', 'audio.skipSilenceEnabled'),
    ),
    'skipSilenceThresholdDb':
        (pick('skipSilenceThresholdDb', 'audio.skipSilenceThresholdDb') as num?)
            ?.toDouble(),
    'skipSilenceKeepMs':
        (pick('skipSilenceKeepMs', 'audio.skipSilenceKeepMs') as num?)?.toInt(),
    'sharePlaybackFailureBehavior': strOf(pick('sharePlaybackFailureBehavior')),
    'mobileExtras': cloud['mobileExtras'] is Map
        ? (cloud['mobileExtras'] as Map).cast<String, dynamic>()
        : null,
  };
}

AppSettings applySyncedSettings(AppSettings local, Map<String, dynamic> cloud) {
  final m = normalizeCloudSettingsMap(cloud);
  // mobileExtras 分节先按编解码表逐字段落地（缺失/非法字段保持本地值），
  // 再由下方 copyWith 链覆盖扁平字段。
  var base = local;
  final extras = m['mobileExtras'] as Map<String, dynamic>?;
  if (extras != null) {
    for (final f in _mobileExtrasCodec) {
      if (!extras.containsKey(f.key)) continue;
      base = f.set(base, extras[f.key]);
    }
  }
  final themeIdx = m['themeMode'] as int?;
  final maxIdx = ThemeModePreference.values.length - 1;
  return base.copyWith(
    lyricsKeepScreenOn:
        (m['lyricsKeepScreenOn'] as bool?) ?? base.lyricsKeepScreenOn,
    themeMode: themeIdx == null
        ? base.themeMode
        : ThemeModePreference.values[themeIdx.clamp(0, maxIdx)],
    accentColor: (m['accentColor'] as int?) ?? base.accentColor,
    showQualityBadges:
        (m['showQualityBadges'] as bool?) ?? base.showQualityBadges,
    enableWordEffect: (m['enableWordEffect'] as bool?) ?? base.enableWordEffect,
    downloadQuality: (m['downloadQuality'] as String?) ?? base.downloadQuality,
    downloadLyrics: (m['downloadLyrics'] as bool?) ?? base.downloadLyrics,
    organizeRule: (m['organizeRule'] as String?) ?? base.organizeRule,
    crossfadeEnabled: (m['crossfadeEnabled'] as bool?) ?? base.crossfadeEnabled,
    crossfadeSeconds: (m['crossfadeSeconds'] as int?) ?? base.crossfadeSeconds,
    skipSilenceEnabled:
        (m['skipSilenceEnabled'] as bool?) ?? base.skipSilenceEnabled,
    skipSilenceThresholdDb:
        (m['skipSilenceThresholdDb'] as double?) ?? base.skipSilenceThresholdDb,
    skipSilenceKeepMs:
        (m['skipSilenceKeepMs'] as int?) ?? base.skipSilenceKeepMs,
    sharePlaybackFailureBehavior:
        (m['sharePlaybackFailureBehavior'] as String?) ??
        base.sharePlaybackFailureBehavior,
  );
}

bool areSettingsEqual(AppSettings local, Map<String, dynamic> cloud) {
  final localMap = settingsToSyncMap(local);
  final m = normalizeCloudSettingsMap(cloud);
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  for (final entry in localMap.entries) {
    final cloudVal = m[entry.key];
    if (cloudVal == null) continue;
    if (!sameValue(cloudVal, entry.value)) return false;
  }
  return true;
}

// ==================== 设置分节时间戳账本（对齐桌面端 sectionChangeTracker） ====================
//
// 设置分节 LWW 账本（对齐桌面端 sectionChangeTracker），三层模型：
//   - 公共层 settings_common.json：kCommonSettingKeys 逐字段 LWW（账本
//     xianyu_common_ts_v1，键为 canonical 字段名）；
//   - 平台层 settings_mobile.json：移动端特有分节（扁平字段 + audio +
//     mobileExtras，账本 xianyu_settings_section_ts_v1）；
//   - 设备本地字段不参与同步。
//
// 设置按分节做 LWW（新者优先）：本端 patch 过的
// 分节记为「本地较新」，上传时账本以 __sectionTs__ 随载荷带到云端；下载时逐分节
// 对比时间戳，云端较新的分节才落地本地，避免旧端全量上传反向覆盖他端新改的设置。
// 云端下载合并与整机恢复走 SettingsStore.save（不经 [markSettingsSectionsChanged]），
// 不会把云端值误标成本地变更。

const String _settingsSectionTsKey = 'xianyu_settings_section_ts_v1';
const String _commonSectionTsKey = 'xianyu_common_ts_v1';

/// 云端快照里的分节时间戳账本（宽松清洗，非法条目丢弃）
Map<String, int>? sanitizeSectionTs(Object? candidate) {
  if (candidate is! Map) return null;
  final table = <String, int>{};
  candidate.forEach((key, value) {
    if (key is String && key.isNotEmpty && value is num && value > 0) {
      table[key] = value.toInt();
    }
  });
  return table.isEmpty ? null : table;
}

Future<Map<String, int>> readSettingsSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_settingsSectionTsKey);
  // 必须返回可变 map：writeSettingsSectionTs / markSettingsSectionsChanged
  // 会原地写入，const {} 会让首次写账本抛
  // "Unsupported operation: Cannot modify unmodifiable map"（移动端设置
  // 上传因此永久失败，用户反馈 bin283543：PC 上传设置后移动端卡上传）
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

/// 分节打点防抖：每次设置变更都会打点（SettingsStore.update），高频变更
/// （拖滑条/批量恢复）下逐次「读表-改-写表」×2 造成大量 prefs IO 且并发
/// 调用存在读改写竞态。改为 pending 集合合并 + 250ms 尾随落账；同步流程
/// 读账本前须先 [flushPendingSectionMarks]。
final Map<String, int> _pendingCommonSectionMarks = {};
final Map<String, int> _pendingPlatformSectionMarks = {};
Timer? _sectionMarkFlushTimer;

/// 记录分节本地变更（同一批 keys 共用同一时间戳）；keys 为空时不动账本。
/// 公共字段（canonical 键）路由到公共层账本，其余写平台层账本。
/// 实际落账由 [flushPendingSectionMarks] 合并执行（250ms 尾随防抖）。
void markSettingsSectionsChanged(Iterable<String> keys, {int? at}) {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  var scheduled = false;
  for (final k in keys) {
    if (k.isEmpty) continue;
    if (isCommonSettingKey(k)) {
      _pendingCommonSectionMarks[k] = ts;
    } else {
      _pendingPlatformSectionMarks[k] = ts;
    }
    scheduled = true;
  }
  if (!scheduled) return;
  _sectionMarkFlushTimer ??= Timer(const Duration(milliseconds: 250), () {
    unawaited(flushPendingSectionMarks());
  });
}

/// 把 pending 打点合并落账（同步流程读账本前调用；返回完成即账本最新）。
Future<void> flushPendingSectionMarks() async {
  _sectionMarkFlushTimer?.cancel();
  _sectionMarkFlushTimer = null;
  if (_pendingCommonSectionMarks.isEmpty &&
      _pendingPlatformSectionMarks.isEmpty) {
    return;
  }
  final common = Map<String, int>.from(_pendingCommonSectionMarks);
  final platform = Map<String, int>.from(_pendingPlatformSectionMarks);
  _pendingCommonSectionMarks.clear();
  _pendingPlatformSectionMarks.clear();
  if (common.isNotEmpty) {
    final commonTable = Map<String, int>.from(await readCommonSectionTs());
    commonTable.addAll(common);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_commonSectionTsKey, jsonEncode(commonTable));
  }
  if (platform.isEmpty) return;
  final table = Map<String, int>.from(await readSettingsSectionTs());
  table.addAll(platform);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(table));
}

/// 公共层账本（canonical 字段 → 最近一次本端变更/采纳时刻）
Future<Map<String, int>> readCommonSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_commonSectionTsKey);
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

Future<void> writeCommonSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readCommonSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_commonSectionTsKey, jsonEncode(merged));
}

/// 按映射写入分节时间戳（合并语义，用于同步后对齐账本）；非法值忽略
Future<void> writeSettingsSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readSettingsSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(merged));
}

/// 全分节时间戳（本端时刻），用于「保留本地」整体上传前对齐账本
Future<Map<String, int>> buildFullSettingsSectionTs(
  AppSettings settings, {
  int? at,
}) async {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  return {for (final key in settingsToSyncMap(settings).keys) key: ts};
}

/// 对比两次设置快照，返回实际变更的同步分节（供本地变更打点）。
/// 嵌套 map 分节（audio）按内容深比较，避免 Dart map 引用相等导致误打点。
List<String> changedSyncableSettingKeys(AppSettings prev, AppSettings next) {
  final a = settingsToSyncMap(prev);
  final b = settingsToSyncMap(next);
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  return [
    for (final entry in a.entries)
      if (!sameValue(b[entry.key], entry.value)) entry.key,
  ];
}
