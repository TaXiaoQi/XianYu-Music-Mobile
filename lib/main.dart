import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xianyu_client_shared/client_hooks.dart';
import 'package:xianyu_client_shared/plugin_catalog_core.dart'
    show PluginCatalogCoreHooks, configurePluginCatalogCoreHooks;

import 'app.dart';
import 'src/core/application_logger.dart';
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
import 'dart:ui' as ui show FragmentProgram;
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show liquidGlassOverrideProgramFuture;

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
  // 提前创建应用数据目录（设置统一后端与曲库共用），避免设置初始化时同步/异步建目录阻塞首帧。
  try {
    final support = await getApplicationSupportDirectory();
    await Directory(p.join(support.path, 'xianyu')).create(recursive: true);
  } catch (e) {
    AppLog.warn('startup', '应用数据目录预热失败: $e');
  }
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
  // 歌词字体属于 lyrics 域：由该域监听设置加载，core/settings 不再反向依赖 lyrics。
  container.read(lyricFontBootstrapProvider);

  // 水滴独立库 shader 注入先于采样器占位启动：AssetManifest 校验 + 程序
  // 编译走 IO 线程，与下方 await 的占位图预热并行（串行会在 runApp 前
  // 多垫一次资产加载耗时）。消费方（Dart 侧 await 该 Future）晚于两者
  // 完成，赋值先后不影响语义
  liquidGlassOverrideProgramFuture = ui.FragmentProgram.fromAsset(
    'assets/shaders/xianyu_liquid.frag',
  );

  // ImageFilter.shader 校验要求索引 ≥1 的采样器已绑定：预热 1×1 占位图，
  // 栏内容纹理未捕获时兜底（运行期才创建会与首帧渲染竞态抛
  // "missing a sampler uniform"）。必须在 runApp 前完成（首帧即可能
  // 触发玻璃 shader）
  await ensureIconSamplerPlaceholder();

  unawaited(
    guardFuture(
      LiquidGlassWidgets.initialize(
        enablePerformanceMonitor: false,
        warmUpMode: GlassWarmUpMode.never,
      ).catchError((Object e) {
        AppLog.debug('async', '忽略异步异常: $e');
      }),
      tag: 'lib/main.dart:122',
    ),
  );

  runApp(
    LiquidGlassWidgets.wrap(
      adaptiveQuality: false,
      child: UncontrolledProviderScope(
        container: container,
        child: const AppWarmupRunner(child: TrialGate(child: XianYuApp())),
      ),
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
    container.read(watchLinkControllerProvider).init();
    // 荣耀高清音频播放：探测设备支持性 + 恢复已开启的设置（非荣耀设备空转）
    container.read(honorHiResProvider.notifier).init();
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
          androidStopForegroundOnPause: false,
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
      tag: 'lib/main.dart:183',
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
          tag: 'lib/main.dart:235',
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
          tag: 'lib/main.dart:262',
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
            tag: 'lib/main.dart:312',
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
        guardFuture(flushPendingSectionMarks(), tag: 'lib/main.dart:329'),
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
