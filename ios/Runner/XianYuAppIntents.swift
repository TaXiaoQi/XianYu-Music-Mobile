import AppIntents
import Foundation

/// Siri / 快捷指令 App Intents（Runner 主 App 进程执行，iOS 16+）。
///
/// 暴露到 Siri 建议、快捷指令 App 与控制中心建议列表：
/// 「用弦予音乐播放 / 下一首 / 上一首 / 收藏」。
/// 系统在 App 未运行时以后台方式拉起主 App 执行 perform()；
/// Flutter 引擎未就绪时 PlaybackCommandHub.dispatchInApp 自动落
/// App Group pending 命令文件，Dart 侧 IosWidgetController init 后消费兜底。
@available(iOS 16.0, *)
struct PlayPauseSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "播放 / 暂停"
    static let description = IntentDescription("切换弦予音乐的播放与暂停")

    func perform() async throws -> some IntentResult {
        PlaybackCommandHub.dispatchInApp("toggle")
        return .result()
    }
}

@available(iOS 16.0, *)
struct NextSongSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "下一首"
    static let description = IntentDescription("跳到弦予音乐队列的下一首")

    func perform() async throws -> some IntentResult {
        PlaybackCommandHub.dispatchInApp("next")
        return .result()
    }
}

@available(iOS 16.0, *)
struct PreviousSongSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "上一首"
    static let description = IntentDescription("回到弦予音乐队列的上一首")

    func perform() async throws -> some IntentResult {
        PlaybackCommandHub.dispatchInApp("previous")
        return .result()
    }
}

@available(iOS 16.0, *)
struct FavoriteSongSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "收藏当前歌曲"
    static let description = IntentDescription("收藏弦予音乐正在播放的歌曲")

    func perform() async throws -> some IntentResult {
        PlaybackCommandHub.dispatchInApp("toggleFavorite")
        return .result()
    }
}

@available(iOS 16.0, *)
struct CycleModeSiriIntent: AppIntent {
    static let title: LocalizedStringResource = "切换播放模式"
    static let description = IntentDescription("在顺序 / 循环 / 单曲循环之间切换")

    func perform() async throws -> some IntentResult {
        PlaybackCommandHub.dispatchInApp("cyclePlayMode")
        return .result()
    }
}

/// Siri 口语短语与快捷指令磁贴（每 App 上限 10 条，此处 5 条）。
@available(iOS 16.0, *)
struct XianYuShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .navy

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayPauseSiriIntent(),
            phrases: [
                "\(.applicationName)播放",
                "用\(.applicationName)播放",
                "\(.applicationName)暂停",
            ],
            shortTitle: "播放 / 暂停",
            systemImageName: "playpause.fill")
        AppShortcut(
            intent: NextSongSiriIntent(),
            phrases: ["\(.applicationName)下一首"],
            shortTitle: "下一首",
            systemImageName: "forward.end.fill")
        AppShortcut(
            intent: PreviousSongSiriIntent(),
            phrases: ["\(.applicationName)上一首"],
            shortTitle: "上一首",
            systemImageName: "backward.end.fill")
        AppShortcut(
            intent: FavoriteSongSiriIntent(),
            phrases: ["\(.applicationName)收藏"],
            shortTitle: "收藏",
            systemImageName: "heart.fill")
        AppShortcut(
            intent: CycleModeSiriIntent(),
            phrases: ["\(.applicationName)切换播放模式"],
            shortTitle: "切换播放模式",
            systemImageName: "repeat")
    }
}
