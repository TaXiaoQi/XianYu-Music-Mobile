import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// 顶层水滴下沉机制：底栏/顶栏水滴共用库内顶层宿主
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletOverlayHost, bottomBarDropletChannel, topTabDropletChannel;

import 'src/core/rust_init.dart';
import 'src/core/settings.dart';
import 'src/core/application_logger.dart';
import 'src/core/app_colors.dart';
import 'src/core/system_ui.dart' show androidSdkIntProvider;
import 'src/auth/account_api.dart';
import 'src/i18n/i18n.dart';
import 'src/navigation/mini_player_overlay.dart';
import 'src/navigation/routes.dart';
import 'src/navigation/shell.dart'
    show
        fixedNavBarSurfaceFill,
        isLandscapeProvider,
        navBarHiddenProvider,
        navOnRootPathProvider;
import 'src/plugin/lx_update_alerts.dart';
import 'src/security/app_lock.dart';
import 'src/update/app_update.dart';
import 'src/widgets/app_toast.dart' show appToastOverlayKey;
import 'src/widgets/flying_cover.dart';
import 'src/widgets/glass_settings.dart';
import 'src/widgets/list_metrics.dart';
import 'src/widgets/privacy_policy.dart';
import 'src/widgets/custom_background.dart';
import 'src/widgets/chrome_glass_frame.dart';
import 'src/widgets/liquid_wave.dart';
import 'src/widgets/xianyu_glass.dart';
import 'src/widgets/press_scale.dart';
import 'src/widgets/blur_budget.dart'
    show
        BlurSurfaceType,
        watchBlurBudget,
        surfaceBlurSigma,
        globalIsTransitioning,
        globalIsTabSwitching;
import 'l10n/gen/app_localizations.dart';

const SnackBarThemeData _toastTheme = SnackBarThemeData(
  behavior: SnackBarBehavior.floating,
  width: 240,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(60)),
  ),
  backgroundColor: Color(0xE6323232),
  elevation: 0,
  contentTextStyle: TextStyle(
    color: Colors.white,
    fontSize: 13.5,
    height: 1.3,
    decoration: TextDecoration.none,
  ),
  insetPadding: EdgeInsets.symmetric(vertical: 14),
);

/// 新安卓（API 35+）三键区液态玻璃垫：液态底栏同款 XianyuGlass shader
/// （同 refract/specular/edge/blur 档位），radius 0 全宽矩形。
/// 转场/换页窗口降级纯色块：垫是三大键适配新增的液态采样面（此前液态
/// 导航优化时不存在），路由转场中页面在它身后滑动，合成器每帧对其
/// shader backdrop 重采样——retained 层不受任何信号静默管（合成期成本），
/// 我的→设置 push 掉帧残留源；色块 fill 与 shader 的 backgroundColor
/// 同源（48px 条带上折射本就弱），窗口两端跳变不可感
class _SystemNavLiquidPad extends ConsumerStatefulWidget {
  const _SystemNavLiquidPad({required this.fill});

  final Color fill;

  @override
  ConsumerState<_SystemNavLiquidPad> createState() =>
      _SystemNavLiquidPadState();
}

class _SystemNavLiquidPadState extends ConsumerState<_SystemNavLiquidPad> {
  bool _degraded = false;

  void _syncDegraded() {
    final degraded = globalIsTransitioning.value || globalIsTabSwitching.value;
    if (degraded == _degraded) return;
    setState(() => _degraded = degraded);
  }

  @override
  void initState() {
    super.initState();
    _degraded = globalIsTransitioning.value || globalIsTabSwitching.value;
    globalIsTransitioning.addListener(_syncDegraded);
    globalIsTabSwitching.addListener(_syncDegraded);
  }

  @override
  void dispose() {
    globalIsTransitioning.removeListener(_syncDegraded);
    globalIsTabSwitching.removeListener(_syncDegraded);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quality = liquidGlassQualitySetting(ref);
    final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);
    return RepaintBoundary(
      child: ClipRect(
        child: _degraded
            ? ColoredBox(color: widget.fill)
            : XianyuGlass(
                radius: 0,
                refract: xianyuRefractOf(quality),
                chroma: xianyuChromaOf(quality),
                blurSigma: surfaceBlurSigma(
                  base: xianyuBackdropBlurOf(quality),
                  budget: budget,
                  type: BlurSurfaceType.bottomBar,
                  crispAtRest: true,
                ),
                backgroundColor: widget.fill,
                specular: xianyuSpecularOf(quality),
                edgeAmount: xianyuEdgeOf(quality),
                saturation: xianyuSaturationOf(quality),
                child: const SizedBox.expand(),
              ),
      ),
    );
  }
}

class XianYuApp extends ConsumerStatefulWidget {
  const XianYuApp({super.key});

  @override
  ConsumerState<XianYuApp> createState() => _XianYuAppState();
}

class _XianYuAppState extends ConsumerState<XianYuApp>
    with WidgetsBindingObserver {
  // 飞行封面顶层宿主（第一级）：位于 Navigator 与 mini 播放条之上的独立 Overlay
  final GlobalKey<OverlayState> _flyingOverlayKey = GlobalKey<OverlayState>();
  int? _cachedAccent;
  bool? _cachedPredictiveBack;
  WallpaperTextColor _cachedTextMode = WallpaperTextColor.follow;
  ThemeData? _lightTheme;
  ThemeData? _darkTheme;
  bool _loggedHomeFirstFrame = false;

  /// 已预缓存过的壁纸路径：build 每次都 precache 会在壁纸文件缺失后
  /// 逐帧抛 PathNotFoundException（经 FlutterError.onError 打成 FATAL）
  String? _precachedBgPath;

  // ---- 应用锁（iOS Face ID / 触控 ID）----
  bool _appLocked = false;
  bool _appLockInitialChecked = false;
  bool _appLockAuthInFlight = false;
  bool _appLockAuthFailed = false;
  bool _appWasPaused = false;

  /// 上次键盘高度（物理像素）：IME 收起键不经过框架、焦点残留在输入框，
  /// 据 inset 归零主动失焦——全局清除键入状态，避免残留焦点把键盘再拉起
  double? _lastKeyboardInset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lang = ref.read(settingsProvider).valueOrNull?.language;
    if (lang != null) I18n.setMode(_i18nModeFor(lang));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    final settings = ref.read(settingsProvider).valueOrNull;
    if ((settings?.language ?? AppLanguage.system) == AppLanguage.system) {
      I18n.setMode(_i18nModeFor(AppLanguage.system));
      if (mounted) setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused) {
      // 只在真正进入过后台才锁：应用内跳系统弹窗（如验证框本身）不算
      _appWasPaused = true;
    } else if (state == AppLifecycleState.resumed && _appWasPaused) {
      _appWasPaused = false;
      _maybeRequireAppLock();
    }
  }

  /// 壁纸预缓存：只在路径变化时执行一次。
  /// 原实现每次 build 都往 post-frame 挂一次 precacheImage，而音效页
  /// 拖动滑杆会连续提交设置、根 widget 随之反复重建；壁纸文件一旦缺失
  /// （壁纸缓存淘汰/手动删除），每帧都会重试解码同一个不存在的文件，
  /// PathNotFoundException 经 FlutterError.onError 记成 FATAL，形成
  /// 「297 条致命崩溃」日志风暴。这里改为：路径未变不重试、文件不存在
  /// 不发起解码、解码失败由 onError 静默吞掉（不落到 FlutterError）。
  void _precacheWallpaper(String path) {
    if (path.isEmpty || _precachedBgPath == path) return;
    _precachedBgPath = path;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        if (!await File(path).exists()) return;
      } catch (e) {
        AppLog.debug('ui', '检查壁纸文件失败: $e');
        return;
      }
      if (!mounted) return;
      precacheImage(
        FileImage(File(path)),
        context,
        onError: (_, _) {},
      ).catchError((Object e) {
        AppLog.debug('ui', '壁纸预缓存失败: $e');
      });
    });
  }

  /// 开启应用锁时置锁定态并自动弹验证。
  void _maybeRequireAppLock() {
    final enabled =
        ref.read(settingsProvider).valueOrNull?.appLockEnabled ?? false;
    if (!enabled) return;
    if (!_appLocked && mounted) {
      setState(() {
        _appLocked = true;
        _appLockAuthFailed = false;
      });
    }
    unawaited(_authenticateAppLock());
  }

  Future<void> _authenticateAppLock() async {
    if (_appLockAuthInFlight) return;
    _appLockAuthInFlight = true;
    if (_appLockAuthFailed && mounted) {
      setState(() => _appLockAuthFailed = false);
    }
    final ok = await AppLock.authenticate();
    _appLockAuthInFlight = false;
    if (!mounted) return;
    if (ok && _appLocked) {
      setState(() {
        _appLocked = false;
        _appLockAuthFailed = false;
      });
    } else if (_appLocked) {
      setState(() => _appLockAuthFailed = true);
    }
  }

  @override
  void didChangeMetrics() {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return;
    final inset = view.viewInsets.bottom;
    if (_lastKeyboardInset != null && _lastKeyboardInset! > 0 && inset == 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    _lastKeyboardInset = inset;
  }

  Future<void> _runStartupAfterConsent(WidgetRef ref) async {
    var navContext = appNavigatorKey.currentContext;
    if (navContext == null) {
      // 导航器尚未挂载：有界等待（最多约 10 秒），避免 post-frame 递归无限重试
      for (var i = 0; i < 100 && mounted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        navContext = appNavigatorKey.currentContext;
        if (navContext != null) break;
      }
    }
    if (navContext == null || !mounted) {
      AppLog.warn('startup', '等待导航上下文超时，跳过启动后置流程');
      return;
    }
    if (!navContext.mounted) return;
    final agreed = await ensurePrivacyConsent(navContext);
    if (!agreed || !mounted) return;
    ref.read(accountApiProvider).reportAppOpen();
    unawaited(runStartupVersionChecks(ref));
  }

  ColorScheme _schemeWithExactAccent({
    required Color accent,
    required Brightness brightness,
  }) {
    final dark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    );
    final hsl = HSLColor.fromColor(accent);
    var primary = accent;
    if (dark && hsl.lightness < 0.4) {
      primary = hsl.withLightness(0.5).toColor();
    }
    Color onOf(Color c) =>
        c.computeLuminance() > 0.55 ? const Color(0xFF1F1F1F) : Colors.white;
    final primaryContainer = dark
        ? Color.lerp(primary, Colors.black, 0.55)!
        : Color.lerp(primary, Colors.white, 0.85)!;
    final onPrimaryContainer = dark
        ? Color.lerp(primary, Colors.white, 0.8)!
        : Color.lerp(primary, Colors.black, 0.45)!;
    final secondary = hsl
        .withSaturation((hsl.saturation * 0.45).clamp(0.0, 1.0))
        .toColor();
    final secondaryContainer = dark
        ? Color.lerp(secondary, Colors.black, 0.5)!
        : Color.lerp(secondary, Colors.white, 0.85)!;
    final onSecondaryContainer = dark
        ? Color.lerp(secondary, Colors.white, 0.75)!
        : Color.lerp(secondary, Colors.black, 0.4)!;
    return base.copyWith(
      primary: primary,
      onPrimary: onOf(primary),
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      inversePrimary: dark ? onPrimaryContainer : primary,
      secondary: secondary,
      onSecondary: onOf(secondary),
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: onSecondaryContainer,
      tertiary: primary,
      onTertiary: onOf(primary),
      tertiaryContainer: primaryContainer,
      onTertiaryContainer: onPrimaryContainer,
    );
  }

  void _ensureThemes(
    int accent,
    bool predictiveBack,
    WallpaperTextColor textMode,
  ) {
    if (_cachedAccent == accent &&
        _cachedPredictiveBack == predictiveBack &&
        _cachedTextMode == textMode &&
        _lightTheme != null) {
      return;
    }
    _cachedAccent = accent;
    _cachedPredictiveBack = predictiveBack;
    _cachedTextMode = textMode;
    final seed = Color(accent);
    PageTransitionsTheme transitions() => PageTransitionsTheme(
      builders: {
        TargetPlatform.android: predictiveBack
            ? const PredictiveBackPageTransitionsBuilder(
                fallbackColor: Colors.transparent,
              )
            : const FadeForwardsPageTransitionsBuilder(
                backgroundColor: Colors.transparent,
              ),
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
      },
    );
    final lightTransitions = transitions();
    final darkTransitions = transitions();
    final lightScheme = _schemeWithExactAccent(
      accent: seed,
      brightness: Brightness.light,
    );
    final lightBase = ThemeData(
      colorScheme: lightScheme,
      scaffoldBackgroundColor: Colors.transparent,
      // 按压反馈统一交给 PressableScale 弹簧，去掉 Material 灰色 ink 框
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFF4F4F6),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: _toastTheme,
      pageTransitionsTheme: lightTransitions,
      useMaterial3: true,
    );
    _lightTheme = _applyWallpaperTextMode(
      lightBase,
      textMode,
      darkTheme: false,
    );
    final darkScheme = _schemeWithExactAccent(
      accent: seed,
      brightness: Brightness.dark,
    );
    _darkTheme = ThemeData(
      colorScheme: darkScheme.copyWith(
        surface: const Color(0xFF262626),
        surfaceContainerLowest: const Color(0xFF1f1f1f),
        surfaceContainerLow: const Color(0xFF262626),
        surfaceContainer: const Color(0xFF2c2c2c),
        surfaceContainerHigh: const Color(0xFF333333),
        surfaceContainerHighest: const Color(0xFF3a3a3a),
      ),
      scaffoldBackgroundColor: Colors.transparent,
      // 按压反馈统一交给 PressableScale 弹簧，去掉 Material 灰色 ink 框
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF222222),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFF303030),
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF333333),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: _toastTheme,
      pageTransitionsTheme: darkTransitions,
      useMaterial3: true,
    );
    _darkTheme = _applyWallpaperTextMode(
      _darkTheme!,
      textMode,
      darkTheme: true,
    );
  }

  ThemeData _applyWallpaperTextMode(
    ThemeData base,
    WallpaperTextColor mode, {
    required bool darkTheme,
  }) {
    if (mode == WallpaperTextColor.follow) return base;
    // 暗色字体只在浅色主题翻转容器：深色主题保持原生深容器浅字，与
    // wallpaperBlockFill 的深色主题恒深色块判定配套（壁纸模式深色适配）
    if (mode == WallpaperTextColor.dark && darkTheme) return base;
    final Color onSurface;
    final Color onSurfaceVariant;
    if (mode == WallpaperTextColor.light) {
      onSurface = const Color(0xFFFFFFFF);
      onSurfaceVariant = const Color(0xB3FFFFFF);
    } else {
      onSurface = const Color(0xE6000000);
      onSurfaceVariant = const Color(0x8A000000);
    }
    final ColorScheme containers;
    if (mode == WallpaperTextColor.light) {
      containers = base.colorScheme.copyWith(
        // surface 一并翻转：底部弹层 Material(color: surface) 等直接画
        // surface 的容器要与深容器/白字配套，否则白底白字
        surface: const Color(0xFF262626),
        surfaceContainerLowest: const Color(0xFF1f1f1f),
        surfaceContainerLow: const Color(0xFF262626),
        surfaceContainer: const Color(0xFF2c2c2c),
        surfaceContainerHigh: const Color(0xFF333333),
        surfaceContainerHighest: const Color(0xFF3a3a3a),
        // outline 一并翻转：歌曲行序号/拖拽把手等弱化文字跟字体颜色设置
        outline: const Color(0x99FFFFFF),
        // 分隔线/边框同步翻转，避免浅壁纸上残留深色线框
        outlineVariant: const Color(0x33FFFFFF),
      );
    } else {
      containers = base.colorScheme.copyWith(
        surfaceContainerLowest: const Color(0xFFFFFFFF),
        surfaceContainerLow: const Color(0xFFF7F7F8),
        surfaceContainer: const Color(0xFFEFEFF1),
        surfaceContainerHigh: const Color(0xFFE7E7EA),
        surfaceContainerHighest: const Color(0xFFDFDFE4),
        outline: const Color(0x73000000),
        outlineVariant: const Color(0x24000000),
      );
    }
    return base.copyWith(
      colorScheme: containers.copyWith(
        onSurface: onSurface,
        onSurfaceVariant: onSurfaceVariant,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: onSurface,
        displayColor: onSurface,
      ),
      iconTheme: IconThemeData(color: onSurface),
      // 亮色字体模式：文字全局染白，dialogTheme 仍是固定白底会白底白字
      // （更新弹窗等 AlertDialog 内容不可见），容器随 surfaceContainer 一起翻转
      dialogTheme: mode == WallpaperTextColor.light
          ? base.dialogTheme.copyWith(backgroundColor: const Color(0xFF333333))
          : base.dialogTheme,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AppLanguage?>(
      settingsProvider.select((s) => s.valueOrNull?.language),
      (_, next) => I18n.setMode(_i18nModeFor(next ?? AppLanguage.system)),
    );
    final init = ref.watch(rustInitProvider);
    // 根 widget 只 select 主题/启动相关的 8 个字段：其余 120+ 设置 setter
    // （歌词字号、偏移、浮窗开关……）不再触发 MaterialApp 整树 rebuild
    final (
      accent: accent,
      themeModePref: themeModePref,
      predictiveBack: enablePredictiveBack,
      cbActive: cbActive,
      cbTextMode: cbTextModeRaw,
      cbImagePath: cbImagePath,
      language: language,
      loaded: settingsLoaded,
      appLockEnabled: lockEnabled,
    ) = ref.watch(
      settingsProvider.select((s) {
        final v = s.valueOrNull;
        final cb = v?.customBackground;
        return (
          accent: v?.accentColor ?? 0xFFEC4141,
          themeModePref: v?.themeMode ?? ThemeModePreference.system,
          predictiveBack: v?.enablePredictiveBack ?? false,
          cbActive: cb?.active == true,
          cbTextMode: cb?.textMode,
          cbImagePath: cb?.imagePath ?? '',
          language: v?.language ?? AppLanguage.system,
          loaded: v != null,
          appLockEnabled: v?.appLockEnabled ?? false,
        );
      }),
    );
    final themeMode = switch (themeModePref) {
      ThemeModePreference.light => ThemeMode.light,
      ThemeModePreference.dark => ThemeMode.dark,
      ThemeModePreference.system => ThemeMode.system,
    };
    final textMode = cbActive
        ? (cbTextModeRaw ?? WallpaperTextColor.follow)
        : WallpaperTextColor.follow;
    _ensureThemes(accent, enablePredictiveBack, textMode);
    final ThemeData theme = _lightTheme!;
    final ThemeData darkTheme = _darkTheme!;
    if (cbActive && cbImagePath.isNotEmpty) _precacheWallpaper(cbImagePath);
    final locale = _localeFor(language);
    // stretch 效果的 shader filter 层会让 Impeller 下的 backdrop 采样失效
    // （见 _NoStretchScrollBehavior 注释），玻璃材质开启时整体禁用
    final glassActive = glassMaterialActive(ref);
    final l10nDelegates = [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ];

    if (init.hasValue && !_loggedHomeFirstFrame) {
      _loggedHomeFirstFrame = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_runStartupAfterConsent(ref));
      });
    }
    // 应用锁初始检查：设置加载完成后（含冷启动直接带锁进入）。
    if (!_appLockInitialChecked && settingsLoaded) {
      _appLockInitialChecked = true;
      if (lockEnabled) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _maybeRequireAppLock();
        });
      }
    }

    return init.hasError
        ? MaterialApp(
            title: '${tr('弦予音乐')}${kDebugMode ? '·测试' : ''}',
            debugShowCheckedModeBanner: false,
            theme: theme,
            darkTheme: darkTheme,
            themeMode: themeMode,
            locale: locale,
            localizationsDelegates: l10nDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: _InitErrorScreen(
              error: init.error!,
              onRetry: () => ref.invalidate(rustInitProvider),
            ),
          )
        : MaterialApp.router(
            key: ValueKey('app-${I18n.mode.name}'),
            title: '${tr('弦予音乐')}${kDebugMode ? '·测试' : ''}',
            debugShowCheckedModeBanner: false,
            theme: theme,
            darkTheme: darkTheme,
            themeMode: themeMode,
            locale: locale,
            scrollBehavior:
                (glassActive
                        ? const _NoStretchScrollBehavior()
                        : const MaterialScrollBehavior())
                    .copyWith(dragDevices: _mirrorMouseDragDevices),
            localizationsDelegates: l10nDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: appRouter,
            builder: (context, child) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final overlay = _flyingOverlayKey.currentState;
                if (overlay != null) FlyingCover.instance.attach(overlay);
              });
              // 字号/缩放相关仅 4 字段经 Consumer select：其余设置 setter
              // 不再经此 builder 重建整个路由子树
              return Consumer(
                builder: (context, ref, _) {
                  final (
                    fontSize: fontSize,
                    uiScaleUnified: uiScaleUnified,
                    uiScaleIndex: uiScaleIndex,
                    uiScaleIndexLandscape: uiScaleIndexLandscape,
                  ) = ref.watch(
                    settingsProvider.select((s) {
                      final v = s.valueOrNull;
                      return (
                        fontSize: v?.fontSize ?? AppFontSize.system,
                        uiScaleUnified: v?.uiScaleUnified ?? true,
                        uiScaleIndex: v?.uiScaleIndex ?? 1,
                        uiScaleIndexLandscape: v?.uiScaleIndexLandscape ?? 1,
                      );
                    }),
                  );
                  final textScaler = fontSize.followsSystem
                      ? MediaQuery.textScalerOf(context)
                      : TextScaler.linear(fontSize.scale);
                  // 系统字体缩放因子：列表大小/样式大小「跟随系统」档的等比基准
                  //（builder 的 context 在 routeChild 改写之上，拿到的是系统原始值）
                  final systemScale =
                      MediaQuery.textScalerOf(context).scale(100) / 100;
                  ListMetrics.systemTextScale = systemScale;
                  final baseMq = MediaQuery.of(context);
                  // 整套 UI 缩放（外观-样式大小）：标准档直通；其余档把路由
                  // 子树按「逻辑画布 = 视口 / 缩放」布局，再用 FittedBox 等比
                  // 铺回视口——矢量绘制不糊、命中测试随变换自动映射；页内
                  // MediaQuery 同步改写口径，避免 mq.size 仍按整屏算导致溢出；
                  // 壁纸与迷你条/水滴等系统 chrome 不参与缩放
                  // 样式大小档位：统一开关关闭时横屏走独立档；-1 跟随系统
                  //（整套 UI 直接乘系统缩放因子，固定档按索引查表）
                  final uiIndex = uiScaleIndexForFields(
                    loaded: settingsLoaded,
                    unified: uiScaleUnified,
                    index: uiScaleIndex,
                    landscapeIndex: uiScaleIndexLandscape,
                    landscape: baseMq.orientation == Orientation.landscape,
                  );
                  // 「跟随系统」档直接乘系统字体缩放因子；固定档走静态校
                  // 正表（kUiScaleValues 已并入系统默认档 0.9 观感校正），
                  // 无运行时变量
                  final uiScale = uiIndex < 0
                      ? systemScale
                      : uiScaleOf(uiIndex);
                  Widget routeChild = ZoomOriginRecorder(
                    child: MediaQuery(
                      data: baseMq.copyWith(textScaler: textScaler),
                      child: child!,
                    ),
                  );
                  if (uiScale != 1.0) {
                    routeChild = FittedBox(
                      fit: BoxFit.fill,
                      child: SizedBox(
                        width: baseMq.size.width / uiScale,
                        height: baseMq.size.height / uiScale,
                        child: MediaQuery(
                          data: baseMq.copyWith(
                            textScaler: textScaler,
                            size: baseMq.size / uiScale,
                            padding: baseMq.padding / uiScale,
                            viewPadding: baseMq.viewPadding / uiScale,
                            viewInsets: baseMq.viewInsets / uiScale,
                            devicePixelRatio: baseMq.devicePixelRatio * uiScale,
                          ),
                          child: child,
                        ),
                      ),
                    );
                  }
                  final navPadSafeBottom = baseMq.padding.bottom;
                  final navPadFloating =
                      ref.watch(
                        settingsProvider.select(
                          (s) => s.valueOrNull?.floatingNavBar,
                        ),
                      ) ??
                      true;
                  final navPadHidden =
                      ref.watch(navBarHiddenProvider) > 0 ||
                      !ref.watch(navOnRootPathProvider);
                  final navPadSdk =
                      ref.watch(androidSdkIntProvider).valueOrNull ?? 0;
                  final navPadSide =
                      ref.watch(
                        settingsProvider.select(
                          (s) => s.valueOrNull?.navBarPosition,
                        ),
                      ) ==
                      NavBarPosition.side;
                  final navPadWallpaper = wallpaperGlassActive(ref);
                  // 新安卓（API 35+）三键区条带双轨（仅三键导航，手势条区不
                  // 垫：透明融合露出页面内容，小白条直接压在内容上——与播
                  // 放页同构，2026-11-26 用户定稿）：
                  // 玻璃垫（PlayerNavigatorHost 之前槽位）——毛玻璃开时与
                  // 底栏同一份 fill/sigma/共享 backdrop 组，材质随底栏，固
                  // 定与悬浮底栏均适用；播放页 Navigator 在其上保持沉浸不
                  // 垫。blur 采样在该槽位已真机验证可靠，PlayerNavigatorHost
                  // 之上层级的 blur 不可靠（半透明读作直接透明，已实测证伪）
                  // 色块垫（PlayerNavigatorHost 之上，对齐旧安卓原生涂色覆
                  // 盖一切的 z 序）——实底档悬浮=appSurfaceBg（不透明页面
                  // 背景），固定/侧边栏=底栏同源 fill 合成色。scaffoldBackg
                  // roundColor 是 transparent，不可直接作垫色（悬浮透底事
                  // 故根因）
                  final stripSdkNew =
                      navPadSdk >= 35 &&
                      !ref.watch(isLandscapeProvider) &&
                      // ≥40dp 才是三键带（chromeBottomSink 同判据）；手势条区
                      // （小 inset）不垫，透明融合
                      navPadSafeBottom >= 40;
                  final (barFill, _) = fixedNavBarSurfaceFill(context, ref);
                  // 玻璃垫按「材质开启」口径（毛玻璃或液态任一开，性能优先
                  // 除外）覆盖固定与悬浮底栏；液态档 fill/sigma 取液态底栏
                  // 同款。侧边栏无底栏玻璃衔接语境，恒色块
                  final frostStripShow =
                      stripSdkNew && !navPadSide && glassMaterialActive(ref);
                  final (stripFill, stripLiquid) = systemNavStripGlassStyle(
                    context,
                    ref,
                    barFill,
                  );
                  // 液态条带垫接管三键区（含壁纸模式）：液态开即全导航面
                  // 液态，与悬浮顶栏同轨（顶栏液态判断无壁纸排除）；壁纸
                  // 毛玻璃垫让位防双垫叠 blur。旧安卓（API<35）无液态垫，
                  // 壁纸垫恒在
                  final stripLiquidShow = frostStripShow && stripLiquid;
                  // 壁纸模式系统三键区磨砂垫：全局挂在路由之上——二级页等
                  // push 路由会盖住 shell，shell 内的垫子够不着三键区，必须
                  // 在最上层补材质；播放页（独立 Navigator 在垫之上）保持沉
                  // 浸不垫。固定底栏可见时不叠垫：其玻璃 backdrop 区域含
                  // SafeArea、原生涂透明后延伸覆盖三键区，垫再叠一层即双重
                  // 玻璃（双 blur+双色块）——与栏面色差断阶（新安卓毛玻璃
                  // 档真机实测）；悬浮胶囊/底栏隐藏时玻璃不进三键区才垫
                  final navPadShow =
                      navPadWallpaper &&
                      !stripLiquidShow &&
                      !ref.watch(isLandscapeProvider) &&
                      !navPadSide &&
                      (navPadFloating || navPadHidden) &&
                      // 同 stripSdkNew：仅三键带，手势条区透明融合不垫
                      navPadSafeBottom >= 40;
                  final Color? navBlockColor;
                  if (!stripSdkNew || navPadWallpaper || frostStripShow) {
                    navBlockColor = null;
                  } else if (navPadFloating && !navPadSide) {
                    navBlockColor = appSurfaceBg(context);
                  } else {
                    navBlockColor = Color.alphaBlend(
                      barFill,
                      Theme.of(context).scaffoldBackgroundColor,
                    );
                  }
                  // 全局按压缩放宿主：罩住全部路由与系统 chrome。
                  // 全局点空白失焦：iOS 键盘无返回键/完成键兜底收起路径
                  //（安卓靠返回手势），点输入框以外一律收起键盘。手势
                  // 竞技场里按钮/滑杆等已认领的手势优先，空白处无人认领
                  // 才走这里，不影响既有点击交互
                  return GestureDetector(
                    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                    child: PressScaleHost(
                      child: MediaQuery(
                        data: baseMq.copyWith(textScaler: textScaler),
                        child: NotificationListener<NavigationNotification>(
                          onNotification: (_) {
                            // app 完全接管返回（frameworkHandlesBack 恒 true）：
                            // 1) 系统永不自动处理返回——根部退出不再触发系统的
                            //    back-to-home 预测预览（app 内关闭预测开关后，
                            //    退出软件就不走系统预测路线了）；
                            // 2) 手势/返回键全部进 Dart：预测开时 detector 认领走
                            //    预测转场；detector 全 decline（预测关/根部）时
                            //    PredictiveBackOffFallback 兜底走经典链（根部
                            //    「再按一次退出」）。
                            // 吞掉子树全部 NavigationNotification，防播放页 idle
                            // 待机页的后发 canPop=false 覆盖导致引擎注销回调、
                            // 下一次手势被系统直接 finish 退软件
                            SystemNavigator.setFrameworkHandlesBack(true);
                            return true;
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // 根层水滴捕获边界（appRootCaptureKey）：背景+路由子树
                              // +三键区垫+mini 播放条，水滴透镜页面纹理从这里区域
                              // 抓帧——mini 条在边界内，按压鼓出带才能折射到贴着的
                              // 它。mini 条采样读黑由其玻璃的 chrome 帧预模糊裁剪
                              // 条快照根治（LiveLiquidSurface uSnapOn 路径，shader
                              // 快照分支不采样 backdrop，抓帧重挂无从毒害；四轮真
                              // 机实证的「实时采样被抓帧扫到即黑」只存在于实时路径）
                              RepaintBoundary(
                                key: appRootCaptureKey,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    // chrome 液态玻璃缓存帧边界（自带独立 Repaint
                                    // Boundary）：包住背景层 + 路由子树（含 shell 悬浮
                                    // 顶栏/底栏），供转场降级窗口复用上一帧液态渲染
                                    // 输出（见 chrome_glass_frame.dart）
                                    ChromeGlassFrameBoundary(
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          ColoredBox(
                                            color: appSurfaceBg(context),
                                            child:
                                                const CustomBackgroundLayer(),
                                          ),
                                          ScrollOffsetCapture(
                                            child: routeChild,
                                          ),
                                        ],
                                      ),
                                    ),
                                    // 壁纸模式三键区磨砂垫 + 材质档毛玻璃垫：垫在路由与
                                    // mini 播放条之间（播放页 Navigator 在其上，不垫）。
                                    // 毛玻璃垫不并入 navGlassKey 共享回读组（壁纸垫保留
                                    // 既有构成），组捕获在新安卓真机（Impeller）对紧邻
                                    // 堆叠成员会读黑——悬浮底栏整条发灰的根因
                                    if (navPadShow)
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        height: navPadSafeBottom,
                                        child: SystemNavGlassPad(
                                          groupKey: navGlassKey,
                                        ),
                                      ),
                                    // 毛玻璃条带垫：壁纸模式不挂（壁纸垫覆盖）；固定底
                                    // 栏可见时不挂——其玻璃 backdrop 区域含 SafeArea、
                                    // 延伸覆盖三键区，垫再叠一层即双重玻璃色差断阶；悬
                                    // 浮胶囊/底栏隐藏时玻璃不进三键区才垫
                                    if (frostStripShow &&
                                        !stripLiquid &&
                                        !navPadWallpaper &&
                                        (navPadFloating || navPadHidden))
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        height: navPadSafeBottom,
                                        child: SystemNavGlassPad(
                                          fill: stripFill,
                                        ),
                                      ),
                                    // mini 播放条顶层宿主：位于 Navigator 之上，所有
                                    // 页面（含播放页）转场都从播放条背后滑过。在根层
                                    // 捕获边界内（水滴折射含其本体）；其玻璃 backdrop
                                    // 走 chrome 帧预模糊裁剪条快照（LiveLiquidSurface
                                    // uSnapOn 路径，见上文），抓帧重挂无毒害
                                    const MiniPlayerOverlay(),
                                  ],
                                ),
                              ),
                              // 底栏水滴顶层宿主（库内通用机制）：位于播放条之上——
                              // 水滴独立于底栏树，长按放大鼓出栏缘、覆盖并折射上方
                              // 内容。显隐门控与 _ShellScaffold 的 hidden 完全一致
                              //（设置等非 root 页面快照会被 postFrame 重写，仅靠清
                              // 快照拦不住残影）；静息等栏内容纹理到货（冷启动首捕
                              // 窗口期内透镜无图标可合成，只剩灰玻璃泡盖在孔洞上）。
                              // 栏带折射源接 chrome 缓存帧（随帧更新重建）：顶层
                              // overlay 的实时 backdrop 采样在部分 Impeller 设备上
                              // 读黑（真机实测静息水滴栏带黑块）——帧里烘的正是无
                              // 图标栏面，快照替代实时采样（chrome 面同构）
                              ValueListenableBuilder<ChromeGlassFrame?>(
                                valueListenable: chromeGlassFrame,
                                builder: (context, frame, _) =>
                                    DropletOverlayHost(
                                      channel: bottomBarDropletChannel,
                                      hidden: navPadHidden,
                                      hiddenOpacity: glassHiddenOpacityFloor(
                                        ref,
                                      ),
                                      requireBarTextureAtRest: true,
                                      snapshotImage: frame?.image,
                                      snapshotOriginPx: frame == null
                                          ? Offset.zero
                                          : (frame.region?.topLeft ??
                                                    Offset.zero) *
                                                frame.dpr,
                                      snapshotExtentPx: frame == null
                                          ? Size.zero
                                          : (frame.region?.size ??
                                                    frame.logicalSize) *
                                                frame.dpr,
                                    ),
                              ),
                              // 顶栏水滴顶层宿主（库内通用机制）：底栏同层同构，
                              // 快照存在即渲染、清除即退场——顶栏 pill 按压放大鼓出
                              // pill 缘、覆盖并折射上方内容（此前顶栏只有树内静息
                              // 水滴）；栏带折射源同接 chrome 缓存帧
                              ValueListenableBuilder<ChromeGlassFrame?>(
                                valueListenable: chromeGlassFrame,
                                builder: (context, frame, _) =>
                                    DropletOverlayHost(
                                      channel: topTabDropletChannel,
                                      snapshotImage: frame?.image,
                                      snapshotOriginPx: frame == null
                                          ? Offset.zero
                                          : (frame.region?.topLeft ??
                                                    Offset.zero) *
                                                frame.dpr,
                                      snapshotExtentPx: frame == null
                                          ? Size.zero
                                          : (frame.region?.size ??
                                                    frame.logicalSize) *
                                                frame.dpr,
                                    ),
                              ),
                              // 材质档液态三键区垫（含壁纸模式）：必须垫在 mini
                              // 播放条/底栏水滴之上——垫内 XianyuGlass 的 shader
                              // backdrop 层位于 mini（LiveLiquidSurface 实时窗口
                              // 内每帧重建）之下时，新安卓真机 mini 采样 backdrop
                              // 读黑（整条发灰）；矩形互不重叠，上移不改观感，
                              // 播放页仍物理盖过条带保持沉浸
                              if (stripLiquidShow)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: navPadSafeBottom,
                                  child: _SystemNavLiquidPad(fill: stripFill),
                                ),
                              // 播放页独立 Navigator（五级模型第二级）：位于播放条
                              // 之上、飞行封面之下——播放页转场物理盖过播放条
                              const PlayerNavigatorHost(),
                              // 新安卓（API 35+）三键区实色条带：z 序对齐旧安卓的
                              // 原生涂色（系统窗口覆盖一切应用内容，含播放页）
                              if (navBlockColor != null)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: navPadSafeBottom,
                                  child: ColoredBox(color: navBlockColor),
                                ),
                              // 飞行封面顶层宿主（第一级）：高于播放条与一切路由，
                              // 预测性返回的页面缩放不再牵连封面飞行
                              Overlay(
                                key: _flyingOverlayKey,
                                initialEntries: [
                                  OverlayEntry(
                                    builder: (_) => const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                              // LX 插件自报更新（updateAlert）提示弹窗宿主
                              const LxUpdateAlertHost(),
                              // 客户端提示 toast 顶层宿主：高于一切路由与飞行封面，
                              // 弹窗/屏障打开时提示仍可见
                              Overlay(
                                key: appToastOverlayKey,
                                initialEntries: [
                                  OverlayEntry(
                                    builder: (_) => const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                              // 应用锁屏障：盖住一切内容（含 toast），验证通过前
                              // 阻断全部交互
                              if (_appLocked)
                                Positioned.fill(
                                  child: ColoredBox(
                                    color: appSurfaceBg(context),
                                    child: SafeArea(
                                      child: Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.lock_outline,
                                              size: 44,
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              tr('应用已锁定'),
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600,
                                                decoration: TextDecoration.none,
                                              ),
                                            ),
                                            const SizedBox(height: 20),
                                            FilledButton.icon(
                                              onPressed: _authenticateAppLock,
                                              icon: const Icon(
                                                Icons.face_retouching_natural,
                                              ),
                                              label: Text(tr('验证并解锁')),
                                            ),
                                            if (_appLockAuthFailed) ...[
                                              const SizedBox(height: 14),
                                              Text(
                                                tr('验证未通过，请重试'),
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.error,
                                                  decoration:
                                                      TextDecoration.none,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          );
  }

  Locale? _localeFor(AppLanguage lang) => switch (lang) {
    AppLanguage.system => null,
    AppLanguage.zhCN => const Locale('zh'),
    AppLanguage.zhTW => const Locale('zh', 'TW'),
    AppLanguage.en => const Locale('en'),
  };

  I18nMode _i18nModeFor(AppLanguage lang) => switch (lang) {
    AppLanguage.zhCN => I18nMode.zhCn,
    AppLanguage.zhTW => I18nMode.zhTw,
    AppLanguage.en => I18nMode.en,
    AppLanguage.system => _modeForSystemLocale(),
  };

  I18nMode _modeForSystemLocale() {
    final locales = WidgetsBinding.instance.platformDispatcher.locales;
    if (locales.isEmpty) return I18nMode.zhCn;
    final first = locales.first;
    switch (first.languageCode) {
      case 'en':
        return I18nMode.en;
      case 'zh':
        final cc = first.countryCode;
        if (first.scriptCode == 'Hant' ||
            cc == 'TW' ||
            cc == 'HK' ||
            cc == 'MO') {
          return I18nMode.zhTw;
        }
        return I18nMode.zhCn;
    }
    return I18nMode.zhCn;
  }
}

/// 玻璃材质开启时禁用 Android 12 的 stretch overscroll 效果。
///
/// 框架的 StretchingOverscrollIndicator 在 overscroll 时用
/// ImageFilter.shader（stretch_effect.frag）包裹整个列表内容，而 Impeller 上
/// BackdropFilter 的 backdrop 采样在该 shader filter 层之下会失效——表现为
/// 列表滑到最底部（fling 撞边界触发 stretch）时页内玻璃卡片瞬间只剩 tint
/// 变透明，反向滚动触发 ScrollUpdateNotification→scrollEnd(0) 才恢复。
/// 顶栏/底栏/mini 播放条在列表子树之外不受影响。材质关闭（纯色块）时
/// 无 backdrop 采样，保留原生 stretch 不受影响。
/// 投屏鼠标控制：iPhone 镜像注入的点击/拖动是 mouse 类型指针，而 Flutter
/// 滚动组件默认 dragDevices 不含 mouse（按住拖动无法滚动列表），全局放开
/// mouse 拖拽；触控/触控笔/触控板保持默认支持。
const _mirrorMouseDragDevices = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.trackpad,
};

class _NoStretchScrollBehavior extends MaterialScrollBehavior {
  const _NoStretchScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class _InitErrorScreen extends StatelessWidget {
  const _InitErrorScreen({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 16),
              Text(
                tr('核心初始化失败'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text('$error', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('重试')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
