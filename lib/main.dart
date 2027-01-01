import 'dart:async';
import 'src/widgets/glass_host_bridge.dart';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/client_hooks.dart';
import 'package:xianyu_client_shared/plugin_catalog_core.dart'
    show PluginCatalogCoreHooks, configurePluginCatalogCoreHooks;

import 'app.dart';
import 'src/core/application_logger.dart';
import 'src/core/app_paths.dart';
import 'src/core/network_cover_store.dart';
import 'src/library/library_provider.dart';
import 'src/i18n/i18n.dart';
import 'src/core/platform_caps.dart';
import 'src/core/rust_init.dart';
import 'src/core/safe_image_cache.dart';
import 'src/core/settings.dart';
import 'src/cloud/cloud_credentials_store.dart';
import 'src/player/bluetooth_audio_watcher.dart';
import 'src/player/honor_hires_audio.dart';
import 'src/player/cast_provider.dart';
import 'src/plugin/plugin_updates.dart';
import 'src/rust/api.dart' as rust;
import 'src/plugin/fallback_modules/sync.dart';
import 'src/auth/account_api.dart';
import 'src/player/ios_widget_bridge.dart';
import 'src/player/ios_spotlight.dart';
import 'src/player/player_provider.dart';
import 'src/player/player_widget_bridge.dart';
import 'src/deeplink/deep_link_handler.dart';
import './src/overlay/floating_lyrics.dart';
import 'src/lyrics/lyric_font.dart';
import './src/overlay/status_bar_lyrics.dart';
import 'src/navigation/routes.dart';
import 'src/trial/trial_gate.dart';
import 'src/watch_link/watch_link_provider.dart';
import 'src/widgets/xianyu_glass.dart' show ensureIconSamplerPlaceholder;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 所有 CachedNetworkImage 统一走安全 CacheManager（SSRF 校验 + 重定向限制）
  CachedNetworkImageProvider.defaultCacheManager = safeImageCacheManager;
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 800;
  imageCache.maximumSizeBytes = 120 << 20;
  final container = ProviderContainer();
  // 日志先绑定再做目录预热：预热失败也要进 AppLog（脱敏 + 落盘），
  // 不能再用 debugPrint 旁路。bootstrap 的 _restore 对目录/文件缺失是安全的。
  final logManager = container.read(applicationLogsProvider.notifier);
  AppLog.bind(logManager);
  bindSharedClientHooks(
    translate: tr,
    debug: AppLog.debug,
    info: AppLog.info,
    warn: AppLog.warn,
    error: AppLog.error,
  );
  configurePluginCatalogCoreHooks(
    PluginCatalogCoreHooks(
      encryptNeteasePicId: (picId) => rust.encryptNeteasePicId(picId: picId),
      normalizeKuwoCoverUrl: (url) => rust.normalizeKuwoCoverUrl(url: url),
      buildKuwoAlbumCoverUrl:
          ({required String webAlbumpicShort, required int size}) =>
              rust.buildKuwoAlbumCoverUrl(
                webAlbumpicShort: webAlbumpicShort,
                size: size,
              ),
      getLxCover: (songInfoJson) => rust.getLxCover(songInfoJson: songInfoJson),
      looksLikeSheetLinkOrId: (keyword) =>
          rust.looksLikeSheetLinkOrId(keyword: keyword),
      normalizeSheetLinkKeyword: (keyword) async =>
          (await rust.normalizeSheetLinkKeyword(input: keyword))?.id,
    ),
  );
  logManager.bootstrap();
  // 提前解析并同步缓存应用路径（设置/曲库/封面热路径直接读 AppPaths，不再逐项 await）。
  try {
    await AppPaths.init();
  } catch (e) {
    AppLog.warn('startup', '应用数据目录预热失败: $e');
  }
  unawaited(
    guardFuture(
      NetworkCoverStore.instance.warmUp(),
      tag: 'main:networkCoverWarmup',
    ),
  );
  // 提前挂载凭据 store，确保目录选择 store 的同步时钟回调在任何 UI 交互前已注入。
  container.read(cloudCredentialsStoreProvider);
  WidgetsBinding.instance.addObserver(AppLogLifecycleObserver());
  WidgetsBinding.instance.addObserver(AppLogBackGestureObserver());
  // 系统返回兜底必须在 Router 挂载前注册：经典返回链路
  // （Android ≤12 三大键/手势）handlePopRoute 按注册顺序遍历 observer，
  // 若晚于 go_router 注册，播放页开着时底下的页面会被 go_router 抢先 pop
  container.read(predictiveBackOffFallbackProvider).ensureRegistered();
  BackGestureNativeBridge.init();
  _installErrorReporting(container);
  AppLog.info('startup', '应用启动（main 开始）');

  container.read(rustInitProvider);
  // Rust 就绪后立即预建曲库 Provider：先读二进制快照在后台 isolate 解码，
  // 首屏进入本地音乐时列表已就绪；同时预载持久封面索引（rust_init 内触发）。
  unawaited(
    guardFuture(
      container.read(rustInitProvider.future).then((_) {
        container.read(libraryProvider);
      }),
      tag: 'main:librarySnapshotWarmup',
    ),
  );
  // 歌词字体属于 lyrics 域：由该域监听设置加载，core/settings 不再反向依赖 lyrics。
  container.read(lyricFontBootstrapProvider);

  // 液态 shader 由 liquid_droplet_glass 内置 flutter.shaders 资产自加载；
  // 此处仅在 runApp 前预热库内共享的 1×1 采样器占位图，避免首帧绑定竞态
  // 触发 Impeller "missing a sampler uniform"。
  configureLiquidGlassHost();
  await ensureIconSamplerPlaceholder();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const AppWarmupRunner(child: TrialGate(child: XianYuApp())),
    ),
  );

  XianYuDeepLink.init(container, appRouter);

  if (PlatformCaps.supportsFloatingLyrics) {
    container.read(floatingLyricsControllerProvider).init();
  }

  if (PlatformCaps.supportsStatusBarLyrics ||
      PlatformCaps.supportsBluetoothLyrics) {
    container.read(statusBarLyricsControllerProvider).init();
  }

  if (PlatformCaps.supportsBluetoothLyrics) {
    container.read(bluetoothAudioWatcherProvider).init();
  }

  if (PlatformCaps.supportsHomeWidgets) {
    container.read(playerWidgetControllerProvider).init();
  }

  if (PlatformCaps.supportsLiveActivity) {
    container.read(iosWidgetControllerProvider).init();
  }

  if (PlatformCaps.isIOS) {
    container.read(iosSpotlightControllerProvider).init();
  }

  if (PlatformCaps.isAndroid) {
    // 荣耀高清音频播放：探测设备支持性 + 恢复已开启的设置（非荣耀设备空转）
    container.read(honorHiResProvider.notifier).init();
  }
  if (PlatformCaps.isAndroid || PlatformCaps.isOhos) {
    container.read(watchLinkControllerProvider).init();
  }

  final t0 = Stopwatch()..start();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final ms = t0.elapsedMilliseconds;
    AppLog.info('startup', '首帧渲染完成 ${ms}ms（从 main 起算）');
  });

  unawaited(
    guardFuture(
      AudioService.init(
        builder: () => XianYuAudioHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'cc.xymusic.mobile.channel.audio',
          androidNotificationChannelName: '弦予音乐播放控制',
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: true,
          androidNotificationIcon: 'drawable/ic_notification',
          // 不设 artDownscaleWidth/Height：锁屏/通知封面按原图解码（原生侧 -1），
          // 512 降采样在系统音乐锁屏全屏放大后明显模糊
          androidNotificationClickStartsActivity: true,
        ),
      ).then(
        (h) {
          container.read(playerRuntimeProvider).setAudioHandler(h);
          AppLog.info('startup', 'AudioService 初始化完成');
        },
        onError: (Object e, StackTrace st) {
          AppLog.error('startup', 'AudioService 初始化失败: $e\n$st');
        },
      ),
      tag: 'lib/main.dart:174',
    ),
  );
}

void _installErrorReporting(ProviderContainer container) {
  var reportingError = false;
  // 同一异常逐帧重复时（如语义树断言循环）会把 error 上报打满，
  // 触发服务端「请求过于频繁」全局限流——登录后所有 authed 请求
  // （含排行榜）跟着 429。本地日志照记，上报按最小间隔限速。
  var lastReportAt = DateTime.fromMillisecondsSinceEpoch(0);
  const reportMinInterval = Duration(seconds: 30);
  bool shouldReport() {
    final now = DateTime.now();
    if (now.difference(lastReportAt) < reportMinInterval) return false;
    lastReportAt = now;
    return true;
  }

  FlutterError.onError = (details) {
    if (reportingError) return;
    reportingError = true;
    scheduleMicrotask(() => reportingError = false);
    final msg = details.exceptionAsString();
    final stack = details.stack?.toString() ?? '';
    AppLog.fatal('flutter', '$msg\n$stack');
    FlutterError.presentError(details);
    if (!shouldReport()) return;
    try {
      unawaited(
        guardFuture(
          container
              .read(accountApiProvider)
              .reportError(
                errorType: 'flutter',
                errorMessage: msg,
                errorStack: stack,
                page: 'global',
              )
              .catchError((Object e) {
                AppLog.warn('startup', 'flutter error report failed: $e');
              }),
          tag: 'lib/main.dart:226',
        ),
      );
    } catch (e) {
      AppLog.warn('startup', '错误上报失败: $e');
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    if (reportingError) return true;
    reportingError = true;
    scheduleMicrotask(() => reportingError = false);
    AppLog.fatal('platform', '$error\n$stack');
    if (!shouldReport()) return true;
    try {
      unawaited(
        guardFuture(
          container
              .read(accountApiProvider)
              .reportError(
                errorType: 'platform',
                errorMessage: error.toString(),
                errorStack: stack.toString(),
                page: 'global',
              )
              .catchError((Object e) {
                AppLog.warn('startup', 'platform error report failed: $e');
              }),
          tag: 'lib/main.dart:253',
        ),
      );
    } catch (e) {
      AppLog.warn('startup', '错误上报失败: $e');
    }
    return true;
  };
}

class AppWarmupRunner extends ConsumerStatefulWidget {
  const AppWarmupRunner({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppWarmupRunner> createState() => _AppWarmupRunnerState();
}

class _AppWarmupRunnerState extends ConsumerState<AppWarmupRunner>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    ref.listenManual(rustInitProvider, (prev, next) {
      if (next.hasValue || next.hasError) _runStartupPluginAutoUpdate();
      // Rust 就绪后挂载兜底配置同步（验签依赖桥）
      if (next.hasValue) {
        initFallbackModuleSync(ProviderScope.containerOf(context));
      }
    });

    ref.listenManual(settingsProvider, (prev, next) {
      if (next.hasValue) {
        final container = ProviderScope.containerOf(context);
        unawaited(
          guardFuture(
            container.read(dlnaCastProvider.notifier).applyRendererSetting(),
            tag: 'lib/main.dart:303',
          ),
        );
      }
    });
  }

  // 分节打点 250ms 防抖：进后台/失活前强制落账，防抖窗口内被杀进程
  // 不丢账本（丢账会导致 LWW 误采云端旧值）
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(
        guardFuture(flushPendingSectionMarks(), tag: 'lib/main.dart:320'),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _runStartupPluginAutoUpdate() {
    runPluginAutoUpdateOnStartup(
      ProviderScope.containerOf(context),
      (message) => AppLog.info('plugin', message),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
