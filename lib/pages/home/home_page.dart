import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/core/settings.dart';
import '../../src/core/system_ui.dart';
import '../../src/home/most_played.dart';
import '../../src/home/recommend_sheets_preview_provider.dart';
import '../../src/navigation/shell.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/responsive/landscape.dart';
import '../../src/widgets/cover_carousel.dart';
import '../../src/ui/cover_image.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/ui/glass_settings.dart';
import '../../src/widgets/page_search_bar.dart';
import 'discover_section.dart';
import 'guess_like_section.dart';
import '../../src/i18n/i18n.dart';
import '../../src/ui/press_scale.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    return useLandscape(ref)
        ? _buildLandscape(context, ref)
        : _buildPortrait(context, ref);
  }

  List<Widget> _discoverBlocks(BuildContext context, WidgetRef ref) {
    final hasEnabledPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    if (!hasEnabledPlugin) return const [];
    return [
      const GuessLikeSection(),
      const SizedBox(height: 26),
      _SectionHeader(
        title: tr('发现'),
        action: _viewAllAction(context, ref, '/home/toplists'),
      ),
      const SizedBox(height: 12),
      const DiscoverSection(),
      const SizedBox(height: 26),
      _SectionHeader(
        title: tr('每日推荐'),
        action: _viewAllAction(context, ref, '/home/daily'),
      ),
      const SizedBox(height: 14),
      const DailyRecommendSection(),
      const SizedBox(height: 26),
      // 推荐歌单：无插件支持/无数据时整块隐藏（含标题，避免孤标题）
      if (ref.watch(
        recommendSheetsPreviewProvider.select((s) => s.hasData),
      )) ...[
        _SectionHeader(
          title: tr('推荐歌单'),
          action: _viewAllAction(context, ref, '/home/recommend-sheets'),
        ),
        const SizedBox(height: 14),
        const RecommendSheetsSection(),
        const SizedBox(height: 26),
      ],
    ];
  }

  Widget _buildPortrait(BuildContext context, WidgetRef ref) {
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final searchBar = PageSearchBarBottom(
      onTap: () => context.push('/search'),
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

    return Scaffold(
      body: Stack(
        children: [
          RepaintBoundary(
            child: ListView(
              padding: EdgeInsets.fromLTRB(18, topInset, 18, bottomReserve),
              children: [
                const SizedBox(height: 14),
                const CoverCarousel(),
                const SizedBox(height: 26),
                ..._discoverBlocks(context, ref),
                _SectionHeader(title: tr('听过最多')),
                const SizedBox(height: 14),
                const _MostPlayedList(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLandscape(BuildContext context, WidgetRef ref) {
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    // 悬浮 chrome 高 60 + 顶距 8；横屏 statusBar=0，尾距取 24 保证
    // 首个区块标题与搜索胶囊拉开可见间距（竖屏靠 statusBar 自然撑开）。
    // 固定态自垫带高+12：壳层不再垫 top，列表视口全高，内容从带下穿过
    // 被顶栏实时模糊（+12 与原壳垫时代的带下呼吸距一致，初屏位置不变）
    final topInset = floating
        ? MediaQuery.paddingOf(context).top + 60 + 24
        : GlassTopBar.height(context, topInset: 8) + 12;
    return Scaffold(
      body: Stack(
        children: [
          // 滚动重绘隔离与竖屏同口径：RepaintBoundary 包列表，滚动中
          // 液态玻璃 backdrop 抓帧/邻层不连坐重绘
          RepaintBoundary(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                topInset,
                18,
                ref.watch(navBarInsetProvider) + 24,
              ),
              children: [
                const SizedBox(height: 10),
                // 横屏不放封面轮播：横屏视口矮，240 高卡片占屏过半（有意省略）
                ..._discoverBlocks(context, ref),
                _SectionHeader(title: tr('听过最多')),
                const SizedBox(height: 14),
                const _MostPlayedList(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.action});

  final String title;

  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
        ),
        ?action,
      ],
    );
  }
}

Widget _viewAllAction(BuildContext context, WidgetRef ref, String route) {
  final scheme = Theme.of(context).colorScheme;
  return PressableScale(
    pressScale: 0.92,
    child: InkWell(
      onTap: () => openDiscoverEntry(context, ref, route),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            Text(
              tr('查看全部'),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            Icon(Icons.chevron_right, size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    ),
  );
}

class _MostPlayedList extends ConsumerWidget {
  const _MostPlayedList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final most = ref.watch(mostPlayedProvider);
    // 同一行卡在竖屏首页与横屏发现页复用，槽位随方向不同。
    final themeSlot = useLandscape(ref) ? 'ls-home.most' : 'home.song';
    return most.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (entries) {
        if (entries.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                tr('暂无播放记录'),
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, cons) {
            // 横屏与日推一致按卡宽自适应 2~3 列塞满；竖屏单列
            final columns = useLandscape(ref)
                ? (cons.maxWidth / 200).floor().clamp(1, 3).toInt()
                : 1;
            if (columns <= 1) {
              return Column(
                children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    _MostPlayedRow(entry: entries[i], themeSlot: themeSlot),
                    if (i != entries.length - 1) const SizedBox(height: 8),
                  ],
                ],
              );
            }
            final per = (entries.length / columns).ceil();
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        for (
                          var i = c * per;
                          i < (c + 1) * per && i < entries.length;
                          i++
                        )
                          Padding(
                            padding: EdgeInsets.only(
                              bottom: i == entries.length - 1 ? 0 : 8,
                            ),
                            child: _MostPlayedRow(
                              entry: entries[i],
                              themeSlot: themeSlot,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

class _MostPlayedRow extends ConsumerWidget {
  const _MostPlayedRow({required this.entry, required this.themeSlot});

  final MostPlayedEntry entry;
  final String themeSlot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final song = entry.song;
    final item = entry.toQueueItem();
    final title = item?.title ?? '';
    final artist = item?.artist ?? '';
    final path = song?.path ?? item?.path ?? '';
    BuildContext? coverCtx;
    return PressableScale(
      child: frostedCardSurface(
        context: context,
        ref: ref,
        radius: 13,
        themeSlot: themeSlot,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            onTap: () async {
              // 封面飞向 mini 条；飞行不可用（mini 条未挂载）时不阻塞播放。
              // 飞行 await 后页面可能已被卸载，这里提前抓容器，
              // 播放动作不再依赖可能失效的 WidgetRef
              final container = ProviderScope.containerOf(
                context,
                listen: false,
              );
              await launchFlyCover(
                context,
                coverContext: coverCtx,
                coverSize: 42,
                songPath: path,
                networkUrl: item?.coverUrl,
                radius: 10,
              );
              if (song != null) {
                container.read(playerProvider.notifier).playQueue([
                  song.toQueueItem(),
                ], startIndex: 0);
              } else if (item != null) {
                container.read(playerProvider.notifier).playQueue([
                  item,
                ], startIndex: 0);
              }
            },
            borderRadius: BorderRadius.circular(13),
            child: Container(
              height: 62,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Builder(
                    builder: (c) {
                      coverCtx = c;
                      return CoverImage(
                        songPath: path,
                        networkUrl: item?.coverUrl,
                        width: 42,
                        height: 42,
                        radius: 10,
                        icon: Icons.music_note,
                      );
                    },
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          artist,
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
                  const SizedBox(width: 8),
                  Text(
                    tr('{n} 次', {'n': entry.playCount}),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      color: Color(0x24EC4141),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow,
                      size: 20,
                      color: Color(0xFFEC4141),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
