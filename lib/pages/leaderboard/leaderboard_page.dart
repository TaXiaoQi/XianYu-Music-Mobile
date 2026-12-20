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

part 'leaderboard_page.period.dart';
part 'leaderboard_page.widgets.dart';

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
        MediaQuery.orientationOf(context) != Orientation.landscape &&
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
