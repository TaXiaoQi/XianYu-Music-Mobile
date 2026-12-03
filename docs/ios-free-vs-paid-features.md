# iOS 特性实装清单（免费账号 vs 付费账号）

> 更新：2026-12-03。当前开发者账号为**免费个人账号**（Team 6XZ62P8KPR），
> 部分系统能力的 entitlement 需要付费（Organization / Enterprise）账号才能启用。
> 本文档记录「已免费实装」与「需付费解锁」的边界，付费解锁时按第四节清单逐项补齐即可。

## 一、已免费实装

| 特性 | 说明 | 关键文件 |
| --- | --- | --- |
| 桌面小组件（WidgetKit，iOS 16.1+） | 小/中/大三尺寸播放卡片，封面/歌词实时刷新 | `ios/XianYuWidget/XianYuPlayerWidget.swift` |
| Live Activity 锁屏/灵动岛 | 已退役（与系统播控卡片重复），保留退役清理逻辑 | `ios/XianYuWidget/PlaybackLiveActivity.swift` |
| 控制中心 ControlWidget（iOS 18+） | 播放暂停 / 下一首 / 收藏 三个控制页，加入控制中心与锁屏 | `ios/XianYuWidget/XianYuControlWidget.swift` |
| 小组件交互命令总线 | App Group `command.json` + Darwin 通知跨进程转发 | `ios/XianYuWidget/PlaybackIntents.swift` |
| Siri / 快捷指令（App Intents，iOS 16+） | 「用弦予音乐播放/下一首/上一首/收藏/切换播放模式」口语短语与磁贴 | `ios/Runner/XianYuAppIntents.swift` |
| Spotlight 搜索索引 | 当前播放歌曲写入 CoreSpotlight，搜歌名/歌手直达播放 | `ios/Runner/IosSpotlightPlugin.swift` + `lib/src/player/ios_spotlight.dart` |
| Handoff 接续（NSUserActivity） | `cc.xymusic.mobile.playback` activity，跨设备接续播放当前曲目 | 同上 |
| 应用锁 | Face ID / 触控 ID（可回落设备密码），冷启动 + 回前台锁定 | `ios/Runner/IosAppLockPlugin.swift` + `lib/src/security/app_lock.dart` |
| 分享面板接收（Share Extension） | 其他 App 分享音频 → App Group 收件箱 → 回 App 走导入/播放管线 | `ios/ShareExtension/` |
| 系统播控（audio_service） | 锁屏/播控中心/耳机线控/蓝牙控制 | Dart audio_service |
| 音频文件关联 | 文件 App「用其他应用打开」.js 插件 / 各格式音频 | `Runner/Info.plist` CFBundleDocumentTypes |

## 二、需付费账号解锁（未实装，仅标注）

以下三项的 entitlement 在免费账号下会被 Xcode 自动签名拒绝
（`Provisioning profile ... doesn't include the ... entitlement`），无法真机运行：

1. **ShazamKit 听歌识曲**（`com.apple.developer.shazamkit`）
   - 现状：识曲页已有，走自建录音 + 第三方接口，非系统 ShazamKit。
   - 解锁后：`SHSession` 一行接入，识别质量与曲库大幅提升。
2. **CloudKit 云同步**（`com.apple.developer.icloud-*`）
   - 解锁后：收藏/歌单/播放进度 iCloud 同步（CKSyncEngine）。
3. **CarPlay 车机**（`com.apple.developer.carplay-audio`）
   - 解锁后：CP Now Playing + 车机 browse 列表（需申请 CarPlay 音频权限）。

## 三、免费账号约束备忘

- 免费账号签名 **7 天过期**，过期后需重新 `flutter run` 侧载；Xcode 账号会话
  也会静默过期（CLI xcodebuild 报 `No Accounts`），需到 Xcode Settings →
  Accounts 重新登录。
- `flutter build ios` 只能走到归档（`build/ios/archive/Runner.xcarchive`），
  最后导出 App Store IPA 必然失败（无 Distribution 证书权限），属预期；
  真机安装走 `flutter run` 或对归档内 .app 用 `xcrun devicectl device install app`。
- 每台设备最多同时挂 10 个 App ID。
- App Group / Push / Associated Domains 等常规能力免费账号**可用**，本工程已用
  App Group `group.cc.xymusic.mobile`（widget + share extension + 主 App 三方共容）。
- 无线调试偶发超时，真机部署优先 USB。

## 四、付费解锁时的补齐清单

1. Apple Developer 后台注册 Bundle ID 勾选对应能力；Xcode Signing & Capabilities 添加：
   - ShazamKit：Runner target + `NSMicrophoneUsageDescription`（已有）。
   - iCloud：Runner target 勾选 CloudKit + 容器 `iCloud.cc.xymusic.mobile`。
   - CarPlay：Runner target + Info.plist `CPSupportsAudioApps` 等；Apple 官网申请
     CarPlay Audio 权限（审核制）。
2. 对应 entitlements 加进 `ios/Runner/Runner.entitlements`。
3. 实装代码入口：
   - 识曲页 `lib/pages/recognize/*` 加 `SHSession` 路径（`Platform.isIOS` 分支）。
   - 新建 `lib/src/sync/icloud_sync.dart` 走 flutter_cloud_kit 或自写通道。
   - 新建 `ios/Runner/CarPlaySceneDelegate.swift` + `CPTemplateApplicationScene`。
