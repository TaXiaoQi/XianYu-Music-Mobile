import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 冷启动深链兜底：UIScene 生命周期下 URL 主通道是 SceneDelegate 的
    // connectionOptions.urlContexts，部分系统版本仍会写入 launch options。
    // 仅接自有 xianyu:// 深链与「用其他 App 打开」的受支持文件
    // （.js 插件脚本 / 音频），其余 scheme 由插件生命周期代理处理。
    if let url = launchOptions?[.url] as? URL {
      if url.scheme == "xianyu" {
        SceneDelegate.pendingURL = url.absoluteString
      } else if let link = SceneDelegate.deepLinkForOpenedFile(url) {
        SceneDelegate.pendingURL = link
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // iOS 桌面小组件（WidgetKit）+ Live Activity（锁屏/灵动岛歌词）桥。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosWidgetPlugin") {
      IosWidgetPlugin.register(with: registrar)
    }
    // 音频会话偏好桥：按源采样率向 AVAudioSession 提交偏好（Apple Music 路线）。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosAudioSessionPlugin") {
      IosAudioSessionPlugin.register(with: registrar)
    }
    // 桌面歌词：画中画（PiP）悬浮歌词窗，协议镜像 Android 悬浮窗通道。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosFloatingLyricsPlugin") {
      IosFloatingLyricsPlugin.register(with: registrar)
    }
    // 本地音乐库：文件夹书签（security-scoped bookmark）持久授权桥。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosFolderPlugin") {
      IosFolderPlugin.register(with: registrar)
    }
    // Spotlight 索引 + Handoff NSUserActivity 接续桥。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosSpotlightPlugin") {
      IosSpotlightPlugin.register(with: registrar)
    }
    // 应用锁（LAContext 生物识别 / 设备密码）桥。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IosAppLockPlugin") {
      IosAppLockPlugin.register(with: registrar)
    }
  }
}
