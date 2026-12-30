<div align="center">
  <img src="logo.png" width="120" height="120" alt="XianYu Logo" style="border-radius: 24px; box-shadow: 0 8px 24px rgba(0,0,0,0.15);" />

# 弦予音乐 · 移动端
## (XianYu-Music-Mobile)

弦予音乐的移动端（Android / 鸿蒙 / iOS）：本地曲库 + 插件音源扩展，专业音频引擎与 30+ 音效 DSP、逐字歌词、液态玻璃 UI，手机上的沉浸式听歌体验。软件不内置音乐内容，插件由用户自行安装。

 [](https://flutter.dev/)
 [](https://www.rust-lang.org/)
 [](https://dart.dev/)

[](./LICENSE)

</div>

## ✨ 功能亮点

- 🎨 **高颜值液态玻璃 UI**

  - **液态玻璃质感**：自研液态玻璃着色器，半透明磨砂设计与系统环境自然融合（鸿蒙端受引擎限制自动降级为毛玻璃，非故障）。
  - **液态水滴指示器**：悬浮顶栏与底栏的页签选择块做成液态水滴——按压胀大、透镜内放大折射下方内容、边带折射与色散外溢，拖动换页直跟手指、松手欠阻尼回弹（B 站同款观感）。
  - **Material 3 动态取色**：支持浅色 / 暗色 / 跟随系统，主题强调色可自定义（默认网易云红 `#EC4141`）。
  - **沉浸式播放页**：封面液态网格渐变背景随曲目色彩动态演变，实时频谱可视化，切歌封面飞入动效。
  - **壁纸中心**：壁纸广场云端壁纸库下载，登录后可上传分享并多端同步；自定义壁纸支持静态图片 / 视频动态壁纸 / 动态照片（Motion Photo）内嵌视频自动提取。

- 🎧 **专业音频引擎**

  - **全格式解码**：基于 `symphonia`，支持 MP3 / FLAC / AAC / ALAC / OGG / Vorbis / WAV / AIFF，另支持 DSD（DSF）以 DoP 方式播放。
  - **倍速播放**：0.5~2.0 倍速变速不变调，播客 / 有声内容友好。
  - **QMC2 解密**：内置加密格式解密（兼容 QMC1 旧格式、ekey 自动提取），插件源加密资源直接播放。
  - **USB 独占输出**：Android 端 AAudio `EXCLUSIVE` 模式直连 USB DAC，绕过系统混音器，bit-perfect 输出。

- 🎚️ **全 Rust 音效 DSP**

  - **完整音效链**：响度归一化 → 10 段 EQ（自定义预设保存 / 重命名 / 删除）→ 音效 → 音量 → 限幅，独占 / 共享模式管线一致。
  - **30+ 音效**：FFT 卷积混响、常数功率交叉淡入、变速不变调（OLA 相位声码器）、3D / 8D / 36D 环绕（转速 / 距离 / 声场可调）、重低音增强与动态低音回弹等。
  - **实时频谱**：环形缓冲 + 4096 点 FFT + 时间平滑，低开销高帧率。

- 🎬 **MV 与在线内容**

  - **MV 播放**：自动探测歌曲 MV 入口，视频硬解播放；音画频谱对齐自动校准起播偏移（全局对齐 + 局部滑窗兜底），探测结果缓存避免重复请求。
  - **内置五源搜索**：酷我 / 网易云 / 酷狗 / QQ 音乐 / 咪咕内置聚合搜索，不装插件也能搜在线歌曲。
  - **音源榜单**：自动检测支持排行榜的插件音源，动态加载各源官方榜单，首页榜单速览。
  - **歌曲评论**：播放页评论区，插件评论拉取 + 平台评论兜底，支持查看回复。

- 📱 **平台原生体验**

  - **原生手势**：Android Predictive Back 预测性返回、下拉返回等系统级手势与转场，不做自绘转场，省电且跟手。
  - **横屏 / 平板适配**：响应式双栏布局，横屏播放页与竖屏布局自动切换。
  - **播放队列管理**：队列面板拖拽排序、「下一首播放」插队不打乱原队列。
  - **后台播放**：系统媒体通知 + 锁屏控制，后台稳定续航。
  - **桌面小组件**：Android 桌面播放小组件；iOS 小组件实时同步歌词 / 封面 / 播放状态。
  - **应用内反馈**：登录后一键提交，附带错误日志 / 全量日志 / 截图。
  - **应用内自更新**：检查新版本并引导下载安装，商店渠道（Play / F-Droid）自动跳过提示。
  - **本地音乐库**：`rayon` 并行扫描、标签解析、封面提取与调色板、增量差异更新。
  - **听歌识曲**：识别正在播放的外部歌曲并直达播放，支持桌面识曲小组件入口。
  - **扫码授权登录**：扫桌面版登录二维码，确认设备信息后一键授权，免手动输密码。
  - **多语言**：简体中文 / 繁体中文 / English 界面语言切换。

- ⌚ **腕上联动**

  - **手表直连**：蓝牙 RFCOMM 直连「腕上弦予」，播放遥控 / 归一化歌词推送 / 进度插值全走自研 XYW1 协议。
  - **华为 Wear Engine**：华为手机免开 App 静默唤起腕上端，开播即达表盘；非华为设备自动降级为纯蓝牙直连。
  - **云端通道兜底**：蓝牙直连之外再经云端 WebSocket 通道中转，直连不可达时遥控与歌词推送不断联。

- 🌐 **远程与投放**

  - **双格式插件**：兼容 MusicFree / LX 落雪插件，QuickJS 沙箱执行，HTTP 请求经 Rust 代理无 CORS 限制；支持多订阅源管理与插件更新检查。
  - **播放失败自动降级**：起播失败行为可配，在线播放失败自动在其他落雪音源搜索并播放同一首歌，默认音质失败自动切换音质档位。
  - **云端同步**：歌单 / 收藏 / 插件 / 设置多端同步，自动同步调度；冲突可选择性处理（设置同步提供保留本地 / 云端选择）。
  - **曲库对账维护**：收藏 / 歌单失效条目置灰保留不丢数据，本地重扫自动对账重绑定失效歌曲；插件音源失效歌曲可一键转在线激活。
  - **本地全量备份**：歌单 / 收藏 / 插件 / 设置一键导出 JSON 备份（带 schema 版本）。
  - **外部歌单导入**：支持 BakaMusic / MusicFree / 洛雪备份（JSON / ZIP / lxmc）、M3U / M3U8 播放列表、椒盐音乐 TXT 与本地文件夹导入；云端歌单一键导入并关联插件源，可从源端拉取更新对比增删。
  - **WebDAV 远程音源**：远程曲库扫描、LRU 缓存、流式播放。
  - **DLNA 投屏**：SSDP 自动发现局域网渲染设备，一键投放到电视 / 音箱。
  - **下载与工具箱**：歌曲下载（音质 / 路径 / 并发 / 标签嵌入可配），音频格式转换与剪辑（原格式 / 转码输出）、QMC 解密工具、批量重命名；插件加密源解密落盘。
  - **分享与 Deep Link**：外部歌曲 / 歌单链接直接唤起播放，支持「下一首播放」插入；歌曲可生成分享链接，一键分享到 QQ 或系统分享面板。
  - **歌词**：QRC / LYS / YRC 逐字歌词，自研逐字歌词渲染，本地缓存 + 远程获取；桌面歌词（字体 / 颜色 / 位置 / 翻译 / 罗马音可配）、通知栏歌词、自定义歌词字体（ttf / otf 导入），点击歌词行跳转进度。

- 🧭 **个性化与统计**

  - **每日推荐**：客户端并行收集候选（插件搜索约 8s 软预算、网盘约 3s，不做阻塞式插件探活）后由服务端 `score_daily_recommend` 统一打分排序并严格按服务端顺序展示；当天缓存秒开，跨天先展示历史缓存并后台刷新。
  - **最近播放**：播放历史自动记录，独立页面随时回溯重播。
  - **热搜榜**：服务端实时热搜词，热门搜索一屏可见；搜索历史自动记录（最多 10 条）。
  - **听歌统计**：播放次数 / 时长累计，独立模式下完整记录。

- 📦 **极致体积**

  - 安装包仅 **~17MB**：`.so` 包内压缩 + Dart AOT 混淆 + R8 收缩 + thin LTO，安装时自动解压。

---

## 📸 界面截图

**竖屏**

| ![首页](screenshots/竖屏-首页.jpg)<br/>首页 | ![封面](screenshots/竖屏-封面.jpg)<br/>播放页封面 | ![歌词](screenshots/竖屏-歌词.jpg)<br/>歌词 |
|:---:|:---:|:---:|
| ![通知栏](screenshots/竖屏-通知栏.jpg)<br/>通知栏控制 | ![桌面组件](screenshots/竖屏-桌面组件.jpg)<br/>桌面组件 | ![我的](screenshots/竖屏-我的.jpg)<br/>我的 |
| ![本地](screenshots/竖屏-本地.jpg)<br/>本地音乐 | ![设置](screenshots/竖屏-设置.jpg)<br/>设置 | | 

**横屏**

| ![发现](screenshots/横屏-发现.jpg)<br/>发现 | ![沉浸](screenshots/横屏-沉浸.jpg)<br/>沉浸播放 | ![歌词](screenshots/横屏-歌词.jpg)<br/>歌词 |
|:---:|:---:|:---:|
| ![本地](screenshots/横屏-本地.jpg)<br/>本地音乐 | ![我的](screenshots/横屏-我的.jpg)<br/>我的 | ![设置](screenshots/横屏-设置.jpg)<br/>设置 |

---

## 🛠️ 使用源码构建运行

### 环境要求

| 依赖项 | 要求 |
| --- | --- |
| **Flutter** | `3.47.0+`（Dart `3.13.0`） |
| **Rust** | Stable + `cargo ndk`（构建钩子自动调用） |
| **Android** | Windows 10/11 + Android SDK / NDK（API 36 编译，NDK r27+），真机开 USB 调试 |
| **iOS** | macOS + Xcode + CocoaPods，`rustup target add aarch64-apple-ios aarch64-apple-ios-sim` |
| **鸿蒙** | DevEco Studio 6+、Flutter-OH fork（`scripts/ohos/env-ohos.ps1` 绑定工具链）、`rustup target add aarch64-unknown-linux-ohos x86_64-unknown-linux-ohos` |

### 运行与调试

```bash
git clone https://github.com/TaXiaoQi/XianYu-Music-Mobile.git
cd XianYu-Music-Mobile
flutter pub get

flutter dev          # Android 调试（自动同步版本号 + 预生成 Rust 绑定与 .so，绑定更新不再断一次）
flutter run          # 同上（等价 flutter dev）
flutter ios          # iOS 调试（与 dev/hap 对齐：Rust 源变更自动重生成 Dart 绑定 + 首次自动补 pod install 与 Rust 目标）
flutter hap          # 鸿蒙调试运行
```

> `flutter ios` / `flutter dev` / `flutter hap` 经 `bin/flutter` 分发器实现（macOS）：将 `<项目根>/bin` 加入 PATH 即生效（`export PATH="$PATH:<项目根>/bin"`，需排在 Flutter SDK 之前），`ios` 分发到 `bin/flutter-ios`（透传参数，如 `flutter ios -d`），`dev` 等价 `flutter run`，其余子命令原样透传官方 flutter。

> `flutter dev` / `flutter run`（Android）/ `flutter ios` / `flutter hap` / `flutter build` 均自动检测并编译 Rust（`XIANMU_SKIP_RUST=1` 跳过）；Rust 绑定更新随当轮构建直接生效，无需重跑。热重载按 `r`，热重启按 `R`。

### 构建各平台安装包

```bash
# Android（.apk）：裸命令即正式构建（自动 --release；显式 --debug/--profile 不受影响）
# 混淆与归档由 gradle 层完成（extra-gen-snapshot-options + archiveReleaseApk）
flutter build apk

# iOS 正式安装包（.ipa）：与安卓/鸿蒙对齐，裸命令直接出正式构建
# 自动注入 --release --obfuscate --split-debug-info（混淆瘦身，符号落 build/symbols/），
# 产物归档 releases/ios/弦予音乐v<版本>-Mobile-arm64.ipa（免费开发者账号无法导出 .ipa 时提示查看 xcarchive）
flutter build ios

# iOS 未签名校验包（CI 同款，归档/签名走 Xcode；无需签名环境时用这条）
cd ios && pod install && cd ..
flutter build ios --no-codesign

# 鸿蒙（.hap / .app）
flutter build hap                        # 安装包（真机/模拟器通吃）
flutter build app                        # 商店包（AppGallery 上架用）
.\scripts\ohos\build-ohos.ps1            # 全自动：编 Rust + 构建 + 归档 releases\ohos
.\scripts\ohos\build-ohos.ps1 -AppPack   # 同上 + 出上架 .app
```

- 产物自动归档到 `releases/`：`弦予音乐v<版本>-Mobile-<架构>.apk/.hap`（版本号取自 `version.ts`）；混淆符号归档到 `releases/symbols/<版本>/app.symbols`
- 三端包装器构建前会前置直跑 Rust 编译（cargo 进度条实时可见，对齐鸿蒙工作流体验）；gradle/Xcode 内的二次钩子增量检测秒过，`XIANMU_SKIP_RUST=1` 依旧可跳过
- 鸿蒙构建期间必须**完全关闭 DevEco Studio**（会回写配置清掉签名材料）；装机 `hdc install -r <HAP>`
- 鸿蒙上液态玻璃自动降级为普通毛玻璃（Flutter-OH 引擎无 Impeller 后端），待引擎支持后同一份代码自动恢复

---

## 📐 技术架构

移动端采用 **Flutter（表现/状态）+ Rust Core（业务/高性能计算）** 双层架构：
Flutter 负责 UI、导航与 Riverpod 状态，Rust `xianyu_core` 负责音频引擎、音乐库、插件运行时等高性能计算，
两者通过 [flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) 类型安全桥接，Rust 代码与桌面端同源复用。

```mermaid
flowchart TB
    subgraph APP[入口与导航]
        main["lib/main.dart<br/>启动初始化 · 平台适配 · runApp"]
        app["lib/app.dart<br/>MaterialApp · 主题 · 全局浮层"]
        nav["lib/src/navigation/<br/>路由 · 导航状态 · 页面壳"]
    end

    subgraph UI[表现层]
        pages["lib/pages/<br/>25 个功能页域：home / library / player / cloud / plugin / settings / ..."]
        widgets["lib/src/widgets/ · responsive · theme<br/>液态玻璃 · 毛玻璃 · 弹窗/Toast/滑条 · 响应式适配"]
        glass["liquid_droplet_glass/<br/>水滴指示器独立 UI 包"]
    end

    subgraph DOMAIN[状态与业务域 lib/src]
        biz["业务域 Provider / Notifier / Repository<br/>player · library · search · playlist · sync · plugin<br/>cloud · auth · download · effects · lyrics · home · remote · watch_link · trial ..."]
        core["core<br/>settings · secure_store · app_http · json_parse · 安全/日志/基础模型"]
    end

    subgraph BRIDGE[跨语言桥接]
        frb["lib/src/rust/<br/>flutter_rust_bridge 2.12.0 生成绑定（不手改）"]
        api["rust/src/api/<br/>统一 JSON 命令出口"]
        shell["rust/ 薄壳 crate<br/>xianyu_core 子模块集成 · libxianyu_core.so"]
    end

    subgraph CORE[Rust 共享核心]
        xcore["xianyu_core（full）<br/>player / music / cloud / remote / plugins / toolbox<br/>database / statistics / recognize / download ..."]
        guard["xy-plugin-host + xy-net-guard<br/>QuickJS 沙箱 · SSRF 校验 / DNS pinning"]
    end

    subgraph PLATFORM[平台原生层]
        android["android/ Kotlin<br/>MediaSession / audio_service · WatchLink 服务端 · 预测性返回"]
        ohos["ohos/ ArkTS<br/>屏形探测 · 表冠 RotaryDispatcher · 保活 · 返回收口"]
        ios["ios/ Swift<br/>音频会话 · 后台与权限适配"]
    end

    main --> app --> nav --> pages
    pages --> widgets
    widgets --> glass
    pages --> biz
    biz --> core
    biz --> frb --> api --> shell --> xcore
    xcore --> guard
    xcore --> android
    xcore --> ohos
    xcore --> ios
```

**分层依赖约束：**

- **表现层（`lib/pages/`、`lib/src/widgets/`、`lib/src/responsive/`）** 只调用 `lib/src/<domain>/` 暴露的 Provider / Notifier，不直接访问 `lib/src/rust/api.dart`（既有少量直连不再扩散，新代码经 service/provider）。
- **业务域（`lib/src/{player,library,search,playlist,sync,plugin,cloud,auth,download,effects,lyrics,...}`）** 依赖 `lib/src/core/` 与生成绑定；跨域协作优先走 service/provider 注入，避免 UI 反向依赖。
- **core** 只提供设置/安全存储/HTTP/JSON/日志等基础能力，不依赖业务域或页面。
- **Rust 侧**：`rust/src/api/` 是跨语言命令唯一出口；共享业务逻辑下沉 `xianyu_core` / `xy-plugin-host`，平台壳只做适配，不复制共享规则。
- **平台原生层**：Android / HarmonyOS / iOS 仅承载生命周期、媒体会话、权限、蓝牙/表冠等系统能力；缺失时 Dart 侧有降级路径。
- 上述约束与文件规模/异步/错误处理门禁由 `docs/coding_standards.md` 与 `test/architecture_invariants_test.dart` 共同校验。

### 模块划分

| 层级 | 模块 | 职责 |
| --- | --- | --- |
| **UI** | `lib/pages/`、`lib/src/navigation/` | 24 个功能页域 + 主壳（底部导航、固定顶栏/底栏、播放条、飞封面转场） |
| **UI** | `lib/src/widgets/` | 共享组件：液态玻璃体系、毛玻璃渲染预算、弹窗/Toast/滑条等 |
| **状态** | `lib/src/player/player_provider.dart` | 播放状态中枢：队列管理、音效链控制、USB 独占、联动/独立模式热切换 |
| **状态** | `lib/src/{library,search,playlist,sync,plugin,download,auth,...}` | 各业务域 Provider 与数据仓库 |
| **Rust** | `rust/src/player/` | 音频引擎：BufferedSource → 响度归一化 → EQ → 音效 → 插件宿主 → 用户音量 → 限幅效果链；AAudio 共享 / USB `EXCLUSIVE` 双输出；QMC2 / CENC 解密 Reader |
| **Rust** | `rust/src/music/` | 音乐库：rayon 并行扫描、标签/封面解析、SQLite 持久化、三端同源归一化搜索（NFKC + NFKD + 繁转简）、URL 解析、歌词获取 |
| **Rust** | `rust/src/plugins/` | 插件扩展：MusicFree / LX 落雪双格式运行时、插件 HTTP 代理（无 CORS 限制）、SSRF 防护与路径校验（`security/`）、插件包存储 |
| **Rust** | `rust/src/{toolbox,database,dlna,remote,statistics,recognize,audio_convert}` | 下载（ekey 透传）、SQLite 数据层、DLNA 投放、WebDAV 远程音源、听歌统计、听歌识曲、音频转码/裁剪 |
| **桥接** | `rust/src/api/` | flutter_rust_bridge 集中桥接层，所有跨语言命令的唯一出入口 |
| **平台** | `android/`、`ohos/` | Android：媒体前台服务（MediaSession + 通知）、WatchLink 蓝牙服务端、预测性返回；鸿蒙：屏形探测通道、表冠事件分发（RotaryDispatcher）、连续任务保活、返回链路收口 |

### 关键机制速记

- **双模式启动**：联动模式（外置控制端，跳过 12MB 原生库映射等重模块）与独立模式（完整服务）进程内热切换，无需重启。
- **加密源直放**：插件返回的 `ekey` / `cek` 全链路透传，QMC2 / CENC 解密 Reader 流式解密，不解落盘。
- **USB 独占**：AAudio `EXCLUSIVE` 模式直连 USB DAC，绕过系统混音器 bit-perfect 输出。
- **三端同源搜索**：与桌面/腕上端同一套归一化搜索与关键词联想（Rust 层单实现）。
- **腕上联动**：`watch_link` 作为 RFCOMM 服务端，向手表推送 state / now_playing / position / lyric 帧。

---

*更新日期：2026-09-25*

## 官方构建渠道

- 社区自编译（默认）：直接 `flutter build apk --release` / `flutter build hap --release`，渠道为 `community`，默认账号服务器地址为空，需在应用内填写自部署服务器地址与 API 密钥。
- 官方打包：构建前设置 `XY_BUILD_CHANNEL=official`、`XY_OFFICIAL_API_SECRET`（官方 `API_SECRET`，仅放 CI/本地环境变量，禁止入 Git）、`XY_BUILD_COMMIT`（可选），再执行构建。环境变量会由 Gradle 钩子传给 Cargo。
