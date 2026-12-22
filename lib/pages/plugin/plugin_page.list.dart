import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/core/application_logger.dart';
import '../../src/plugin/plugin_preferences.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/glass_appbar.dart';
import 'plugin_page.dart';

extension PluginPageList on PluginPageState {
  Widget listHost(bool floating, Widget child) {
    if (floating) return Positioned.fill(child: RepaintBoundary(child: child));
    return Padding(
      padding: EdgeInsets.only(top: GlassTopBar.height(context)),
      child: child,
    );
  }

  /// 混合行重排：插件行写回 sortOrder，网盘行写回排序位（前方插件数）。
  /// onReorderItem 已校正移除项对 newIndex 的偏移，无需再手动 -=1。
  void onReorder(int oldIndex, int newIndex) {
    if (query.trim().isNotEmpty) return;
    final rows = List<PageRow>.from(pageRows);
    if (oldIndex < 0 ||
        oldIndex >= rows.length ||
        newIndex < 0 ||
        newIndex >= rows.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = rows.removeAt(oldIndex);
    rows.insert(newIndex, moved);

    final pluginIds = <String>[];
    for (final row in rows) {
      final p = row.plugin;
      if (p != null) pluginIds.add(p.id);
    }
    final cloudIndexes = <String, int>{};
    var pluginCount = 0;
    for (final row in rows) {
      if (row.plugin != null) {
        pluginCount++;
      } else {
        cloudIndexes[row.cloudProviderId!] = pluginCount;
      }
    }
    unawaited(
      guardFuture(
        ref.read(pluginManagerProvider.notifier).reorder(pluginIds),
        tag: 'lib/pages/plugin/plugin_page.list.dart:48',
      ),
    );
    for (final e in cloudIndexes.entries) {
      unawaited(
        guardFuture(
          PluginPreferences.setCloudSourcePref(e.key, sortIndex: e.value),
          tag: 'lib/pages/plugin/plugin_page.list.dart:55',
        ),
      );
    }
    pageSetState(() {
      for (final e in cloudIndexes.entries) {
        cloudPrefs[e.key] = CloudSourcePref(
          enabled: cloudPrefs[e.key]?.enabled ?? true,
          sortIndex: e.value,
        );
      }
    });
  }
}
