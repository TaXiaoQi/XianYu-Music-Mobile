import WidgetKit
import SwiftUI

/// WidgetKit 扩展入口：桌面播放小组件 + Live Activity（锁屏/灵动岛歌词）
/// + 控制中心 ControlWidget（iOS 18+，播放/下一首/收藏三枚）。
@main
struct XianYuWidgetBundle: WidgetBundle {
    var body: some Widget {
        XianYuPlayerWidget()
        PlaybackLiveActivityWidget()
        if #available(iOSApplicationExtension 18.0, *) {
            XianYuPlayPauseControl()
            XianYuNextTrackControl()
            XianYuFavoriteControl()
        }
    }
}
