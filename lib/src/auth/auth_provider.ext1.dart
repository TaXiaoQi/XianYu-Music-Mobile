part of 'auth_provider.dart';

extension AuthNotifierPart1 on AuthNotifier {
  /// 凭据恢复完成信号（恢复异常也会触发，不超时）
  Future<void> get whenRestored => _restoreDone.future;

  /// 请求闸门：恢复落定前不发任何账号请求。超时兜底防止极端挂起
  /// 把所有请求卡死。
  Future<void> _ensureRestored() {
    return _restoreDone.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () {
        AppLog.warn('auth', '凭据恢复超时，请求以无 token 状态继续');
      },
    );
  }

  AuthState get currentState => _extState;

  /// 当前登录态 token（未登录为 null）。
  /// 供云端手表链路 relay 在 hello 帧绑定房间归属（渗透 V-08）。
  String? get authToken => _token;

  Future<String> _dataDir() => _ref.read(appDataDirProvider.future);

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final stable = await fetchStableDeviceId();
    if (stable != null && stable.isNotEmpty) {
      if (prefs.getString('deviceId') != stable) {
        await prefs.setString('deviceId', stable);
      }
      return stable;
    }
    var id = prefs.getString('deviceId');
    if (id == null || id.isEmpty) {
      id = _randHex(16);
      await prefs.setString('deviceId', id);
    }
    return id;
  }

  Future<String> deviceId() => _deviceId();

  String _randHex(int len) {
    const hex = '0123456789abcdef';
    final sb = StringBuffer();
    for (var i = 0; i < len; i++) {
      sb.write(hex[_rand.nextInt(16)]);
    }
    return sb.toString();
  }

  Future<void> init() async {
    try {
      final dir = await _dataDir();
      // base_url / api_secret 不再由 Dart 侧写盘：Rust 侧缺文件时用内置默认，
      // 自建服务器用户在设置页保存的自定义值不会再被启动覆盖
      final credsJson = await authGetCredentials(dataDir: dir);
      if (credsJson.trim().isNotEmpty && credsJson != 'null') {
        final j = jsonMap(jsonDecode(credsJson)) ?? const <String, dynamic>{};
        final stored = jsonString(j['token']);
        final userJson = j['user'];
        AuthUser? user;
        if (userJson is Map<String, dynamic>) {
          user = AuthUser.fromJson(userJson);
        }
        if (stored.isNotEmpty) {
          final token = await unsealToken(stored);
          if (token == null || token.isEmpty) {
            // 密钥暂不可用/密文损坏：本次按未登录展示，但保留加密凭据——
            // Keystore 偶发故障恢复后，下次启动仍可解密救回；删盘会把
            // 瞬时故障放大成永久登出
            AppLog.warn('auth', 'token 解密失败，保留凭据待下次恢复');
          } else {
            _token = token;
            if (!isSealedText(stored) || stored.startsWith(kLegacySealPrefix)) {
              // 旧版明文 token 或历史 CBC 密文：升级为 GCM 认证加密落盘
              await authSaveCredentials(
                dataDir: dir,
                token: await sealToken(token),
                userJson: jsonEncode(user?.toJson()),
              );
            }
            // _extState 必须等 _token 就绪后再置：壳层首帧会触发云同步/启动
            // 通知等带 ciyuanxi_id 的 USER_BOUND 请求，先置 _extState 会让
            // 它们无 token 外发 → 服务端 401 → 误清登录态
            if (user != null) {
              _extState = AuthState(user: user);
            }
          }
        }
      }
    } catch (e) {
      AppLog.warn('auth', '凭据恢复失败: $e');
    } finally {
      _restoreDone.complete();
      // 恢复完成后静默拉一次最新资料：本地缓存的用户信息可能落后
      // （头像/昵称在他端修改或审核刚通过），不刷新的话「我的」页
      // 头像要进过账号二级页（getProfile）才会更新
      if (_token != null && _token!.isNotEmpty) {
        unawaited(
          guardFuture(
            getProfile(),
            tag: 'lib/src/auth/auth_provider.ext1.dart:103',
          ),
        );
      }
    }
  }

  Future<Map<String, dynamic>> requestAction(
    String action,
    Map<String, dynamic> body, {
    int? fetchTimeoutMs,
  }) async {
    await _ensureRestored();
    final dir = await _dataDir();
    final finalBody = Map<String, dynamic>.from(body);
    final token = _token;
    final hasToken = token != null && token.isNotEmpty;
    if (hasToken && !finalBody.containsKey('token')) {
      finalBody['token'] = token;
    }
    final res = await authAuthedRequest(
      dataDir: dir,
      action: action,
      bodyJson: jsonEncode(finalBody),
      fetchTimeoutMs: fetchTimeoutMs == null
          ? null
          : BigInt.from(fetchTimeoutMs),
    );
    final j = jsonMap(jsonDecode(res)) ?? const <String, dynamic>{};
    final code = jsonInt(j['code'], -1);
    final msg = jsonString(j['msg']);
    // 请求本身没带 token（未登录/恢复中被超时放行）：401 属预期，
    // 不能当会话失效清掉登录态
    if (hasToken && _isSessionExpired(code, msg)) {
      await _handleSessionExpired();
    }
    if (code != 200) {
      throw AuthException(msg.isNotEmpty ? msg : '请求失败（code $code）');
    }
    return jsonMap(j['data']) ?? const {};
  }

  Future<dynamic> requestActionList(
    String action,
    Map<String, dynamic> body, {
    int? fetchTimeoutMs,
  }) async {
    await _ensureRestored();
    final dir = await _dataDir();
    final finalBody = Map<String, dynamic>.from(body);
    final token = _token;
    final hasToken = token != null && token.isNotEmpty;
    if (hasToken && !finalBody.containsKey('token')) {
      finalBody['token'] = token;
    }
    final res = await authAuthedRequest(
      dataDir: dir,
      action: action,
      bodyJson: jsonEncode(finalBody),
      fetchTimeoutMs: fetchTimeoutMs == null
          ? null
          : BigInt.from(fetchTimeoutMs),
    );
    final j = jsonMap(jsonDecode(res)) ?? const <String, dynamic>{};
    final code = jsonInt(j['code'], -1);
    final msg = jsonString(j['msg']);
    // 同 requestAction：无 token 的 401 不当会话失效处理
    if (hasToken && _isSessionExpired(code, msg)) {
      await _handleSessionExpired();
    }
    if (code != 200) {
      throw AuthException(msg.isNotEmpty ? msg : '请求失败（code $code）');
    }
    return j['data'];
  }

  bool _isSessionExpired(int code, String msg) =>
      code == 401 && AuthNotifier._sessionExpiredRe.hasMatch(msg);

  Future<void> _handleSessionExpired() async {
    // 仅清内存态，不删本地凭据：服务端 401 也可能来自 DB 抖动等误判，
    // 删盘会把可恢复的登录态变成永久登出（重启丢登录的推手之一）。
    // 凭据本身是 AES 密文，留盘无泄露面；显式登出（logout）才真正清盘。
    _token = null;
    // 冷启动恢复的陈旧凭据（本次会话内从未登录过）失效时静默清空：
    // 用户从没在界面上见过"已登录"，弹"请重新登录"只会困惑
    if (!_loggedInThisSession) {
      _extState = const AuthState();
      return;
    }
    _extState = const AuthState(sessionExpired: true);
  }

  void consumeSessionExpired() {
    if (_extState.sessionExpired) {
      _extState = const AuthState();
    }
  }

  Future<void> _saveAuth(String token, Map<String, dynamic> data) async {
    final user = AuthUser.fromJson(data);
    _loggedInThisSession = true;
    await _persistAuth(token, user);
  }

  Future<void> _persistAuth(String token, AuthUser user) async {
    final dir = await _dataDir();
    _token = token;
    // token 加密后落盘（密钥在系统安全存储），文件泄露不泄露明文
    await authSaveCredentials(
      dataDir: dir,
      token: await sealToken(token),
      userJson: jsonEncode(user.toJson()),
    );
    _extState = AuthState(user: user);
  }

  Future<HumanCaptcha> fetchCaptcha() async {
    final data = await requestAction('get_captcha', {'purpose': 'auth'});
    return HumanCaptcha.fromJson(data);
  }

  Future<HumanCaptchaConfig> fetchCaptchaConfig() async {
    final cached = AuthNotifier._captchaConfigCache;
    if (cached != null &&
        DateTime.now().difference(cached.$2) < const Duration(minutes: 10)) {
      return cached.$1;
    }
    try {
      final data = await requestAction('email_get_captcha_config', {});
      final cfg = HumanCaptchaConfig(
        enabled:
            (data['enabled'] == true) &&
            (data['site_key'] ?? '').toString().isNotEmpty,
        provider: (data['provider'] ?? 'off').toString(),
        siteKey: (data['site_key'] ?? '').toString(),
      );
      AuthNotifier._captchaConfigCache = (cfg, DateTime.now());
      return cfg;
    } catch (_) {
      if (cached != null) return cached.$1;
      return const HumanCaptchaConfig();
    }
  }

  Future<void> verifyCaptcha(HumanCaptchaPayload payload) async {
    if (payload.isProviderToken) return;
    await requestAction('verify_captcha', {
      'purpose': 'auth',
      'captcha_id': payload.captchaId,
      'captcha_answer': payload.captchaAnswer,
    });
  }

  Future<String> sendCode(
    String email,
    String type, {
    HumanCaptchaPayload? captcha,
  }) async {
    final data = await requestAction('send_verify_code', {
      'email': email,
      'type': type,
      if (captcha != null) ...captcha.toBodyFields(),
    });
    return jsonNullableString(data['message']) ??
        jsonNullableString(data['msg']) ??
        tr('验证码已发送到邮箱');
  }

  Future<void> login({
    required String ciyuanxiId,
    required String password,
    HumanCaptchaPayload? captcha,
  }) async {
    _extState = _extState.copyWith(loading: true, clearError: true);
    try {
      final data = await requestAction('user_login', {
        'ciyuanxi_id': ciyuanxiId.trim(),
        'password': password,
        'device_id': await _deviceId(),
        if (captcha != null) ...captcha.toBodyFields(),
      });
      final token = data['token'];
      if (token == null || token.toString().isEmpty) {
        throw AuthException(tr('登录响应无效'));
      }
      await _saveAuth(token.toString(), data);
    } catch (e) {
      _extState = _extState.copyWith(
        loading: false,
        error: _msg(e, tr('登录失败')),
      );
    }
  }

  Future<void> loginByEmail({
    required String email,
    required String code,
    HumanCaptchaPayload? captcha,
  }) async {
    _extState = _extState.copyWith(loading: true, clearError: true);
    try {
      final data = await requestAction('login_by_code', {
        'email': email.trim(),
        'verify_code': code.trim(),
        'device_id': await _deviceId(),
        if (captcha != null) ...captcha.toBodyFields(),
      });
      final token = data['token'];
      if (token == null || token.toString().isEmpty) {
        throw AuthException(tr('登录响应无效'));
      }
      await _saveAuth(token.toString(), data);
    } catch (e) {
      _extState = _extState.copyWith(
        loading: false,
        error: _msg(e, tr('登录失败')),
      );
    }
  }

  Future<void> register({
    required String ciyuanxiId,
    required String nickname,
    required String password,
    required String email,
    required String code,
    HumanCaptchaPayload? captcha,
  }) async {
    _extState = _extState.copyWith(loading: true, clearError: true);
    try {
      final data = await requestAction('register', {
        'ciyuanxi_id': ciyuanxiId.trim(),
        'nickname': nickname.trim(),
        'password': password,
        'email': email.trim(),
        'verify_code': code.trim(),
        'device_id': await _deviceId(),
        if (captcha != null) ...captcha.toBodyFields(),
      });
      final token = data['token'];
      if (token == null || token.toString().isEmpty) {
        throw AuthException(tr('注册响应无效'));
      }
      await _saveAuth(token.toString(), data);
    } catch (e) {
      _extState = _extState.copyWith(
        loading: false,
        error: _msg(e, tr('注册失败')),
      );
    }
  }

  Future<TvLoginScanInfo?> scanTvLogin(String code) async {
    final user = _extState.user;
    final ciyuanxiId = user?.ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return null;
    final data = await requestAction('scan_tv_login', {
      'code': code.trim(),
      'ciyuanxi_id': ciyuanxiId,
    });
    final info = TvLoginScanInfo.fromJson(data);
    if (info.nickname.isEmpty) {
      return TvLoginScanInfo(
        appName: info.appName,
        deviceId: info.deviceId,
        location: info.location,
        nickname: ciyuanxiId,
        ciyuanxiId: ciyuanxiId,
      );
    }
    return info;
  }

  Future<void> confirmTvLogin(String code) async {
    final user = _extState.user;
    final ciyuanxiId = user?.ciyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录'));
    }
    await requestAction('confirm_tv_login', {
      'code': code.trim(),
      'ciyuanxi_id': ciyuanxiId,
    });
  }

  /// 「被扫端」：生成本机登录二维码（与桌面端 generate_tv_login_code
  /// 同一服务端接口，二维码内容由调用方拼 `xianyumusic://tvlogin/<code>`）。
  Future<TvLoginCodeInfo> generateTvLoginCode() async {
    final data = await requestAction('generate_tv_login_code', {
      'device_id': await _deviceId(),
      'location': '',
    });
    return TvLoginCodeInfo(
      code: (data['code'] ?? '').toString(),
      expireSeconds: jsonInt(data['expire_seconds'], 300),
    );
  }
}
