part of 'leaderboard_page.dart';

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
      unawaited(
        guardFuture(
          ref.read(listenStatsSyncProvider.notifier).flush(),
          tag: 'lib/pages/leaderboard/leaderboard_page.period.dart:99',
        ),
      );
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
