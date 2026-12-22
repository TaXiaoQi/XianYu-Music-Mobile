import '../../src/core/json_safe.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/auth/account_api.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/db_path.dart';
import '../../src/core/settings.dart';
import '../../src/library/library_provider.dart';
import '../../src/navigation/shell.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/rust/api.dart';
import '../../src/search/search_history_store.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/custom_background.dart';
import '../../src/i18n/i18n.dart';
import 'search_page.catalog_tab.dart';
import 'search_page.models.dart';
import 'search_page.result_bar.dart';
import 'search_page.track_tab.dart';
import 'search_page.idle.dart';
export 'search_page.catalog_tab.dart';
export 'search_page.idle.dart';
export 'search_page.models.dart';
export 'search_page.result_bar.dart';
export 'search_page.track_tab.dart';

// ==================== 搜索页 ====================

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage>
    with HidesShellChrome, HideMiniBar {
  void pageSetState(VoidCallback fn) => setState(fn);
  final TextEditingController _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final q = widget.initialQuery;
    if (q != null && q.isNotEmpty) {
      _ctrl.text = q;
      _lastQueryLength = q.length;
    }
  }

  int _pendingCharCount = 0;
  int _lastQueryLength = 0;
  Timer? _inputFlushTimer;

  Timer? _suggestDebounce;
  String _suggestQuery = '';
  List<String> _keywords = const [];

  @override
  void dispose() {
    _inputFlushTimer?.cancel();
    _suggestDebounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final statusBar = MediaQuery.paddingOf(context).top;

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          if (_suggestQuery.isNotEmpty && _keywords.isNotEmpty)
            SuggestionView(
              query: _suggestQuery,
              keywords: _keywords,
              topPadding: floating
                  ? statusBar + 66
                  : GlassTopBar.height(context),
              onSubmit: _submitSearch,
            )
          else
            SearchIdleView(
              onSearch: _submitSearch,
              topPadding: floating
                  ? statusBar + 66
                  : GlassTopBar.height(context),
            ),
          if (floating)
            Positioned(
              top: statusBar + 8,
              left: 12,
              right: 12,
              child: FloatingSearchTopBar(
                onBack: () => context.pop(),
                field: FloatingGlassSearchField(
                  controller: _ctrl,
                  autofocus: true,
                  onChanged: _onChanged,
                  onSubmitted: (q) => _submitSearch(q),
                  showClear: _ctrl.text.isNotEmpty,
                  onClear: _clearInput,
                ),
                action: PressableScale(
                  pressScale: 0.88,
                  child: XianyuIconButton(
                    icon: Icons.search,
                    tooltip: tr('搜索'),
                    color: scheme.primary,
                    onTap: () => _submitSearch(_ctrl.text),
                  ),
                ),
              ),
            )
          else
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: searchBoxFill(context, ref),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  alignment: Alignment.centerLeft,
                  child: TextField(
                    controller: _ctrl,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 15),
                    textAlignVertical: TextAlignVertical.center,
                    onChanged: _onChanged,
                    onSubmitted: (q) => _submitSearch(q),
                    decoration: InputDecoration(
                      hintText: tr('搜索音乐、歌手、专辑、歌单'),
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      suffixIcon: _ctrl.text.isEmpty
                          ? null
                          : PressableScale(
                              pressScale: 0.88,
                              child: IconButton(
                                icon: const Icon(Icons.clear, size: 20),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 40,
                                ),
                                onPressed: _clearInput,
                              ),
                            ),
                    ),
                  ),
                ),
                actions: [
                  PressableScale(
                    pressScale: 0.88,
                    child: IconButton(
                      tooltip: tr('搜索'),
                      icon: const Icon(Icons.search),
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                      ),
                      onPressed: () => _submitSearch(_ctrl.text),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ==================== 搜索结果页 ====================

class SearchResultPage extends ConsumerStatefulWidget {
  const SearchResultPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<SearchResultPage> createState() => SearchResultPageState();
}

class SearchResultPageState extends ConsumerState<SearchResultPage>
    with TickerProviderStateMixin, HidesShellChrome {
  void pageSetState(VoidCallback fn) => setState(fn);
  @override
  bool get hidesChrome => !widget.embedded;

  late final TabController tab;
  final TextEditingController _queryCtrl = TextEditingController();

  List<SourceItem> sources = const [];
  String selectedSourceId = '';
  int activeIndex = 0;

  PageController? pageCtrl;
  final Map<String, GlobalKey> sourceKeys = {};

  @override
  void initState() {
    super.initState();
    _queryCtrl.text = ref.read(searchSessionProvider).query;
    tab = TabController(length: 4, vsync: this);
    tab.addListener(onTabChanged);
    ref.listenManual(pluginManagerProvider, (_, _) => refreshSources());
    ref.listenManual(searchSessionProvider, (prev, next) {
      if (next.query != _queryCtrl.text) {
        _queryCtrl.text = next.query;
      }
    });
    refreshSources();
  }

  @override
  void dispose() {
    tab.removeListener(onTabChanged);
    tab.dispose();
    pageCtrl?.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keyword = ref.watch(searchSessionProvider).query;
    final selected = selectedSource;

    final tabBar = TabBar(
      controller: tab,
      dividerColor: Colors.transparent,
      tabs: [
        Tab(text: tr('单曲')),
        Tab(text: tr('歌手')),
        Tab(text: tr('专辑')),
        Tab(text: tr('歌单')),
      ],
    );

    final Widget contentArea = pageCtrl != null
        ? PageView.builder(
            controller: pageCtrl,
            onPageChanged: onSourcePageChanged,
            itemCount: sources.length,
            itemBuilder: (context, i) => _buildSourceContent(sources[i]),
          )
        : TabBarView(
            controller: tab,
            children: [
              TrackTab(keyword: keyword, source: selected),
              CatalogTab(
                kind: CatalogKind.artist,
                keyword: keyword,
                source: selected,
              ),
              CatalogTab(
                kind: CatalogKind.album,
                keyword: keyword,
                source: selected,
              ),
              CatalogTab(
                kind: CatalogKind.playlist,
                keyword: keyword,
                source: selected,
              ),
            ],
          );

    if (widget.embedded) {
      // 横屏搜索面板：悬浮态 tab 行套气泡胶囊（与竖屏悬浮/收藏面板同款），
      // 固定态保持裸排贴玻璃带下
      final floating = ref.watch(
        settingsProvider.select(
          (s) => s.valueOrNull?.floatingSearchBar ?? false,
        ),
      );
      return Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        resizeToAvoidBottomInset: false,
        body: Padding(
          padding: EdgeInsets.only(top: GlassTopBar.height(context)),
          child: Column(
            children: [
              if (floating) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FloatingTabPill(controller: tab, child: tabBar),
                ),
                const SizedBox(height: 10),
                buildSourceBar(floating: true),
              ] else ...[
                tabBar,
                buildSourceBar(),
              ],
              Expanded(child: contentArea),
            ],
          ),
        ),
      );
    }

    final statusBar = MediaQuery.paddingOf(context).top;
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final wallpaperGap = ref.watch(wallpaperActiveProvider) ? 8.0 : 0.0;
    final chromeBottom = PreferredSizeProxy(
      height: tabBar.preferredSize.height + wallpaperGap + 40,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tabBar,
          SizedBox(height: wallpaperGap),
          buildSourceBar(),
        ],
      ),
    );
    final topInset = floating
        ? statusBar + 8 + 44 + 10 + 48 + 10 + 40
        : GlassTopBar.height(context, bottom: chromeBottom);

    return AppPageBackground(
      child: Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            SizedBox.expand(
              child: _withContentTopInset(contentArea, topInset + 6),
            ),
            if (floating)
              Positioned(
                top: statusBar + 8,
                left: 12,
                right: 12,
                child: FloatingSearchTopBar(
                  onBack: () => context.pop(),
                  field: FloatingGlassSearchField(
                    controller: _queryCtrl,
                    readOnly: true,
                    onTap: _goToSearchPage,
                    hint: keyword.isEmpty ? tr('搜索音乐、歌手、专辑、歌单') : null,
                  ),
                  action: PressableScale(
                    pressScale: 0.88,
                    child: XianyuIconButton(
                      icon: Icons.search,
                      tooltip: tr('返回搜索'),
                      color: scheme.primary,
                      onTap: _goToSearchPage,
                    ),
                  ),
                  tabPill: FloatingTabPill(controller: tab, child: tabBar),
                  bottomPill: buildSourceBar(floating: true),
                ),
              )
            else
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: GlassTopBar(
                  leading: const BackButton(),
                  title: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: searchBoxFill(context, ref),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    alignment: Alignment.centerLeft,
                    child: TextField(
                      controller: _queryCtrl,
                      readOnly: true,
                      onTap: _goToSearchPage,
                      style: const TextStyle(fontSize: 15),
                      textAlignVertical: TextAlignVertical.center,
                      decoration: InputDecoration(
                        hintText: keyword.isEmpty ? tr('搜索音乐、歌手、专辑、歌单') : null,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  actions: [
                    PressableScale(
                      pressScale: 0.88,
                      child: IconButton(
                        tooltip: tr('返回搜索'),
                        icon: const Icon(Icons.search),
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                        ),
                        onPressed: _goToSearchPage,
                      ),
                    ),
                  ],
                  bottom: chromeBottom,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _withContentTopInset(Widget contentArea, double inset) {
    return ContentTopInsetScope(inset: inset, child: contentArea);
  }

  Widget _buildSourceContent(SourceItem source) {
    final keyword = ref.watch(searchSessionProvider).query;
    switch (tab.index) {
      case 1:
        return CatalogTab(
          kind: CatalogKind.artist,
          keyword: keyword,
          source: source,
        );
      case 2:
        return CatalogTab(
          kind: CatalogKind.album,
          keyword: keyword,
          source: source,
        );
      case 3:
        return CatalogTab(
          kind: CatalogKind.playlist,
          keyword: keyword,
          source: source,
        );
      default:
        return TrackTab(keyword: keyword, source: source);
    }
  }

  void _goToSearchPage() {
    final q = ref.read(searchSessionProvider).query;
    context.push(q.isEmpty ? '/search' : '/search?q=${Uri.encodeComponent(q)}');
  }
}

// ==================== 公共组件 ====================

Widget emptyHint(
  String message,
  ColorScheme scheme, {
  required String source,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  return Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.search_off, size: 40, color: scheme.outline),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            message,
            style: TextStyle(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr('结果来自 {source}', {'source': source}),
          style: TextStyle(fontSize: 12, color: scheme.outline),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 12),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton.tonal(
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ),
        ],
      ],
    ),
  );
}

Widget letterLeading(String name, ColorScheme scheme) {
  return DecoratedBox(
    decoration: BoxDecoration(
      color: scheme.primaryContainer,
      shape: BoxShape.circle,
    ),
    child: Center(
      child: Text(
        name.isEmpty ? '?' : String.fromCharCode(name.runes.first),
        style: TextStyle(color: scheme.onPrimaryContainer),
      ),
    ),
  );
}

extension _SearchPageInput on _SearchPageState {
  void _onChanged(String keyword) {
    pageSetState(() {});

    final len = keyword.length;
    final delta = len - _lastQueryLength;
    _lastQueryLength = len;
    if (delta > 0) {
      _pendingCharCount += delta;
      _inputFlushTimer?.cancel();
      _inputFlushTimer = Timer(const Duration(milliseconds: 1500), () {
        final count = _pendingCharCount;
        _pendingCharCount = 0;
        if (count > 0) {
          ref.read(accountApiProvider).reportInputStats(count);
        }
      });
    }

    _suggestDebounce?.cancel();
    final q = keyword.trim();
    if (q.isEmpty) {
      if (_suggestQuery.isNotEmpty || _keywords.isNotEmpty) {
        pageSetState(() {
          _suggestQuery = '';
          _keywords = const [];
        });
      }
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 300), () {
      _runKeywordSuggest(q);
    });
  }

  Future<void> _runKeywordSuggest(String q) async {
    final lower = q.toLowerCase();
    final starts = <String>[];
    final contains = <String>[];
    void feed(String? raw) {
      final w = raw?.trim() ?? '';
      if (w.isEmpty || w == q) return;
      final wl = w.toLowerCase();
      if (starts.contains(w) || contains.contains(w)) return;
      if (wl.startsWith(lower)) {
        starts.add(w);
      } else if (wl.contains(lower)) {
        contains.add(w);
      }
    }

    for (final h in ref.read(searchHistoryProvider)) {
      feed(h);
    }
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      final json = await searchLibrarySongs(
        dbPath: dbPath,
        query: q,
        limit: BigInt.from(10),
      );
      final list = jsonMapList(jsonDecode(json)).map(Song.fromJson).toList();
      for (final s in list) {
        feed(s.title);
        feed(s.artist);
      }
    } catch (e) {
      AppLog.warn('search', '搜索建议查询失败: $e');
    }

    if (!mounted || _ctrl.text.trim() != q) return;
    pageSetState(() {
      _suggestQuery = q;
      _keywords = [...starts, ...contains].take(10).toList();
    });
  }

  void _submitSearch(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    if (_ctrl.text != q) _ctrl.text = q;
    ref.read(searchHistoryProvider.notifier).add(q);
    final sourceId = ref.read(searchSessionProvider).sourceId;
    ref.read(searchSessionProvider.notifier).startSearch(q, sourceId);
    final matches = GoRouter.of(
      context,
    ).routerDelegate.currentConfiguration.matches;
    final below = matches.length >= 2 ? matches[matches.length - 2] : null;
    if (below is RouteMatch && below.matchedLocation == '/search/result') {
      context.pop();
      return;
    }
    context.pushReplacement('/search/result');
  }

  void _clearInput() {
    if (_ctrl.text.isNotEmpty) _ctrl.clear();
    pageSetState(() {});
  }
}

// ==================== 在线搜索会话 ====================

class SearchSession {
  final String query;
  final String sourceId;
  const SearchSession({this.query = '', this.sourceId = ''});
}

final searchSessionProvider =
    NotifierProvider<SearchSessionNotifier, SearchSession>(
      SearchSessionNotifier.new,
    );

class SearchSessionNotifier extends Notifier<SearchSession> {
  @override
  SearchSession build() => const SearchSession();

  void startSearch(String query, String sourceId) =>
      state = SearchSession(query: query, sourceId: sourceId);

  void setSource(String id) =>
      state = SearchSession(query: state.query, sourceId: id);
}

// ==================== 横屏搜索容器 ====================

final landscapeSearchOpenProvider = StateProvider<bool>((ref) => false);

final landscapeSearchResultsProvider = StateProvider<bool>((ref) => false);

final landscapeSearchCtrlProvider = Provider<TextEditingController>((ref) {
  final ctrl = TextEditingController();
  ref.onDispose(ctrl.dispose);
  return ctrl;
});

final landscapeSearchFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode();
  ref.onDispose(node.dispose);
  return node;
});

void closeLandscapeSearch(WidgetRef ref) {
  ref.read(landscapeSearchOpenProvider.notifier).state = false;
  ref.read(landscapeSearchResultsProvider.notifier).state = false;
}

void submitLandscapeSearch(WidgetRef ref, String raw) {
  final q = raw.trim();
  if (q.isEmpty) return;
  FocusManager.instance.primaryFocus?.unfocus();
  ref.read(landscapeSearchCtrlProvider).text = q;
  ref.read(searchHistoryProvider.notifier).add(q);
  final sourceId = ref.read(searchSessionProvider).sourceId;
  ref.read(searchSessionProvider.notifier).startSearch(q, sourceId);
  ref.read(landscapeSearchResultsProvider.notifier).state = true;
}
