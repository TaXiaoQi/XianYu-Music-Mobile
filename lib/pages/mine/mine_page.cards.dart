part of 'mine_page.dart';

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
      shape: const SquircleBorder(radius: 16),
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
        shape: const SquircleBorder(radius: 14),
        child: InkWell(
          onTap: () => open(c),
          customBorder: const SquircleBorder(radius: 14),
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
                  decoration: const ShapeDecoration(
                    color: Color(0xFFEC4141),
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
      shape: const SquircleBorder(radius: 16),
      child: InkWell(
        onTap: () {
          if (isLandscape) {
            ref.read(landscapeAccountOpenProvider.notifier).state = true;
          } else {
            context.push('/account');
          }
        },
        customBorder: const SquircleBorder(radius: 16),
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
        customBorder: const SquircleBorder(radius: 14),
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
      shape: const SquircleBorder(radius: 16),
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
