import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/core/application_logger.dart';
import '../../src/auth/account_api.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/predictive_dialog_route.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import '../../src/sync/plugin_sync_state.dart';
import 'plugin_page.dart';

// 插件批量操作：对齐桌面端「批量操作」（多选 + 批量启用/禁用/更新/卸载），
// 交互复用移动端多选样式（ SongBatchCheckbox 勾选 + 底部弹起动作面板）。

extension PluginPageBatch on PluginPageState {
  void enterBatchMode() {
    pageSetState(() {
      batchModeFlag = true;
      selectedIds.clear();
    });
  }

  void exitBatchMode() {
    pageSetState(() {
      batchModeFlag = false;
      selectedIds.clear();
    });
  }

  void toggleSelect(String id) {
    pageSetState(() {
      if (!selectedIds.remove(id)) selectedIds.add(id);
    });
  }

  /// 全选只作用于当前搜索结果（与桌面端一致），避免搜索态误选不可见插件
  void toggleSelectAllFiltered(List<PluginSource> filtered) {
    pageSetState(() {
      final allSelected =
          filtered.isNotEmpty &&
          filtered.every((p) => selectedIds.contains(p.id));
      if (allSelected) {
        for (final p in filtered) {
          selectedIds.remove(p.id);
        }
      } else {
        selectedIds.addAll(filtered.map((p) => p.id));
      }
    });
  }

  List<PluginSource> _selectedPlugins() {
    final sources = ref.read(pluginManagerProvider).sources;
    return [
      for (final s in sources)
        if (selectedIds.contains(s.id)) s,
    ];
  }

  /// 底部弹起批量动作面板（移动端多选菜单同款 showSheetDialog 样式）
  Future<void> showBatchActionsSheet() async {
    final scheme = Theme.of(context).colorScheme;
    final hasSelection = selectedIds.isNotEmpty;
    final filtered = _currentFilteredPlugins();
    final allSelected =
        filtered.isNotEmpty &&
        filtered.every((p) => selectedIds.contains(p.id));

    await showSheetDialog<void>(
      context,
      (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  Text(
                    tr('已选 {n} 个插件', {'n': selectedIds.length}),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      toggleSelectAllFiltered(filtered);
                    },
                    child: Text(
                      allSelected ? tr('取消全选') : tr('全选'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                Icons.toggle_on_outlined,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('批量启用')),
              enabled: hasSelection,
              onTap: () {
                Navigator.pop(ctx);
                _batchSetEnabled(true);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.toggle_off_outlined,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('批量禁用')),
              enabled: hasSelection,
              onTap: () {
                Navigator.pop(ctx);
                _batchSetEnabled(false);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.system_update_alt_outlined,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('批量更新')),
              enabled: hasSelection,
              onTap: () {
                Navigator.pop(ctx);
                _batchUpdate();
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: scheme.error,
                size: 22,
              ),
              title: Text(tr('批量卸载'), style: TextStyle(color: scheme.error)),
              enabled: hasSelection,
              onTap: () {
                Navigator.pop(ctx);
                _batchRemove();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  List<PluginSource> _currentFilteredPlugins() {
    final sources = ref.read(pluginManagerProvider).sources;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return sources;
    return sources
        .where(
          (s) =>
              s.name.toLowerCase().contains(q) ||
              s.author.toLowerCase().contains(q) ||
              s.sources.join(',').toLowerCase().contains(q),
        )
        .toList();
  }

  Future<void> _batchSetEnabled(bool enabled) async {
    if (batchBusy) return;
    final targets = _selectedPlugins().where((p) => p.enabled != enabled);
    if (targets.isEmpty) {
      showXianYuToast(context, enabled ? tr('选中插件均已启用') : tr('选中插件均已禁用'));
      return;
    }
    pageSetState(() => batchBusy = true);
    final manager = ref.read(pluginManagerProvider.notifier);
    var ok = 0;
    var failed = 0;
    try {
      for (final p in targets) {
        try {
          await manager.toggleEnabled(p.id);
          ok += 1;
        } catch (_) {
          failed += 1;
        }
      }
    } finally {
      if (mounted) pageSetState(() => batchBusy = false);
    }
    if (!mounted) return;
    final action = enabled ? tr('启用') : tr('禁用');
    showXianYuToast(
      context,
      failed > 0
          ? tr('{action}完成 {ok} 个，失败 {failed} 个', {
              'action': action,
              'ok': ok,
              'failed': failed,
            })
          : tr('已{action} {ok} 个插件', {'action': action, 'ok': ok}),
    );
  }

  /// 批量更新：逐个检查（命中缓存则直接用），有新版即更新；汇总 toast
  Future<void> _batchUpdate() async {
    if (batchBusy) return;
    final targets = _selectedPlugins();
    if (targets.isEmpty) return;
    pageSetState(() => batchBusy = true);
    var updated = 0;
    var latest = 0;
    var failed = 0;
    final manager = ref.read(pluginManagerProvider.notifier);
    try {
      final service = await updateService();
      for (final plugin in targets) {
        try {
          var result = updateCheckResults[plugin.id];
          if (result == null || !result.hasUpdate) {
            result = await service.checkPluginUpdate(plugin);
            if (result != null) {
              updateCheckResults[plugin.id] = result;
              if (mounted) {
                await manager.setUpdateAvailable(plugin.id, result.hasUpdate);
              }
            }
          }
          if (result == null) {
            failed += 1;
            continue;
          }
          if (!result.hasUpdate) {
            latest += 1;
            continue;
          }
          final outcome = await service.performPluginUpdate(plugin, result);
          if (outcome.success) {
            updated += 1;
            updateCheckResults.remove(plugin.id);
            if (mounted) await manager.setUpdateAvailable(plugin.id, false);
          } else {
            failed += 1;
          }
        } catch (e) {
          failed += 1;
          AppLog.warn('plugin', '批量更新「${plugin.name}」失败: $e');
        }
      }
    } catch (e) {
      if (mounted) {
        showXianYuToast(context, tr('检查更新失败：{e}', {'e': e}));
      }
      return;
    } finally {
      if (mounted) pageSetState(() => batchBusy = false);
    }
    if (!mounted) return;
    final parts = <String>[
      tr('已更新 {n} 个', {'n': updated}),
      if (latest > 0) tr('{n} 个已是最新', {'n': latest}),
      if (failed > 0) tr('{n} 个失败', {'n': failed}),
    ];
    showXianYuToast(context, parts.join(', '));
  }

  /// 批量卸载：含云端同步的插件走范围选择（本地/全部/仅保留本地），
  /// 全本地选中走普通确认；与桌面端批量删除语义对齐
  Future<void> _batchRemove() async {
    if (batchBusy) return;
    final targets = _selectedPlugins();
    if (targets.isEmpty) return;

    final api = ref.read(accountApiProvider);
    final loggedIn = (api.ciyuanxiId ?? '').isNotEmpty;
    var syncedIds = <String>{};
    if (loggedIn) {
      for (final p in targets) {
        if (await PluginSyncState.isSynced(p.id)) syncedIds.add(p.id);
      }
      if (!mounted) return;
    }

    if (syncedIds.isEmpty) {
      final ok = await showPredictiveDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('批量卸载插件')),
          content: Text(tr('确定要卸载选中的 {n} 个插件吗？', {'n': targets.length})),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('卸载')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await _removeSelectedLocally(targets.map((p) => p.id).toList());
      if (mounted) exitBatchMode();
      return;
    }

    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    final scope = await showSheetDialog<String>(
      context,
      (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                child: Column(
                  children: [
                    Text(
                      tr('部分选中插件已同步到云端'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('请选择删除范围'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  Icons.devices_other_outlined,
                  color: scheme.onSurfaceVariant,
                  size: 22,
                ),
                title: Text(tr('删除本地（云端保留）')),
                subtitle: Text(
                  tr('仅删除本机，云端与其他设备保留'),
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'local'),
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_forever_outlined,
                  color: scheme.error,
                  size: 22,
                ),
                title: Text(tr('删除全部')),
                subtitle: Text(
                  tr('本机、云端、其他设备一起删除'),
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'all'),
              ),
              ListTile(
                leading: Icon(
                  Icons.cloud_off_outlined,
                  color: scheme.error,
                  size: 22,
                ),
                title: Text(tr('仅保留本地')),
                subtitle: Text(
                  tr('云端与其他设备删除，本机保留'),
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, 'cloud'),
              ),
            ],
          ),
        ),
      ),
    );
    if (scope == null || !mounted) return;
    final ids = targets.map((p) => p.id).toList();
    switch (scope) {
      case 'local':
        await PluginSyncState.addDownloadSkipIds(ids);
        await _removeSelectedLocally(ids);
      case 'all':
        var cloudOk = true;
        if (syncedIds.isNotEmpty) {
          try {
            await api.deleteCloudPlugins(syncedIds.toList());
            await PluginSyncState.removeSyncedIds(syncedIds);
          } catch (_) {
            cloudOk = false;
          }
        }
        if (!mounted) return;
        if (!cloudOk) {
          showXianYuToast(context, tr('云端删除失败，其他设备可能仍会同步到该插件'));
        }
        await _removeSelectedLocally(ids);
      default:
        var cloudOk = true;
        try {
          await api.deleteCloudPlugins(syncedIds.toList());
          await PluginSyncState.removeSyncedIds(syncedIds);
        } catch (_) {
          cloudOk = false;
        }
        if (cloudOk) {
          await PluginSyncState.addUploadSkipIds(syncedIds);
          if (mounted) {
            showXianYuToast(
              context,
              tr('已从云端移除 {n} 个插件，本机保留', {'n': syncedIds.length}),
            );
          }
        } else {
          if (mounted) showXianYuToast(context, tr('云端删除失败，请稍后重试'));
        }
    }
    if (mounted) exitBatchMode();
  }

  Future<void> _removeSelectedLocally(List<String> ids) async {
    final manager = ref.read(pluginManagerProvider.notifier);
    for (final id in ids) {
      try {
        await manager.remove(id);
      } catch (e) {
        AppLog.warn('plugin', '批量卸载「$id」失败: $e');
      }
    }
    if (!mounted) return;
    showXianYuToast(context, tr('已卸载 {n} 个插件', {'n': ids.length}));
  }
}
