import 'dart:async';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app.dart';
import 'src/core/application_logger.dart';
import 'src/core/platform_caps.dart';
import 'src/core/rust_init.dart';
import 'src/core/settings.dart';
import 'src/player/bluetooth_audio_watcher.dart';
import 'src/player/honor_hires_audio.dart';
import 'src/player/cast_provider.dart';
import 'src/plugin/plugin_updates.dart';
import 'src/plugin/fallback_modules/sync.dart';
import 'src/auth/account_api.dart';
import 'src/player/ios_widget_bridge.dart';
import 'src/player/ios_spotlight.dart';
import 'src/player/player_provider.dart';
import 'src/player/player_widget_bridge.dart';
import 'src/deeplink/deep_link_handler.dart';
import 'src/lyrics/floating_lyrics.dart';
import 'src/lyrics/status_bar_lyrics.dart';
import 'src/navigation/routes.dart';
import 'src/watch_link/watch_link_provider.dart';
import 'src/widgets/xianyu_glass.dart' show ensureIconSamplerPlaceholder;
import 'dart:ui' as ui show FragmentProgram;
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show liquidGlassOverrideProgramFuture;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 800;
  imageCache.maximumSizeBytes = 120 << 20;
  final container = ProviderContainer();
  ApplicationLogManager.instance.bootstrap();
  WidgetsBinding.instance
      .addObserver(AppLogLifecycleObserver());
  WidgetsBinding.instance
      .addObserver(AppLogBackGestureObserver());
  // 系统返回兜底必须在 Router 挂载前注册：经典返回链路
  // （Android ≤12 三大键/手势）handlePopRoute 按注册顺序遍历 observer，
  // 若晚于 go_router 注册，播放页开着时底下的页面会被 go_router 抢先 pop
  PredictiveBackOffFallback.instance.ensureRegistered();
  BackGestureNativeBridge.init();
  _installErrorReporting(container);
  AppLog.info('startup', '应用启动（main 开始）');

  container.read(rustInitProvider);

  // ImageFilter.shader 校验要求索引 ≥1 的采样器已绑定：预热 1×1 占位图，
  // 栏内容纹理未捕获时兜底（运行期才创建会与首帧渲染竞态抛
  // "missing a sampler uniform"）
  await ensureIconSamplerPlaceholder();

  // 水滴独立库 shader 注入：本机 Flutter 栈对 packages/ 键的 fromAsset 走
  // AssetManifest 校验并抛 "Payload does not have valid identifier"（真机
  // 实测），改用 app 自家已验证可加载的同名 frag 注入绕开
  liquidGlassOverrideProgramFuture = ui.FragmentProgram.fromAsset(
    'assets/shaders/xianyu_liquid.frag',
  );

  unawaited(LiquidGlassWidgets.initialize().catchError((Object _) {}));

  runApp(
    LiquidGlassWidgets.wrap(
      adaptiveQuality: true,
      child: UncontrolledProviderScope(
        container: container,
        child: const AppWarmupRunner(
          child: XianYuApp(),
        ),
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
    ).then((h) {
      audioHandler = h;
      final notifier = activePlayerNotifier;
      if (notifier != null) h.bindNotifier(notifier);
      AppLog.info('startup', 'AudioService 初始化完成');
    }, onError: (Object e, StackTrace st) {
      AppLog.error('startup', 'AudioService 初始化失败: $e\n$st');
    }),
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
      container.read(accountApiProvider).reportError(
            errorType: 'flutter',
            errorMessage: msg,
            errorStack: stack,
            page: 'global',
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
      container.read(accountApiProvider).reportError(
            errorType: 'platform',
            errorMessage: error.toString(),
            errorStack: stack.toString(),
            page: 'global',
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

class _AppWarmupRunnerState extends ConsumerState<AppWarmupRunner> {
  @override
  void initState() {
    super.initState();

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
        unawaited(container
            .read(dlnaCastProvider.notifier)
            .applyRendererSetting());
      }
    });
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
