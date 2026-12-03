import 'package:flutter/services.dart';

import '../core/application_logger.dart';

/// iOS 应用锁桥：Face ID / 触控 ID / 设备密码验证。
///
/// 原生侧：ios/Runner/IosAppLockPlugin.swift。
/// 应用锁开关存设置项 appLockEnabled；锁定态与生命周期接回由
/// app.dart（_XianYuAppState，WidgetsBindingObserver）驱动。
class AppLock {
  static const MethodChannel _channel = MethodChannel('xianyu/app_lock');

  /// 弹出系统验证（Face ID / 触控 ID，失败可回落设备密码）。
  /// 返回 true=验证通过（设备无密码时原生兜底直接放行）。
  static Future<bool> authenticate({String reason = '验证身份以解锁弦予音乐'}) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'authenticate',
        {'reason': reason},
      );
      return ok ?? false;
    } catch (e) {
      AppLog.warn('appLock', '应用锁验证调用失败: $e');
      return false;
    }
  }
}
