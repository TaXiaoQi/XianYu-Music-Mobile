import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'search_page.models.dart';
import 'search_page.track_tab.dart';

class TrackTab extends ConsumerStatefulWidget {
  final String keyword;
  final SourceItem source;

  const TrackTab({super.key, required this.keyword, required this.source});

  @override
  ConsumerState<TrackTab> createState() => TrackTabState();
}

class ContentTopInsetScope extends InheritedWidget {
  const ContentTopInsetScope({
    super.key,
    required this.inset,
    required super.child,
  });

  final double inset;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ContentTopInsetScope>()
          ?.inset ??
      0;

  @override
  bool updateShouldNotify(ContentTopInsetScope oldWidget) =>
      oldWidget.inset != inset;
}
