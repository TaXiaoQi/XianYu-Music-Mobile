import WidgetKit
import SwiftUI
import AppIntents

/// 控制中心 / 锁屏控制组件（iOS 18+ ControlWidget）。
///
/// 系统把它们归入「控制中心」的音乐控制分组，也可加到锁屏底部控制区；
/// 三个独立 ControlWidget（播放暂停 / 下一首 / 收藏），在控制中心
/// 图库中各自出现，用户按需添加。
/// 按钮复用桌面小组件的 AppIntent，在 widget extension 进程执行，
/// 经 PlaybackCommandHub（App Group command.json + Darwin 通知）转发主 App。
///
/// 注：iOS 27 SDK 起多页 `staticControls` DSL 已移除，改用
/// `StaticControlConfiguration(kind:content:)` + `ControlWidgetButton(action:)`。
@available(iOS 18.0, *)
struct XianYuPlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "cc.xymusic.mobile.control.playPause") {
            ControlWidgetButton(action: PlayPauseWidgetIntent()) {
                Label("播放 / 暂停", systemImage: "playpause.fill")
            }
        }
        .displayName("弦予播放")
        .description("播放 / 暂停弦予音乐")
    }
}

@available(iOS 18.0, *)
struct XianYuNextTrackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "cc.xymusic.mobile.control.next") {
            ControlWidgetButton(action: NextWidgetIntent()) {
                Label("下一首", systemImage: "forward.end.fill")
            }
        }
        .displayName("弦予下一首")
        .description("跳到弦予音乐队列的下一首")
    }
}

@available(iOS 18.0, *)
struct XianYuFavoriteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "cc.xymusic.mobile.control.favorite") {
            ControlWidgetButton(action: FavoriteWidgetIntent()) {
                Label("收藏当前歌曲", systemImage: "heart.fill")
            }
        }
        .displayName("弦予收藏")
        .description("收藏弦予音乐正在播放的歌曲")
    }
}
