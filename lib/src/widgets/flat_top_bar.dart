import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import 'floating_search_bar.dart';
import '../ui/press_scale.dart';

class FlatTopBar extends ConsumerWidget {
  const FlatTopBar({
    super.key,
    this.leading,
    required this.title,
    this.actions = const [],
    this.bottom,
    this.backgroundColor,
    // bottom 是 TabBar 时传入其 controller：悬浮 chrome 的 pill 据此启用
    // LiquidGlassTabIndicator 液态玻璃水滴选择块（其余悬浮顶栏同口径）
    this.bottomTabController,
  });

  final Widget? leading;
  final String title;
  final List<Widget> actions;

  final PreferredSizeWidget? bottom;

  final Color? backgroundColor;

  final TabController? bottomTabController;

  static double height(BuildContext context, {double bottom = 0}) {
    return MediaQuery.paddingOf(context).top + kToolbarHeight + bottom;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final floating =
        !landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    if (floating) {
      return floatingChromeBar(
        context,
        leading: leading,
        title: Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        actions: actions,
        bottom: bottom,
        bottomTabController: bottomTabController,
      );
    }
    return Container(
      color: backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: MediaQuery.paddingOf(context).top),
          SizedBox(
            height: kToolbarHeight,
            child: Row(
              children: [
                if (leading != null)
                  PressableScale(pressScale: 0.92, child: leading!),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: leading == null ? 18 : 0,
                      right: 16,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                // SizedBox 是列表里的占位间距，不参与按压
                ...actions.map(
                  (w) => w is SizedBox
                      ? w
                      : PressableScale(pressScale: 0.92, child: w),
                ),
              ],
            ),
          ),
          ?bottom,
        ],
      ),
    );
  }
}
