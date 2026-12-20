import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/shell.dart';
import '../../src/widgets/squircle.dart';
import '../../src/plugin/plugin_catalog.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/online_cover.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/stagger_in.dart';
import 'online_detail_page.dart';
import '../../src/i18n/i18n.dart';

class TopListsPage extends ConsumerStatefulWidget {
  const TopListsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<TopListsPage> createState() => _TopListsPageState();
}

/// 榜单来源条目：LX 源按内部平台拆分（与搜索结果页同款模式），
/// lxKey 为空表示 MF 源或单平台 LX 源
class _TopSource {
  final PluginSource plugin;
  final String? lxKey;
  final String name;

  const _TopSource(this.plugin, this.lxKey, this.name);

  String get id => lxKey == null ? plugin.id : '${plugin.id}__$lxKey';
}

class _TopListsPageState extends ConsumerState<TopListsPage>
    with HidesShellChrome, HideMiniBar {
  // 进入榜单详细页（online-detail）时恢复播放条：
  // 详细页是常规浏览页，不该被榜单页的黑名单连坐
  @override
  bool get hideMiniBarWhenCovered => false;

  List<_TopSource> _sources = const [];
  String? _selectedId;
  PageController? _pageCtrl;
  final Map<String, List<MfSheetItem>> _boardsCache = {};
  final Set<String> _loadingIds = {};
  final Set<String> _failedIds = {};
  bool _checking = true;
  final Map<String, GlobalKey> _chipKeys = {};

  /// 桌面端榜单页同款卡片按行入场（base 200ms / 行 140ms / 600ms）
  late final StaggerWindow _stagger = StaggerWindow(
    baseDelayMs: 200,
    staggerMs: 140,
    rowMs: 600,
    durationMs: 600,
    maxRows: 7,
    onClosed: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _detectSources();
  }

  @override
  void dispose() {
    _pageCtrl?.dispose();
    _stagger.dispose();
    super.dispose();
  }

  Future<void> _detectSources() async {
    setState(() => _checking = true);
    final engine = await ref.read(pluginEngineProvider.future);
    final sources = sortPluginSources(
      ref.read(pluginManagerProvider).sources.where((s) => s.enabled).toList(),
    );
    final catalog = PluginCatalogService(engine, sources);
    final supported = <_TopSource>[];
    for (final s in catalog.musicFreeSources) {
      if (await catalog.supportsTopLists(s)) {
        supported.add(_TopSource(s, null, s.name));
      }
    }
    // 榜单数据由 lx_toplist 元数据兜底模块保证能力，
    // 按内部平台拆分为多个来源（与搜索结果页同款）
    const lxKeys = {'wy', 'kg', 'kw', 'tx'};
    for (final s in catalog.lxToplistSources) {
      final keys = s.sources.where(lxKeys.contains).toSet();
      if (keys.length <= 1) {
        final key = keys.isEmpty ? null : keys.first;
        supported.add(_TopSource(s, key, s.name));
      } else {
        for (final key in keys) {
          supported.add(_TopSource(s, key, lxPlatformDisplayName(key)));
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _sources = supported;
      _checking = false;
      if (supported.isNotEmpty) {
        _pageCtrl = PageController();
        _selectedId = supported.first.id;
        for (final s in supported) {
          _chipKeys[s.id] ??= GlobalKey();
        }
      }
    });
    if (supported.isNotEmpty) {
      _loadBoards(supported.first);
    }
  }

  Future<void> _loadBoards(_TopSource source) async {
    if (_boardsCache.containsKey(source.id) ||
        _loadingIds.contains(source.id)) {
      return;
    }
    setState(() => _loadingIds.add(source.id));
    AppLog.info(
      'plugin',
      '[TopLists] ${source.name} 开始加载 (lxKey=${source.lxKey ?? "-"})',
    );
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final catalog = PluginCatalogService(
        engine,
        ref.read(pluginManagerProvider).sources,
      );
      final boards = await catalog.getTopLists(
        source.plugin,
        lxKey: source.lxKey,
      );
      AppLog.info('plugin', '[TopLists] ${source.name} 返回 ${boards.length} 条');
      if (!mounted) return;
      setState(() {
        _boardsCache[source.id] = boards;
        _loadingIds.remove(source.id);
      });
      if (boards.isNotEmpty) _stagger.start();
      // 插件榜单常为静态图标占位（API 无封面），先展示再后台回填真实封面
      _enrichBoards(source, catalog, boards);
    } catch (e, st) {
      // 任何一次加载异常都不能让转圈态永久卡死：标记失败，切 chip/点击可重试
      AppLog.warn('plugin', '[TopLists] ${source.name} 榜单加载失败: $e\n$st');
      if (!mounted) return;
      setState(() {
        _failedIds.add(source.id);
        _loadingIds.remove(source.id);
      });
    }
  }

  Future<void> _enrichBoards(
    _TopSource source,
    PluginCatalogService catalog,
    List<MfSheetItem> boards,
  ) async {
    try {
      final enriched = await catalog.enrichTopListCovers(source.plugin, boards);
      if (identical(enriched, boards) || !mounted) return;
      if (_boardsCache[source.id] == null) return;
      setState(() => _boardsCache[source.id] = enriched);
    } catch (e) {
      AppLog.debug('app', 'top_lists_page 忽略异常: $e');
    }
  }

  void _retryBoards(_TopSource source) {
    setState(() => _failedIds.remove(source.id));
    _loadBoards(source);
  }

  void _selectSource(int index) {
    final ctrl = _pageCtrl;
    if (ctrl == null || !ctrl.hasClients) return;
    ctrl.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.fastLinearToSlowEaseIn,
    );
  }

  void _onPageChanged(int index) {
    final s = _sources[index];
    if (s.id == _selectedId) return;
    setState(() => _selectedId = s.id);
    _loadBoards(s);
    final ctx = _chipKeys[s.id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastLinearToSlowEaseIn,
        alignment: 0.5,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusBar = MediaQuery.paddingOf(context).top;
    final embedded = widget.embedded;
    final floating =
        !embedded &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    final wallpaperGap = ref.watch(wallpaperActiveProvider) ? 8.0 : 0.0;
    final chromeBottom = _sources.isEmpty
        ? null
        : PreferredSizeProxy(
            height: 40 + wallpaperGap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: wallpaperGap),
                _buildSourceBar(),
              ],
            ),
          );
    final contentTop = floating ? statusBar + 8 + 48 + 10 + 40 + 6 : null;

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          if (floating)
            Positioned.fill(child: _buildBody(scheme, contentTop: contentTop))
          else
            Padding(
              padding: EdgeInsets.only(
                top: embedded
                    ? 0
                    : GlassTopBar.height(context, bottom: chromeBottom),
              ),
              child: Column(
                children: [
                  if (embedded && _sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: _buildSourceBar(),
                    ),
                  Expanded(child: _buildBody(scheme)),
                ],
              ),
            ),
          if (floating)
            Positioned(
              top: statusBar + 8 + 48 + 10,
              left: 12,
              right: 12,
              child: _buildSourceBar(floating: true),
            ),
          if (!embedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => context.pop(),
                ),
                title: Text(tr('音源榜单')),
                bottom: floating ? null : chromeBottom,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSourceBar({bool floating = false}) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: floating ? 2 : 14),
        children: [
          for (final s in _sources)
            Padding(
              key: _chipKeys[s.id],
              padding: const EdgeInsets.only(right: 8),
              child: FloatingSourcePill(
                name: s.name,
                selected: _selectedId == s.id,
                onTap: () => _selectSource(_sources.indexOf(s)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme scheme, {double? contentTop}) {
    if (_checking) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 12),
            Text(
              tr('正在检测可用音源…'),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    if (_sources.isEmpty) {
      return _empty(
        scheme,
        Icons.extension_outlined,
        tr('暂无支持榜单的插件\n请先在「插件管理」安装支持排行榜的音源插件'),
      );
    }
    final ctrl = _pageCtrl;
    if (ctrl == null || !ctrl.hasClients && _selectedId == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return PageView.builder(
      controller: ctrl,
      itemCount: _sources.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, i) =>
          _buildSourcePage(scheme, _sources[i], contentTop: contentTop),
    );
  }

  Widget _buildSourcePage(
    ColorScheme scheme,
    _TopSource source, {
    double? contentTop,
  }) {
    final boards = _boardsCache[source.id];
    if (boards == null) {
      if (_failedIds.contains(source.id)) {
        return _empty(
          scheme,
          Icons.error_outline,
          tr('榜单加载失败\n点击重试'),
          onTap: () => _retryBoards(source),
        );
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 12),
            Text(
              tr('正在加载榜单…'),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    if (boards.isEmpty) {
      return _empty(
        scheme,
        Icons.library_music_outlined,
        tr('该音源暂无榜单\n试试切换其他音源'),
      );
    }
    final isEmbedded = widget.embedded;
    // 滚动立即停掉入场动画（桌面端同款），避免滚动中段的卡片带着大延迟闪现
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth == 0) _stagger.stop();
        return false;
      },
      child: LayoutBuilder(
        builder: (context, cons) {
          // 竖屏固定 3 列（与桌面端断点同款节奏按行错峰）；
          // 横屏嵌入网格列数动态，按 maxCrossAxisExtent 92 估算
          final cols = isEmbedded ? (cons.maxWidth / 92).ceil().clamp(1, 8) : 3;
          return GridView.builder(
            padding: EdgeInsets.fromLTRB(
              14,
              contentTop ?? 8,
              14,
              MediaQuery.of(context).padding.bottom + 24,
            ),
            gridDelegate: isEmbedded
                ? const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 92,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.7,
                  )
                : const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.72,
                  ),
            itemCount: boards.length,
            itemBuilder: (context, i) {
              final b = boards[i];
              final card = InkWell(
                borderRadius: BorderRadius.circular(isEmbedded ? 10 : 12),
                onTap: () => _openBoard(b),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ClipSquircle(
                        radius: isEmbedded ? 14 : 16,
                        child: OnlineCover(
                          url: b.coverUrl,
                          size: isEmbedded ? 92 : 200,
                          radius: isEmbedded ? 14 : 16,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      b.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isEmbedded ? 12 : 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (b.subtitle.isNotEmpty)
                      Text(
                        b.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              );
              return _stagger.wrap(i ~/ cols, PressableScale(child: card));
            },
          );
        },
      ),
    );
  }

  void _openBoard(MfSheetItem b) {
    context.push(
      '/online-detail',
      extra: OnlineDetailArgs(
        type: OnlineDetailType.toplist,
        pluginId: b.pluginId,
        title: b.title,
        subtitle: b.subtitle,
        coverUrl: b.coverUrl,
        raw: b.raw,
      ),
    );
  }

  Widget _empty(
    ColorScheme scheme,
    IconData icon,
    String message, {
    VoidCallback? onTap,
  }) {
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 52,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
        ),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.6,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return Center(
      child: onTap == null
          ? child
          : PressableScale(
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: child,
              ),
            ),
    );
  }
}
