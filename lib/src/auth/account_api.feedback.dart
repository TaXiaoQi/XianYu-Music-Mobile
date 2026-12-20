part of 'account_api.dart';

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
}
