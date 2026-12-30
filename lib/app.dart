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
    show
        DropletOverlayHost,
        bottomBarDropletChannel,
        topTabDropletChannel,
        topStandaloneDropletChannels;

import 'src/core/rust_init.dart';
import 'src/core/settings.dart';
import 'src/core/application_logger.dart';
import 'src/theme/app_colors.dart';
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
import './src/ui/app_toast.dart' show appToastOverlayKey;
import 'src/widgets/flying_cover.dart';
import './src/ui/glass_settings.dart';
import 'src/widgets/list_metrics.dart';
import './src/legal/legal_dialogs.dart';
import 'src/widgets/custom_background.dart';
import 'src/widgets/chrome_glass_frame.dart';
import 'src/widgets/liquid_wave.dart';
import 'src/widgets/xianyu_glass.dart';
import './src/ui/press_scale.dart';
import './src/ui/blur_budget.dart'
    show
        BlurSurfaceType,
        watchBlurBudget,
        surfaceBlurSigma,
        globalIsTransitioning,
        globalIsTabSwitching;

part 'app.ext1.dart';
part 'app.ext2.dart';
part 'app.widgets.dart';

const List<Locale> _supportedLocales = [
  Locale('en'),
  Locale('zh'),
  Locale('zh', 'TW'),
];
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

class XianYuApp extends ConsumerStatefulWidget {
  const XianYuApp({super.key});

  @override
  ConsumerState<XianYuApp> createState() => _XianYuAppState();
}

class _XianYuAppState extends ConsumerState<XianYuApp>
    with WidgetsBindingObserver {
  void _setState(VoidCallback fn) => setState(fn);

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
    const l10nDelegates = [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ];

    if (init.hasValue && !_loggedHomeFirstFrame) {
      _loggedHomeFirstFrame = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(
          guardFuture(_runStartupAfterConsent(ref), tag: 'lib/app.dart:234'),
        );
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
            supportedLocales: _supportedLocales,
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
            supportedLocales: _supportedLocales,
            routerConfig: appRouter,
            builder: (context, child) {
              final flyingCover = ref.read(flyingCoverProvider);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final overlay = _flyingOverlayKey.currentState;
                if (overlay != null) flyingCover.attach(overlay);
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
                        // 采集器必须和路由同处 FittedBox 设计坐标空间：否则
                        // (1) 缩放下会被此处直接替换丢弃，zoomTransitionRect
                        //     恒为 null，转场只能从屏幕中心小方块硬切；
                        // (2) 即使保留，localToGlobal 得到的外层屏幕坐标也与
                        //     路由内 MediaQuery.sizeOf 的设计画布口径不一致。
                        child: ZoomOriginRecorder(
                          child: MediaQuery(
                            data: baseMq.copyWith(
                              textScaler: textScaler,
                              size: baseMq.size / uiScale,
                              padding: baseMq.padding / uiScale,
                              viewPadding: baseMq.viewPadding / uiScale,
                              viewInsets: baseMq.viewInsets / uiScale,
                              devicePixelRatio:
                                  baseMq.devicePixelRatio * uiScale,
                            ),
                            child: child,
                          ),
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
                              // 顶栏多分段独立水滴宿主：与底栏水滴同一根层 Stack
                              //（位于 FittedBox uiScale 之外，Stack 局部坐标 =
                              // localToGlobal 视图全局坐标），每个分段胶囊登记
                              // 自己的独立通道，互不抢占也不受样式大小二次缩放。
                              Positioned.fill(
                                child: ListenableBuilder(
                                  // 只随顶栏通道增删重建：不监听 chromeGlassFrame，
                                  // 避免每次落定抓帧发布新图时整棵重建水滴宿主
                                  listenable: topStandaloneDropletChannels,
                                  builder: (context, _) {
                                    final chans =
                                        topStandaloneDropletChannels.channels;
                                    if (chans.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    final frame = chromeGlassFrame.value;
                                    return Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        for (final ch in chans)
                                          DropletOverlayHost(
                                            key: ObjectKey(ch),
                                            channel: ch,
                                            hiddenOpacity: 0.0,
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
                                      ],
                                    );
                                  },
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
}

extension _XianYuAppStatePart3 on _XianYuAppState {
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
