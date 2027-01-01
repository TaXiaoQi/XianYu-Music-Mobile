import '../../src/ui/predictive_dialog_route.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../src/responsive/landscape.dart';
import '../../src/core/application_logger.dart';
import '../../src/share/log_export.dart';
import '../../src/core/settings.dart';
import '../../src/remote/remote_library_service.dart';
import '../../src/ui/glass_settings.dart';
import '../../src/ui/app_toast.dart';
import '../../src/ui/press_scale.dart';
import '../../src/i18n/i18n.dart';
import '../../src/settings/settings_native_service.dart';

class StepperSliderRow extends StatelessWidget {
  const StepperSliderRow({
    super.key,
    required this.slider,
    required this.enabled,
    required this.readValue,
    required this.step,
    required this.min,
    required this.max,
    required this.onAdjust,
    this.format,
    this.valueWidth = 40,
  });

  final Widget slider;
  final bool enabled;
  final double Function() readValue;
  final double step;
  final double min;
  final double max;
  final void Function(double value) onAdjust;
  final String Function(double)? format;
  final double valueWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget stepButton(IconData icon, double delta) {
      return PressableScale(
        pressScale: 0.88,
        child: IconButton(
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          iconSize: 16,
          style: IconButton.styleFrom(
            backgroundColor: enabled
                ? scheme.surfaceContainerHighest
                : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
            foregroundColor: enabled
                ? scheme.onSurfaceVariant
                : scheme.onSurfaceVariant.withValues(alpha: 0.45),
          ),
          icon: Icon(icon),
          onPressed: enabled
              ? () => onAdjust((readValue() + delta).clamp(min, max))
              : null,
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        stepButton(Icons.remove, -step),
        const SizedBox(width: 6),
        SizedBox(width: 120, child: slider),
        const SizedBox(width: 6),
        stepButton(Icons.add, step),
        if (format != null) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: valueWidth,
            child: Text(
              format!(readValue()),
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12.5,
                color: enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class CardGroup extends ConsumerWidget {
  const CardGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i != children.length - 1) {
        items.add(
          Divider(
            height: 1,
            indent: 52,
            endIndent: 16,
            thickness: 0.5,
            color: scheme.onSurface.withValues(alpha: 0.08),
          ),
        );
      }
    }

    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      themeSlot: useLandscape(ref) ? 'ls-settings.detail' : null,
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none,
        ),
        child: Column(children: items),
      ),
    );
  }
}

class ColorDot extends StatelessWidget {
  const ColorDot({super.key, required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class StorageSettingsGroup extends ConsumerStatefulWidget {
  const StorageSettingsGroup({super.key});

  @override
  ConsumerState<StorageSettingsGroup> createState() =>
      _StorageSettingsGroupState();
}

class _StorageSettingsGroupState extends ConsumerState<StorageSettingsGroup> {
  static const _kMinMB = 1;
  static const _kMaxMB = 10240;

  int? _currentBytes;
  int? _maxBytes;
  bool busy = false;
  RemoteCacheUsageInfo? _remoteUsage;
  bool _clearingRemote = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final c = await ref
          .read(settingsNativeServiceProvider)
          .streamCacheCurrentBytes();
      final m = await ref
          .read(settingsNativeServiceProvider)
          .streamCacheMaxBytes();
      if (!mounted) return;
      setState(() {
        _currentBytes = c.toInt();
        _maxBytes = m.toInt();
      });
    } catch (e) {
      AppLog.warn('settings', '读取播放缓存大小失败: $e');
    }
    try {
      final usage = await ref.read(remoteLibraryServiceProvider).cacheUsage();
      if (!mounted) return;
      setState(() => _remoteUsage = usage);
    } catch (e) {
      AppLog.warn('settings', '读取远程缓存大小失败: $e');
    }
  }

  static String _fmtBytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _pickLimit() async {
    final s = ref.read(settingsProvider).valueOrNull;
    final notifier = ref.read(settingsProvider.notifier);
    final chosen = await showPredictiveDialog<int>(
      context: context,
      builder: (_) =>
          _StreamCacheLimitDialog(initialMb: s?.streamCacheSizeMB ?? 500),
    );
    if (chosen == null || chosen <= 0) return;
    await notifier.setStreamCacheSizeMB(chosen);
    await ref
        .read(settingsNativeServiceProvider)
        .setStreamCacheMaxSizeBytes(bytes: BigInt.from(chosen * 1024 * 1024));
    await _refresh();
  }

  Future<void> _clear() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await ref.read(settingsNativeServiceProvider).clearStreamCache();
      await _refresh();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _clearRemote() async {
    if (_clearingRemote) return;
    final confirmed = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('清理远程缓存')),
        content: Text(tr('将删除全部已缓存的远程音频文件（不影响远程源配置与曲库记录），正在播放的远程歌曲可能中断。')),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('取消')),
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('确定')),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearingRemote = true);
    try {
      await ref.read(remoteLibraryProvider.notifier).clearCache();
      await _refresh();
      if (mounted) showXianYuToast(context, tr('远程缓存已清理'));
    } catch (e) {
      if (mounted) showXianYuToast(context, tr('清理失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _clearingRemote = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).valueOrNull;
    final limitMB = s?.streamCacheSizeMB ?? 500;
    final cur = _currentBytes;
    final max = _maxBytes ?? limitMB * 1024 * 1024;
    final scheme = Theme.of(context).colorScheme;
    return CardGroup(
      children: [
        PressableScale(
          child: ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(tr('存储管理')),
            subtitle: Text(tr('按分类查看与清理全部缓存、压缩数据库')),
            trailing: Icon(
              Icons.chevron_right,
              size: 18,
              color: scheme.outline,
            ),
            onTap: () => context.push('/storage-management'),
          ),
        ),
        PressableScale(
          child: ListTile(
            leading: const Icon(Icons.sd_storage_outlined),
            title: Text(tr('播放缓存上限')),
            subtitle: Text(tr('在线播放的临时音源文件最大缓存量')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$limitMB MB',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18, color: scheme.outline),
              ],
            ),
            onTap: _pickLimit,
          ),
        ),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: Text(tr('清理播放缓存')),
          subtitle: Text(
            cur == null
                ? tr('读取中…')
                : tr('当前 {cur} / 上限 {max}', {
                    'cur': _fmtBytes(cur),
                    'max': _fmtBytes(max),
                  }),
          ),
          trailing: PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: (cur ?? 0) == 0 ? null : _clear,
              child: Text(busy ? tr('清理中…') : tr('清理')),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.cached_outlined),
          title: Text(tr('远程音频缓存')),
          subtitle: Text(
            _remoteUsage == null
                ? tr('读取中…')
                : tr('当前 {cur} / 上限 {max}', {
                    'cur': _remoteUsage!.bytesText,
                    'max': '2 GB',
                  }),
          ),
          trailing: PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: (_remoteUsage?.bytes ?? 0) == 0 ? null : _clearRemote,
              child: Text(_clearingRemote ? tr('清理中…') : tr('清理')),
            ),
          ),
        ),
      ],
    );
  }
}

class LogGroup extends ConsumerStatefulWidget {
  const LogGroup({super.key});

  @override
  ConsumerState<LogGroup> createState() => _LogGroupState();
}

class _LogGroupState extends ConsumerState<LogGroup> {
  bool busy = false;

  void toast(String msg) {
    showXianYuToast(context, msg, duration: const Duration(seconds: 2));
  }

  Future<void> _export() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final logs = ref.read(applicationLogsProvider);
      if (logs.isEmpty) {
        if (mounted) toast(tr('暂无日志'));
        return;
      }
      final content = formatAppLogExport(logs, onlyErrors: false);
      final docs = await getApplicationDocumentsDirectory();
      final fileName =
          'xianyu_all_logs_${DateTime.now().millisecondsSinceEpoch}.txt';
      final file = File('${docs.path}/$fileName');
      await file.writeAsString(content, flush: true);
      if (!mounted) return;
      toast(tr('日志已导出'));
      try {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path)], text: tr('弦予音乐日志')),
        );
      } on MissingPluginException {
        // 分享实现缺失（如鸿蒙未挂 ohos 插件的旧包）：日志是纯文本，
        // 整份复制剪贴板，用户可直接粘贴给开发者
        await Clipboard.setData(ClipboardData(text: content));
        if (mounted) toast(tr('分享面板不可用，日志已复制到剪贴板'));
      }
    } catch (e) {
      if (mounted) toast(tr('导出失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _clearLogs() async {
    if (busy) return;
    if (ref.read(applicationLogsProvider).isEmpty) {
      toast(tr('暂无日志'));
      return;
    }
    final confirmed = await showPredictiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('清理日志')),
        content: Text(tr('确定要清空全部应用日志吗？此操作不可恢复。')),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('取消')),
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('清理')),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    ref.read(applicationLogsProvider.notifier).clear();
    if (mounted) toast(tr('日志已清理'));
  }

  Widget _action(
    BuildContext context, {
    required IconData icon,
    required String title,
    VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        leading: Icon(icon, color: scheme.primary),
        title: Text(title),
        trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logs = ref.watch(applicationLogsProvider);
    return CardGroup(
      children: [
        _action(
          context,
          icon: Icons.description_outlined,
          title: tr('导出日志（{n} 条）', {'n': logs.length}),
          onTap: busy ? () {} : _export,
        ),
        _action(
          context,
          icon: Icons.delete_sweep_outlined,
          title: tr('清理日志'),
          onTap: busy ? () {} : _clearLogs,
        ),
      ],
    );
  }
}

/// 播放缓存上限弹窗：controller 由 State 持有并在 dispose 释放
/// （路由 Future 早于退场动画完成，不能在 show*Dialog 的 finally 里释放）。
/// 确认返回夹取到合法区间的 MB 数，取消返回 null。
class _StreamCacheLimitDialog extends StatefulWidget {
  const _StreamCacheLimitDialog({required this.initialMb});

  final int initialMb;

  @override
  State<_StreamCacheLimitDialog> createState() =>
      _StreamCacheLimitDialogState();
}

class _StreamCacheLimitDialogState extends State<_StreamCacheLimitDialog> {
  late final TextEditingController controller = TextEditingController(
    text: widget.initialMb.toString(),
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final v = int.tryParse(controller.text.trim());
    Navigator.of(context).pop(
      (v ?? 500).clamp(
        _StorageSettingsGroupState._kMinMB,
        _StorageSettingsGroupState._kMaxMB,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('播放缓存上限')),
      content: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        decoration: InputDecoration(
          hintText: tr('输入 1 - 10240 MB'),
          suffixText: ' MB',
        ),
        onSubmitted: (_) => _confirm(),
      ),
      actions: [
        PressableScale(
          pressScale: 0.92,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('取消')),
          ),
        ),
        PressableScale(
          pressScale: 0.92,
          child: TextButton(onPressed: _confirm, child: Text(tr('确定'))),
        ),
      ],
    );
  }
}
