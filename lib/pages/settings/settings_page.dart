import 'dart:async' show Timer, unawaited;
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/settings.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/core/developer_mode.dart';
import '../../src/core/platform_caps.dart';
import '../../src/navigation/shell.dart'
    show HideMiniBar, landscapeSettingsCategoryProvider;
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/landscape_page_fade.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_types.dart';
import '../../src/responsive/landscape.dart';
import '../about/about_page.dart';
import '../account/account_page.dart';
import '../cloud/cloud_bind_page.dart';
import '../cloud/cloud_folder_picker_page.dart';
import '../cloud/cloud_password_login_page.dart';
import '../cloud/cloud_webview_fields_login_page.dart';
import '../feedback/feedback_page.dart';
import '../tools/audio_convert_page.dart';
import 'batch_rename_page.dart';
import '../tools/audio_trim_page.dart';
import '../tools/qmc_decrypt_page.dart';
import '../plugin/plugin_page.dart';
import '../theme/theme_center_page.dart';
import '../wallpaper/wallpaper_center_page.dart';
import 'account_settings_page.dart';
import 'nav_manage_page.dart';
import 'settings_category_page.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> with HideMiniBar {
  String _query = '';
  final _searchCtrl = TextEditingController();

  final Map<String, GlobalKey> _tileKeys = {};
  String? _lastCenteredSel;

  /// 横屏左列宽：默认/下限与主 rail 一致（210），拖拽宽度防抖持久化
  static const _navWidthKey = 'landscape.settingsNavWidth';
  double _navWidth = 210;
  Timer? _navWidthPersistTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreNavWidth());
  }

  Future<void> _restoreNavWidth() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(_navWidthKey);
    if (saved == null || !mounted) return;
    final maxW = MediaQuery.sizeOf(context).width * 0.5;
    // num.clamp 契约：lower > upper 时抛 ArgumentError(lower)——竖屏宽 < 420
    // 时 maxW < 210，直接 clamp 会崩（[FATAL] Invalid argument(s): 210.0）。
    // 竖屏下横屏左列不可见，跳过恢复保持默认即可。
    if (maxW < 210.0) return;
    final restored = saved.clamp(210.0, maxW).toDouble();
    if (restored != _navWidth) {
      setState(() => _navWidth = restored);
    }
  }

  void _scheduleNavWidthPersist() {
    _navWidthPersistTimer?.cancel();
    _navWidthPersistTimer = Timer(const Duration(milliseconds: 300), () {
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setDouble(_navWidthKey, _navWidth),
      );
    });
  }

  /// 横屏子页面板 → 父分类：面板标题可点返回上一级（左列高亮随 sel 恢复）
  static const Map<String, String> _panelParent = {
    '/nav-manage': '/settings/appearance',
    '/theme': '/settings/appearance',
    '/wallpaper': '/settings/appearance',
    '/cloud': '/settings/account',
    '/account': '/settings/account',
    '/audio-convert': '/settings/tools',
    '/audio-trim': '/settings/tools',
    '/qmc-decrypt': '/settings/tools',
    '/batch-rename': '/settings/tools',
  };

  @override
  void dispose() {
    _searchCtrl.dispose();
    // 拖完立刻退出的场景：取消防抖并直接落盘
    _navWidthPersistTimer?.cancel();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setDouble(_navWidthKey, _navWidth),
    );
    super.dispose();
  }

  void _scheduleCenterSelected(String sel, {required double topInset}) {
    if (_lastCenteredSel == sel) return;
    _lastCenteredSel = sel;
    final key = _tileKeys[sel];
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
          alignment = denom <= 0
              ? 0.0
              : (topInset / denom).clamp(0.0, 1.0);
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

  @override
  Widget build(BuildContext context) {
    final isDeveloperMode = ref.watch(developerModeProvider);
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    final groups = _buildGroups(isDeveloperMode, hasPlugin);

    return LandscapeGate(
      portrait: _buildPortrait(context, groups),
      landscape: _buildLandscape(context, groups),
    );
  }

  Widget _buildPortrait(
    BuildContext context,
    List<(String, List<_CategoryEntry>)> groups,
  ) {
    // 悬浮口径与主题/壁纸中心一致:竖屏且开了悬浮搜索条时表头悬浮
    final floating =
        MediaQuery.of(context).orientation != Orientation.landscape &&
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
              92 + MediaQuery.of(context).padding.bottom,
            ),
            itemCount: _query.trim().isEmpty ? groups.length : 1,
            itemBuilder: (context, i) {
              if (_query.trim().isNotEmpty) {
                return Column(children: _buildSearchResults(context));
              }
              final (header, entries) = groups[i];
              // stretch 对齐原 ListView children 的 tight 全宽口径：
              // 默认 center 会把分组头（红色标题）按内容宽度收缩居中
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionHeader(context, header),
                  _CardGroup(
                    children: [
                      for (final entry in entries) _CategoryTile(entry: entry),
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
    List<(String, List<_CategoryEntry>)> groups,
  ) {
    final statusBar = MediaQuery.of(context).padding.top;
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
              92 + MediaQuery.of(context).padding.bottom,
            ),
            itemCount: _query.trim().isEmpty ? groups.length : 1,
            itemBuilder: (context, i) {
              if (_query.trim().isNotEmpty) {
                return Column(children: _buildSearchResults(context));
              }
              final (header, entries) = groups[i];
              // stretch 同普通态：分组头保持原 tight 全宽左对齐口径
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionHeader(context, header),
                  _CardGroup(
                    children: [
                      for (final entry in entries) _CategoryTile(entry: entry),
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
                    controller: _searchCtrl,
                    hint: tr('搜索设置'),
                    onChanged: (v) => setState(() => _query = v),
                    showClear: _query.isNotEmpty,
                    onClear: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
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
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(fontSize: 15),
            decoration: InputDecoration(
              hintText: tr('搜索设置'),
              isDense: true,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
            ),
          ),
        ),
        if (_query.isNotEmpty)
          PressableScale(
            pressScale: 0.88,
            child: IconButton(
              icon: const Icon(Icons.clear, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 40),
              onPressed: () {
                _searchCtrl.clear();
                setState(() => _query = '');
              },
            ),
          ),
      ],
    );
  }

  List<Widget> _buildSearchResults(
    BuildContext context, {
    bool compact = false,
    void Function(_SearchItem)? onTapOverride,
  }) {
    final results = _searchSettings(_query.trim(), context);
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
      _sectionHeader(context, tr('搜索结果'), compact: compact),
      _CardGroup(
        children: [
          for (final r in results)
            _SearchResultTile(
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

  List<_SearchItem> _searchSettings(String q, BuildContext context) {
    final qn = q.trim().toLowerCase();
    if (qn.isEmpty) return const [];
    final tokens = qn.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return const [];

    final scored = <(int, _SearchItem)>[];
    for (final item in _settingsSearchItems) {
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

  bool _searchItemVisible(_SearchItem item) {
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

  Widget _buildLandscape(
    BuildContext context,
    List<(String, List<_CategoryEntry>)> groups,
  ) {
    final sel =
        ref.watch(landscapeSettingsCategoryProvider) ?? '/settings/account';
    final detail = _detailFor(sel);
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
      _ => _prefixTitle(sel) ??
          _titleOf(groups, sel) ??
          tr('设置'),
    };
    _scheduleCenterSelected(
      sel,
      // 与下方 _navListView 的 topInset 同源：tile 对齐带下内容区顶
      topInset: floating
          ? 100
          : GlassTopBar.height(context, topInset: 8) + 54,
    );

    // 固定态整幅统一顶栏（主页同构）：一条玻璃带贯通左列+分割条+右
    // 面板，单一 BackdropFilter——原左右两条带各自采样、themeSlot 与
    // 带高（118/64）都不同，拼接缝明显没有一体性；面板标题挂带 head
    // 位对齐右面板，搜索框改带下独立玻璃胶囊（悬浮态同款字段）。
    // 插件面板自带带 actions 的头，统一带只铺到分割条右缘与其相接
    final bandRight = sel == '/plugin-manage'
        ? MediaQuery.sizeOf(context).width -
              _navWidth -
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
                themeTintOrNull(ref, 'ls-settings.nav') ?? Colors.transparent,
            child: SizedBox(
              width: _navWidth,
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
                                  : GlassTopBar.height(context, topInset: 8) +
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
                                    padding:
                                        const EdgeInsets.fromLTRB(8, 4, 8, 0),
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
                                                        context)
                                                    .maybePop(),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            XianyuPill(
                                              radius: 20,
                                              child: Padding(
                                                padding: const EdgeInsets
                                                    .symmetric(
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
                                          controller: _searchCtrl,
                                          hint: tr('搜索设置'),
                                          onChanged: (v) =>
                                              setState(() => _query = v),
                                          showClear: _query.isNotEmpty,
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
          _SettingsDivider(
            onDragUpdate: (dx) {
              final screenW = MediaQuery.sizeOf(context).width;
              final maxW = screenW * 0.5;
              setState(() {
                // 窄屏（分屏/极窄横屏）下 maxW 可能 < 210，clamp 下限取
                // min 防止 ArgumentError(210.0)（同 _restoreNavWidth）。
                _navWidth = (_navWidth + dx)
                    .clamp(min(210.0, maxW), maxW)
                    .toDouble();
              });
              _scheduleNavWidthPersist();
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
                        child: _panelTitle(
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
                        padding: EdgeInsets.only(left: _navWidth + 44),
                        child: _panelTitle(context, sel, selTitle),
                      ),
              ),
            ),
          // 搜索玻璃胶囊：带下悬浮（悬浮态头部第二行同款字段），列表
          // 从其下穿过被实时模糊；左缘内推挖孔宽与列表 SafeArea 同口径
          if (!floating)
            Positioned(
              top: GlassTopBar.height(context, topInset: 8) + 6,
              left: MediaQuery.paddingOf(context).left,
              width: _navWidth - MediaQuery.paddingOf(context).left,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                child: FloatingGlassSearchField(
                  controller: _searchCtrl,
                  hint: tr('搜索设置'),
                  onChanged: (v) => setState(() => _query = v),
                  showClear: _query.isNotEmpty,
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
    List<(String, List<_CategoryEntry>)> groups,
    String sel, {
    required double topInset,
  }) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        8,
        topInset,
        8,
        24 + MediaQuery.of(context).padding.bottom,
      ),
      children: [
        if (_query.trim().isEmpty)
          for (final (header, entries) in groups) ...[
            _sectionHeader(context, header, compact: true),
            _CardGroup(
              children: [
                for (var i = 0; i < entries.length; i++)
                  KeyedSubtree(
                    key: _tileKeys.putIfAbsent(
                      entries[i].path,
                      GlobalKey.new,
                    ),
                    child: _CategoryTile(
                      entry: entries[i],
                      compact: true,
                      selected:
                          _isEmbeddable(entries[i].path) &&
                          sel == entries[i].path,
                      onTapOverride: _isEmbeddable(entries[i].path)
                          ? () =>
                                ref
                                    .read(
                                      landscapeSettingsCategoryProvider
                                          .notifier,
                                    )
                                    .state = entries[i].path
                          : null,
                    ),
                  ),
              ],
            ),
          ]
        else
          ..._buildSearchResults(
            context,
            compact: true,
            onTapOverride: (r) {
              if (_isEmbeddable(r.path)) {
                ref
                        .read(
                          landscapeSettingsCategoryProvider.notifier,
                        )
                        .state =
                    r.path;
              } else {
                context.push(r.path);
              }
            },
          ),
      ],
    );
  }

  /// 右面板标题：pill=true 悬浮态玻璃胶囊（与竖屏子页同形态），
  /// 子页面板（_panelParent）标题保留「‹」点击返回上级
  Widget _panelTitle(
    BuildContext context,
    String sel,
    String title, {
    bool pill = false,
  }) {
    final isSub = _parentOf(sel) != null;
    final inner = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isSub) ...[
          Icon(
            Icons.arrow_back_ios_new,
            size: 14,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.72),
          ),
          const SizedBox(width: 7),
        ],
        Text(
          title,
          style: TextStyle(
            fontSize: pill ? 16 : 16,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
    final tappable = InkWell(
      onTap: isSub
          ? () => ref.read(landscapeSettingsCategoryProvider.notifier).state =
                _parentOf(sel)
          : null,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: pill ? 14 : 6, vertical: 4),
        child: inner,
      ),
    );
    if (!pill) return tappable;
    // 返回键与标题拆成两个独立气泡（左列头部行同款）：‹ 独立圆钮 +
    // 标题独立胶囊，不再挤在同一胶囊里；返回动作收进圆钮，标题
    // 胶囊与左列「设置」胶囊一致不可点
    final back = isSub
        ? PressableScale(
            pressScale: 0.88,
            child: XianyuIconButton(
              icon: Icons.arrow_back,
              onTap: () => ref
                  .read(landscapeSettingsCategoryProvider.notifier)
                  .state = _parentOf(sel),
            ),
          )
        : null;
    final titlePill = XianyuPill(
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          height: 40,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
    // 统一套 Row(min)：Row 主轴无界，胶囊内部 Align 在无界宽度下收
    // 内容宽；无上级面板的 titlePill 若直接落在 Align(topLeft) 的有界
    // 约束下，Align 会撑满整幅又变长条
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (back != null) ...[back, const SizedBox(width: 8)],
        titlePill,
      ],
    );
  }

  /// 参数化子面板的前缀标题：sel 带参数（/cloud-login/xxx），switch 精确
  /// 匹配不到，按前缀兜底
  String? _prefixTitle(String sel) {
    if (sel.startsWith('/cloud-login/')) return tr('添加账号');
    if (sel.startsWith('/cloud-folders/')) return tr('选择文件夹');
    return null;
  }

  /// 上级面板：先精确表，再参数化前缀（登录/选文件夹都归属网盘面板）
  String? _parentOf(String sel) {
    final exact = _panelParent[sel];
    if (exact != null) return exact;
    if (sel.startsWith('/cloud-login/') ||
        sel.startsWith('/cloud-folders/')) {
      return '/cloud';
    }
    return null;
  }

  Widget? _detailFor(String path) {
    // 参数化子面板：网盘登录 / 选择文件夹（provider、账号编码在 sel 里，
    // 由网盘面板内入口写入）
    if (path.startsWith('/cloud-login/')) {
      final providerId = path.split('/')[2];
      final p = cloudProviderById(providerId);
      // 自绘账密 + WebView 页内提交范式（迅雷）用专用登录页。
      if (p?.loginKind == CloudLoginKind.webviewFields) {
        return CloudWebviewFieldsLoginPage(
          providerId: providerId,
          embedded: true,
        );
      }
      return CloudPasswordLoginPage(
        providerId: providerId,
        embedded: true,
      );
    }
    if (path.startsWith('/cloud-folders/')) {
      final uri = Uri.parse(path);
      return CloudFolderPickerPage(
        providerId: uri.pathSegments[1],
        accountId: uri.queryParameters['account'] ?? '',
        embedded: true,
      );
    }
    return switch (path) {
      '/settings/account' => const AccountSettingsPage(embedded: true),
      '/settings/general' => const SettingsCategoryPage(
        category: SettingsCategory.general,
        embedded: true,
      ),
      '/settings/appearance' => const SettingsCategoryPage(
        category: SettingsCategory.appearance,
        embedded: true,
      ),
      '/settings/lyrics' => const SettingsCategoryPage(
        category: SettingsCategory.lyrics,
        embedded: true,
      ),
      '/settings/playback' => const SettingsCategoryPage(
        category: SettingsCategory.playback,
        embedded: true,
      ),
      '/settings/download' => const SettingsCategoryPage(
        category: SettingsCategory.download,
        embedded: true,
      ),
      '/settings/watch' => const SettingsCategoryPage(
        category: SettingsCategory.watch,
        embedded: true,
      ),
      '/settings/dlna' => const SettingsCategoryPage(
        category: SettingsCategory.dlna,
        embedded: true,
      ),
      '/settings/desktop' => const SettingsCategoryPage(
        category: SettingsCategory.desktop,
        embedded: true,
      ),
      '/settings/tools' => const SettingsCategoryPage(
        category: SettingsCategory.tools,
        embedded: true,
      ),
      '/settings/advanced' => const SettingsCategoryPage(
        category: SettingsCategory.advanced,
        embedded: true,
      ),
      '/plugin-manage' => const PluginPage(embedded: true),
      '/nav-manage' => const NavManagePage(embedded: true),
      '/theme' => const ThemeCenterPage(embedded: true),
      '/wallpaper' => const WallpaperCenterPage(embedded: true),
      '/feedback' => const FeedbackPage(embedded: true),
      '/about' => const AboutPage(embedded: true),
      // 网盘绑定 / 账号与安全：横屏改挂右面板容器（导航栏管理同款），
      // 不再推全屏路由
      '/cloud' => const CloudBindPage(embedded: true),
      '/account' => const AccountPage(panelEmbedded: true),
      // 工具子页：同上，横屏改挂右面板容器
      '/audio-convert' => const AudioConvertPage(embedded: true),
      '/audio-trim' => const AudioTrimPage(embedded: true),
      '/qmc-decrypt' => const QmcDecryptPage(embedded: true),
      '/batch-rename' => const BatchRenamePage(embedded: true),
      _ => null,
    };
  }

  bool _isEmbeddable(String path) => _detailFor(path) != null;

  String? _titleOf(List<(String, List<_CategoryEntry>)> groups, String path) {
    for (final (_, entries) in groups) {
      for (final e in entries) {
        if (e.path == path) return e.title;
      }
    }
    return null;
  }

  List<(String, List<_CategoryEntry>)> _buildGroups(
    bool isDeveloperMode,
    bool hasPlugin,
  ) {
    var groups = <(String, List<_CategoryEntry>)>[..._groups];
    if (!hasPlugin) {
      groups = [
        for (final (header, entries) in groups)
          (
            header,
            [
              for (final e in entries)
                if (e.path != '/settings/download') e,
            ],
          ),
      ];
    }
    if (isDeveloperMode) {
      final systemIndex = groups.indexWhere((g) => g.$1 == '系统');
      if (systemIndex >= 0) {
        final (header, entries) = groups[systemIndex];
        groups[systemIndex] = (
          header,
          [
            ...entries,
            _CategoryEntry(
              tr('调试'),
              Icons.bug_report_outlined,
              tr('调试模式：弹窗测试、退出调试'),
              '/debug',
            ),
          ],
        );
      }
    }
    return groups;
  }

  Widget _sectionHeader(
    BuildContext context,
    String title, {
    bool compact = false,
  }) => Padding(
    padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 20, compact ? 12 : 16, 8),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  static List<(String, List<_CategoryEntry>)> get _groups => [
    (
      tr('账号'),
      [
        _CategoryEntry(
          tr('账号'),
          Icons.account_circle_outlined,
          tr('服务端设置、手动同步、自动同步'),
          '/settings/account',
        ),
      ],
    ),
    (
      tr('偏好'),
      [
        _CategoryEntry(
          tr('常规'),
          Icons.tune,
          tr('语言、反馈、常亮、存储'),
          '/settings/general',
        ),
        _CategoryEntry(
          tr('外观'),
          Icons.palette_outlined,
          tr('主题、主题色、壁纸、液态玻璃、导航栏'),
          '/settings/appearance',
        ),
        _CategoryEntry(
          tr('歌词'),
          Icons.lyrics_outlined,
          tr('歌词显示、桌面歌词窗'),
          '/settings/lyrics',
        ),
      ],
    ),
    (
      tr('联动'),
      [
        _CategoryEntry(
          tr('腕上联动'),
          Icons.watch_outlined,
          tr('手表遥控、云端兜底、传递策略'),
          '/settings/watch',
        ),
        _CategoryEntry(
          tr('桌面联动'),
          Icons.computer_outlined,
          tr('扫描并遥控同一局域网的电脑端播放'),
          '/settings/desktop',
        ),
        _CategoryEntry(
          tr('DLNA 投放'),
          Icons.cast_outlined,
          tr('投放歌曲到电视、音箱等 DLNA 设备'),
          '/settings/dlna',
        ),
      ],
    ),
    (
      tr('播放'),
      [
        _CategoryEntry(
          tr('工具'),
          Icons.build_outlined,
          tr('音频转换、剪辑、解密、重命名'),
          '/settings/tools',
        ),
        _CategoryEntry(
          tr('播放'),
          Icons.play_circle_outline,
          tr('音量、双击播放、播放行为、输出'),
          '/settings/playback',
        ),
        _CategoryEntry(
          tr('插件'),
          Icons.library_music_outlined,
          tr('插件：导入、启用、更新、卸载'),
          // 插件管理 cover 页：/plugin 已是 shell 第三分支页签，
          // push 分支路径会与分支页 pageKey 撞车（Navigator
          // keyReservation 断言），管理页一律走 /plugin-manage
          '/plugin-manage',
        ),
        _CategoryEntry(
          tr('下载'),
          Icons.download_outlined,
          tr('音质、路径、并发、嵌入'),
          '/settings/download',
        ),
      ],
    ),
    (
      tr('系统'),
      [
        _CategoryEntry(
          tr('高级设置'),
          Icons.settings_suggest_outlined,
          // iOS 无预测返回手势（系统接管侧滑返回），副标题不提
          tr(PlatformCaps.isAndroid ? '应用备份、日志、预测返回' : '应用备份、日志'),
          '/settings/advanced',
        ),
        _CategoryEntry(
          tr('意见反馈'),
          Icons.feedback_outlined,
          tr('向我们反馈问题与建议'),
          '/feedback',
        ),
        _CategoryEntry(tr('关于'), Icons.info_outline, tr('版本信息、项目主页'), '/about'),
      ],
    ),
  ];
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider({required this.onDragUpdate});

  final ValueChanged<double> onDragUpdate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onDragUpdate(d.delta.dx),
      child: SizedBox(
        width: kLandscapeSettingsDividerWidth,
        child: Center(
          child: Container(
            width: 1,
            height: 56,
            color: scheme.onSurface.withValues(alpha: 0.16),
          ),
        ),
      ),
    );
  }
}

class _CategoryEntry {
  const _CategoryEntry(this.title, this.icon, this.subtitle, this.path);
  final String title;
  final IconData icon;
  final String subtitle;
  final String path;
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.entry,
    this.onTapOverride,
    this.selected = false,
    this.compact = false,
  });

  final _CategoryEntry entry;
  final VoidCallback? onTapOverride;
  final bool selected;

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        dense: !compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 12)
            : null,
        selected: selected,
        selectedTileColor: scheme.primary.withValues(alpha: 0.10),
        selectedColor: scheme.primary,
        leading: Icon(entry.icon, color: selected ? scheme.primary : null),
        title: Text(entry.title, style: const TextStyle(fontSize: 15)),
        subtitle: compact
            ? null
            : Text(
                entry.subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        onTap: onTapOverride ?? () => context.push(entry.path),
      ),
    );
  }
}

class _CardGroup extends ConsumerWidget {
  const _CardGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i != children.length - 1) {
        items.add(
          Divider(
            height: 1,
            indent: 52,
            endIndent: 16,
            thickness: 0.5,
            color: scheme.onSurface.withValues(alpha: 0.08),
          ),
        );
      }
    }

    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      themeSlot: 'settings.group',
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none,
        ),
        child: Column(children: items),
      ),
    );
  }
}

class _SearchItem {
  const _SearchItem({
    required this.label,
    required this.section,
    required this.path,
    required this.categoryName,
    this.keywords = '',
    this.isCategory = false,
  });

  final String label;
  final String section;
  final String path;
  final String categoryName;
  final String keywords;
  final bool isCategory;
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.item,
    this.compact = false,
    this.onTapOverride,
  });

  final _SearchItem item;
  final bool compact;
  final VoidCallback? onTapOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        dense: compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 12)
            : null,
        leading: Icon(
          item.isCategory ? Icons.category_outlined : Icons.settings_outlined,
          size: 20,
          color: scheme.primary,
        ),
        title: Text(tr(item.label), style: const TextStyle(fontSize: 15)),
        subtitle: Text(
          item.isCategory
              ? tr('设置分类')
              : '${tr(item.section)} · ${tr(item.categoryName)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        onTap: onTapOverride ?? () => context.push(item.path),
      ),
    );
  }
}

const _settingsSearchItems = <_SearchItem>[
  _SearchItem(
    label: '账号',
    section: '设置分类',
    path: '/settings/account',
    categoryName: '账号',
    isCategory: true,
    keywords: '账户 登录 服务端',
  ),
  _SearchItem(
    label: '网盘',
    section: '账号',
    path: '/cloud',
    categoryName: '网盘账号绑定',
    keywords: '网盘 百度 阿里 夸克 UC 天翼 迅雷 123 PikPak 蓝奏 微云 绑定 分享链接 导入',
  ),
  _SearchItem(
    label: '常规',
    section: '设置分类',
    path: '/settings/general',
    categoryName: '常规',
    isCategory: true,
    keywords: '语言 反馈 存储 常亮',
  ),
  _SearchItem(
    label: '外观',
    section: '设置分类',
    path: '/settings/appearance',
    categoryName: '外观',
    isCategory: true,
    keywords: '主题 壁纸 材质 皮肤 皮肤配色',
  ),
  _SearchItem(
    label: '歌词',
    section: '设置分类',
    path: '/settings/lyrics',
    categoryName: '歌词',
    isCategory: true,
    keywords: '桌面歌词 悬浮歌词 卡拉OK 歌词页 常亮',
  ),
  _SearchItem(
    label: '播放',
    section: '设置分类',
    path: '/settings/playback',
    categoryName: '播放',
    isCategory: true,
    keywords: '音量 音质 输出 播放设置',
  ),
  _SearchItem(
    label: '下载',
    section: '设置分类',
    path: '/settings/download',
    categoryName: '下载',
    isCategory: true,
    keywords: '路径 音质 歌词',
  ),
  _SearchItem(
    label: '高级设置',
    section: '设置分类',
    path: '/settings/advanced',
    categoryName: '高级设置',
    isCategory: true,
    keywords: '备份 日志 高级',
  ),
  _SearchItem(
    label: '工具',
    section: '设置分类',
    path: '/settings/tools',
    categoryName: '工具',
    isCategory: true,
    keywords: '音频 转换 剪辑 解密 重命名',
  ),
  _SearchItem(
    label: '插件',
    section: '设置分类',
    path: '/plugin-manage',
    categoryName: '插件',
    isCategory: true,
    keywords: '插件 音乐源 音源 落雪',
  ),
  _SearchItem(
    label: '意见反馈',
    section: '设置分类',
    path: '/feedback',
    categoryName: '意见反馈',
    isCategory: true,
    keywords: '反馈 建议 问题',
  ),
  _SearchItem(
    label: '关于',
    section: '设置分类',
    path: '/about',
    categoryName: '关于',
    isCategory: true,
    keywords: '版本 信息 项目 主页',
  ),
  _SearchItem(
    label: '调试',
    section: '设置分类',
    path: '/debug',
    categoryName: '调试',
    isCategory: true,
    keywords: 'debug 测试 弹窗',
  ),

  _SearchItem(
    label: '语言',
    section: '语言',
    path: '/settings/general',
    categoryName: '常规',
    keywords: '简体中文 繁體中文 English 跟随系统',
  ),
  _SearchItem(
    label: '触觉反馈力度',
    section: '反馈',
    path: '/settings/general',
    categoryName: '常规',
    keywords: '震动 力度 手感',
  ),
  _SearchItem(
    label: '检测更新模式',
    section: '检测更新',
    path: '/settings/general',
    categoryName: '常规',
    keywords: '启动 检查 版本 更新',
  ),
  _SearchItem(
    label: '腕上联动',
    section: '设置分类',
    path: '/settings/watch',
    categoryName: '腕上联动',
    isCategory: true,
    keywords: '手表 蓝牙 遥控 连接',
  ),
  _SearchItem(
    label: '腕上联动',
    section: '腕上联动',
    path: '/settings/watch',
    categoryName: '腕上联动',
    keywords: '手表 蓝牙 遥控 播放 连接',
  ),
  _SearchItem(
    label: '传递给腕上设备',
    section: '腕上联动',
    path: '/settings/watch',
    categoryName: '腕上联动',
    keywords: '手表 传递 询问 记住 默认 自动',
  ),
  _SearchItem(
    label: 'DLNA 投放',
    section: '设置分类',
    path: '/settings/dlna',
    categoryName: 'DLNA 投放',
    isCategory: true,
    keywords: 'DLNA 投屏 投放 电视 音箱 局域网',
  ),
  _SearchItem(
    label: 'DLNA 投放',
    section: 'DLNA 投放',
    path: '/settings/dlna',
    categoryName: 'DLNA 投放',
    keywords: 'DLNA 投屏 投放 电视 音箱 局域网 选择设备',
  ),
  _SearchItem(
    label: '桌面联动',
    section: '设置分类',
    path: '/settings/desktop',
    categoryName: '桌面联动',
    isCategory: true,
    keywords: '桌面 电脑 遥控 局域网 配对 连接',
  ),
  _SearchItem(
    label: '桌面联动',
    section: '桌面联动',
    path: '/settings/desktop',
    categoryName: '桌面联动',
    keywords: '桌面 电脑 遥控 播放 配对 扫描',
  ),
  _SearchItem(
    label: '存储设置',
    section: '存储空间',
    path: '/settings/general',
    categoryName: '常规',
    keywords: '缓存 空间 清理',
  ),

  _SearchItem(
    label: '主题模式',
    section: '主题',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '深色 浅色 跟随系统 暗色 明亮',
  ),
  _SearchItem(
    label: '主题色',
    section: '主题',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '品牌色 强调色 颜色 HEX 预设 自定义 红色',
  ),
  _SearchItem(
    label: '壁纸中心',
    section: '主题',
    path: '/wallpaper',
    categoryName: '外观',
    keywords: '自定义背景 动态壁纸 图片',
  ),
  _SearchItem(
    label: '主题中心',
    section: '主题',
    path: '/theme',
    categoryName: '外观',
    keywords: '主题包 导入 应用 JSON 图标 贴纸 色块',
  ),
  _SearchItem(
    label: '毛玻璃材质',
    section: '材质',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '磨砂 模糊 frosted 透明',
  ),
  _SearchItem(
    label: '毛玻璃效果',
    section: '材质',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '模糊强度 档位',
  ),
  _SearchItem(
    label: '液态玻璃',
    section: '材质',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: 'liquid 悬浮底栏 shader 折射',
  ),
  _SearchItem(
    label: '液态玻璃效果',
    section: '材质',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '渲染强度 耗电',
  ),
  _SearchItem(
    label: '导航栏位置',
    section: '导航栏与底栏',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '底部 侧边',
  ),
  _SearchItem(
    label: '悬浮式底栏',
    section: '导航栏与底栏',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '悬浮 底栏',
  ),
  _SearchItem(
    label: '悬浮搜索框',
    section: '导航栏与底栏',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '搜索 悬浮 首页',
  ),
  _SearchItem(
    label: '侧边栏展开方向',
    section: '导航栏与底栏',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '抽屉 方向',
  ),
  _SearchItem(
    label: '播放页样式',
    section: '播放页',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '正在播放 布局 风格',
  ),
  _SearchItem(
    label: '沉浸式封面',
    section: '播放页',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '封面 大图 沉浸 竖屏 渐变',
  ),
  _SearchItem(
    label: '播放页液态玻璃',
    section: '播放页',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '控制卡 液态',
  ),
  _SearchItem(
    label: '横屏自动隐藏顶栏/底栏',
    section: '播放页',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '横屏 自动隐藏 隐藏 唤回 常显',
  ),
  _SearchItem(
    label: '列表大小',
    section: '列表',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '歌曲 歌手 专辑 歌单 尺寸',
  ),
  _SearchItem(
    label: '字体大小',
    section: '字体',
    path: '/settings/appearance',
    categoryName: '外观',
    keywords: '字号 字体 文字 大小 缩放 跟随系统',
  ),

  _SearchItem(
    label: '显示翻译',
    section: '歌词显示',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '翻译 translation',
  ),
  _SearchItem(
    label: '已播放颜色',
    section: '歌词显示',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '歌词颜色 已播放',
  ),
  _SearchItem(
    label: '未播放颜色',
    section: '歌词显示',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '歌词颜色 未播放',
  ),
  _SearchItem(
    label: '逐字动效',
    section: '歌词显示',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '卡拉OK 逐字 动画',
  ),
  _SearchItem(
    label: '桌面歌词窗',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '桌面 悬浮 卡拉OK 逐字 歌词窗',
  ),
  _SearchItem(
    label: '文字颜色',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '歌词颜色',
  ),
  _SearchItem(
    label: '未播放颜色',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '未播放 歌词颜色',
  ),
  _SearchItem(
    label: '不透明度',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '透明度 opacity',
  ),
  _SearchItem(
    label: '字号',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '字体大小',
  ),
  _SearchItem(
    label: '副行字号',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '字体',
  ),
  _SearchItem(
    label: '使用歌词字体',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '字体 播放页',
  ),
  _SearchItem(
    label: '显示罗马音',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '罗马音 romaji',
  ),
  _SearchItem(
    label: '显示背景歌词',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '背景 歌词',
  ),
  _SearchItem(
    label: '暂停时隐藏',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '隐藏 暂停',
  ),
  _SearchItem(
    label: '横屏时隐藏',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '横屏 隐藏',
  ),
  _SearchItem(
    label: '宽度',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '宽',
  ),
  _SearchItem(
    label: '水平位置',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '左右 位置',
  ),
  _SearchItem(
    label: '垂直位置',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '上下 位置',
  ),
  _SearchItem(
    label: '锁定位置',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '锁定 拖动',
  ),
  _SearchItem(
    label: '重置位置',
    section: '桌面歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '重置 还原',
  ),
  _SearchItem(
    label: '车机歌词',
    section: '车机歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '通知栏 锁屏 车机 蓝牙 状态栏',
  ),
  _SearchItem(
    label: '蓝牙歌词',
    section: '车机歌词',
    path: '/settings/lyrics',
    categoryName: '歌词',
    keywords: '车机 汽车 AVRCP 媒体会话 蓝牙播放',
  ),

  _SearchItem(
    label: '音量',
    section: '播放',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: 'volume 声音',
  ),
  _SearchItem(
    label: '双击播放歌曲',
    section: '播放',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '双击 单击 播放',
  ),
  _SearchItem(
    label: '音量平衡',
    section: '音量平衡',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: 'ReplayGain 响度 标准化',
  ),
  _SearchItem(
    label: '整体增益偏移',
    section: '音量平衡',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: 'ReplayGain dB 增益',
  ),
  _SearchItem(
    label: '防削波破音保护',
    section: '音量平衡',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '峰值 clipping 破音',
  ),
  _SearchItem(
    label: '播放默认音质',
    section: '播放行为',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '无损 Hi-Res 320k 音质',
  ),
  _SearchItem(
    label: '起播失败行为',
    section: '播放行为',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '播放失败 换源',
  ),
  _SearchItem(
    label: '音质回退行为',
    section: '播放行为',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '降级 回退 音质',
  ),
  _SearchItem(
    label: '分享链接有效时长',
    section: '分享',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '分享 过期',
  ),
  _SearchItem(
    label: '分享链接播放失败行为',
    section: '分享',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '分享 失败',
  ),
  _SearchItem(
    label: '输出设备',
    section: '输出',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: 'USB DAC 声卡 扬声器 耳机',
  ),
  _SearchItem(
    label: 'USB 独占输出 (Bit-perfect)',
    section: '输出',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '独占 绕过混音 位完美',
  ),
  _SearchItem(
    label: 'Bit-perfect 直出',
    section: '输出',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: '位完美 直出 DAC 独占',
  ),
  _SearchItem(
    label: 'DSD 原生直出',
    section: '输出',
    path: '/settings/playback',
    categoryName: '播放',
    keywords: 'DSD DoP 直通 独占',
  ),

  _SearchItem(
    label: '下载路径',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '保存 文件夹 目录',
  ),
  _SearchItem(
    label: '下载音质',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '无损 Hi-Res 320k',
  ),
  _SearchItem(
    label: '下载独立歌词',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '歌词 lrc 独立 内嵌',
  ),
  _SearchItem(
    label: '批量并发数',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '并发 数量',
  ),
  _SearchItem(
    label: '文件名样式',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '命名 歌手 歌名',
  ),
  _SearchItem(
    label: '覆盖同名文件',
    section: '下载',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '覆盖 重复 序号',
  ),
  _SearchItem(
    label: '下载管理',
    section: '下载',
    path: '/download',
    categoryName: '下载',
    keywords: '下载任务 列表',
  ),
  _SearchItem(
    label: '嵌入元数据',
    section: '下载后嵌入',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '标签 tag 写入',
  ),
  _SearchItem(
    label: '嵌入歌词',
    section: '下载后嵌入',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '内嵌 歌词',
  ),
  _SearchItem(
    label: '嵌入封面',
    section: '下载后嵌入',
    path: '/settings/download',
    categoryName: '下载',
    keywords: '封面 图片',
  ),

  _SearchItem(
    label: '导出应用备份',
    section: '应用备份',
    path: '/settings/advanced',
    categoryName: '高级设置',
    keywords: '备份 导出 恢复',
  ),
  _SearchItem(
    label: '导入应用备份',
    section: '应用备份',
    path: '/settings/advanced',
    categoryName: '高级设置',
    keywords: '备份 导入 恢复',
  ),
  _SearchItem(
    label: '导出日志',
    section: '日志',
    path: '/settings/advanced',
    categoryName: '高级设置',
    keywords: '日志 导出 全部',
  ),
  _SearchItem(
    label: '清理日志',
    section: '日志',
    path: '/settings/advanced',
    categoryName: '高级设置',
    keywords: '删除 清空 日志',
  ),
  _SearchItem(
    label: '保持屏幕常亮',
    section: '系统',
    path: '/settings/general',
    categoryName: '常规',
    keywords: '屏幕 常亮 唤醒',
  ),
  _SearchItem(
    label: '预测返回手势',
    section: '导航',
    path: '/settings/advanced',
    categoryName: '高级设置',
    keywords: '返回 手势 预测',
  ),

  _SearchItem(
    label: '账号状态',
    section: '账号状态',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '登录 用户 资料 退出',
  ),
  _SearchItem(
    label: '服务器 API',
    section: '服务端设置',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '后端 地址 服务器 根地址',
  ),
  _SearchItem(
    label: '服务器密钥',
    section: '服务端设置',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '密钥 签名 签名密钥',
  ),
  _SearchItem(
    label: '上传歌单',
    section: '上传',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '同步 云端 歌单',
  ),
  _SearchItem(
    label: '上传收藏',
    section: '上传',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '同步 云端 收藏',
  ),
  _SearchItem(
    label: '上传插件',
    section: '上传',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '同步 插件',
  ),
  _SearchItem(
    label: '上传本地设置',
    section: '上传',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '同步 设置 偏好',
  ),
  _SearchItem(
    label: '手动同步',
    section: '手动同步',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '上传 下载 云端 同步',
  ),
  _SearchItem(
    label: '启用自动同步',
    section: '自动同步',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '定时 后台 同步',
  ),
  _SearchItem(
    label: '同步间隔',
    section: '自动同步',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '小时 分钟 自动 间隔',
  ),
  _SearchItem(
    label: '繁忙延后上限',
    section: '自动同步',
    path: '/settings/account',
    categoryName: '账号',
    keywords: '繁忙 延后 延迟',
  ),
];
