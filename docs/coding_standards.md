# 弦予音乐移动端 · 编程规范

> 适用范围：`XianYu-Music-Mobile`（Flutter/Dart 为主，`rust/` 薄壳与 `android/`、`ios/` 平台配置同样适用）。
> 基线：Effective Dart、`flutter_lints`、`analysis_options.yaml`（含 strict-casts / strict-inference / strict-raw-types），
> 以及 `test/architecture_invariants_test.dart` 中可执行的架构不变量。

## 1. 质量门禁（提交前本地必跑）

```bash
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --fatal-infos --fatal-warnings
flutter test
dart run tool/check_coverage.dart --min 6.2 --lcov coverage/lcov.info
```

CI 执行同样四步。任何新增告警都必须在当次改动内解决，禁止用 `// ignore:` 无理由压制；
确需压制时写明原因（参考 `lib/src/widgets/predictive_cover_return.dart:118`）。

## 2. 文件、命名与结构

- 文件名一律 `snake_case.dart`；类名 `PascalCase`；私有成员以 `_` 开头。
- 新代码一律写**真正的 library**（独立 import、显式公开接口），禁止新增 `part` / `part of`。
  现有 `part` 仅保留在少量“State 私有扩展簇”中（如 `player_page.dart` + `ext1/ext2`），
  且整簇计入 library 总行数预算。拆分 library 时，原主库应 `export` 被拆出的库，
  保持既有 import 方可见的类型与扩展方法不变。
- 单文件不超过 800 行（`architecture_invariants_test.dart` 强制，i18n 词表除外）。
  **library 总行数**（主文件 + 全部 part）硬上限 **2000 行**；存量 1500 行以上的
  library 已冻结当前规模预算、只减不增（预算表见 `architecture_invariants_test.dart`）。
  超限应拆成独立 library 或 service，而不是继续加 part。
  2026-12 已完成 13 个历史巨型 library（`player_page` 8773 行、`player_provider` 7965 行、
  `settings_category_page`、`shell`、`plugin_page`、`search_page`、`sync_provider`、
  `wallpaper_center_page`、`routes`、`settings`、`settings_page`、`plugin_catalog`、
  `account_api`）的独立 library 拆分。
- 函数/方法建议 ≤ 70 行，`build` 方法建议 ≤ 120 行；超长 `build` 按区域拆成私有
  `StatelessWidget` / `StatefulWidget`（同时缩小重建范围）。
- 依赖方向：`入口 → 表现层 → 业务域（DAG）→ ui 组件层 → core → rust/i18n`；
  页面**禁止**直连 `src/rust/api.dart` 或 `src/rust/frb_generated.dart`，统一走领域 service/provider。
  分层模型与已完成的解耦见 `docs/architecture_dependencies.md`：
  - `src/core` 只允许依赖 `src/core` 与 `src/rust`，不得反向依赖 i18n/theme/auth/lyrics/sync/UI 等上层；
  - 业务域不得依赖表现层（`pages` / `src/widgets` / `src/navigation` / `src/overlay`）；
  - `src/ui` 为纯组件层，仅允许依赖 `ui/core/theme/i18n/rust`；
  - 业务域之间按 `src/<domain>` 分组必须构成无环 DAG；非 `src/home` 模块不得依赖 `home`；`plugin`/`cloud` 不得依赖 `player`；
  - 以上规则均已在 `test/architecture_invariants_test.dart` 中写成可执行断言。

## 3. 异步与错误处理

- **fire-and-forget Future 必须**写成：

  ```dart
  unawaited(
    guardFuture(
      doSomething(),
      tag: 'lib/path/file.dart:12', // = guardFuture( 实际所在行
    ),
  );
  ```

  `tag` 行号由 `architecture_invariants_test.dart` 校验，增删代码导致行号变化时要同步更新。
- `lib/` 内禁止同步文件 I/O（`existsSync` / `readAsStringSync` / ...），统一用异步 API。
- `catch` 优先写具体类型（`on FormatException catch (e)`）；兜底 `catch (e)` 必须至少
  记录 `AppLog.warn` 或写注释说明为何可以静默。业务关键路径（播放、同步、插件加载、
  凭据存取）禁止只回退不记录原因。
- 异步回调里使用 `BuildContext` / `setState` 前必须检查 `mounted`。

## 4. 资源生命周期

- `TextEditingController`、`ScrollController`、`AnimationController`、`Timer`、
  `StreamSubscription` 等由创建者负责释放。
- **弹窗里的 controller 必须由弹窗自己的 `StatefulWidget` 持有**，在 `State.dispose()`
  中释放。禁止在 `showDialog` / `showPredictiveDialog` 的 `finally` 里 `dispose`：
  路由 Future 在退场动画开始前就已完成，提前释放会让退场帧里的 `TextField`
  抛出 “A TextEditingController was used after being disposed”。
- Provider 内创建的 `Timer` 必须在构造函数里 `ref.onDispose(() => timer?.cancel())`。
- 全局单例的 broadcast `StreamController` 需注释说明其生命周期；否则必须 `close()`。

## 5. 类型与边界

- 外部输入（JSON、插件返回值、深链参数、MethodChannel 参数）一律走
  `lib/src/core/json_safe.dart` 的容错读取函数。
- 禁止裸 `as String|int|double|num|bool|List|Map`、`.cast<...>`（架构不变量强制），
  同样禁止用 `as dynamic` 绕过边界约束。
- 插件/协议相关的共享归一化逻辑收敛到一处（例如 `normalizePluginMusicItem`），
  不要在多份 part/文件中复制粘贴后各自漂移。

## 6. 日志

- 统一使用 `AppLog.debug/info/warn/error/fatal`（自动脱敏并落盘）。
- `lib/` 非日志模块禁止 `print`、`debugPrint`、`developer.log` 旁路。

## 7. 安全

- **禁止把任何密钥、`client_secret`、token 写入源码、本地配置（`.cargo/config.toml`、`.env`）、
  构建参数（`--dart-define`、`String.fromEnvironment`、`option_env!` 同样会进入二进制）或提交进仓库**。
  客户端只允许持有公开标识（如 OAuth `client_id`）；`client_secret` 只能存在于服务端。
  OAuth 的 `code → token` 交换与 `refresh_token` 续期必须由服务端完成；客户端未配置时降级引导
  （如百度网盘固定展示「填 Cookie」引导壳页），不得把占位符或明文密钥发往厂商，也不得编译期嵌入产物。
  本地密钥文件即使被 gitignore，也应在用完后删除，不得长期滞留工作区。
- 明文 HTTP 仅允许两类白名单（Android `network_security_config.xml` 与 iOS
  `Info.plist` 必须保持一致，`architecture_invariants_test.dart` 强制）：
  1. 纯媒体/CDN 根域（可含子域）：`kgimg.com`、`qpic.cn`、`gtimg.cn`、`126.net`、
     `hdslb.com`、`bilivideo.com`、`stream.qqmusic.qq.com`、`sycdn.kuwo.cn`、
     `kwcdn.kuwo.cn`、`nf.migu.cn`；
  2. 代码中仍以 `http://` 访问的精确主机（不含子域），见配置文件。
  禁止对 `163.com`、`bilibili.com`、`kuwo.cn`、`kugou.com`、`migu.cn`、`qqmusic.qq.com`、
  `music.qq.com` 等含账号/API 的混合根域整域放行明文。
- 交给 `launchUrl` / WebView 的外部 URL 必须先校验 scheme（仅 `http/https` 且有 host），
  参考 `parseSafeUpdateUri`（`lib/src/plugin/lx_update_alerts.dart`）。
- 本地敏感文本（登录 token、网盘凭据）使用 AES-256-GCM 认证加密，前缀 `xy2:`；
  读取兼容历史 `xy1:`（CBC）与更早明文。跨设备同步载荷的 `xy1:` 线上格式需三端同步
  发版后才能迁移，不得单端改动。

## 8. 国际化

- 所有面向用户的文案走 `tr('中文')`；新增中文 key 必须同步登记
  `en_dict_manual.dart` 与 `tw_dict.dart`（`i18n_coverage_test.dart` 强制）。

## 9. 测试

- 纯逻辑、解析、归一化、加解密、链接校验等必须补单测；修复 bug 必须附回归用例。
- 弹窗/页面类改动建议补 widget test，至少覆盖打开 → 操作 → 关闭并 `pumpAndSettle`，
  断言 `tester.takeException()` 为空。
- 新的架构约定应写成 `test/architecture_invariants_test.dart` 中的可执行断言，而不是只写文档。
- 覆盖率门禁 `tool/check_coverage.dart`：整体阈值 + 关键基础模块最低覆盖；新增核心基础模块时
  把文件加入 `requiredModuleMinimums`。

## 10. Lint 规则与迁移计划

已启用（`analysis_options.yaml`）：`avoid_print`、`cancel_subscriptions`、`close_sinks`、
`avoid_dynamic_calls`、`prefer_const_constructors`、`require_trailing_commas`、
`always_declare_return_types`、`use_super_parameters`、`prefer_final_fields`。

待存量清零后启用的规则（2026-12 实测告警数）：

| 规则 | 存量 | 迁移建议 |
| --- | --- | --- |
| `unawaited_futures` | ~106 | 逐个改为 `unawaited(guardFuture(...))` 或补 `await` |
| `discarded_futures` | ~457 | 先在新代码评审中约束 |
| `directives_ordering` | 161 个文件 | 单独一个纯格式提交批量 `dart fix` |
| `avoid_catches_without_on_clauses` | ~1022 | 先收紧关键模块，再全量 |
| `prefer_final_locals` | 46（含生成代码 28） | 排除生成文件后 `dart fix` |

## 11. 外部安全事项（代码之外）

- 百度网盘 OAuth 密钥（历史两套 AppKey/AppSecret）曾出现在 Git 历史与本地配置中，
  **必须在百度开放平台轮换/重置**，仅删除源码不能消除泄露。移动端已移除全部客户端密钥：
  Dart 侧不再接受 `--dart-define` 注入、WebView 固定降级为「填 Cookie」引导；Rust 侧改为
  运行时环境变量且缺失时明确报错，不再编译期嵌入二进制；本地 `rust/.cargo/config.toml` 已删除。
  正式方案是把 `code → token` 交换与续期迁到服务端。其他仓库（如桌面端
  `baiduProvider.ts` 与各端 `.cargo/config.toml`）仍需同步清理并轮换密钥。
- 依赖 `pubspec.yaml` 的 `dependency_overrides` 本地补丁（`tencent_kit`、`audio_service`、
  `just_audio`、`flutter_image_compress_common`）需记录上游修复版本，能回退即回退。
