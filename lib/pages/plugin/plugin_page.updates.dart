import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/auth/account_api.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/plugin/plugin_subscriptions.dart';
import '../../src/plugin/plugin_updates.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import 'plugin_page.dart';

extension PluginPageUpdates on PluginPageState {
  Future<PluginUpdateService> updateService() async {
    final engine = await ref.read(pluginEngineProvider.future);
    return PluginUpdateService(
      engine,
      ref.read(pluginManagerProvider.notifier),
      subscriptionsReader: () => ref.read(pluginSubscriptionsProvider),
      api: ref.read(accountApiProvider),
    );
  }

  Future<void> checkAllUpdates() async {
    pageSetState(() => checkingUpdates = true);
    try {
      final service = await updateService();
      final manager = ref.read(pluginManagerProvider.notifier);
      final sources = ref.read(pluginManagerProvider).sources;
      final results = await service.checkAll();
      if (!mounted) return;
      updateCheckResults
        ..clear()
        ..addAll(results);
      for (final s in sources) {
        final r = results[s.id];
        await manager.setUpdateAvailable(s.id, r?.hasUpdate ?? false);
      }
      final updateCount = results.values.where((r) => r.hasUpdate).length;
      if (!mounted) return;
      showXianYuToast(
        context,
        updateCount > 0
            ? tr('发现 {n} 个插件可更新', {'n': updateCount})
            : tr('所有插件均为最新版本'),
      );
    } catch (e) {
      if (!mounted) return;
      showXianYuToast(context, tr('检查更新失败：{e}', {'e': e}));
    } finally {
      if (mounted) pageSetState(() => checkingUpdates = false);
    }
  }

  Future<void> updatePlugin(BuildContext context, PluginSource source) async {
    if (updatingIds.contains(source.id)) return;
    updatingIds.add(source.id);
    final manager = ref.read(pluginManagerProvider.notifier);
    try {
      final cached = updateCheckResults[source.id];
      if (cached != null && cached.hasUpdate && cached.newScript != null) {
        final service = await updateService();
        final outcome = await service.performPluginUpdate(source, cached);
        if (!context.mounted) return;
        showXianYuToast(context, outcome.message);
        if (outcome.success) {
          updateCheckResults.remove(source.id);
          await manager.setUpdateAvailable(source.id, false);
        }
        return;
      }
      final service = await updateService();
      final result = await service.checkPluginUpdate(source);
      await manager.setUpdateAvailable(source.id, result?.hasUpdate ?? false);
      if (!context.mounted) return;
      if (result == null) {
        showXianYuToast(context, tr('无可用更新源'));
      } else if (result.hasUpdate) {
        updateCheckResults[source.id] = result;
        showXianYuToast(
          context,
          tr('「{name}」发现新版本 v{ver}，再次点击更新', {
            'name': source.name,
            'ver': result.newVersion,
          }),
        );
      } else {
        showXianYuToast(context, tr('「{name}」已是最新版本', {'name': source.name}));
      }
    } catch (e) {
      if (context.mounted) showXianYuToast(context, tr('检查更新失败：{e}', {'e': e}));
    } finally {
      updatingIds.remove(source.id);
    }
  }
}
