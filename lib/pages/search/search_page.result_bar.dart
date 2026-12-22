import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/cloud/cloud_credentials_store.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_preferences.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/i18n/i18n.dart';
import 'search_page.dart';

extension SearchResultPageSources on SearchResultPageState {
  void onTabChanged() {
    final idx = tab.index;
    if (idx == activeIndex || !mounted) return;
    activeIndex = idx;
    pageSetState(() {});
  }

  void onSourcePageChanged(int index) {
    if (!mounted || index < 0 || index >= sources.length) return;
    final s = sources[index];
    final changed = s.id != selectedSourceId;
    selectedSourceId = s.id;
    ref.read(searchSessionProvider.notifier).setSource(s.id);
    if (changed) pageSetState(() {});
    final ctx = sourceKeys[s.id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastLinearToSlowEaseIn,
        alignment: 0.5,
      );
    }
  }

  SourceItem get selectedSource {
    for (final s in sources) {
      if (s.id == selectedSourceId) return s;
    }
    return sources.isNotEmpty
        ? sources.first
        : SourceItem(id: 'local', name: tr('本地'), type: SourceType.local);
  }

  Future<void> refreshSources() async {
    final plugins = ref.read(pluginManagerProvider).sources;
    final showReal =
        ref.read(settingsProvider).valueOrNull?.showRealSourceName ?? false;
    final enabled = sortPluginSources(plugins.where((p) => p.enabled).toList());
    final items = <SourceItem>[];
    for (final p in enabled) {
      final pName = showReal ? resolveRealSourceName(p.name) : p.name;
      if (p.format.usesMfSandbox) {
        items.add(
          SourceItem(
            id: p.id,
            name: pName,
            type: SourceType.musicfree,
            plugin: p,
          ),
        );
      } else if (p.format == PluginFormat.lx) {
        final lx = p.sources.where(validLxSources.contains).toList();
        if (lx.isEmpty) continue;
        if (lx.length == 1) {
          items.add(
            SourceItem(
              id: p.id,
              name: pName,
              type: SourceType.lx,
              plugin: p,
              lxKey: lx.first,
            ),
          );
        } else {
          for (final key in lx) {
            final rawName = lxSourceNames[key] ?? key;
            items.add(
              SourceItem(
                id: '${p.id}__$key',
                name: showReal ? resolveRealSourceName(rawName) : rawName,
                type: SourceType.lx,
                plugin: p,
                lxKey: key,
              ),
            );
          }
        }
      }
    }
    // 网盘来源：每个已绑定且未被关闭的盘一个来源（没选目录默认全部目录，
    // 盘侧搜索失败回退全盘遍历）；同盘多账号共用一个来源。
    // 排序位 = 前方插件数（音源管理页拖拽落点），插入第一个序号 >= idx 的插件之前。
    try {
      final cloudPrefs = await PluginPreferences.getCloudSources();
      final cloudEntries = <CloudSourceEntry>[];
      for (final p in ref.read(cloudProvidersProvider)) {
        if (cloudPrefs[p.id]?.enabled == false) continue;
        final accounts = await ref
            .read(cloudCredentialsStoreProvider)
            .accountsFor(p.id);
        if (accounts.isEmpty) continue;
        cloudEntries.add(
          CloudSourceEntry(
            sortIndex: cloudPrefs[p.id]?.sortIndex,
            item: SourceItem(
              id: 'cloud:${p.id}',
              name: p.displayName,
              type: SourceType.cloud,
              cloudProviderId: p.id,
            ),
          ),
        );
      }
      if (cloudEntries.isNotEmpty) {
        cloudEntries.sort(
          (a, b) => (a.sortIndex ?? 1 << 30) - (b.sortIndex ?? 1 << 30),
        );
        // 每个启用插件贡献的来源条数（LX 多源连续展开），得到插件序号 → 条数边界
        final perPluginCounts = <int>[];
        var ptr = 0;
        for (final p in enabled) {
          var c = 0;
          while (ptr < items.length && items[ptr].plugin?.id == p.id) {
            c++;
            ptr++;
          }
          perPluginCounts.add(c);
        }
        final merged = <SourceItem>[];
        var itemPtr = 0;
        var cloudPtr = 0;
        for (var pi = 0; pi < perPluginCounts.length; pi++) {
          while (cloudPtr < cloudEntries.length &&
              cloudEntries[cloudPtr].sortIndex != null &&
              cloudEntries[cloudPtr].sortIndex! <= pi) {
            merged.add(cloudEntries[cloudPtr++].item);
          }
          for (var j = 0; j < perPluginCounts[pi]; j++) {
            merged.add(items[itemPtr++]);
          }
        }
        merged.addAll(items.sublist(itemPtr));
        while (cloudPtr < cloudEntries.length) {
          merged.add(cloudEntries[cloudPtr++].item);
        }
        items
          ..clear()
          ..addAll(merged);
      }
    } catch (e) {
      AppLog.warn('search', '网盘搜索来源加载失败: $e');
    }
    // 本地来源兜底：仅在没有插件/网盘等网页来源时保留（有插件时在线歌随时
    // 可播，本地入口只剩「本地音乐」页，对齐桌面端隐藏「本地」tab）
    final result = items.isNotEmpty
        ? items
        : <SourceItem>[
            SourceItem(id: 'local', name: tr('本地'), type: SourceType.local),
          ];
    if (!mounted) return;
    final sessionSource = ref.read(searchSessionProvider).sourceId;
    final initial = sessionSource.isNotEmpty ? sessionSource : result.first.id;

    // 来源集合可能被插件安装/启停/排序或账号绑定变化，导致旧 PageController
    // 停在已失效的页上。集合变化时直接重建 controller，用新的选中源对齐，
    // 避免 PageView 页码与气泡选中态错位
    final oldIds = sources.map((s) => s.id).join('|');
    final newIds = result.map((s) => s.id).join('|');
    if (oldIds != newIds) {
      pageCtrl?.dispose();
      pageCtrl = null;
      sourceKeys.clear();
    }
    if (result.length > 1) {
      // PageView 需要知道初始页，否则会话恢复时选中态在第 N 页而视图停在
      // 第 0 页——点第 0 页气泡 animateToPage 同页不触发 onPageChanged，
      // 选中态永远卡在 N（表现为「点气泡无法切换列表」）。
      pageCtrl ??= PageController(
        initialPage: result.indexWhere((s) => s.id == initial) < 0
            ? 0
            : result.indexWhere((s) => s.id == initial),
      );
      for (final s in result) {
        sourceKeys[s.id] ??= GlobalKey();
      }
      sourceKeys.removeWhere((id, _) => !result.any((s) => s.id == id));
    } else {
      pageCtrl = null;
      sourceKeys.clear();
    }

    pageSetState(() {
      sources = result;
      selectedSourceId = result.any((s) => s.id == initial)
          ? initial
          : result.first.id;
    });
  }

  void _onSourceSelected(String id) {
    if (id == selectedSourceId) return;
    final newIdx = sources.indexWhere((s) => s.id == id);
    if (newIdx == -1) return;
    final ctrl = pageCtrl;
    if (ctrl != null && ctrl.hasClients) {
      // 乐观同步选中态：animateToPage 落在当前页时 onPageChanged 不会回调
      // （如 _refreshSources 重跑后 controller 停在旧页），不能依赖回调。
      final changed = id != selectedSourceId;
      selectedSourceId = id;
      ref.read(searchSessionProvider.notifier).setSource(id);
      if (changed) pageSetState(() {});
      ctrl.animateToPage(
        newIdx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastLinearToSlowEaseIn,
      );
      return;
    }
    // PageView 未挂载（controller 无 client）时不能静默 return，否则点击
    // 气泡毫无反应；直接同步选中态，视图挂载后按 initialPage 对齐。
    selectedSourceId = id;
    ref.read(searchSessionProvider.notifier).setSource(id);
    pageSetState(() {});
    _ensureVisibleSource(id);
  }

  void _ensureVisibleSource(String id) {
    final ctx = sourceKeys[id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastLinearToSlowEaseIn,
        alignment: 0.5,
      );
    }
  }

  Widget buildSourceBar({bool floating = false}) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: floating ? 2 : 14),
        children: [
          for (final s in sources)
            Padding(
              key: sourceKeys[s.id],
              padding: const EdgeInsets.only(right: 8),
              child: FloatingSourcePill(
                name: s.name,
                selected: s.id == selectedSource.id,
                onTap: () => _onSourceSelected(s.id),
              ),
            ),
        ],
      ),
    );
  }
}
