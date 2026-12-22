import 'dart:math' show min;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/settings.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/navigation/shell.dart' show landscapeSettingsCategoryProvider;
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/landscape_page_fade.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import 'settings_page.dart';

extension SettingsPageStatePart2 on SettingsPageState {
  Widget buildLandscape(
    BuildContext context,
    List<(String, List<CategoryEntry>)> groups,
  ) {
    final sel =
        ref.watch(landscapeSettingsCategoryProvider) ?? '/settings/account';
    final detail = detailFor(sel);
    // 悬浮顶栏口径：左列头部与右面板标题走竖屏同款玻璃胶囊形态
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    // 分组表只含分类路径，子页面板（如 /nav-manage）标题在此兜底
    final selTitle = switch (sel) {
      '/nav-manage' => tr('导航栏管理'),
      '/theme' => tr('主题中心'),
      '/wallpaper' => tr('壁纸中心'),
      // 以下不在左列分组（由面板内入口打开），标题在此兜底
      '/account' => tr('账号与安全'),
      '/cloud' => tr('网盘'),
      '/audio-convert' => tr('音频格式转换'),
      '/audio-trim' => tr('音频剪辑'),
      '/qmc-decrypt' => tr('QMC 文件解密'),
      '/batch-rename' => tr('批量重命名'),
      _ => prefixTitle(sel) ?? titleOf(groups, sel) ?? tr('设置'),
    };
    scheduleCenterSelected(
      sel,
      // 与下方 _navListView 的 topInset 同源：tile 对齐带下内容区顶
      topInset: floating ? 100 : GlassTopBar.height(context, topInset: 8) + 54,
    );

    // 固定态整幅统一顶栏（主页同构）：一条玻璃带贯通左列+分割条+右
    // 面板，单一 BackdropFilter——原左右两条带各自采样、themeSlot 与
    // 带高（118/64）都不同，拼接缝明显没有一体性；面板标题挂带 head
    // 位对齐右面板，搜索框改带下独立玻璃胶囊（悬浮态同款字段）。
    // 插件面板自带带 actions 的头，统一带只铺到分割条右缘与其相接
    final bandRight = sel == '/plugin-manage'
        ? MediaQuery.sizeOf(context).width -
              navWidth -
              kLandscapeSettingsDividerWidth
        : 0.0;
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color:
                    themeTintOrNull(ref, 'ls-settings.nav') ??
                    Colors.transparent,
                child: SizedBox(
                  width: navWidth,
                  child: SafeArea(
                    // 固定态顶栏自带挖孔区垫高（GlassTopBar 内部 statusBar
                    // spacer），SafeArea 只在悬浮态吃 top；左缘挖孔两态都吃
                    top: floating,
                    bottom: false,
                    left: true,
                    right: false,
                    child: Column(
                      children: [
                        Expanded(
                          // 两态同构（主页悬浮 chrome 同款）：列表全屏铺、
                          // 头部悬浮其上，内容从头部下穿过被实时模糊
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: _navListView(
                                  context,
                                  groups,
                                  sel,
                                  // 悬浮态垫头部两行(4+44+6+40)+间距；固定态
                                  // 垫玻璃顶栏(贴顶 8)+搜索槽高
                                  // 固定态垫统一带高 + 搜索胶囊行(6+40+8)，
                                  // 列表视口全高从两者下穿过被实时模糊
                                  topInset: floating
                                      ? 100
                                      : GlassTopBar.height(
                                              context,
                                              topInset: 8,
                                            ) +
                                            54,
                                ),
                              ),
                              // 固定态头部撤掉：统一带（页面级）承载 ←设置 与
                              // 搜索（带下胶囊），这里只剩悬浮态两行胶囊头部
                              if (floating)
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      4,
                                      8,
                                      0,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            PressableScale(
                                              pressScale: 0.88,
                                              child: XianyuIconButton(
                                                icon: Icons.arrow_back,
                                                onTap: () => Navigator.of(
                                                  context,
                                                ).maybePop(),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            XianyuPill(
                                              radius: 20,
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                child: SizedBox(
                                                  height: 40,
                                                  child: Align(
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: Text(
                                                      tr('设置'),
                                                      style: TextStyle(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        letterSpacing: 0.3,
                                                        color: Theme.of(
                                                          context,
                                                        ).colorScheme.onSurface,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        // 搜索框独立成第二行：悬浮态用
                                        // 玻璃胶囊（竖屏悬浮态同款）——
                                        // _buildSearchBox 是纯色平底，
                                        // 固定态有整条带材质兜底，悬浮态
                                        // 直接贴壁纸会读不出材质
                                        const SizedBox(height: 6),
                                        FloatingGlassSearchField(
                                          controller: searchCtrl,
                                          hint: tr('搜索设置'),
                                          onChanged: (v) =>
                                              setPageState(() => query = v),
                                          showClear: query.isNotEmpty,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SettingsDivider(
                onDragUpdate: (dx) {
                  final screenW = MediaQuery.sizeOf(context).width;
                  final maxW = screenW * 0.5;
                  setPageState(() {
                    // 窄屏（分屏/极窄横屏）下 maxW 可能 < 210，clamp 下限取
                    // min 防止 ArgumentError(210.0)（同 _restoreNavWidth）。
                    navWidth = (navWidth + dx)
                        .clamp(min(210.0, maxW), maxW)
                        .toDouble();
                  });
                  scheduleNavWidthPersist();
                },
              ),
              Expanded(
                // 两态同构（主页悬浮 chrome 同款）：面板内容全屏铺、标题悬浮
                // 其上，内容从标题下穿过被实时模糊；Clip.none 让顶栏带向左
                // 越过分割条与左列顶栏相接（不留壁纸缝）
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: LandscapePageFade(
                        open: detail != null,
                        trigger: sel,
                        child: detail,
                      ),
                    ),
                    // 固定态右带撤掉：统一带（页面级）已盖住本面板，标题挂
                    // 其 head 位；悬浮态标题胶囊仍收在挖孔区下缘与左列对齐
                    if (floating && sel != '/plugin-manage')
                      Positioned(
                        top: 0,
                        left: -kLandscapeSettingsDividerWidth,
                        right: 0,
                        child: Container(
                          height: GlassTopBar.height(context),
                          alignment: Alignment.centerLeft,
                          padding: EdgeInsets.only(
                            left: 12 + kLandscapeSettingsDividerWidth,
                            top: MediaQuery.paddingOf(context).top + 8,
                          ),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: panelTitle(
                              context,
                              sel,
                              selTitle,
                              pill: true,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          // 统一固定顶栏：一条玻璃带贯通左列+分割条+右面板，左段 ←设置，
          // 面板标题挂 head 位对齐右面板内容；插件面板自带带 actions 的
          // 头，带只铺到分割条右缘与其相接
          if (!floating)
            Positioned(
              top: 0,
              left: 0,
              right: bandRight,
              child: GlassTopBar(
                themeSlot: 'settings.topbar',
                topInset: 8,
                // ←/设置 内推挖孔宽：真机挖孔在横屏左缘（padding.left
                // 为挖孔宽），与左列 SafeArea 同口径，否则顶进摄像头
                // 切割区被裁切
                leadingIndent: MediaQuery.paddingOf(context).left,
                leading: const BackButton(),
                title: Text(tr('设置')),
                // 标题盒对齐右面板内容左缘（panelStart+16，与替换前的
                // 右带 titleSpacing 44 口径一致）
                head: sel == '/plugin-manage'
                    ? null
                    : Padding(
                        padding: EdgeInsets.only(left: navWidth + 44),
                        child: panelTitle(context, sel, selTitle),
                      ),
              ),
            ),
          // 搜索玻璃胶囊：带下悬浮（悬浮态头部第二行同款字段），列表
          // 从其下穿过被实时模糊；左缘内推挖孔宽与列表 SafeArea 同口径
          if (!floating)
            Positioned(
              top: GlassTopBar.height(context, topInset: 8) + 6,
              left: MediaQuery.paddingOf(context).left,
              width: navWidth - MediaQuery.paddingOf(context).left,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                child: FloatingGlassSearchField(
                  controller: searchCtrl,
                  hint: tr('搜索设置'),
                  onChanged: (v) => setPageState(() => query = v),
                  showClear: query.isNotEmpty,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 左列分类列表（悬浮/固定共用，仅顶距不同）；头部由宿主悬浮其上
  /// （悬浮态胶囊行/固定态统一带），滚动内容从头部下穿过被实时模糊
  Widget _navListView(
    BuildContext context,
    List<(String, List<CategoryEntry>)> groups,
    String sel, {
    required double topInset,
  }) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        8,
        topInset,
        8,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (query.trim().isEmpty)
          for (final (header, entries) in groups) ...[
            sectionHeader(context, header, compact: true),
            CardGroup(
              children: [
                for (var i = 0; i < entries.length; i++)
                  KeyedSubtree(
                    key: tileKeys.putIfAbsent(entries[i].path, GlobalKey.new),
                    child: CategoryTile(
                      entry: entries[i],
                      compact: true,
                      selected:
                          isEmbeddable(entries[i].path) &&
                          sel == entries[i].path,
                      onTapOverride: isEmbeddable(entries[i].path)
                          ? () =>
                                ref
                                        .read(
                                          landscapeSettingsCategoryProvider
                                              .notifier,
                                        )
                                        .state =
                                    entries[i].path
                          : null,
                    ),
                  ),
              ],
            ),
          ]
        else
          ...buildSearchResults(
            context,
            compact: true,
            onTapOverride: (r) {
              if (isEmbeddable(r.path)) {
                ref.read(landscapeSettingsCategoryProvider.notifier).state =
                    r.path;
              } else {
                context.push(r.path);
              }
            },
          ),
      ],
    );
  }
}
