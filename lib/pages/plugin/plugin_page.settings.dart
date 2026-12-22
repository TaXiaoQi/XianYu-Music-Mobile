import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/plugin/plugin_preferences.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'plugin_page.dart';

extension PluginPageSettings on PluginPageState {
  Future<void> loadAutoUpdatePref() async {
    final enabled = await PluginPreferences.getAutoUpdateOnStartup();
    if (mounted) pageSetState(() => autoUpdateOnStartup = enabled);
  }

  Future<void> ensureVarsLoaded() async {
    if (collectingVars) return;
    collectingVars = true;
    try {
      final sources = ref.read(pluginManagerProvider).sources;
      var needRefresh = false;
      for (final s in sources) {
        if (pluginHasVars.containsKey(s.id)) continue;
        var hasVars = false;
        try {
          final vars = await ref
              .read(pluginManagerProvider.notifier)
              .getUserVars(s.id);
          hasVars = vars.isNotEmpty;
        } catch (e) {
          AppLog.warn('plugin', '读取插件变量失败: $e');
        }
        pluginHasVars[s.id] = hasVars;
        needRefresh = needRefresh || hasVars;
      }
      if (needRefresh && mounted) pageSetState(() {});
    } finally {
      collectingVars = false;
    }
  }

  Future<void> showPluginSettingsSheet() async {
    await showSheetDialog<void>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('插件设置'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                tr('管理插件的自动化行为'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.outline,
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tr('启动时自动更新'),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: Text(tr('应用启动后静默检查并安装所有已启用插件的最新版本；被标记"跳过版本检查"的插件除外')),
                value: autoUpdateOnStartup,
                onChanged: savingAutoUpdate
                    ? null
                    : (val) async {
                        setSheetState(() => savingAutoUpdate = true);
                        await PluginPreferences.setAutoUpdateOnStartup(val);
                        if (mounted) {
                          pageSetState(() => autoUpdateOnStartup = val);
                        }
                        setSheetState(() => savingAutoUpdate = false);
                      },
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tr('显示真实音源名'),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: Text(tr('把插件用「小X」规避审查的别名还原为平台真名（网易云/酷狗/QQ 等）')),
                value: ref.watch(
                  settingsProvider.select(
                    (s) => s.valueOrNull?.showRealSourceName ?? false,
                  ),
                ),
                onChanged: (val) => ref
                    .read(settingsProvider.notifier)
                    .setShowRealSourceName(val),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(tr('完成')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
