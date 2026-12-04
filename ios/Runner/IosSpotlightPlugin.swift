import CoreServices
import CoreSpotlight
import Flutter
import UIKit
import UniformTypeIdentifiers

/// Spotlight 索引 + Handoff NSUserActivity 桥（仅 Runner 主 App）。
///
/// Dart 侧：lib/src/player/ios_spotlight.dart（IosSpotlightController）。
///
/// - index：把当前播放歌曲写进 Spotlight 索引（搜索「歌名 / 歌手」可直达），
///   同时发布 NSUserActivity（activityType `cc.xymusic.mobile.playback`），
///   支持系统 Siri 建议与跨设备 Handoff 接续。
/// - clear：清空歌曲域索引并停止当前 activity。
///
/// 点击回流：Spotlight 结果 / Handoff 接续携带 path，经 SceneDelegate
/// scene(_:continue:) 转成 xianyu://song?path= 深链，Dart 侧
/// deep_link_handler.dart 播放对应曲目（队列命中则跳转）。
final class IosSpotlightPlugin: NSObject, FlutterPlugin {
    static let activityType = "cc.xymusic.mobile.playback"
    private static let domainId = "cc.xymusic.mobile.songs"
    private let channel: FlutterMethodChannel

    static func register(with registrar: any FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "xianyu/spotlight", binaryMessenger: registrar.messenger())
        let instance = IosSpotlightPlugin(channel: channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        super.init()
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "index":
            guard let args = call.arguments as? [String: Any] else {
                result(nil)
                return
            }
            handleIndex(args)
            result(nil)
        case "clear":
            CSSearchableIndex.default().deleteSearchableItems(
                withDomainIdentifiers: [Self.domainId]) { _ in }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - 索引 + NSUserActivity

    private func handleIndex(_ args: [String: Any]) {
        let path = args["path"] as? String ?? ""
        let title = args["title"] as? String ?? ""
        let artist = args["artist"] as? String ?? ""
        let duration = args["duration"] as? Double ?? 0
        guard !path.isEmpty, !title.isEmpty else { return }

        let attrs = CSSearchableItemAttributeSet(contentType: UTType.audio)
        attrs.title = title
        if !artist.isEmpty { attrs.artist = artist }
        if duration > 0 { attrs.duration = NSNumber(value: duration) }
        attrs.contentDescription = "弦予音乐"

        let item = CSSearchableItem(
            uniqueIdentifier: path,
            domainIdentifier: Self.domainId,
            attributeSet: attrs)
        CSSearchableIndex.default().indexSearchableItems([item]) { _ in }

        // Handoff / Siri 建议：与 Spotlight 共用同一 activity 类型，
        // 点击接续时 SceneDelegate 统一转 xianyu://song 深链。
        // userInfo 携带 title/artist：Handoff 接续方（桌面端）曲库与手机
        // 相互独立，iOS 本地 path 在对端无意义，桌面端按元数据匹配自家
        // 曲库播放（title/artist 为空时不携带，避免覆盖旧值语义）。
        let activity = NSUserActivity(activityType: Self.activityType)
        activity.title = artist.isEmpty ? title : "\(title) - \(artist)"
        activity.userInfo = ["path": path, "title": title, "artist": artist]
        activity.addUserInfoEntries(from: ["path": path, "title": title, "artist": artist])
        activity.isEligibleForSearch = true
        activity.isEligibleForHandoff = true
        activity.contentAttributeSet = attrs
        activity.becomeCurrent()
    }
}
