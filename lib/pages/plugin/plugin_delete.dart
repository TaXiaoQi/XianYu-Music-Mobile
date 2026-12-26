import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/auth/account_api.dart';
import '../../src/i18n/i18n.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/core/plugin_sync_state.dart';
import '../../src/ui/app_toast.dart';
import '../../src/ui/predictive_dialog_route.dart';
import '../../src/ui/delete_scope_sheet.dart';

Future<void> confirmRemovePlugin(
  BuildContext context,
  WidgetRef ref,
  PluginSource source,
) async {
  final api = ref.read(accountApiProvider);
  final loggedIn = (api.ciyuanxiId ?? '').isNotEmpty;
  final hasCloud = loggedIn && await PluginSyncState.isSynced(source.id);
  final manager = ref.read(pluginManagerProvider.notifier);

  if (!hasCloud) {
    if (!context.mounted) return;
    await showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('卸载插件')),
        content: Text(tr('确定要卸载「{name}」吗？', {'name': source.name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              manager.remove(source.id);
            },
            child: Text(tr('卸载')),
          ),
        ],
      ),
    );
    return;
  }

  if (!context.mounted) return;
  final scope = await showDeleteScopeSheet(
    context,
    tr('该插件已同步到云端'),
    tr('请选择删除范围'),
    false,
  );
  if (scope == null) return;
  if (!context.mounted) return;
  switch (scope) {
    case 'local':
      await PluginSyncState.addDownloadSkipIds([source.id]);
      await manager.remove(source.id);
    case 'all':
      await _deleteCloud(context, ref, source.id);
      await manager.remove(source.id);
    default:
      final ok = await _deleteCloud(context, ref, source.id);
      if (ok) await PluginSyncState.addUploadSkipIds([source.id]);
  }
}

Future<bool> _deleteCloud(
  BuildContext context,
  WidgetRef ref,
  String pluginId,
) async {
  try {
    await ref.read(accountApiProvider).deleteCloudPlugins([pluginId]);
    await PluginSyncState.removeSyncedIds([pluginId]);
    return true;
  } catch (_) {
    if (context.mounted) {
      showXianYuToast(context, tr('云端删除失败，请稍后重试'));
    }
    return false;
  }
}
