import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../theme/app_colors.dart';
import '../core/settings.dart';
import '../core/system_ui.dart';
import '../theme/theme_icon.dart';
import '../ui/glass_settings.dart';
import 'landscape_tab_switcher.dart';
import '../ui/blur_budget.dart';
import '../widgets/orientation_transition.dart';
import '../widgets/page_search_bar.dart';
import '../widgets/chrome_glass_frame.dart';
import '../widgets/custom_background.dart' show CustomBackgroundLayer;
import '../widgets/floating_search_bar.dart';
import '../widgets/skin_icon.dart';
import '../widgets/glass_appbar.dart' show GlassTopBar;
import '../widgets/landscape_top_bar.dart';
import '../../pages/search/search_page.dart';
import '../i18n/i18n.dart';
import 'shell.dart';

extension ShellScaffoldStatePart3 on ShellScaffoldState {
  Widget buildShell(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final safeBottom = padding.bottom;

    final landscape = screenSize.width > screenSize.height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final noti = ref.read(isLandscapeProvider.notifier);
      if (noti.state != landscape) {
        noti.state = landscape;
      }
    });

    final shellSettings = ref.watch(
      settingsProvider.select((s) {
        final v = s.valueOrNull;
        return (
          floatingNavBar: v?.floatingNavBar,
          navBarPosition: v?.navBarPosition,
          floatingSearchBar: v?.floatingSearchBar ?? false,
          landscapeTransitionEnabled: v?.landscapeTransitionEnabled ?? true,
          liquidGlass: v?.liquidGlass,
          performancePriority: performancePriority(v ?? const AppSettings()),
        );
      }),
    );
    final floating = shellSettings.floatingNavBar ?? true;
    final navTop =
        !landscape && shellSettings.navBarPosition == NavBarPosition.top;

    final libSel = landscape ? ref.watch(landscapeLibraryProvider) : null;

    final accountOpen = landscape && ref.watch(landscapeAccountOpenProvider);

    final downloadOpen = landscape && ref.watch(landscapeDownloadOpenProvider);

    final playlistOpenId = landscape
        ? ref.watch(landscapePlaylistOpenProvider)
        : null;

    final searchOpenRaw = landscape && ref.watch(landscapeSearchOpenProvider);
    final searchResults =
        landscape && ref.watch(landscapeSearchResultsProvider);
    final searchOpen = landscape && searchOpenRaw;

    final contentPath = landscape
        ? ref.watch(landscapeContentPathProvider)
        : null;

    final landscapeDetail = landscape
        ? ref.watch(landscapeDetailProvider)
        : null;

    final Widget? landPane;
    final Object? landPaneTrigger;
    // 二级详情（歌手/专辑/歌单/网盘分组）从一级面板内下钻，优先级最高：
    // 覆盖当前面板展示，返回即清空回到一级面板
    if (landscapeDetail != null) {
      landPaneTrigger = 'detail:${identityHashCode(landscapeDetail)}';
      landPane = EmbeddedShellScope(
        child: LandscapeDetailPane(detail: landscapeDetail),
      );
    } else if (accountOpen) {
      landPaneTrigger = 'account';
      landPane = EmbeddedShellScope(
        child: AccountPane(
          onBack: () =>
              ref.read(landscapeAccountOpenProvider.notifier).state = false,
        ),
      );
    } else if (searchOpen) {
      landPaneTrigger = 'search';
      landPane = EmbeddedShellScope(
        child: SearchPane(showResults: searchResults),
      );
    } else if (contentPath != null) {
      landPaneTrigger = 'content:$contentPath';
      landPane = EmbeddedShellScope(child: ContentPane(path: contentPath));
    } else if (playlistOpenId != null) {
      landPaneTrigger = 'pl:$playlistOpenId';
      landPane = EmbeddedShellScope(
        child: PlaylistDetailPane(playlistId: playlistOpenId),
      );
    } else if (downloadOpen) {
      landPaneTrigger = 'download';
      landPane = const EmbeddedShellScope(child: DownloadPane());
    } else {
      landPaneTrigger = null;
      landPane = null;
    }
    final anyPaneOpen = landPane != null;

    const libPaneActive = false;

    final floatingSearchBar = shellSettings.floatingSearchBar;

    // 横屏恒铺满到摄像头(挖孔)区域：原「横屏使用摄像头区域」开关已移除
    final useCameraArea = landscape;

    final landscapeFadeEnabled =
        landscape && shellSettings.landscapeTransitionEnabled;

    final libPaneMountable = landscape && canMountLibPane;
    final Widget landscapeHome = Offstage(
      offstage: anyPaneOpen,
      child: EmbeddedShellScope(
        child: LandscapeTabSwitcher(
          currentIndex: libPaneMountable
              ? (libSel == null ? 0 : 1 + libSel)
              : 0,
          enabled: landscapeFadeEnabled,
          suppress: anyPaneOpen,
          children: [
            BranchFadeIn(
              shellIndex: widget.navigationShell.currentIndex,
              enabled: landscapeFadeEnabled,
              child: widget.navigationShell,
            ),
            if (libPaneMountable) ...[
              const MusicLibraryPane(index: 0),
              const MusicLibraryPane(index: 1),
              const MusicLibraryPane(index: 2),
              const MusicLibraryPane(index: 3),
              const MusicLibraryPane(index: 4),
              const MusicLibraryPane(index: 5),
            ],
          ],
        ),
      ),
    );

    final hiddenCount = ref.watch(navBarHiddenProvider);
    final hidden = hiddenCount > 0 || !isRootPath;

    // 三键区底色：三大键恒定存在，底色恒定涂底栏色块的等效不透明色
    // （固定底栏=fill 合成到页面背景；悬浮=页面背景色；横屏沉浸=透明），
    // 不随底栏显隐分叉——二级页同样有底色保证三键可读。签名变化才发送
    // （hidden 只参与触发重申）——通道里原生会顺带重申，堵住悬浮↔固定
    // 切换、进出二级页、横竖屏时引擎改写系统栏的空档。旧安卓（API≤32）
    // 原生涂色+重申布局 flag；新安卓（API≥33）原生关对比度 scrim 并涂色
    // （35+ 涂色被系统忽略，三键区条带垫由 app.dart 呈现——随底栏材质
    // 色块/玻璃，通道仍发以维护图标亮度）。壁纸模式（竖屏且底栏导航）：
    // 原生涂透明，三键区材质交
    // 给 Flutter 侧磨砂垫/固定底栏玻璃延伸呈现，与顶栏底栏同一份毛玻璃
    // 链，避免死色块色差；侧边栏/横屏沉浸不在此列，维持涂色
    final wallpaperGlass = wallpaperGlassActive(ref);
    final navSide =
        landscape || shellSettings.navBarPosition == NavBarPosition.side;
    final Color? navBarColor;
    if (!navSide && wallpaperGlass) {
      navBarColor = null;
    } else if (landscape) {
      navBarColor = null;
    } else if (floating || navTop) {
      // 顶部导航没有固定底栏，三键区同悬浮模式涂页面背景色
      navBarColor = Theme.of(context).scaffoldBackgroundColor;
    } else {
      final (fill, _) = fixedNavBarSurfaceFill(context, ref);
      navBarColor = Color.alphaBlend(
        fill,
        Theme.of(context).scaffoldBackgroundColor,
      );
    }
    final navBarSent = (
      landscape,
      floating,
      hidden,
      navBarColor,
      // 纳入当前页签：tab 间切换原签名不变、不重发，引擎/ROM 恰在此空档
      // 涂黑三键区时无人对账（实测 Android 12 首启切底栏变黑，进二级页
      // 才恢复——hidden 变化重发即愈）；纳入序号让每次切页签都重申
      widget.navigationShell.currentIndex,
    );
    if (navBarSent != lastNavBarSent) {
      lastNavBarSent = navBarSent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        SystemUiChannel.setNavigationBarColor(navBarColor);
        // 透明/毛玻璃（navBarColor 为 null）时原生按系统夜间模式算图标亮度，
        // 与应用内主题不一致；补一次 SystemChrome 样式让三键/状态栏图标
        // 跟随 Flutter 主题（原生非空涂色仍按涂色亮度自行维护）。
        if (navBarColor == null) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final iconBrightness = dark ? Brightness.light : Brightness.dark;
          SystemChrome.setSystemUIOverlayStyle(
            SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: iconBrightness,
              statusBarBrightness: dark ? Brightness.dark : Brightness.light,
              systemNavigationBarIconBrightness: iconBrightness,
            ),
          );
        }
      });
    }

    // chrome 缓存帧抓取门控：竖屏悬浮 chrome（底栏/悬浮顶栏）可见且为
    // 液态材质时才允许抓帧，保证缓存帧里的 chrome 区域是有效液态输出
    chromeGlassFrameActive.value =
        !landscape &&
        !hidden &&
        (shellSettings.liquidGlass ?? true) &&
        !shellSettings.performancePriority;

    void select(int i) {
      if (i == widget.navigationShell.currentIndex || i == widget.index) return;
      if (searchOpenRaw) closeLandscapeSearch(ref);
      ref.read(landscapeContentPathProvider.notifier).state = null;
      widget.navigationShell.goBranch(
        i,
        initialLocation: i == widget.navigationShell.currentIndex,
      );
    }

    // 转场中沿用上次构建的顶栏实例（identical → Element 跳过子树 rebuild）：
    // 标题/按钮变化会连带毛玻璃 BackdropFilter 重新采样 backdrop 层，
    // 转场中该层不稳定即闪黑；锁定后落定才更新标题
    // 分支页注册的顶栏覆盖（如插件管理）：标题/动作上交壳层，页面纯内容
    final topOverride = widget.index == 2
        ? ref.watch(shellTopBarOverrideProvider)
        : null;
    final useOverride = widget.index == 2 && topOverride != null;
    final Widget topBar;
    if (globalIsTransitioning.value && topBarCache != null) {
      topBar = topBarCache!;
    } else {
      topBar = topBarCache = GlassTopBar(
        titleSpacing: widget.index == 0 ? 18 : null,
        title: useOverride
            ? Text(tr(topOverride.title))
            : widget.index == 1
            ? Text(tr('个人中心'))
            : Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: tr('弦予')),
                    TextSpan(
                      text: tr('音乐'),
                      style: const TextStyle(
                        color: Color(0xFFEC4141),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
        actions: [
          if (useOverride)
            for (final action in topOverride.actions)
              IconButton(
                icon: Icon(action.icon),
                tooltip: tr(action.tooltip),
                onPressed: action.onPressed,
              )
          else if (widget.index == 0)
            // 皮肤/设置在左，顶部导航球固定最右；固定顶栏下不画玻璃底，
            // 与旁边皮肤/设置一致只出图标，点击直接切换首页/我的
            IconButton(
              icon: themeSlotWidget(
                ref,
                'entry.wallpaper',
                fallback: const SkinIcon(),
              ),
              tooltip: tr('皮肤'),
              onPressed: () => context.push('/wallpaper'),
            )
          else
            IconButton(
              icon: themeSlotIcon(
                ref,
                'mine.settings',
                fallback: Icons.settings_outlined,
              ),
              tooltip: tr('设置'),
              onPressed: () => context.push('/settings'),
            ),
          if (navTop) ...[
            // 顶部导航球显示目标页图标：在首页显示「我的」人头、在
            // 我的显示「首页」房子，与底栏图标同款（含主题槽位）
            IconButton(
              icon: themeSlotIcon(
                ref,
                widget.index == 0 ? 'nav.settings' : 'nav.home',
                fallback: widget.index == 0
                    ? Icons.person_outline_rounded
                    : Icons.home,
              ),
              onPressed: () => select(widget.index == 0 ? 1 : 0),
            ),
          ],
          const SizedBox(width: 16),
        ],
        bottom: PageSearchBarBottom(
          onTap: () => context.push('/search'),
          onRecognize: () => context.push('/recognize'),
        ),
      );
    }

    Widget buildRailDivider() => Positioned(
      left: railWidth - 14,
      top: 0,
      bottom: 0,
      width: 28,
      child: ShellRailDivider(
        onDragUpdate: (dx) {
          final screenW = MediaQuery.sizeOf(context).width;
          final leftSafe = padding.left;
          setPageState(() {
            railWidth = (railWidth + dx).clamp(
              leftSafe + kLandscapeRailIconWidth,
              screenW * 0.5,
            );
          });
          scheduleRailWidthPersist();
        },
      ),
    );

    // navSide 已在上方三键区底色决策处算好（含横屏判定），此处复用
    final isSide = navSide;

    final expanded = ref.watch(sideBarExpandedProvider);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
          ),
          ValueListenableBuilder<double>(
            valueListenable: orientationContentFade,
            builder: (context, fade, child) =>
                Opacity(opacity: fade, child: child),
            child: Padding(
              // 只垫横向；竖向由页面自垫（悬浮态垫 chrome、固定态垫带高）。
              // 壳层垫 top 会把滚动视口压到带底——内容滚到带下缘就出视口，
              // 顶栏实时模糊永远采不到穿过带下的内容（设置页能透正是因为
              // 其面板页面自垫）。tab 页固定态自垫 GlassTopBar.height(topInset:8)
              padding: EdgeInsets.only(
                left: landscape ? railWidth : 0,
                right: (landscape && !useCameraArea) ? padding.right : 0,
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    // 页面内容背景垫层（RepaintBoundary）：仅包页面内容，
                    // 不含背景色/chrome/玻璃效果——不新增中间 Stack 层级
                    //（曾把背景色+内容重组成内层 Stack，FittedBox 样式缩放
                    // 的 loose/unbounded 约束下整棵页面子树布局退化，顶栏
                    // 底栏页面全部不渲染）。背景垫的必要性：页面内容本身
                    // 透明，根层背景画在边界外。水滴透镜页面纹理捕获已迁
                    // 至根层边界 appRootCaptureKey（背景+路由+chrome+mini
                    // 条全在内，透镜按压鼓出带可折射贴着的 mini 条）
                    child: RepaintBoundary(
                      key: dropletPageCaptureKey,
                      // 捕获边界内垫根层同款背景（appSurfaceBg + 全局壁纸
                      // 层）：页面内容本身透明，背景画在 app 根层（边界外）
                      // ——未配置页面级壁纸的设备上 toImageSync 产物全图
                      // alpha≈0，预乘 rgb=内容×alpha → 按压透镜采到黑图
                      //（NOH-AN00 实机：透镜灰黑只余内容残影）。垫齐后
                      // 捕获图与根层合成结果一致；页面级壁纸已配时页面
                      // 自带不透明垫底，此层被完全盖住无副作用
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: appSurfaceBg(context)),
                          const CustomBackgroundLayer(),
                          landscapeFadePanel(
                            useCameraArea: useCameraArea,
                            padding: padding,
                            context: context,
                            child: landscapeHome,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (landscape)
                    Positioned.fill(
                      child: useCameraArea
                          ? MediaQuery(
                              data: MediaQuery.of(context).copyWith(
                                padding: padding.copyWith(left: 0, right: 0),
                              ),
                              child: landscapeSlide(
                                enabled: landscapeFadeEnabled,
                                open: anyPaneOpen,
                                trigger: landPaneTrigger,
                                child: landPane,
                              ),
                            )
                          : landscapeSlide(
                              enabled: landscapeFadeEnabled,
                              open: anyPaneOpen,
                              trigger: landPaneTrigger,
                              child: landPane,
                            ),
                    ),
                  if (landscape && anyPaneOpen)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LandscapeGlobalTopBar(
                        currentIndex: widget.index,
                        floating: floatingSearchBar,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // 横屏 rail：SafeArea 布局两态共用；悬浮态顶部品牌玻璃卡由
          // rail 自挂（railBrand），固定态品牌挂顶栏带 head 位
          if (landscape)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: railWidth,
              child: LandscapeRail(
                index: widget.index,
                onSelect: select,
                railWidth: railWidth,
                floating: floatingSearchBar,
              ),
            ),

          if (landscape) buildRailDivider(),

          // 固定顶栏（无 pane）：挂外层全屏 Stack，玻璃贯通到屏幕左缘、
          // 盖在 rail 列表上层（品牌行由带 head 位承载，不被玻璃盖）。
          // 不能挂内层 Stack：那层的兄弟层会被 Padding.top 下移。
          if (landscape &&
              !floatingSearchBar &&
              !(anyPaneOpen || libPaneActive) &&
              contentPath == null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<double>(
                valueListenable: orientationContentFade,
                builder: (context, fade, child) =>
                    Opacity(opacity: fade, child: child),
                child: LandscapeGlobalTopBar(
                  currentIndex: widget.index,
                  floating: false,
                  // 玻璃贯通到屏幕左缘，工具行内容从 rail 右缘起排
                  leadingIndent: railWidth,
                ),
              ),
            ),

          // 悬浮顶栏（无 pane）：与固定顶栏同层挂外层全屏 Stack——工具行
          // 从 rail 中线起排（拖分隔线联动，固定顶栏同口径），品牌胶囊贴
          // 左压在 rail 上方、rail 收窄到放不下时隐藏；pane 打开时让位
          // pane 自带 chrome（仅条件挂载，无需渐隐）
          if (landscape &&
              floatingSearchBar &&
              !(anyPaneOpen || libPaneActive) &&
              contentPath == null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LandscapeGlobalTopBar(
                currentIndex: widget.index,
                floating: true,
                // 工具行从 rail 右缘起排，拖分隔线联动（固定顶栏同口径）；
                // 品牌胶囊按 rail 宽三级联动（顶栏内判定）
                leadingIndent: railWidth,
              ),
            ),

          if (isSide && !landscape)
            SideNavRail(
              index: widget.index,
              hidden: hidden,
              expanded: expanded,
              onToggleExpand: () {
                ref.read(sideBarExpandedProvider.notifier).state = !expanded;
              },
              onSelect: select,
            ),

          if (!isSide && !navTop && floating)
            Positioned(
              left: 12,
              right: 12,
              // 自定义边距 2 + 安全区下沉：安卓手势条/三键整条让出（小白
              // 条区透明融合露出页面内容，与播放页同构）；iOS Home 横条
              // 约 18px 打折留出上沿间隙。三键导航条整条让出（按键绘制
              // 在 inset 带内），避免胶囊叠在三大键上。
              // 边距 8→2（2026-11-27 用户定稿「悬浮底栏留高了一点，挪
              // 下来一点」）；chromeBottomSink 手势条让出逻辑不动；
              // iOS 再抬 4px（2026-12-03 反馈：小白条 30% 折后贴条）
              // 边距常量与 mini 播放条停靠档共用（kFloatingNavBarBottomMargin），
              // 两处口径不得各自漂移
              bottom:
                  kFloatingNavBarBottomMargin +
                  chromeBottomSink(safeBottom) +
                  floatingNavBarBaseLift(),
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                // 液态 shader 最低 0.01 保温（整树停绘后重显首帧采样
                // 黑闪）；毛玻璃普通 blur 归零停绘，淡入首绘发生在极低
                // alpha（不可见），防 saveLayer 内首帧重采样闪白
                opacity: (hidden || chromeRecovering)
                    ? glassHiddenOpacityFloor(ref)
                    : 1.0,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  scale: (hidden || chromeRecovering) ? 0.92 : 1.0,
                  child: IgnorePointer(
                    ignoring: hidden || chromeRecovering,
                    // 淡出结束后整树卸载：Impeller 下 0.01 常绘子树的
                    // alpha 泄漏会让底栏与选中圆形残留在二级页上
                    child: chromeGone
                        ? const SizedBox.shrink()
                        : JellySwitch(
                            key: ShellScaffoldState.jellyKey,
                            mode: true,
                            child: LiquidNavBar(
                              index: widget.index,
                              onSelect: select,
                              degraded: chromeFading || chromeRecovering,
                            ),
                          ),
                  ),
                ),
              ),
            ),

          if (!landscape)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              left: 12,
              right: 12,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                // 液态 shader 0.01 保温防重显黑闪；毛玻璃归零停绘，
                // 淡入首绘在极低 alpha 下防 saveLayer 内重采样闪白
                opacity: (floatingSearchBar && !hidden && !chromeRecovering)
                    ? 1.0
                    : glassHiddenOpacityFloor(ref),
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  // 与悬浮底栏同款缩小退让（0.92），退场不再只是淡出
                  scale: (floatingSearchBar && !hidden && !chromeRecovering)
                      ? 1.0
                      : 0.92,
                  child: IgnorePointer(
                    ignoring:
                        !(floatingSearchBar && !hidden && !chromeRecovering),
                    child: chromeGone
                        ? const SizedBox.shrink()
                        : FloatingTopBar(
                            chromeFrame: true,
                            title: widget.index == 1
                                ? Text(
                                    tr('个人中心'),
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.3,
                                    ),
                                  )
                                : useOverride
                                ? Text(
                                    tr(topOverride.title),
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.3,
                                    ),
                                  )
                                : Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(text: tr('弦予')),
                                        TextSpan(
                                          text: tr('音乐'),
                                          style: const TextStyle(
                                            color: Color(0xFFEC4141),
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                            onSearchTap: () => context.push('/search'),
                            onRecognize: () => context.push('/recognize'),
                            actions: [
                              if (widget.index == 0)
                                XianyuIconButton(
                                  iconChild: themeSlotWidget(
                                    ref,
                                    'entry.wallpaper',
                                    fallback: const SkinIcon(),
                                  ),
                                  tooltip: tr('皮肤'),
                                  onTap: () => context.push('/wallpaper'),
                                )
                              else if (useOverride)
                                for (final action in topOverride.actions)
                                  XianyuIconButton(
                                    iconChild: Icon(action.icon),
                                    tooltip: tr(action.tooltip),
                                    onTap: action.onPressed,
                                  )
                              else
                                XianyuIconButton(
                                  iconChild: themeSlotWidget(
                                    ref,
                                    'mine.settings',
                                    fallback: const Icon(
                                      Icons.settings_outlined,
                                    ),
                                  ),
                                  tooltip: tr('设置'),
                                  onTap: () => context.push('/settings'),
                                ),
                              // 顶部导航：悬浮顶栏保留侧栏气泡同款玻璃圆球，
                              // 图标显示目标页（首页⇄我的互切），紧挨皮肤/设置
                              if (navTop)
                                XianyuIconButton(
                                  iconChild: themeSlotIcon(
                                    ref,
                                    widget.index == 0
                                        ? 'nav.settings'
                                        : 'nav.home',
                                    fallback: widget.index == 0
                                        ? Icons.person_outline_rounded
                                        : Icons.home,
                                  ),
                                  onTap: () =>
                                      select(widget.index == 0 ? 1 : 0),
                                ),
                            ],
                          ),
                  ),
                ),
              ),
            ),

          if (!landscape && !floatingSearchBar)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                // 顶栏恒为毛玻璃 BackdropFilter（无 shader 层）：归零停绘，
                // 淡入首绘在极低 alpha 下防 saveLayer 内重采样闪白
                // 竖屏分支通用容器：所有分支（首页/插件/我的）都显示壳顶栏，
                // 分支标题/动作差异由页面经 shellTopBarOverrideProvider 注册
                opacity: !hidden ? 1.0 : 0.0,
                child: IgnorePointer(ignoring: hidden, child: topBar),
              ),
            ),
          const OrientationTransitionOverlay(),
        ],
      ),
      bottomNavigationBar: (!isSide && !floating && !navTop)
          ? JellySwitch(
              key: ShellScaffoldState.jellyKey,
              mode: false,
              child: FixedChrome(
                index: widget.index,
                hidden: hidden,
                onSelect: select,
              ),
            )
          : null,
      extendBody: !isSide && !floating && !navTop,
    );
  }
}
