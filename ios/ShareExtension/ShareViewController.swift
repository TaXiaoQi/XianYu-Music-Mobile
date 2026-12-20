import Social
import UIKit
import UniformTypeIdentifiers

/// 分享面板接收扩展：其他 App（微信 / 文件 / Safari 等）分享音频进来时，
/// 把文件拷入 App Group 容器 `share_inbox/` 目录，随后 completeRequest。
///
/// 主 App 消费：SceneDelegate.ensureChannel 启动/唤起时 drainShareInbox()
/// 取走最早一个文件物化到自身 tmp，转 xianyu://open?target=file 深链，
/// 复用 Dart 侧「导入曲库 / 立即播放」管线（deep_link_handler.dart）。
final class ShareViewController: UIViewController {
    private static let appGroupId = "group.cc.xymusic.mobile"

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        handleSharedItems()
    }

    private func handleSharedItems() {
        guard let extensionContext else { return }
        let attachments = extensionContext.inputItems
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }

        let inboxDir = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupId)?
            .appendingPathComponent("share_inbox", isDirectory: true)
        guard let inboxDir else {
            extensionContext.completeRequest(returningItems: nil)
            return
        }
        try? FileManager.default.createDirectory(
            at: inboxDir, withIntermediateDirectories: true)

        let group = DispatchGroup()
        for attachment in attachments {
            // 只收音频附件（conform 到 public.audio；SDK 27 起
            // UTType(identifier:) 构造器变更，这里用 NSItemProvider 判定）
            guard attachment.hasItemConformingToTypeIdentifier("public.audio")
            else { continue }
            group.enter()
            attachment.loadItem(
                forTypeIdentifier: "public.audio", options: nil
            ) { item, _ in
                defer { group.leave() }
                self.materialize(item: item, to: inboxDir)
            }
        }

        group.notify(queue: .main) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// item 可能是 URL / Data / 安全作用域文件：统一落盘到 App Group 收件箱。
    private func materialize(item: NSSecureCoding?, to inboxDir: URL) {
        let fm = FileManager.default
        let name: String
        let source: URL?
        if let url = item as? URL {
            name = url.lastPathComponent
            source = url
        } else if let fileUrl = (item as? NSURL) as URL? {
            name = fileUrl.lastPathComponent
            source = fileUrl
        } else if let data = item as? Data {
            // .audio 不在主应用 audioExtensions 白名单内，会导致收件箱文件
            // 永远不会被 drainShareInbox 消费；用通用音频扩展名 m4a。
            name = "shared_\(Int(Date().timeIntervalSince1970 * 1000)).m4a"
            let dest = inboxDir.appendingPathComponent(name)
            try? data.write(to: dest, options: .atomic)
            return
        } else {
            return
        }
        guard let source else { return }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let dest = uniqueDest(
            inboxDir.appendingPathComponent(name.isEmpty ? "shared.audio" : name))
        try? fm.copyItem(at: source, to: dest)
    }

    /// 重名加序号，防覆盖此前分享的同名文件。
    private func uniqueDest(_ dest: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dest.path) else { return dest }
        let stem = dest.deletingPathExtension().lastPathComponent
        let ext = dest.pathExtension.isEmpty ? "" : ".\(dest.pathExtension)"
        var i = 1
        var candidate = dest
        while fm.fileExists(atPath: candidate.path) {
            candidate = dest.deletingLastPathComponent()
                .appendingPathComponent("\(stem) (\(i))\(ext)")
            i += 1
        }
        return candidate
    }
}
