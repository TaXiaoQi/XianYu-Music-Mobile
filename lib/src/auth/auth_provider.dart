import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/secure_store.dart'
    show kLegacySealPrefix, isSealedText, sealToken, unsealToken;
import '../device/device_info.dart' show fetchStableDeviceId;
import '../rust/api.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
part 'auth_provider.ext1.dart';
part 'auth_provider.ext2.dart';

/// 官方后端地址（仅用于更新检查与设置页默认值展示；请求地址由 Rust 侧
/// base_url.txt 或其内置默认决定，签名密钥只保留在 Rust 二进制内，
/// 不再由 Dart 侧注入，也不再明文落盘）。
const defaultAuthBaseUrl = 'https://api.xianyumusic.cn/api';

class AuthUser {
  final String id;
  final String username;
  final String nickname;
  final String email;
  final String? avatar;
  final String? ciyuanxiId;
  final String role;
  const AuthUser({
    required this.id,
    required this.username,
    required this.nickname,
    required this.email,
    this.avatar,
    this.ciyuanxiId,
    this.role = '',
  });

  factory AuthUser.fromJson(Map<String, dynamic> j) {
    final idRaw = j['user_id'] ?? j['id'] ?? '';
    final username = jsonString(j['username']);
    final rawNickname = jsonNullableString(j['nickname']);
    final nickname = (rawNickname != null && rawNickname.isNotEmpty)
        ? rawNickname
        : username;
    final ciyuanxi = j['ciyuanxi_id'];
    return AuthUser(
      id: idRaw.toString(),
      username: username,
      nickname: nickname,
      email: jsonString(j['email']),
      avatar: jsonNullableString(j['avatar_url'] ?? j['avatar']),
      ciyuanxiId: ciyuanxi?.toString(),
      role: jsonString(j['role']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'nickname': nickname,
    'email': email,
    'avatar': avatar,
    'ciyuanxi_id': ciyuanxiId,
    'role': role,
  };
}

class AuthState {
  final AuthUser? user;
  final bool loading;
  final String? error;
  final bool sessionExpired;
  const AuthState({
    this.user,
    this.loading = false,
    this.error,
    this.sessionExpired = false,
  });
  bool get isLoggedIn => user != null;

  AuthState copyWith({
    AuthUser? user,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return AuthState(
      user: user ?? this.user,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
      sessionExpired: sessionExpired,
    );
  }
}

class AuthException implements Exception {
  final String message;
  AuthException(this.message);
  @override
  String toString() => message;
}

class TvLoginScanInfo {
  final String appName;
  final String deviceId;
  final String location;
  final String nickname;
  final String ciyuanxiId;
  const TvLoginScanInfo({
    this.appName = '',
    this.deviceId = '',
    this.location = '',
    this.nickname = '',
    this.ciyuanxiId = '',
  });

  factory TvLoginScanInfo.fromJson(Map<String, dynamic> j) {
    final nickname = ((jsonNullableString(j['nickname']))?.isNotEmpty ?? false)
        ? (jsonString(j['nickname']))
        : ((jsonString(j['username'])));
    return TvLoginScanInfo(
      appName: (jsonString(j['app_name'])),
      deviceId: (jsonString(j['device_id'])),
      location: (jsonString(j['location'])),
      nickname: nickname,
      ciyuanxiId: (jsonString(j['ciyuanxi_id'])),
    );
  }
}

/// 「被扫端」二维码登录：generate_tv_login_code 的返回（本机为车机/平板/
/// 电视等输入不便的设备，由已登录的手机扫码确认）。
class TvLoginCodeInfo {
  final String code;
  final int expireSeconds;
  const TvLoginCodeInfo({required this.code, required this.expireSeconds});
}

/// 「被扫端」轮询结果：pending / scanned / logged_in。
class TvLoginPollStatus {
  final String status;
  const TvLoginPollStatus({required this.status});
  bool get isLoggedIn => status == 'logged_in';
}

class HumanCaptcha {
  final String captchaId;
  final String question;
  final int? expireSeconds;
  const HumanCaptcha({
    required this.captchaId,
    required this.question,
    this.expireSeconds,
  });

  factory HumanCaptcha.fromJson(Map<String, dynamic> j) => HumanCaptcha(
    captchaId: (j['captcha_id'] ?? '').toString(),
    question: (j['question'] ?? '').toString(),
    expireSeconds: (jsonNullableInt(j['expire_seconds'])),
  );
}

class HumanCaptchaConfig {
  final bool enabled;
  final String provider;
  final String siteKey;
  const HumanCaptchaConfig({
    this.enabled = false,
    this.provider = 'off',
    this.siteKey = '',
  });

  bool get isProviderEnabled =>
      enabled && siteKey.isNotEmpty && provider != 'off';
}

class HumanCaptchaPayload {
  final String captchaId;
  final String captchaAnswer;
  final String providerToken;
  final String provider;
  const HumanCaptchaPayload({
    this.captchaId = '',
    this.captchaAnswer = '',
    this.providerToken = '',
    this.provider = '',
  });

  bool get isProviderToken => providerToken.isNotEmpty;

  Map<String, dynamic> toBodyFields() => isProviderToken
      ? {
          'captcha_token': providerToken,
          'turnstile_token': providerToken,
          'captcha_provider': provider,
        }
      : {'captcha_id': captchaId, 'captcha_answer': captchaAnswer};
}

class AuthNotifier extends StateNotifier<AuthState> {
  AuthState get _extState => state;
  set _extState(AuthState value) => state = value;

  AuthNotifier(this._ref) : super(const AuthState()) {
    init();
  }

  final Ref _ref;

  final Random _rand = Random();

  /// 凭据恢复（init）完成信号。恢复是异步的（含安全存储解密），
  /// 若登录态在 token 就绪前对外可见，启动期请求会无 token 外发，
  /// 服务端 401 后本地凭据被误清——表现为重启丢登录。
  final Completer<void> _restoreDone = Completer<void>();

  static (HumanCaptchaConfig, DateTime)? _captchaConfigCache;

  String? _token;

  static final _sessionExpiredRe = RegExp(r'登录状态已失效|登录已过期|登录状态与账号不匹配');

  /// 本次会话内是否发生过真实登录（区别于冷启动从盘恢复的凭据）
  bool _loggedInThisSession = false;
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  (ref) => AuthNotifier(ref),
);
