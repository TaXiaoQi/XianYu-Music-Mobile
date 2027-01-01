import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../theme/app_colors.dart';
import '../core/settings.dart';
import '../theme/theme_icon.dart';
import '../ui/glass_settings.dart';
import '../widgets/landscape_page_fade.dart';
import '../ui/press_scale.dart';
import '../widgets/custom_background.dart' show PageWallpaperScope;
import '../../pages/library/library_page.dart';
import '../../pages/library/library_folder_page.dart';
import '../../pages/library/song_list_page.dart';
import '../../pages/home/online_detail_page.dart';
import '../../pages/cloud/cloud_disk_page.dart';
import '../cloud/cloud_registry.dart';
import '../../pages/favorites/favorites_page.dart';
import '../../pages/recent/recent_page.dart';
import '../../pages/playlist/playlists_page.dart';
import '../widgets/glass_appbar.dart' show GlassTopBar;
import '../widgets/landscape_top_bar.dart';
import '../../pages/account/account_page.dart';
import '../../pages/download/download_page.dart';
import '../../pages/settings/folder_picker_page.dart';
import '../../pages/remote/remote_library_page.dart';
import '../../pages/cloud/cloud_bind_page.dart';
import '../../pages/cloud/cloud_folder_picker_page.dart';
import '../../pages/home/daily_recommend_page.dart';
import '../../pages/home/top_lists_page.dart';
import '../../pages/home/recommend_sheets_page.dart';
import '../../pages/leaderboard/leaderboard_page.dart';
import '../../pages/search/search_page.dart';
import 'routes.dart';
import 'dart:async';
import 'shell.dart';

extension ShellScaffoldLandscape on ShellScaffoldState {
  void deferLibPaneMount() {
    canMountLibPane = false;
    libPaneMountTimer?.cancel();
    libPaneMountTimer = Timer(const Duration(milliseconds: 400), () {
      libPaneMountTimer = null;
      if (mounted) pageSetState(() => canMountLibPane = true);
    });
  }

  Future<void> applyLandscapeImmersive(bool landscape) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      if (landscape) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        );
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
          ),
        );
      }
    } catch (e) {
      AppLog.debug('ui', '设置横屏沉浸式系统栏失败: $e');
    }
  }

  Widget landscapeFadePanel({
    required bool useCameraArea,
    required EdgeInsets padding,
    required BuildContext context,
    required Widget child,
  }) {
    return useCameraArea
        ? MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: padding.copyWith(left: 0, right: 0)),
            child: child,
          )
        : child;
  }

  Widget landscapeSlide({
    required bool enabled,
    required bool open,
    required Object? trigger,
    required Widget? child,
  }) {
    if (!enabled) {
      return (open && child != null) ? child : const SizedBox.shrink();
    }
    return LandscapePageFade(open: open, trigger: trigger, child: child);
  }
}

class ShellRailDivider extends StatelessWidget {
  const ShellRailDivider({super.key, required this.onDragUpdate});

  final ValueChanged<double> onDragUpdate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onDragUpdate(d.delta.dx),
      child: Center(
        child: Container(
          width: 3,
          height: 56,
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

class LandscapeRail extends ConsumerWidget {
  const LandscapeRail({
    super.key,
    required this.index,
    required this.onSelect,
    required this.railWidth,
    required this.floating,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final double railWidth;

  final bool floating;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final collapsed = railWidth < kLandscapeRailCollapseAt;

    final showPlugins = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.navShowPlugins ?? false),
    );
    final order = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.navOrderLandscape ?? kDefaultNavOrderLandscape,
      ),
    );
    // 已绑定网盘才显示「网盘音乐」
    final hasCloud = ref.watch(
      boundCloudProvidersProvider.select(
        (a) => a.valueOrNull?.isNotEmpty ?? false,
      ),
    );
    final libSel = ref.watch(landscapeLibraryProvider);

    // 导航页签与音乐库项合并为一组（参考桌面端侧栏：一条连续列表，
    // 不再分「导航/音乐库」两段），顺序取自导航栏管理
    final rows = <Widget>[];
    for (final id in order) {
      final nav = navItemsById[id];
      if (nav != null) {
        if (nav.optIn && !showPlugins) continue;
        rows.add(
          _railItem(
            context,
            ref,
            icon: nav.icon,
            themeSlot: nav.themeSlot,
            title: navTitle(context, nav),
            collapsed: collapsed,
            selected: libSel == null && nav.branchIndex == index,
            onTap: () {
              ref.read(landscapeDetailProvider.notifier).state = null;
              ref.read(landscapeLibraryProvider.notifier).state = null;
              // 账号/下载是盖在页签内容上的浮层面板，切页签时一并收起，
              // 否则底层页签已切换却被面板挡住（需手动关闭才能看到）
              ref.read(landscapeAccountOpenProvider.notifier).state = false;
              ref.read(landscapeDownloadOpenProvider.notifier).state = false;
              onSelect(nav.branchIndex);
            },
          ),
        );
        continue;
      }
      final lib = landscapeLibraryNavById[id];
      if (lib == null) continue;
      if (lib.requiresCloud && !hasCloud) continue;
      rows.add(
        _railItem(
          context,
          ref,
          icon: lib.icon,
          title: lib.title,
          shortTitle: lib.shortTitle,
          collapsed: collapsed,
          // 文件夹管理(5)归属「本地音乐」：右侧容器打开时保持其高亮
          selected:
              libSel == lib.paneIndex || (lib.paneIndex == 0 && libSel == 5),
          onTap: () {
            closeLandscapeSearch(ref);
            ref.read(landscapeDetailProvider.notifier).state = null;
            ref.read(landscapeAccountOpenProvider.notifier).state = false;
            ref.read(landscapeDownloadOpenProvider.notifier).state = false;
            ref.read(landscapeLibraryProvider.notifier).state = lib.paneIndex;
          },
        ),
      );
    }

    // Stack 取代 Column：列表视口全高（Positioned.fill），rail 项滚上去
    // 从顶栏带下穿过被实时模糊——原 Expanded 视口从 logo 下起，滚到带
    // 底就出视口，带左段采不到内容（右侧内容列已页面自垫，rail 同款）。
    // 固定态品牌行改挂顶栏带 head 位（rail 在带下层，logo 留在 rail 里
    // 会被带玻璃盖住）；悬浮态 rail 顶部品牌玻璃卡（与其他 rail 卡同款
    // frostedCardSurface），rail 收窄三级联动（全称/弦予/隐藏）
    final railBrand = floating && railWidth >= kLandscapeBrandShortMinRail;
    final listTopPad = floating
        ? 14.0 + (railBrand ? 44.0 + 6 : 0) + 6
        : GlassTopBar.height(context, topInset: 8) + 6;
    final content = Stack(
      children: [
        Positioned.fill(
          child: ListView(
            // 左右各留 12 与右侧内容页边距对称：rail Positioned left:0，
            // 卡片原先贴死屏幕左缘，圆角屏上会被裁切。顶距复刻原 Column
            // 静止排布；底部预留贴纸块高，滚到底不压贴纸
            padding: EdgeInsets.fromLTRB(
              12,
              listTopPad,
              12,
              (floating ? 8 : 12) + (collapsed ? 0 : 76),
            ),
            children: [
              if (!collapsed)
                // 合并后单张玻璃卡（不再分「导航/音乐库」两段），样式对齐
                // 设置页左列（frostedCardSurface 同款）
                frostedCardSurface(
                  context: context,
                  ref: ref,
                  radius: 16,
                  themeSlot: 'settings.group',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows,
                  ),
                )
              else
                ...rows,
            ],
          ),
        ),
        // 悬浮态品牌玻璃卡：与其他 rail 卡同款（frostedCardSurface +
        // settings.group 槽位），rail 收窄三级联动——固定态挂顶栏带 head
        // 位（裸品牌），见上
        if (railBrand)
          Positioned(
            top: 14,
            // 与 ListView 水平边距同口径（12），卡宽对齐下方分组卡
            left: 12,
            right: 12,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: frostedCardSurface(
                context: context,
                ref: ref,
                radius: 16,
                themeSlot: 'settings.group',
                child: SizedBox(
                  height: 44,
                  // 品牌在卡内水平居中（rail 拖宽后左对齐会明显偏左）；
                  // 三级联动：≥150 全称、100-150「弦予」短档、<100 隐藏
                  child: Center(
                    child: landscapeRailLogo(
                      ref,
                      scheme,
                      short: railWidth < kLandscapeBrandFullMinRail,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 主题提供侧栏贴纸时才出现；未启用主题时零尺寸，观感不变。
        // 钉在 rail 底部（原 Column 尾位），列表底部已预留贴纸块高
        if (!collapsed)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Align(
              alignment: Alignment.centerLeft,
              child: themeSlotSticker(
                ref,
                'ls-sidebar.bottom',
                width: (railWidth - 24).clamp(24.0, 240.0),
              ),
            ),
          ),
      ],
    );

    // 悬浮/固定共用 SafeArea 布局（分组卡自带玻璃底，整列不垫玻璃面；
    // 悬浮 chrome 浮于内容上，rail 列仍在原位）。两态差异只在：悬浮态
    // 顶部品牌玻璃卡（railBrand）与顶距/底距口径
    return SafeArea(
      right: false,
      child: Padding(
        padding: EdgeInsets.zero,
        child: SizedBox(width: railWidth, child: content),
      ),
    );
  }

  Widget _railItem(
    BuildContext context,
    WidgetRef ref, {
    required IconData icon,
    required String title,
    String? shortTitle,
    required bool selected,
    required VoidCallback onTap,
    bool collapsed = false,
    String? themeSlot,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // 字重/颜色对齐设置页 _CategoryTile（ListTile 默认）：常规粗细，
    // 非选中用 onSurface（不用淡化灰）
    final color = selected ? scheme.primary : scheme.onSurface;

    // 弹性截断：侧栏宽可拖拽收窄（下限仅 icon 档），固定宽
    // 文本在窄列下会把 Row 挤溢出（RenderFlex overflow）
    Widget labelText(String t) => Expanded(
      child: Text(
        t,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: color,
        ),
      ),
    );

    // 全称放不下时换两字短档（本地音乐→本地），避免截成「本地…」；
    // rail 宽可拖拽，用 TextPainter 按实际可用宽实测比定宽阈值可靠
    String effectiveTitle(double textAvail) {
      if (shortTitle == null) return title;
      final tp = TextPainter(
        text: TextSpan(
          text: title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final fits = tp.width <= textAvail;
      tp.dispose();
      return fits ? title : shortTitle;
    }

    return PressableScale(
      pressScale: 0.92,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: collapsed ? 0 : 4,
          vertical: 2,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: collapsed ? 0 : 12,
              vertical: 11,
            ),
            decoration: BoxDecoration(
              color: selected ? scheme.primary.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(10),
            ),
            child: collapsed
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      themeSlotIcon(
                        ref,
                        themeSlot,
                        fallback: icon,
                        size: 22,
                        color: color,
                      ),
                    ],
                  )
                : LayoutBuilder(
                    builder: (context, cons) {
                      final t = effectiveTitle(cons.maxWidth - 22 - 10);
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          themeSlotIcon(
                            ref,
                            themeSlot,
                            fallback: icon,
                            size: 22,
                            color: color,
                          ),
                          const SizedBox(width: 10),
                          labelText(t),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class MusicLibraryPane extends ConsumerWidget {
  const MusicLibraryPane({super.key, required this.index});

  final int index;

  /// 横屏音乐库面板的页面 id；文件夹面板不映射，回落全局壁纸。
  static const _panePageIds = <String?>[
    'ls-local',
    'ls-cloud',
    'ls-fav',
    'ls-recent',
    'ls-sheets',
    null,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 固定态：shell 固定带盖住顶部，面板内容整体垫到带下（与首页/我的
    // 自垫带高同口径）；悬浮态顶距由页面自垫 chrome 高，不再重复垫
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final topInset =
        MediaQuery.orientationOf(context) == Orientation.landscape && !floating
        ? GlassTopBar.height(context, topInset: 8)
        : 0.0;
    return PageWallpaperScope(
      pageId: _panePageIds[index],
      child: Padding(
        padding: EdgeInsets.only(top: topInset),
        child: KeyedSubtree(
          key: musicLibraryPageKeys[index],
          child: switch (index) {
            // paneEmbedded：面板态布局与 landscapeLibraryProvider 解耦——
            // 切导航分支时该状态先于退场动画清空，watch 它会让淡出中的
            // 面板当场重建成路由态头部（全宽 tab pill + 排序行）闪烁
            0 => const LibraryPage(paneEmbedded: true),
            1 => const CloudDiskPage(paneEmbedded: true),
            2 => const FavoritesPage(paneEmbedded: true),
            3 => const RecentPage(paneEmbedded: true),
            4 => const PlaylistsPage(paneEmbedded: true),
            // 横屏：文件夹管理接在「本地音乐」右侧容器内，不单独开路由页
            _ => const LibraryFolderPage(embedded: true),
          },
        ),
      ),
    );
  }
}

class AccountPane extends StatelessWidget {
  const AccountPane({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return AccountPage(embedded: true, onBack: onBack);
  }
}

class DownloadPane extends StatelessWidget {
  const DownloadPane({super.key});

  @override
  Widget build(BuildContext context) {
    return const DownloadPage(embedded: true);
  }
}

class PlaylistDetailPane extends StatelessWidget {
  const PlaylistDetailPane({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context) {
    return PlaylistDetailPage(playlistId: playlistId, embedded: true);
  }
}

class SearchPane extends ConsumerWidget {
  const SearchPane({super.key, required this.showResults});

  final bool showResults;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final floatingBar = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    if (!showResults) {
      if (floatingBar) {
        return ColoredBox(
          color: appScaffoldBackground(context, ref),
          child: SearchIdleView(
            onSearch: (q) => submitLandscapeSearch(ref, q),
            topPadding: GlassTopBar.height(context),
          ),
        );
      }
      return ColoredBox(
        color: appScaffoldBackground(context, ref),
        child: Padding(
          padding: EdgeInsets.only(top: GlassTopBar.height(context)),
          child: SearchIdleView(onSearch: (q) => submitLandscapeSearch(ref, q)),
        ),
      );
    }
    return const SearchResultPage(embedded: true);
  }
}

/// 横屏右容器二级详情面板：歌手/专辑/歌单/网盘分组。与一级面板同口径垫
/// 空白表头（固定态垫到 shell 固定带下、悬浮态垫出 chrome 行），返回与
/// 标题由 shell 全局顶栏承载，页面以 paneEmbedded 形态内嵌。
class LandscapeDetailPane extends ConsumerWidget {
  const LandscapeDetailPane({super.key, required this.detail});

  final LandscapeDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = switch (detail) {
      LandscapeSongListDetail d => SongListPage(
        title: d.title,
        loader: d.loader,
        paneEmbedded: true,
      ),
      LandscapeOnlineDetail d => OnlineDetailPage(
        args: d.args,
        paneEmbedded: true,
      ),
      LandscapeCloudGroupDetail d => CloudGroupSongsPage(
        title: d.title,
        items: d.items,
        paneEmbedded: true,
      ),
      LandscapeFolderPickerDetail _ => const FolderPickerPage(
        paneEmbedded: true,
      ),
      LandscapeRemoteLibraryDetail _ => const RemoteLibraryPage(
        paneEmbedded: true,
      ),
      LandscapeCloudManageDetail _ => const CloudBindPage(embedded: true),
      LandscapeCloudPickerDetail d => CloudFolderPickerPage(
        providerId: d.providerId,
        accountId: d.accountId,
        embedded: true,
      ),
    };
    // 与 _MusicLibraryPane 一级面板同口径：固定态 shell 固定带盖住顶部，
    // 面板整体垫到带下；悬浮态顶距由 chrome 行（8 顶距 + 44 搜索行 +
    // 10 间距）自垫，内容不再顶到全局顶栏上
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final topInset = floating
        ? MediaQuery.paddingOf(context).top + 66
        : GlassTopBar.height(context, topInset: 8);
    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: page,
    );
  }
}

class ContentPane extends ConsumerWidget {
  const ContentPane({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = switch (path) {
      '/home/daily' => const DailyRecommendPage(embedded: true),
      '/home/toplists' => const TopListsPage(embedded: true),
      '/home/recommend-sheets' => const RecommendSheetsPage(embedded: true),
      '/leaderboard' => const LeaderboardPage(embedded: true),
      _ => const SizedBox.shrink(),
    };
    // 与详情面板同口径：公共 LandscapeGlobalTopBar 常驻（返回经 handleBack
    // 清 contentPath），面板只垫带高，不再自绘 FlatTopBar
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final topInset = floating
        ? MediaQuery.paddingOf(context).top + 66
        : GlassTopBar.height(context, topInset: 8);
    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: page,
    );
  }
}
