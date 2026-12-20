part of 'auth_provider.dart';

extension AuthNotifierPart2 on AuthNotifier {
  /// 「被扫端」：轮询本机二维码登录状态；logged_in 时直接持久化登录态
  /// （与 user_login 同一响应结构，复用 _saveAuth）。单次失败抛
  /// AuthException，由调用方决定忽略（网络抖动）或判过期。
  Future<TvLoginPollStatus> pollTvLoginStatus(String code) async {
    final data = await requestAction('poll_tv_login_status', {
      'code': code.trim(),
      'device_id': await _deviceId(),
    });
    final status = (data['status'] ?? 'pending').toString();
    if (status == 'logged_in') {
      final token = (data['token'] ?? '').toString();
      if (token.isEmpty) throw AuthException(tr('登录响应无效'));
      await _saveAuth(token, data);
    }
    return TvLoginPollStatus(status: status);
  }

  void setError(String message) {
    _extState = _extState.copyWith(loading: false, error: message);
  }

  void clearError() {
    if (_extState.error == null) return;
    _extState = _extState.copyWith(clearError: true);
  }

  Future<void> logout() async {
    try {
      final dir = await _dataDir();
      await authClearCredentials(dataDir: dir);
    } catch (e) {
      AppLog.debug('auth', '登出时清理本地凭据失败: $e');
    }
    _token = null;
    _extState = const AuthState();
  }

  Future<void> updateNicknameLocally(String newNickname) async {
    final user = _extState.user;
    final token = _token;
    if (user == null || token == null || token.isEmpty) return;
    final next = AuthUser(
      id: user.id,
      username: user.username,
      nickname: newNickname,
      email: user.email,
      avatar: user.avatar,
      ciyuanxiId: user.ciyuanxiId,
      role: user.role,
    );
    await _persistAuth(token, next);
  }

  Future<String> updateCiyuanxiId({
    required String oldCiyuanxiId,
    required String newCiyuanxiId,
    required String password,
  }) async {
    final data = await requestAction('update_ciyuanxi_id', {
      'ciyuanxi_id': oldCiyuanxiId,
      'new_ciyuanxi_id': newCiyuanxiId,
      'password': password,
    });
    final newId = (data['ciyuanxi_id'] ?? newCiyuanxiId).toString();
    final user = _extState.user;
    if (user != null) {
      await _persistAuth(
        _token ?? '',
        AuthUser(
          id: user.id,
          username: user.username,
          nickname: user.nickname,
          email: user.email,
          avatar: user.avatar,
          ciyuanxiId: newId,
          role: user.role,
        ),
      );
    }
    return newId;
  }

  Future<String> bindEmail({
    required String ciyuanxiId,
    required String email,
    required String verifyCode,
  }) async {
    final data = await requestAction('bind_email', {
      'ciyuanxi_id': ciyuanxiId,
      'email': email,
      'verify_code': verifyCode,
    });
    final bound = (data['email'] ?? email).toString();
    final user = _extState.user;
    if (user != null) {
      await _persistAuth(
        _token ?? '',
        AuthUser(
          id: user.id,
          username: user.username,
          nickname: user.nickname,
          email: bound,
          avatar: user.avatar,
          ciyuanxiId: user.ciyuanxiId,
          role: user.role,
        ),
      );
    }
    return bound;
  }

  Future<void> resetPassword({
    required String email,
    required String verifyCode,
    required String newPassword,
    HumanCaptchaPayload? captcha,
  }) async {
    await requestAction('reset_password', {
      'email': email,
      'verify_code': verifyCode,
      'new_password': newPassword,
      if (captcha != null) ...captcha.toBodyFields(),
    });
  }

  Future<void> preVerifyDeleteAccount({
    required String verifyCode,
    required String password,
  }) async {
    final user = _extState.user;
    if (user == null) throw AuthException(tr('未登录'));
    final ciyuanxiId = user.ciyuanxiId ?? user.id;
    if (ciyuanxiId.isEmpty) throw AuthException(tr('未获取到当前账号信息，请重新登录'));
    if (password.isEmpty) throw AuthException(tr('请输入登录密码'));
    if (verifyCode.isEmpty) throw AuthException(tr('请输入邮箱验证码'));
    await requestAction('preverify_delete_account', {
      'ciyuanxi_id': ciyuanxiId,
      'email': user.email,
      'verify_code': verifyCode,
      'password': password,
    });
  }

  Future<void> deleteAccount({
    required String verifyCode,
    required String password,
  }) async {
    final user = _extState.user;
    if (user == null) throw AuthException(tr('未登录'));
    final ciyuanxiId = user.ciyuanxiId ?? user.id;
    if (ciyuanxiId.isEmpty) throw AuthException(tr('未获取到当前账号信息，请重新登录'));
    if (password.isEmpty) throw AuthException(tr('请输入登录密码'));
    await requestAction('delete_account', {
      'ciyuanxi_id': ciyuanxiId,
      'email': user.email,
      'verify_code': verifyCode,
      'password': password,
    });
    await logout();
  }

  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
    required String code,
  }) async {
    final user = _extState.user;
    final ciyuanxiId = user?.ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('未获取到弦予号，无法修改密码，请重新登录'));
    }
    await requestAction('change_password', {
      'ciyuanxi_id': ciyuanxiId,
      'old_password': oldPassword,
      'new_password': newPassword,
      'code': code,
    });
  }

  Future<AuthUser?> getProfile() async {
    final user = _extState.user;
    if (user == null) return null;
    try {
      final data = await requestAction('get_user_info', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      }, fetchTimeoutMs: 15000);
      final next = AuthUser.fromJson(data);
      final token = _token;
      if (token != null && token.isNotEmpty) {
        await _persistAuth(token, next);
      }
      return next;
    } catch (_) {
      return null;
    }
  }

  Future<({AuthUser user, bool nicknamePending})> updateProfile({
    required String nickname,
    String? avatar,
  }) async {
    final user = _extState.user;
    final token = _token;
    if (user == null || token == null || token.isEmpty) {
      throw AuthException(tr('未登录'));
    }
    final data = await requestAction('update_profile', {
      'token': token,
      'ciyuanxi_id': user.ciyuanxiId ?? '',
      'username': nickname,
      'nickname': nickname,
      'avatar': avatar ?? '',
    });
    final nicknamePending =
        data['nickname_pending'] == true || data['status'] == 'pending';
    final nextUser = data['user'] is Map<String, dynamic>
        ? AuthUser.fromJson(data['user'] as Map<String, dynamic>)
        : AuthUser(
            id: user.id,
            username: user.username,
            nickname: user.nickname,
            email: user.email,
            avatar: avatar ?? user.avatar,
            ciyuanxiId: user.ciyuanxiId,
            role: user.role,
          );
    await _persistAuth(token, nextUser);
    return (user: nextUser, nicknamePending: nicknamePending);
  }

  Future<String> getNicknameStatus() async {
    final user = _extState.user;
    if (user == null) return 'none';
    try {
      final data = await requestAction('get_nickname_status', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      }, fetchTimeoutMs: 15000);
      final status = (data['status'] ?? 'none').toString();
      if (status == 'pending' || status == 'rejected') return status;
      return 'none';
    } catch (_) {
      return 'none';
    }
  }

  Future<ProfileChangeLimitStatus> getNicknameChangeLimitStatus() async {
    final user = _extState.user;
    if (user == null) return const ProfileChangeLimitStatus();
    try {
      final data = await requestAction('get_nickname_status', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      }, fetchTimeoutMs: 15000);
      final raw = (data['status'] ?? 'none').toString();
      final status = (raw == 'pending' || raw == 'rejected') ? raw : 'none';
      return ProfileChangeLimitStatus(
        status: status,
        todayBlocked: data['today_blocked'] == true,
        blockMessage: (data['block_message'] ?? '').toString(),
      );
    } catch (_) {
      return const ProfileChangeLimitStatus();
    }
  }

  Future<void> uploadAvatar(String avatarData) async {
    final user = _extState.user;
    if (user == null) throw AuthException(tr('未登录'));
    await requestAction('upload_avatar', {
      'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      'avatar_data': avatarData,
    }, fetchTimeoutMs: 55000);
  }

  Future<String> getAvatarStatus() async {
    final user = _extState.user;
    if (user == null) return 'none';
    try {
      final data = await requestAction('get_avatar_status', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      }, fetchTimeoutMs: 15000);
      final status = (data['status'] ?? 'none').toString();
      if (status == 'pending' || status == 'rejected') return status;
      return 'none';
    } catch (_) {
      return 'none';
    }
  }

  Future<ProfileChangeLimitStatus> getAvatarChangeLimitStatus() async {
    final user = _extState.user;
    if (user == null) return const ProfileChangeLimitStatus();
    try {
      final data = await requestAction('get_avatar_status', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
      }, fetchTimeoutMs: 15000);
      final raw = (data['status'] ?? 'none').toString();
      final status = (raw == 'pending' || raw == 'rejected') ? raw : 'none';
      return ProfileChangeLimitStatus(
        status: status,
        todayBlocked: data['today_blocked'] == true,
        blockMessage: (data['block_message'] ?? '').toString(),
      );
    } catch (_) {
      return const ProfileChangeLimitStatus();
    }
  }

  Future<BanStatus> checkBanStatus() async {
    final user = _extState.user;
    if (user == null) return const BanStatus();
    try {
      final data = await requestAction('check_ban_status', {
        'ciyuanxi_id': user.ciyuanxiId ?? user.id,
        'device_id': await _deviceId(),
      }, fetchTimeoutMs: 15000);
      return BanStatus.fromJson(data);
    } catch (_) {
      return const BanStatus();
    }
  }

  String _msg(Object e, String fallback) {
    if (e is AuthException) return e.message;
    final s = e.toString();
    if (s.contains('network') || s.contains('Failed to fetch')) {
      return tr('网络异常，请检查网络连接');
    }
    if (s.contains('timeout')) return tr('请求超时，请稍后重试');
    return fallback;
  }
}
