import 'dart:async';

import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/widgets/squircle.dart';
import 'package:go_router/go_router.dart';

import '../../src/auth/auth_provider.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/core/settings.dart';
import '../../src/core/system_ui.dart';
import '../../src/theme/theme_icon.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/library/library_provider.dart';
import '../../src/navigation/shell.dart';
import '../../src/plugin/plugin_provider.dart';
import '../playlist/playlist_import_page.dart' show openPlaylistImport;
import '../../src/playlist/playlist_delete.dart';
import '../../src/playlist/playlist_provider.dart';
import '../../src/playlist/playlist_store.dart';
import '../../src/recent/recent_provider.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/widgets/drag_handle.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/online_cover.dart';
import '../../src/widgets/page_search_bar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/widgets/user_avatar.dart';
import '../home/discover_section.dart' show StatsSummaryCard;
import '../home/online_detail_page.dart';
import '../search/search_page.dart' show searchSessionProvider;
import '../../src/responsive/landscape.dart';
import '../../src/i18n/i18n.dart';
part 'mine_page.cards.dart';
part 'mine_page.playlists.dart';

class MinePage extends ConsumerWidget {
  const MinePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final searchBar = PageSearchBarBottom(
      onTap: () {
        ref.read(searchSessionProvider.notifier).setSource('local');
        context.push('/search');
      },
      onRecognize: () => context.push('/recognize'),
    );
    final statusBar = MediaQuery.paddingOf(context).top;
    final topInset = floating
        ? statusBar + 8 + 44 + 14
        : GlassTopBar.height(context, bottom: searchBar);
    // 三键导航下悬浮底栏整条抬升：页面底部预留补差，避免列表尾项钻进底栏
    final barFloating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingNavBar ?? true),
    );
    final bottomReserve =
        ref.watch(navBarInsetProvider) +
        24 +
        (barFloating
            ? chromeBottomSinkExtra(MediaQuery.paddingOf(context).bottom)
            : 0.0);
    final portrait = Scaffold(
      resizeToAvoidBottomInset: false,
      body: RepaintBoundary(
        child: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(16, topInset, 16, bottomReserve),
              children: [
                const SizedBox(height: 18),
                const _AccountArea(),
                const SizedBox(height: 22),
                if (ref.watch(authProvider.select((a) => a.isLoggedIn))) ...[
                  const StatsSummaryCard(),
                  const SizedBox(height: 22),
                ],
                const _QuickEntries(),
                const SizedBox(height: 24),
                const _MyPlaylistsSection(),
                // 收藏歌单已收纳进「我的收藏」页，本页只保留自建歌单；
                // 收藏专辑仍在此展示
                _FavoriteCollectionsSection(kind: 'album', title: tr('收藏专辑')),
              ],
            ),
          ],
        ),
      ),
    );

    return LandscapeGate(
      portrait: portrait,
      landscape: _buildLandscapeProfile(context, ref),
    );
  }

  Widget _buildLandscapeProfile(BuildContext context, WidgetRef ref) {
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    // 固定态自垫带高+12：壳层不再垫 top，列表视口全高，内容从带下穿过
    // 被顶栏实时模糊（+12 与原壳垫时代的带下呼吸距一致，初屏位置不变）
    final topInset = floating
        ? MediaQuery.paddingOf(context).top + 60 + 12
        : GlassTopBar.height(context, topInset: 8) + 12;
    final loggedIn = ref.watch(authProvider.select((a) => a.isLoggedIn));
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(24, topInset, 24, 24),
            children: [
              const SizedBox(height: 18),
              const _AccountArea(),
              if (loggedIn) ...[
                const SizedBox(height: 16),
                const StatsSummaryCard(),
              ],
              const SizedBox(height: 16),
              const _StatsRow(),
              const SizedBox(height: 24),
              const _QuickCards(),
              const SizedBox(height: 12),
            ],
          ),
        ],
      ),
    );
  }
}
