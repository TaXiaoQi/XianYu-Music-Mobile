import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/auth/account_api.dart';
import '../../src/home/home_providers.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/auth/server_models.dart';
import 'leaderboard_prefetch.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/widgets/stagger_in.dart';
import '../../src/widgets/user_avatar.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';

class LeaderboardPage extends ConsumerStatefulWidget {
  const LeaderboardPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<LeaderboardPage> createState() => _LeaderboardPageState();
}

class _LeaderboardPageState extends ConsumerState<LeaderboardPage>
    with SingleTickerProviderStateMixin, HidesShellChrome, HideMiniBar {
  @override
  bool get hidesChrome => !widget.embedded;

  static List<({String value, String label})> get _periods => [
    (value: 'daily', label: tr('日榜')),
    (value: 'weekly', label: tr('周榜')),
    (value: 'total', label: tr('总榜')),
  ];

  late final TabController _tab = TabController(length: 3, vsync: this);

  @override
  void initState() {
    super.initState();
    _tab.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  int get _periodIndex =>
      (_tab.animation?.value ?? _tab.index.toDouble()).round().clamp(0, 2);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final portraitFloating =
        !widget.embedded &&
        MediaQuery.of(context).orientation != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          _floatHost(
            portraitFloating,
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: AnimatedBuilder(
                    animation: _tab.animation ?? _tab,
                    builder: (context, _) {
                      final idx = _periodIndex;
                      final label = switch (idx) {
                        0 => tr('单日听歌时长排行'),
                        1 => tr('本周听歌时长排行'),
                        _ => tr('累计听歌时长排行'),
                      };
                      return Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: appCardFill(context, ref),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (i, p) in _periods.indexed)
                                  _PeriodTab(
                                    label: p.label,
                                    active: idx == i,
                                    onTap: () => _tab.animateTo(i),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tab,
                    children: [
                      for (final (i, p) in _periods.indexed)
                        _PeriodBoard(
                          key: ValueKey(p.value),
                          period: p.value,
                          tab: _tab,
                          tabIndex: i,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!widget.embedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('听歌排行榜')),
              ),
            ),
        ],
      ),
    );
  }

  Widget _floatHost(bool floating, Widget child) {
    if (floating) {
      return Positioned.fill(
        child: RepaintBoundary(
          child: Padding(
            padding: EdgeInsets.only(top: GlassTopBar.height(context) + 6),
            child: child,
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(
        top: widget.embedded ? 0 : GlassTopBar.height(context),
      ),
      child: child,
    );
  }
}

class _PeriodBoard extends ConsumerStatefulWidget {
  const _PeriodBoard({
    super.key,
    required this.period,
    required this.tab,
    required this.tabIndex,
  });
  final String period;
  final TabController tab;
  final int tabIndex;

  @override
  ConsumerState<_PeriodBoard> createState() => _PeriodBoardState();
}

class _PeriodBoardState extends ConsumerState<_PeriodBoard> {
  List<LeaderboardEntry> _entries = [];
  bool _loading = true;
  bool _error = false;
  bool _firstDisplay = true;
  // 滑页未落位前不挂载列表：错峰动画跟 TabBarView 滑动同步跑会互相叠帧，
  // 骨架先顶上，落位后再开窗错峰入场（与歌曲列表「转场落定才加载」同节奏）。
  // tab.animation 值精确等于本 tab 序号即落位（animateTo 收尾值精确落点，
  // 拖拽中途为连续小数不会误判）
  bool _tabReady = false;
  int _requestId = 0;
  late final StaggerWindow _stagger = StaggerWindow(
    onClosed: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _initTabGate();
    _load();
  }

  @override
  void dispose() {
    widget.tab.animation?.removeListener(_checkTabReady);
    _stagger.dispose();
    super.dispose();
  }

  void _initTabGate() {
    final anim = widget.tab.animation;
    if (anim == null) {
      _tabReady = true;
      return;
    }
    anim.addListener(_checkTabReady);
    if (anim.value == widget.tabIndex.toDouble()) {
      _tabReady = true;
      _armStaggerForFirstDisplay();
    }
  }

  void _checkTabReady() {
    if (_tabReady || !mounted) return;
    if (widget.tab.animation!.value != widget.tabIndex.toDouble()) return;
    _tabReady = true;
    _armStaggerForFirstDisplay();
    setState(() {});
  }

  // 每个榜单的首次展示都播错峰入场（切日/周/总榜都算）：开窗必须在
  // 缓存内容上屏的 build 之前，否则行首帧就是裸内容、错过包装。
  // 缓存命中只是省掉骨架屏，行仍从透明错峰浮入
  void _armStaggerForFirstDisplay() {
    if (!_firstDisplay) return;
    _firstDisplay = false;
    _stagger.start();
  }

  Future<void> _load() async {
    final requestId = ++_requestId;
    // 同榜重试/刷新已有内容时：不退回骨架屏、不重播进场动画，
    // 否则会先闪一屏灰色占位卡。骨架只留给“什么都没有”的加载。
    final hadEntries = _entries.isNotEmpty;
    // 预热命中：先用缓存内容顶上，转场那几百毫秒里就不是一屏空骨架了
    final cached = hadEntries
        ? null
        : readCachedLeaderboard(ref, widget.period);
    setState(() {
      if (cached != null) _entries = cached;
      _loading = cached == null;
      _error = false;
    });
    try {
      if (!mounted || requestId != _requestId) return;
      // 榜单数据源是服务端已确认的听歌流水；个人中心会叠加本地 pending，
      // 这里不先 flush 的话，「我的」时长与个人中心存在未上报差值
      // （反馈实例：2h18m vs 2h53m）。与个人中心同口径：开页先推一把
      unawaited(ref.read(listenStatsSyncProvider.notifier).flush());
      final data = await ref
          .read(accountApiProvider)
          .fetchLeaderboard(limit: 15, period: widget.period);
      if (!mounted || requestId != _requestId) return;
      final list = List<LeaderboardEntry>.from(data.leaderboard);
      if (data.me != null && !list.any((e) => e.isMe)) {
        list.add(data.me!);
      }
      setState(() {
        _entries = list;
        _loading = false;
      });
      // 回写缓存：下次进入直接命中
      storeCachedLeaderboard(ref, widget.period, list);
    } catch (e) {
      AppLog.warn('leaderboard', '加载失败: $e');
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _entries = [];
        _loading = false;
        _error = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final loggedIn = ref.watch(authProvider).isLoggedIn;

    if (!_tabReady || (_loading && _entries.isEmpty)) {
      final skeleton = Container(
        height: 56,
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: appCardFill(context, ref),
          borderRadius: BorderRadius.circular(12),
        ),
        child: _skeletonRow(scheme),
      );
      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: 8,
        prototypeItem: skeleton,
        itemBuilder: (_, i) => skeleton,
      );
    }
    if (_error) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 44, color: scheme.outline),
            const SizedBox(height: 12),
            Text(
              tr('排行榜加载失败'),
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: _load, child: Text(tr('点击重试'))),
          ],
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Text(
          tr('暂无排行榜数据'),
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
      );
    }

    final top = _entries.take(15).toList();
    final me = _entries.where((e) => e.isMe).firstOrNull;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            children: [
              for (final (i, e) in top.indexed)
                _stagger.wrap(
                  i,
                  _LeaderboardRow(
                    entry: e,
                    isMe: e.isMe,
                    highlight: e.rank <= 3,
                  ),
                ),
            ],
          ),
        ),
        if (me != null) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Center(
              child: Text(
                '···',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 2,
                  color: Colors.grey,
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: _stagger.wrap(
              top.length,
              _LeaderboardRow(entry: me, isMe: true, highlight: me.rank <= 3),
            ),
          ),
        ] else if (!loggedIn) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Center(
              child: Text(
                '···',
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 2,
                  color: Colors.grey,
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            child: _stagger.wrap(
              top.length,
              // 横屏：开右侧账号面板；竖屏走路由
              _LoginRow(
                onTap: () {
                  if (useLandscape(ref)) {
                    ref.read(landscapeAccountOpenProvider.notifier).state =
                        true;
                  } else {
                    context.push('/account');
                  }
                },
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _skeletonRow(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 120,
                  height: 12,
                  decoration: BoxDecoration(
                    color: appCardFill(context, ref),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 80,
                  height: 10,
                  decoration: BoxDecoration(
                    color: appCardFill(context, ref),
                    borderRadius: BorderRadius.circular(4),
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

class _PeriodTab extends StatelessWidget {
  const _PeriodTab({
    required this.label,
    required this.active,
    required this.onTap,
  });
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tab = GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.3),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
    return PressableScale(pressScale: 0.88, child: tab);
  }
}

class _LeaderboardRow extends ConsumerWidget {
  const _LeaderboardRow({
    required this.entry,
    required this.isMe,
    required this.highlight,
  });
  final LeaderboardEntry entry;
  final bool isMe;
  final bool highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final name = entry.nickname.isNotEmpty ? entry.nickname : entry.username;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isMe
            ? scheme.primary.withValues(alpha: 0.08)
            : (highlight
                  ? scheme.primary.withValues(alpha: 0.04)
                  : (appCardFill(context, ref))),
        borderRadius: BorderRadius.circular(12),
        border: isMe
            ? Border.all(color: scheme.primary.withValues(alpha: 0.3))
            : null,
      ),
      child: Row(
        children: [
          _rankBadge(),
          const SizedBox(width: 12),
          _Avatar(name: name, avatar: entry.avatar),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          tr('你'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '@$name',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _formatDuration(entry.duration),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _rankBadge() => _RankBadge(rank: entry.rank);

  static String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) {
      return m > 0
          ? tr('{h}小时{m}分', {'h': h, 'm': m})
          : tr('{h}小时', {'h': h});
    }
    return tr('{m}分钟', {'m': m});
  }
}

class _RankBadge extends ConsumerWidget {
  const _RankBadge({required this.rank});
  final int rank;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final (Color bg, Color fg) = switch (rank) {
      1 => (const Color(0xFFFFA500), Colors.white),
      2 => (const Color(0xFFA8A8A8), Colors.white),
      3 => (const Color(0xFFA0522D), Colors.white),
      _ => (appCardFill(context, ref), scheme.onSurfaceVariant),
    };
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        boxShadow: rank <= 3
            ? [
                BoxShadow(
                  color: bg.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Text(
        '$rank',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }
}

class _Avatar extends ConsumerWidget {
  const _Avatar({required this.name, required this.avatar});
  final String name;
  final String avatar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final char = name.isEmpty
        ? '?'
        : String.fromCharCode(name.runes.first).toUpperCase();
    return ClipOval(
      child: SizedBox(
        width: 36,
        height: 36,
        child: avatar.isNotEmpty
            ? UserAvatarImage(
                avatar: avatar,
                fallback: _fallback(context, ref, scheme, char),
                size: 36,
              )
            : _fallback(context, ref, scheme, char),
      ),
    );
  }

  Widget _fallback(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
    String char,
  ) {
    return Container(
      color: appCardFill(context, ref),
      alignment: Alignment.center,
      child: Text(
        char,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: scheme.primary,
        ),
      ),
    );
  }
}

class _LoginRow extends ConsumerWidget {
  const _LoginRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final card = Material(
      color: scheme.primary.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: appCardFill(context, ref),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '—',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ClipOval(
                child: Container(
                  width: 36,
                  height: 36,
                  color: appCardFill(context, ref),
                  alignment: Alignment.center,
                  child: Text(
                    tr('未'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('未登录'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('登录后查看个人排名'),
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                tr('去登录'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PressableScale(child: card);
  }
}
