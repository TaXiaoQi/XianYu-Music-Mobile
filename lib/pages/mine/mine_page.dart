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
    final bottomReserve = ref.watch(navBarInsetProvider) +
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
              padding: EdgeInsets.fromLTRB(
                16,
                topInset,
                16,
                bottomReserve,
              ),
              children: [
                SizedBox(height: 18),
                _AccountArea(),
                SizedBox(height: 22),
                if (ref.watch(authProvider.select((a) => a.isLoggedIn))) ...[
                  StatsSummaryCard(),
                  SizedBox(height: 22),
                ],
                _QuickEntries(),
                SizedBox(height: 24),
                _MyPlaylistsSection(),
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
              if (loggedIn) ...[const SizedBox(height: 16), StatsSummaryCard()],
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

class _StatsRow extends ConsumerWidget {
  const _StatsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final favCount = ref.watch(
      favoritesProvider.select((s) => s.entries.length),
    );
    final recentCount = ref.watch(
      recentProvider.select((s) => s.entries.length),
    );
    final playlistCount = ref.watch(playlistManagerProvider).playlists.length;
    final card = Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: SquircleBorder(radius: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            _statItem(scheme, '$favCount', tr('收藏')),
            _statItem(scheme, '$playlistCount', tr('歌单')),
            _statItem(scheme, '$recentCount', tr('历史')),
          ],
        ),
      ),
    );
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: card,
      themeSlot: useLandscape(ref) ? 'ls-mine.count' : null,
    );
  }
}

Widget _statItem(ColorScheme scheme, String value, String label) {
  return Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.bold,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w300,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

class _QuickCards extends ConsumerWidget {
  const _QuickCards();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    final hasCloud = ref.watch(
      boundCloudProvidersProvider.select(
        (a) => a.valueOrNull?.isNotEmpty ?? false,
      ),
    );
    final cards = [
      (tr('我的收藏'), tr('喜欢的音乐、歌单与专辑'), Icons.favorite_outline, 'lib-fav'),
      (tr('最近播放'), tr('最近听过的歌曲'), Icons.history_outlined, 'lib-recent'),
      (tr('本地音乐'), tr('管理本地曲库'), Icons.library_music_outlined, '/library'),
      if (hasPlugin)
        (tr('歌曲下载'), tr('管理下载任务'), Icons.download_outlined, '/download'),
      if (hasCloud)
        (tr('网盘'), tr('浏览网盘音频'), Icons.cloud_outlined, '/cloud-disk'),
    ];

    void open((String, String, IconData, String) c) {
      switch (c.$4) {
        case 'lib-fav':
          ref.read(landscapeLibraryProvider.notifier).state = 2;
        case 'lib-recent':
          ref.read(landscapeLibraryProvider.notifier).state = 3;
        case '/library':
          ref.read(landscapeLibraryProvider.notifier).state = 0;
        case '/cloud-disk':
          // 横屏切到侧边栏音乐库的网盘入口（1=网盘音乐）；竖屏走路由
          if (useLandscape(ref)) {
            ref.read(landscapeLibraryProvider.notifier).state = 1;
          } else {
            context.push(c.$4);
          }
        case '/download':
          ref.read(landscapeDownloadOpenProvider.notifier).state = true;
        default:
          context.push(c.$4);
      }
    }

    Widget card((String, String, IconData, String) c) {
      final tile = Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: SquircleBorder(radius: 14),
        child: InkWell(
          onTap: () => open(c),
          customBorder: SquircleBorder(radius: 14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: 14,
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: ShapeDecoration(
                    color: const Color(0xFFEC4141),
                    shape: SquircleBorder(radius: 12),
                  ),
                  child: Icon(c.$3, color: Colors.white, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return PressableScale(child: tile);
    }

    return Row(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          Expanded(child: SizedBox(height: 88, child: card(cards[i]))),
          if (i != cards.length - 1) const SizedBox(width: 12),
        ],
      ],
    );
  }
}

class _AccountArea extends ConsumerWidget {
  const _AccountArea();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isLandscape = useLandscape(ref);
    final auth = ref.watch(authProvider);
    final user = auth.user;
    final loggedIn = auth.isLoggedIn && user != null;

    if (!loggedIn) {
      return Column(
        children: [
          const SizedBox(height: 6),
          PressableScale(
            child: Material(
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                onTap: () {
                  // 横屏：开右侧账号面板；竖屏走路由
                  if (isLandscape) {
                    ref.read(landscapeAccountOpenProvider.notifier).state =
                        true;
                  } else {
                    context.push('/account');
                  }
                },
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEC4141), Color(0xFFFF6B6B)],
                    ),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFEC4141).withValues(alpha: 0.35),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('登录弦予音乐账号'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            tr('登录后同步你的歌单与设置'),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      );
    }

    final accountCard = Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: SquircleBorder(radius: 16),
      child: InkWell(
        onTap: () {
          if (isLandscape) {
            ref.read(landscapeAccountOpenProvider.notifier).state = true;
          } else {
            context.push('/account');
          }
        },
        customBorder: SquircleBorder(radius: 16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                ),
                clipBehavior: Clip.antiAlias,
                child: user.avatar != null && user.avatar!.isNotEmpty
                    ? UserAvatarImage(
                        avatar: user.avatar,
                        fallback: _fallback(scheme, user.nickname),
                        size: 56,
                      )
                    : _fallback(scheme, user.nickname),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.nickname.isEmpty ? tr('未命名用户') : user.nickname,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tr('管理账号与安全'),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => context.push('/scan'),
                icon: Icon(Icons.qr_code_scanner, color: scheme.outline),
                tooltip: tr('扫码'),
                splashRadius: 20,
              ),
            ],
          ),
        ),
      ),
    );
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: PressableScale(child: accountCard),
      themeSlot: 'mine.user',
    );
  }

  Widget _fallback(ColorScheme scheme, String nickname) {
    final char = nickname.isEmpty
        ? '?'
        : String.fromCharCode(nickname.runes.first);
    return Center(
      child: Text(
        char,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.bold,
          color: scheme.onPrimary,
        ),
      ),
    );
  }
}

class _QuickEntries extends ConsumerWidget {
  const _QuickEntries();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final favCount = ref.watch(
      favoritesProvider.select((s) => s.entries.length),
    );
    final recentCount = ref.watch(
      recentProvider.select((s) => s.entries.length),
    );
    final localCount = ref.watch(libraryProvider.select((s) => s.songs.length));
    // 「我的」四宫格末位：原下载入口改为网盘入口（下载管理收进本地页
    // 顶栏切换）；已绑定网盘才展示
    final cloudCount = ref.watch(
      boundCloudProvidersProvider.select((a) => a.valueOrNull?.length ?? 0),
    );

    Widget entry({
      required IconData icon,
      required String label,
      required String count,
      required VoidCallback onTap,
      String? themeSlot,
    }) {
      final tile = InkWell(
        onTap: onTap,
        customBorder: SquircleBorder(radius: 14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: themeSlotIcon(
                  ref,
                  themeSlot,
                  fallback: icon,
                  color: scheme.primary,
                  size: 24,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                count,
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      );
      return Expanded(child: PressableScale(child: tile));
    }

    final entriesCard = Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: SquircleBorder(radius: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            entry(
              icon: Icons.favorite_rounded,
              themeSlot: 'mine.grid_favorite',
              label: tr('喜欢'),
              count: '$favCount',
              onTap: () => context.push('/favorites'),
            ),
            entry(
              icon: Icons.history_rounded,
              themeSlot: 'mine.grid_recent',
              label: tr('最近'),
              count: '$recentCount',
              onTap: () => context.push('/recent'),
            ),
            entry(
              icon: Icons.library_music_rounded,
              themeSlot: 'mine.grid_local',
              label: tr('本地'),
              count: '$localCount',
              onTap: () => context.push('/library?tab=0'),
            ),
            if (cloudCount > 0)
              entry(
                icon: Icons.cloud_outlined,
                themeSlot: 'mine.grid_cloud',
                label: tr('网盘'),
                count: '$cloudCount',
                onTap: () => context.push('/cloud-disk'),
              ),
          ],
        ),
      ),
    );
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: entriesCard,
      themeSlot: 'mine.grid',
    );
  }
}

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count, this.action});

  final String title;
  final int count;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          const Spacer(),
          ?action,
        ],
      ),
    );
  }
}

class _ReorderCard extends ConsumerWidget {
  const _ReorderCard({
    required this.itemCount,
    required this.onReorder,
    required this.itemKey,
    required this.itemBuilder,
  });

  final int itemCount;
  final ReorderCallback onReorder;

  final Key Function(int index) itemKey;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final reorderCard = Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: SquircleBorder(radius: 16),
      child: ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        itemCount: itemCount,
        onReorderItem: onReorder,
        proxyDecorator: (child, index, animation) =>
            Material(type: MaterialType.transparency, child: child),
        itemBuilder: (ctx, i) {
          final row = itemBuilder(ctx, i);
          final isLast = i == itemCount - 1;
          return RepaintBoundary(
            key: itemKey(i),
            child: Column(
              children: [
                row,
                if (!isLast)
                  Divider(
                    height: 1,
                    indent: 100,
                    endIndent: 12,
                    thickness: 0.5,
                    color: scheme.onSurface.withValues(alpha: 0.06),
                  ),
              ],
            ),
          );
        },
      ),
    );
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: reorderCard,
      themeSlot: 'mine.sheet',
    );
  }
}

class _MyPlaylistsSection extends ConsumerWidget {
  const _MyPlaylistsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playlistManagerProvider);
    final manager = ref.read(playlistManagerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final playlists = state.playlists;

    void onReorder(int oldIndex, int newIndex) {
      if (newIndex < 0 ||
          newIndex >= playlists.length ||
          newIndex == oldIndex) {
        return;
      }
      final ids = playlists.map((p) => p.id).toList();
      final moved = ids.removeAt(oldIndex);
      ids.insert(newIndex.clamp(0, ids.length), moved);
      manager.reorder(ids);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: tr('自建歌单'),
          count: playlists.length,
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _pillButton(
                context,
                ref,
                scheme,
                Icons.add,
                '新建',
                () => _promptCreate(context, manager),
              ),
              const SizedBox(width: 8),
              _pillButton(
                context,
                ref,
                scheme,
                Icons.file_download_outlined,
                '导入',
                () => openPlaylistImport(context),
                themeSlot: 'entry.import',
              ),
            ],
          ),
        ),
        // 空歌单不渲染玻璃卡：0 项时 _ReorderCard 仍会画一块空白
        // 卡片表面（毛玻璃下读作白边）；标题行的新建/导入入口保留
        if (playlists.isNotEmpty)
          _ReorderCard(
            itemCount: playlists.length,
            onReorder: onReorder,
            itemKey: (i) => ValueKey(playlists[i].id),
            itemBuilder: (ctx, i) => _PlaylistRow(
              playlist: playlists[i],
              index: i,
              dragEnabled: true,
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _pillButton(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
    IconData icon,
    String label,
    VoidCallback onTap, {
    String? themeSlot,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: themeSlotIcon(ref, themeSlot, fallback: icon, size: 15),
      label: Text(tr(label), style: TextStyle(fontSize: 13)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
        minimumSize: const Size(0, 32),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    );
  }

  Future<void> _promptCreate(
    BuildContext context,
    PlaylistManager manager,
  ) async {
    final name = await _promptPlaylistName(context, tr('新建歌单'));
    if (name == null || name.trim().isEmpty) return;
    await manager.create(name.trim());
    if (!context.mounted) return;
    showXianYuToast(context, tr('已创建歌单「{name}」', {'name': name.trim()}));
  }
}

Future<String?> _promptPlaylistName(BuildContext context, String title) {
  final controller = TextEditingController();
  return showPredictiveDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        // 撑到标准弹窗宽（与 Dialog 系弹窗一致，防内容短时收缩）
        constraints: const BoxConstraints(minWidth: double.infinity),
        child: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(hintText: tr('歌单名称')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('取消'))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: Text(tr('确定')),
        ),
      ],
    ),
  );
}

class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.index,
    this.dragEnabled = true,
  });

  final ImportedPlaylist playlist;
  final int index;
  final bool dragEnabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final first = playlist.songs.firstOrNull;

    final row = InkWell(
      onTap: () => context.push('/playlist/${playlist.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            first == null
                ? Container(
                    width: 56,
                    height: 56,
                    decoration: ShapeDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      shape: SquircleBorder(radius: 12),
                    ),
                    child: Icon(
                      Icons.queue_music,
                      color: scheme.primary,
                      size: 24,
                    ),
                  )
                : CoverImage(
                    songPath: first.path,
                    networkUrl: first.coverUrl,
                    thumbPath: first.coverThumbPath,
                    width: 56,
                    height: 56,
                    radius: 12,
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('共{n}首歌', {'n': playlist.songs.length}),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.more_vert, size: 20, color: scheme.outline),
              tooltip: tr('歌单操作'),
              onPressed: () => _sheetActions(context, ref),
            ),
          ],
        ),
      ),
    );
    return dragEnabled
        ? ReorderableRowDragStart(index: index, child: row)
        : row;
  }

  void _sheetActions(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final manager = ref.read(playlistManagerProvider.notifier);

    showSheetDialog<void>(
      context,
      (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Icons.edit_outlined,
                  color: scheme.primary,
                  size: 22,
                ),
                title: Text(tr('重命名歌单')),
                onTap: () async {
                  Navigator.pop(ctx);
                  final name = await _promptPlaylistName(context, tr('重命名歌单'));
                  if (name == null || name.trim().isEmpty) return;
                  await manager.rename(playlist.id, name.trim());
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: const Color(0xFFEC4141),
                  size: 22,
                ),
                title: Text(tr('删除歌单')),
                onTap: () {
                  Navigator.pop(ctx);
                  confirmRemovePlaylist(context, ref, playlist);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FavoriteCollectionsSection extends ConsumerWidget {
  const _FavoriteCollectionsSection({required this.kind, required this.title});

  final String kind;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fav = ref.watch(favoritesProvider);
    final items = fav.collections.where((c) => c.kind == kind).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final manager = ref.read(favoritesProvider.notifier);

    void onReorder(int oldIndex, int newIndex) {
      if (newIndex < 0 || newIndex >= items.length || newIndex == oldIndex) {
        return;
      }
      final moved = items[oldIndex];
      final next = List.of(items)..removeAt(oldIndex);
      next.insert(newIndex.clamp(0, next.length), moved);
      manager.reorderCollections(next.map((c) => c.key).toList());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(title: title, count: items.length),
        _ReorderCard(
          itemCount: items.length,
          onReorder: onReorder,
          itemKey: (i) => ValueKey(items[i].key),
          itemBuilder: (ctx, i) =>
              _CollectionRow(collection: items[i], index: i),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _CollectionRow extends ConsumerWidget {
  const _CollectionRow({required this.collection, required this.index});

  final FavoriteCollection collection;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final type = collection.kind == 'album'
        ? OnlineDetailType.album
        : OnlineDetailType.playlist;

    final row = InkWell(
      onTap: () => context.push(
        '/online-detail',
        extra: OnlineDetailArgs(
          type: type,
          pluginId: collection.pluginId,
          title: collection.title,
          subtitle: collection.subtitle,
          coverUrl: collection.coverUrl,
          raw: collection.raw,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Row(
          children: [
            DragHandle(index: index),
            OnlineCover(url: collection.coverUrl, size: 56, radius: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    collection.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (collection.subtitle.isNotEmpty) collection.subtitle,
                      _pluginName(ref, collection.pluginId),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.favorite,
                size: 20,
                color: Color(0xFFEC4141),
              ),
              tooltip: tr('取消收藏'),
              onPressed: () => ref
                  .read(favoritesProvider.notifier)
                  .toggleCollection(
                    kind: collection.kind,
                    pluginId: collection.pluginId,
                    title: collection.title,
                    subtitle: collection.subtitle,
                    coverUrl: collection.coverUrl,
                    raw: collection.raw,
                  ),
            ),
          ],
        ),
      ),
    );
    // 行主体可点；拖拽仅由行内 DragHandle 发起，缩放不影响其手势
    return PressableScale(child: row);
  }

  String _pluginName(WidgetRef ref, String id) {
    final source = ref
        .read(pluginManagerProvider)
        .sources
        .where((s) => s.id == id)
        .firstOrNull;
    return source?.name ?? '';
  }
}
