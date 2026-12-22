import 'dart:async' show Timer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/settings.dart';
import '../../src/core/platform_caps.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import 'settings_page.dart';

extension SettingsPageStatePart1 on SettingsPageState {
  Future<void> restoreNavWidth() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(SettingsPageState.navWidthKey);
    if (saved == null || !mounted) return;
    final maxW = MediaQuery.sizeOf(context).width * 0.5;
    // num.clamp 契约：lower > upper 时抛 ArgumentError(lower)——竖屏宽 < 420
    // 时 maxW < 210，直接 clamp 会崩（[FATAL] Invalid argument(s): 210.0）。
    // 竖屏下横屏左列不可见，跳过恢复保持默认即可。
    if (maxW < 210.0) return;
    final restored = saved.clamp(210.0, maxW).toDouble();
    if (restored != navWidth) {
      setPageState(() => navWidth = restored);
    }
  }

  void scheduleNavWidthPersist() {
    navWidthPersistTimer?.cancel();
    navWidthPersistTimer = Timer(const Duration(milliseconds: 300), () {
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setDouble(SettingsPageState.navWidthKey, navWidth),
      );
    });
  }

  void scheduleCenterSelected(String sel, {required double topInset}) {
    if (lastCenteredSel == sel) return;
    lastCenteredSel = sel;
    final key = tileKeys[sel];
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = key.currentContext;
      if (ctx == null) return;
      // 最小滚动 + 顶栏避让：ensureVisible 的 alignment 相对「视口顶」，
      // 0.0 会把 tile 滚进玻璃带后面（顶栏后残影）。改为顶缘对齐「带下
      // 内容区顶」(topInset)；在带上方→底缘对齐视口底；已在带下视口内不动
      var alignment = 0.5;
      final tileBox = ctx.findRenderObject() as RenderBox?;
      final scrollable = Scrollable.maybeOf(ctx);
      final vpBox = scrollable?.context.findRenderObject() as RenderBox?;
      if (tileBox?.hasSize == true && vpBox?.hasSize == true) {
        final tileTop = tileBox!.localToGlobal(Offset.zero).dy;
        final tileBottom = tileTop + tileBox.size.height;
        final vpTop = vpBox!.localToGlobal(Offset.zero).dy;
        final vpBottom = vpTop + vpBox.size.height;
        final contentTop = vpTop + topInset;
        if (tileTop >= contentTop && tileBottom <= vpBottom) return;
        if (tileBottom <= contentTop) {
          alignment = 1.0;
        } else {
          final denom = vpBox.size.height - tileBox.size.height;
          alignment = denom <= 0 ? 0.0 : (topInset / denom).clamp(0.0, 1.0);
        }
      }
      Scrollable.ensureVisible(
        ctx,
        alignment: alignment,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Widget buildPortrait(
    BuildContext context,
    List<(String, List<CategoryEntry>)> groups,
  ) {
    // 悬浮口径与主题/壁纸中心一致:竖屏且开了悬浮搜索条时表头悬浮
    final floating =
        MediaQuery.orientationOf(context) != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    // 悬浮态走主页同款一行式顶栏(返回钮+标题胶囊+搜索胶囊同行)
    if (floating) return _buildPortraitFloating(context, groups);
    final searchBox = PreferredSize(
      preferredSize: const Size.fromHeight(54),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
        child: _buildSearchBox(context),
      ),
    );
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // builder 按分组懒构建：push 转场首帧只 build 视口内分组，
          // 几十个设置项的全量 widget 构建是转场起步 build 卡顿主源
          // （children: 模式首帧全部构建，屏外项纯属浪费）；滑动到
          // 哪构建到哪，内容完整性不变
          ListView.builder(
            padding: EdgeInsets.fromLTRB(
              16,
              GlassTopBar.height(context, bottom: searchBox),
              16,
              92 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: query.trim().isEmpty ? groups.length : 1,
            itemBuilder: (context, i) {
              if (query.trim().isNotEmpty) {
                return Column(children: buildSearchResults(context));
              }
              final (header, entries) = groups[i];
              // stretch 对齐原 ListView children 的 tight 全宽口径：
              // 默认 center 会把分组头（红色标题）按内容宽度收缩居中
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sectionHeader(context, header),
                  CardGroup(
                    children: [
                      for (final entry in entries) CategoryTile(entry: entry),
                    ],
                  ),
                ],
              );
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              themeSlot: 'settings.topbar',
              leading: const BackButton(),
              title: Text(tr('设置')),
              bottom: searchBox,
            ),
          ),
        ],
      ),
    );
  }

  /// 悬浮态顶栏:主页 FloatingTopBar 同款一行式——返回钮+「设置」标题胶囊+
  /// 玻璃搜索胶囊(Expanded)同行,搜索框不再单独占一行;列表顶距按一行算
  Widget _buildPortraitFloating(
    BuildContext context,
    List<(String, List<CategoryEntry>)> groups,
  ) {
    final statusBar = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // 悬浮态同普通态：按分组懒构建压转场首帧 build（见普通态注释）
          ListView.builder(
            padding: EdgeInsets.fromLTRB(
              16,
              statusBar + 8 + 44 + 12,
              16,
              92 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: query.trim().isEmpty ? groups.length : 1,
            itemBuilder: (context, i) {
              if (query.trim().isNotEmpty) {
                return Column(children: buildSearchResults(context));
              }
              final (header, entries) = groups[i];
              // stretch 同普通态：分组头保持原 tight 全宽左对齐口径
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sectionHeader(context, header),
                  CardGroup(
                    children: [
                      for (final entry in entries) CategoryTile(entry: entry),
                    ],
                  ),
                ],
              );
            },
          ),
          Positioned(
            top: statusBar + 8,
            left: 12,
            right: 12,
            child: Row(
              children: [
                PressableScale(
                  pressScale: 0.88,
                  child: XianyuIconButton(
                    icon: Icons.arrow_back,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                const SizedBox(width: 10),
                XianyuPill(
                  radius: 20,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      height: 40,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          tr('设置'),
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FloatingGlassSearchField(
                    controller: searchCtrl,
                    hint: tr('搜索设置'),
                    onChanged: (v) => setPageState(() => query = v),
                    showClear: query.isNotEmpty,
                    onClear: () {
                      searchCtrl.clear();
                      setPageState(() => query = '');
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBox(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: searchBoxFill(context, ref),
        borderRadius: BorderRadius.circular(20),
      ),
      child: _buildSearchContent(context),
    );
  }

  /// 搜索框内容:固定态套在自绘底色容器里,悬浮态直接装进玻璃胶囊
  Widget _buildSearchContent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(Icons.search, size: 18, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: searchCtrl,
            onChanged: (v) => setPageState(() => query = v),
            style: const TextStyle(fontSize: 15),
            decoration: InputDecoration(
              hintText: tr('搜索设置'),
              isDense: true,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
            ),
          ),
        ),
        if (query.isNotEmpty)
          PressableScale(
            pressScale: 0.88,
            child: IconButton(
              icon: const Icon(Icons.clear, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 40),
              onPressed: () {
                searchCtrl.clear();
                setPageState(() => query = '');
              },
            ),
          ),
      ],
    );
  }

  List<Widget> buildSearchResults(
    BuildContext context, {
    bool compact = false,
    void Function(SearchItem)? onTapOverride,
  }) {
    final results = _searchSettings(query.trim(), context);
    if (results.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return [
        Padding(
          padding: const EdgeInsets.only(top: 80),
          child: Column(
            children: [
              Icon(Icons.search_off, size: 40, color: scheme.outline),
              const SizedBox(height: 8),
              Text(
                tr('未找到相关设置'),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ];
    }
    return [
      sectionHeader(context, tr('搜索结果'), compact: compact),
      CardGroup(
        children: [
          for (final r in results)
            SearchResultTile(
              item: r,
              compact: compact,
              onTapOverride: onTapOverride == null
                  ? null
                  : () => onTapOverride(r),
            ),
        ],
      ),
    ];
  }

  List<SearchItem> _searchSettings(String q, BuildContext context) {
    final qn = q.trim().toLowerCase();
    if (qn.isEmpty) return const [];
    final tokens = qn.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return const [];

    final scored = <(int, SearchItem)>[];
    for (final item in settingsSearchItems) {
      if (!_searchItemVisible(item)) continue;
      final hay =
          '${tr(item.label)} ${tr(item.section)} ${tr(item.categoryName)} ${item.keywords}'
              .toLowerCase();
      if (!tokens.every((t) => hay.contains(t))) continue;
      final label = tr(item.label).toLowerCase();
      int score;
      if (label == qn) {
        score = 0;
      } else if (label.startsWith(qn)) {
        score = 1;
      } else if (label.contains(qn)) {
        score = 2;
      } else if (tr(item.section).toLowerCase().contains(qn)) {
        score = 3;
      } else if (tr(item.categoryName).toLowerCase().contains(qn)) {
        score = 4;
      } else {
        score = 5;
      }
      scored.add((score, item));
    }
    scored.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      if (c != 0) return c;
      return tr(a.$2.label).compareTo(tr(b.$2.label));
    });
    return scored.map((e) => e.$2).take(30).toList();
  }

  bool _searchItemVisible(SearchItem item) {
    if (!PlatformCaps.supportsFloatingLyrics && item.section == '桌面歌词') {
      return false;
    }
    if (!PlatformCaps.supportsStatusBarLyrics && item.section == '通知栏歌词') {
      return false;
    }
    if (!PlatformCaps.supportsBluetoothLyrics && item.section == '车机歌词') {
      return false;
    }
    if (!PlatformCaps.supportsCustomDownloadDir && item.label == '下载路径') {
      return false;
    }
    if (!PlatformCaps.supportsInAppUpdate && item.label == '检测更新模式') {
      return false;
    }
    // 预测返回为 Android 专属；USB 独占簇依赖 USB 主机音频，iOS 无等价 API
    if (!PlatformCaps.isAndroid && item.label == '预测返回手势') {
      return false;
    }
    if (PlatformCaps.isIOS &&
        (item.label == '输出设备' ||
            item.label == 'USB 独占输出 (Bit-perfect)' ||
            item.label == 'Bit-perfect 直出' ||
            item.label == 'DSD 原生直出')) {
      return false;
    }
    return true;
  }
}
