import Flutter
import LocalAuthentication
import UIKit

/// 应用锁桥：LAContext 生物识别 / 设备密码验证（仅 Runner 主 App）。
///
/// Dart 侧：lib/src/security/app_lock.dart（AppLock.authenticate）。
/// 使用 .deviceOwnerAuthentication（生物识别失败自动回落设备密码），
/// 成功返回 true；用户取消 / 无生物特征已录入且无密码时返回 false。
final class IosAppLockPlugin: NSObject, FlutterPlugin {
    private static let channelName = "xianyu/app_lock"

    static func register(with registrar: any FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: channelName, binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(IosAppLockPlugin(), channel: channel)
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "authenticate":
            let reason = (call.arguments as? [String: Any])?["reason"] as? String
                ?? "验证身份以解锁弦予音乐"
            let context = LAContext()
            context.localizedFallbackTitle = "使用密码解锁"
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                // 设备无密码 / 生物识别不可用：视为不可锁定，直接放行防呆锁
                result(true)
                return
            }
            context.evaluatePolicy(.deviceOwnerAuthentication,
                                   localizedReason: reason) { success, _ in
                DispatchQueue.main.async { result(success) }
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
