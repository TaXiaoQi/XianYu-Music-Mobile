import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/core/json_safe.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_catalog.dart';
import '../../src/plugin/plugin_host_fallback.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/plugin/plugin_search.dart';
import '../../src/plugin/sheet_cache.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/drag_handle.dart';
import '../../src/widgets/online_cover.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/song_actions_sheet.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/widgets/song_list_scroll_fabs.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/stagger_in.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/plugin/plugin_native_service.dart';
part 'online_detail_page.ext1.dart';
part 'online_detail_page.ext2.dart';

enum OnlineDetailType { artist, album, playlist, toplist }

class OnlineDetailArgs {
  final OnlineDetailType type;
  final String pluginId;
  final String title;
  final String subtitle;
  final String? coverUrl;
  final Map<String, dynamic> raw;

  const OnlineDetailArgs({
    required this.type,
    required this.pluginId,
    required this.title,
    this.subtitle = '',
    this.coverUrl,
    required this.raw,
  });
}

class OnlineDetailPage extends ConsumerStatefulWidget {
  const OnlineDetailPage({
    super.key,
    required this.args,
    this.paneEmbedded = false,
  });

  final OnlineDetailArgs args;

  /// 横屏二级详情面板内嵌：外层 _LandscapeDetailPane 的 FlatTopBar 已承载
  /// 返回与标题，本页去掉 GlassTopBar、内容铺满
  final bool paneEmbedded;

  @override
  ConsumerState<OnlineDetailPage> createState() => _OnlineDetailPageState();
}

class _OnlineDetailPageState extends ConsumerState<OnlineDetailPage>
    with HidesShellChrome, SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  List<PluginSearchResult> _songs = const [];

  List<MfAlbumItem> _albums = const [];

  String _intro = '';

  bool _loading = true;

  bool _loadingMore = false;

  bool _isEnd = false;

  bool _introLoaded = false;

  int _page = 1;

  PluginCatalogService? _catalog;

  PluginSearchService? _searchService;

  PluginSource? _source;

  String? _lxSource;

  bool _sourceMissing = false;

  String _cacheKey = '';

  late final TabController? _tab;

  int _activeTab = 0;

  final ScrollController _songScroll = ScrollController();

  int _coverFetchVersion = 0;

  late final StaggerWindow _stagger = StaggerWindow(
    onClosed: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    final isArtist = widget.args.type == OnlineDetailType.artist;
    if (isArtist) {
      final tab = TabController(length: 3, vsync: this);
      tab.addListener(() {
        if (!tab.indexIsChanging) {
          setState(() => _activeTab = tab.index);
          if (_activeTab == 2 && !_introLoaded) _loadIntro();
          if (_activeTab == 1 && _albums.isEmpty) _loadAlbums();
        }
      });
      _tab = tab;
    } else {
      _tab = null;
    }
    Future.microtask(_init);
  }

  @override
  void dispose() {
    _stagger.dispose();
    _tab?.dispose();
    _songScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final a = widget.args;
    final isArtist = a.type == OnlineDetailType.artist;
    final artistTab = isArtist && _tab != null
        ? TabBar(
            controller: _tab,
            labelColor: scheme.primary,
            unselectedLabelColor: scheme.onSurfaceVariant,
            indicatorColor: scheme.primary,
            indicatorSize: TabBarIndicatorSize.label,
            dividerColor: Colors.transparent,
            tabs: [
              Tab(text: tr('歌曲')),
              Tab(text: tr('专辑')),
              Tab(text: tr('简介')),
            ],
          )
        : null;

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: widget.paneEmbedded ? 0 : GlassTopBar.height(context),
            ),
            child: Column(
              children: [
                _Header(
                  title: a.title,
                  subtitle: a.subtitle.isNotEmpty
                      ? a.subtitle
                      : (isArtist
                            ? tr('歌手')
                            : switch (a.type) {
                                OnlineDetailType.album => tr('专辑'),
                                OnlineDetailType.toplist => tr('榜单'),
                                _ => tr('歌单'),
                              }),
                  coverUrl: a.coverUrl,
                  circular: isArtist,
                  songCount: _songs.length,
                  onPlayAll: _songs.isNotEmpty ? _playAll : null,
                  favoriteLabel: switch (a.type) {
                    OnlineDetailType.album => tr('收藏整张专辑'),
                    _ => tr('收藏整张歌单'),
                  },
                  isFavorite: ref
                      .watch(favoritesProvider)
                      .isCollectionFavorite(
                        '${a.type.name}:${a.pluginId}:${a.title}',
                      ),
                  onToggleFavorite:
                      isArtist || a.type == OnlineDetailType.toplist
                      ? null
                      : () => _toggleCollectionFavorite(),
                ),
                if (artistTab != null) ...[
                  const SizedBox(height: 2),
                  artistTab,
                ],
                Expanded(
                  child: isArtist && _tab != null
                      ? TabBarView(
                          controller: _tab,
                          children: [
                            _buildSongList(),
                            _buildAlbumList(scheme),
                            _buildIntro(scheme),
                          ],
                        )
                      : _buildSongList(),
                ),
              ],
            ),
          ),
          if (!widget.paneEmbedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => context.pop(),
                ),
                title: Text(
                  a.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.coverUrl,
    required this.circular,
    required this.songCount,
    required this.onPlayAll,
    required this.favoriteLabel,
    required this.isFavorite,
    required this.onToggleFavorite,
  });

  final String title;
  final String subtitle;
  final String? coverUrl;
  final bool circular;
  final int songCount;
  final VoidCallback? onPlayAll;
  final String favoriteLabel;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          OnlineCover(url: coverUrl, size: 76, radius: circular ? 38 : 12),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  songCount > 0
                      ? tr('{sub} · {n} 首', {'sub': subtitle, 'n': songCount})
                      : subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: onPlayAll,
                      icon: const Icon(Icons.play_arrow, size: 18),
                      label: Text(
                        tr('播放全部'),
                        style: const TextStyle(fontSize: 13),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        minimumSize: const Size(0, 34),
                      ),
                    ),
                    if (onToggleFavorite != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: favoriteLabel,
                        child: IconButton.filledTonal(
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite ? Icons.favorite : Icons.favorite_border,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(38, 34),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
