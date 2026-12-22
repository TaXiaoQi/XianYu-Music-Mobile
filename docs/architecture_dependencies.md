# 弦予音乐移动端 · 依赖关系与分层约定

> 适用：`XianYu-Music-Mobile/lib`。本文档描述分层模型、已完成的分层解耦，以及
> `test/architecture_invariants_test.dart` 中可执行的依赖方向守卫。
> 现状基线：2026-12（563 个 lib Dart 源文件，全部依赖守卫通过）。

## 1. 分层模型

```
┌──────────────────────────────────────────────────────────────────────┐
│ L5 组合根 / 应用入口    lib/main.dart、lib/app*.dart                   │
│    可依赖所有下层；禁止任何 src 模块反向 import 入口文件                │
├──────────────────────────────────────────────────────────────────────┤
│ L4 表现层              lib/pages/** · lib/src/navigation/**            │
│                        lib/src/widgets/** · lib/src/overlay/**        │
│    navigation 是组合根；表现层内部允许 pages↔navigation↔widgets 组合    │
│    pages 禁止直连 src/rust/**（全部经领域 service/provider）            │
├──────────────────────────────────────────────────────────────────────┤
│ L3 业务域（无环 DAG）  auth、theme、legal、analytics、cloud、download、  │
│                        effects、favorites、home、library、lyrics、      │
│                        online、player、playlist、plugin、recent、       │
│                        remote、share、sync、update、watch_link、        │
│                        desktop_link、backup、deeplink、device、          │
│                        notifications、recognize、responsive、trial、…   │
│    - 仅依赖 L0~L2 与下层业务域，禁止 import 表现层                      │
│    - 业务域之间按拓扑序单向依赖，禁止形成跨领域环（守卫强制）            │
│    - 领域内可复用独立 library / re-export，禁止复制粘贴跨域逻辑          │
├──────────────────────────────────────────────────────────────────────┤
│ L2 UI 组件层           lib/src/ui/**（纯组件，无业务依赖）               │
│    app_toast / press_scale / sheet_dialog / modern_dialog /            │
│    predictive_dialog_route / predictive_back_transitions /             │
│    blur_budget / cover_image / online_cover / glass_settings / …       │
│    仅允许依赖 ui / core / theme / i18n / rust                          │
├──────────────────────────────────────────────────────────────────────┤
│ L1 基础层              lib/src/core/**（设置与同步账本、日志、JSON 边界、 │
│                        媒体 URL、QueueItem、封面代理/物化、链接协议、     │
│                        导航 key/布局状态、文本匹配、同步触发与状态存储…）  │
│    只允许依赖 src/core 自身与 L0 的 src/rust；不得依赖任何上层            │
├──────────────────────────────────────────────────────────────────────┤
│ L0 叶子                lib/src/rust/**（FRB 生成的 FFI 桥接）            │
│                        lib/src/i18n/**（本地化词表）                     │
└──────────────────────────────────────────────────────────────────────┘
```

允许的依赖方向：**上层 → 下层**；业务域之间必须构成有向无环图（DAG）。
`src/navigation`、`src/widgets`、`src/overlay` 与 `pages` 同属表现层，其内部允许
组合式双向引用；`root` 是组合入口，只允许单向依赖下层。

## 2. 可执行守卫（`test/architecture_invariants_test.dart`）

| # | 规则 | 说明 |
| --- | --- | --- |
| 1 | core 仅依赖 core/rust | 防止设置、日志等基础能力反向依赖 i18n/theme/auth/lyrics/sync/UI |
| 2 | 业务域不得依赖表现层 | `lib/src/**`（表现层四目录除外）不得 import `pages` / `widgets` / `navigation` / `overlay` |
| 3 | `src/ui` 为纯组件层 | 仅允许 import `ui/core/theme/i18n/rust` |
| 4 | 业务域依赖图无环 | 按 `src/<domain>` 分组做 DFS 检测，出现跨域环直接失败并打印环路径 |
| 5 | home 不被其他 src 模块依赖 | 日推/首页特性专属逻辑不外溢到播放器、同步、收藏等领域 |
| 6 | plugin/cloud 不依赖 player | 防止采集/网盘领域与播放器形成循环 |
| 7 | src 不依赖应用入口 root | `main.dart`/`app*.dart` 只能作为组合根向下依赖 |
| 8 | 页面不得直连 Rust API | `lib/pages/**` 禁止 import `src/rust/**`，全部走领域 service/provider |

此外，`test/architecture_invariants_test.dart` 继续守卫：同步 I/O 禁止、裸类型强转禁止、
`unawaited` 必须经 `guardFuture`、`guardFuture` tag 行号、单文件 800 行、library 总行数
冻结预算、弹窗 controller 生命周期、HTTP 明文白名单等规则。

## 3. 已完成的分层解耦

### 3.1 基础层（core）收口

| 原位置 | 迁移后 | 说明 |
| --- | --- | --- |
| `src/sync/sync_trigger.dart` 等 4 个同步状态/触发文件 | `src/core/` | 业务域只依赖 core，不再反向依赖 `sync`；`sync` 成为纯上层编排 |
| `src/player/media_url.dart`、`online_quality_probe.dart`、`mv_source.dart`、`player_provider.cover_materializer.dart` | `src/core/` | 媒体 URL/探测/封面物化下沉，消除 `download/watch_link → player` |
| `src/library/saf_channel.dart` | `src/core/saf_channel.dart` | SAF 通道下沉，消除 `player/download/watch_link → library` |
| `src/online/cover_proxy.dart` | `src/core/cover_proxy.dart` | 封面代理下沉，`online` 不再被 player 反向依赖 |
| `src/watch_link/protocol.dart` | `src/core/link_protocol.dart` | 桌面/手表共用协议下沉，消除 `desktop_link ↔ watch_link` 环 |
| `src/lyrics/lyric_model.dart` | `src/core/lyric_model.dart` | 歌词模型下沉 |
| `QueueItem`（原 `player_provider.types.dart`） | `src/core/queue_item.dart` | 跨域通用播放队列模型，player re-export 保持 API |
| `CloudPlayContext`（原 `player_provider.cloud.dart`） | `src/cloud/cloud_play_context.dart` | 消除 `cloud → player` |
| 设置同步序列化/编解码/分节账本（原 `auth/account_api*.dart`） | `src/core/settings_sync*.dart` + `settings_section_map.generated.dart` | 消除 `core ↔ auth` 循环；`account_api` 仅 re-export |
| 应用日志导出格式化（原 `core/application_logger.dart`） | `src/share/log_export.dart` | core 不再依赖 i18n |
| `HapticStrength.label` 本地化 getter | 删除（页面自有 `hapticLabel`） | core 不再依赖 i18n |
| `app_colors.dart` + `wallpaperBlockFill` | `src/theme/app_colors.dart` + `theme/page_wallpaper.dart` | core 不再依赖 theme/widgets |
| 歌词字体启动加载（原 `core/settings.dart`） | `lyrics/lyric_font.dart` 的 `lyricFontBootstrapProvider`，`main.dart` 触发 | core 不再依赖 lyrics |
| 导航 key / 播放页开合状态 / `isLandscapeProvider` | `src/core/navigation_keys.dart`、`layout_state.dart` | 业务域与 `src/ui` 不再依赖 `navigation` |
| 文本宽松匹配 `looseNorm/looseContains` | `src/core/text_match.dart` | 识别页不再直连 Rust API |

### 3.2 业务域解环

| 原有循环/耦合 | 解耦方案 |
| --- | --- |
| `player ↔ home`（推荐埋点、听歌统计） | 拆出 `src/analytics/recommend_events.dart` 与 `listen_stats.dart`；`mostPlayedProvider` 迁入 `home/most_played.dart` 并依赖 analytics 信号 |
| `favorites/recent/library/playlist → player` | 点播动作上移到页面层：`favorites_page.songs.dart`、`recent_page.list.dart`、`pages/playlist/playlist_playback.dart`；`LibraryNotifier.playFrom/playList` 移除，页面直接调用 `playerProvider.playQueue`；删除前播放保护上移到 `library_page.tabs.dart` |
| `favorites/playlist → widgets` | 提取 `playlist/imported_song_codec.dart`（`importedSongFromQueueItem`），组件仅 re-export |
| `remote → library` | `RemoteAutoSyncService` 上移到 `src/sync/remote_auto_sync.dart` |
| `plugin ↔ sync`、`favorites/playlist ↔ sync` | 同步状态文件下沉 core，`sync` 仅单向编排各域 |
| `lyrics ↔ player` | 歌词浮层/状态栏控制器迁入 `src/overlay/`（表现层），`lyrics_repository` 仅依赖 core QueueItem 与 cloud 上下文 |
| `download ↔ player` | download 仅依赖 core 的 URL/探测/封面物化模型，删去 `player_provider` 依赖 |
| `online/recent/remote → player` | 移除 provider 内的 `play()` 语义（上移页面）与 `QueueItem` 依赖改引 core |

### 3.3 表现层与 UI 组件解耦

| 原依赖 | 解耦方案 |
| --- | --- |
| 业务域 → `src/widgets`（toast/弹窗/缩放/封面/壁纸等） | 低层纯 UI 提取为 `src/ui/`（12 个文件），业务域只允许依赖 `ui` 组件层 |
| 业务域 → `widgets/user_agreement`、`privacy_policy` | 合并为 `src/legal/legal_dialogs.dart`（`src/legal` 域） |
| `share → widgets/dlna_device_dialog` | 迁入 `src/player/dlna_device_dialog.dart` |
| `widgets/landscape_top_bar → pages/search` | 横屏搜索状态迁入 `navigation/landscape_search_state.dart`，`SearchSession` 迁入 `search/search_session.dart` |
| `widgets/predictive_* → navigation/routes` | 路由 key/开合 notifier 下沉 `core/navigation_keys.dart`，`src/ui` 内部无循环 |
| 12 个页面直连 Rust API | 全部经领域 service/provider：`auth/account_validators.dart`、`download/download_file_actions.dart`、`library/library_provider.dart` 扩展、`library/song_removal.dart` 扩展、`lyrics_repository` 方法、`library/local_import_service.dart`、`library/batch_rename_service.dart`、`online/online_search_service.dart`、`core/text_match.dart` |

### 3.4 组件与库规模拆分

| 原问题 | 方案 |
| --- | --- |
| `watch_link_provider` library 1987 > 1894 | 弹窗 part 提升为独立 library `watch_link_provider_dialogs.dart`，主 library 1427 行 |
| `desktop_link_provider.dart` 912 > 800 | 状态模型拆到 `desktop_link_state.dart`，SSDP/TCP 发现拆到 `desktop_link_discovery.dart` |
| 下载 provider 行数超预算 | 任务/历史/状态模型拆到 `download_models.dart` |
| 收藏/播放列表/歌单导入页面行数超预算 | 播放辅助逻辑拆到独立 library：`favorites_playback.dart`、`playlist_playback.dart`、`playlist_import_helpers.dart` |

## 4. 当前依赖图核验结论

- **业务域 + `src/ui`/`src/theme`/`src/legal`/`src/core` 分组依赖图无环**（守卫 #4 通过）。
- **除表现层外无跨模块文件级环**：剩余文件级强连通分量仅为同库 re-export 簇
  （`core/settings*`、`auth/account_api*`、`plugin/plugin_*`、`player/*`、`sync/sync_provider*`）
  与表现层组合环（`pages + navigation + widgets` 共 94 个文件），均为库内聚合/组合根性质。
- **页面直连 Rust API 数量为 0**（守卫 #8 通过）。
- **业务域反向依赖表现层数量为 0**（守卫 #2 通过）。

## 5. 后续可选项（非阻塞）

1. `src/widgets` 中仍保留部分页面级特性组件（如 `mini_player_bar`、`song_actions_sheet`），
   可按页面进一步下沉；当前它们只依赖领域层与 `ui` 组件层，不引入业务域环。
2. 表现层内部（pages ↔ navigation ↔ widgets）仍为组合型 SCC，属于 UI 组合根常态；
   如需更细粒度可按路由分组拆分。
3. 新增业务能力时请优先复用 `src/core` / `src/ui` 与现有领域 service，并在
   `lib/src/<new_domain>/` 建独立 library；提交前跑 §2 守卫与四道质量门禁。
