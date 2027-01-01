import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/storage_models.dart';

import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/core/storage_management_service.dart';
import '../../src/i18n/i18n.dart';
import '../../src/theme/app_colors.dart';
import '../../src/ui/app_toast.dart';
import '../../src/ui/predictive_dialog_route.dart';
import '../../src/widgets/glass_appbar.dart'
    show GlassTopBar, landscapePanelBand;
import '../../src/ui/glass_settings.dart' show frostedCardSurface;
import 'settings_category_page.dart' show CardGroup;

/// 存储管理：按分组展示全部缓存占用，支持逐项清理、一键清理与数据库压缩。
/// 计算和删除全部由 Core `storage_manager` 完成；本页仅渲染与交互。
/// 横屏设置面板内以 embedded 模式嵌入（裸内容，标题由面板宿主绘制）。
class StorageManagementPage extends ConsumerStatefulWidget {
  const StorageManagementPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<StorageManagementPage> createState() =>
      _StorageManagementPageState();
}

class _StorageManagementPageState extends ConsumerState<StorageManagementPage> {
  static const List<String> _groupOrder = <String>[
    'media',
    'covers',
    'online',
    'temp',
    'library',
  ];

  StorageReportInfo? _report;
  bool _loading = true;
  String? _error;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_report == null && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final report = await ref
          .read(storageManagementServiceProvider)
          .loadReport();
      if (!mounted) return;
      setState(() {
        _report = report;
        _loading = false;
        _error = null;
      });
    } catch (e, st) {
      AppLog.warn('storage', '读取存储占用失败: $e\n$st');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = tr('读取失败：{e}', {'e': '$e'});
      });
    }
  }

  String _groupLabel(String group) => switch (group) {
    'media' => tr('媒体缓存'),
    'covers' => tr('封面与图片'),
    'online' => tr('在线内容'),
    'temp' => tr('临时文件'),
    'library' => tr('曲库数据'),
    _ => group,
  };

  String _categoryLabel(String id) => switch (id) {
    'stream_cache' => tr('在线播放流缓存'),
    'remote_audio' => tr('远程音频缓存'),
    'video_background' => tr('视频背景缓存'),
    'cover_cache' => tr('曲库封面缓存'),
    'online_images' => tr('网络图片缓存'),
    'artwork_cache' => tr('播放器封面图缓存'),
    'sheet_cache' => tr('在线歌单详情缓存'),
    'temp_files' => tr('临时文件'),
    'opened_files' => tr('外部打开文件缓存'),
    'library_snapshot' => tr('曲库快照'),
    'library_db' => tr('曲库数据库'),
    _ => id,
  };

  String _categoryDesc(String id) => switch (id) {
    'stream_cache' => tr('在线播放边听边下的临时音源文件'),
    'remote_audio' => tr('网络存储（WebDAV 等）远程音频缓存'),
    'video_background' => tr('插件视频背景与 MV 缓存文件'),
    'cover_cache' => tr('本地与远端曲目的缩略图、高清封面及索引'),
    'online_images' => tr('歌单、艺人等网络图片缓存'),
    'artwork_cache' => tr('通知栏与播放器网络封面缓存'),
    'sheet_cache' => tr('在线歌单详情离线缓存'),
    'temp_files' => tr('解密临时文件及零散缓存（不含上方专属分类）'),
    'opened_files' => tr('从外部打开音乐时生成的临时副本'),
    'library_snapshot' => tr('曲库启动快照，清理后下次启动自动重建'),
    'library_db' => tr('本地曲库与歌单数据库，不会被自动清理'),
    _ => '',
  };

  IconData _categoryIcon(String id) => switch (id) {
    'stream_cache' => Icons.cloud_download_outlined,
    'remote_audio' => Icons.cloud_queue_outlined,
    'video_background' => Icons.videocam_outlined,
    'cover_cache' => Icons.image_outlined,
    'online_images' => Icons.photo_library_outlined,
    'artwork_cache' => Icons.album_outlined,
    'sheet_cache' => Icons.queue_music_outlined,
    'temp_files' => Icons.folder_delete_outlined,
    'opened_files' => Icons.open_in_new_outlined,
    'library_snapshot' => Icons.bookmark_outlined,
    'library_db' => Icons.storage_outlined,
    _ => Icons.folder_outlined,
  };

  Future<bool> _confirm(String title, String content) async {
    final result = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('确定')),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _clearCategory(StorageCategoryInfo cat) async {
    if (_busyId != null || !cat.clearable || cat.bytes == 0) return;
    final ok = await _confirm(
      tr('清理{name}', {'name': _categoryLabel(cat.id)}),
      tr('将删除该类缓存（{size}），不影响本地音乐文件与歌单。若正在播放相关在线内容，可能会短暂中断。', {
        'size': formatStorageBytes(cat.bytes),
      }),
    );
    if (!ok || !mounted) return;
    setState(() => _busyId = cat.id);
    try {
      final result = await ref
          .read(storageManagementServiceProvider)
          .clearCategory(cat.id);
      if (!mounted) return;
      if (result.ok) {
        showXianYuToast(
          context,
          tr('已清理 {size}', {'size': formatStorageBytes(result.freedBytes)}),
        );
      } else {
        showXianYuToast(
          context,
          tr('已清理 {size}，但 {n} 个文件未能删除', {
            'size': formatStorageBytes(result.freedBytes),
            'n': '${result.failedFiles}',
          }),
        );
      }
    } catch (e) {
      AppLog.warn('storage', '清理 ${cat.id} 失败: $e');
      if (mounted) {
        showXianYuToast(context, tr('清理失败：{e}', {'e': '$e'}));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
      await _load();
    }
  }

  Future<void> _clearAll() async {
    if (_busyId != null) return;
    final report = _report;
    if (report == null || report.clearableBytes == 0) return;
    final ok = await _confirm(
      tr('一键清理全部缓存'),
      tr('将清理全部可安全清理的缓存（约 {size}），并重置封面索引。不会删除本地音乐文件、歌单或数据库。', {
        'size': formatStorageBytes(report.clearableBytes),
      }),
    );
    if (!ok || !mounted) return;
    setState(() => _busyId = 'all');
    try {
      final result = await ref
          .read(storageManagementServiceProvider)
          .clearAll();
      if (!mounted) return;
      if (result.allOk) {
        showXianYuToast(
          context,
          tr('已清理 {size}', {'size': formatStorageBytes(result.freedBytes)}),
        );
      } else {
        showXianYuToast(
          context,
          tr('已清理 {size}，但 {n} 个文件未能删除', {
            'size': formatStorageBytes(result.freedBytes),
            'n': '${result.failedFiles}',
          }),
        );
      }
    } catch (e) {
      AppLog.warn('storage', '一键清理缓存失败: $e');
      if (mounted) {
        showXianYuToast(context, tr('清理失败：{e}', {'e': '$e'}));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
      await _load();
    }
  }

  Future<void> _vacuum() async {
    if (_busyId != null) return;
    final ok = await _confirm(
      tr('压缩数据库'),
      tr('将整理曲库数据库文件以释放空间，不会删除歌曲或歌单。压缩期间请勿退出应用，且需要与数据库大小相近的临时磁盘空间。'),
    );
    if (!ok || !mounted) return;
    setState(() => _busyId = 'vacuum');
    try {
      final result = await ref
          .read(storageManagementServiceProvider)
          .vacuumDatabase();
      if (!mounted) return;
      showXianYuToast(
        context,
        tr('数据库已压缩，释放 {size}', {'size': formatStorageBytes(result.savedBytes)}),
      );
    } catch (e) {
      AppLog.warn('storage', '数据库压缩失败: $e');
      if (mounted) {
        showXianYuToast(context, tr('压缩失败：{e}', {'e': '$e'}));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
      await _load();
    }
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _summaryCard(BuildContext context, StorageReportInfo report) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _busyId != null;
    return Column(
      children: [
        frostedCardSurface(
          context: context,
          ref: ref,
          radius: 16,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('已用缓存'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            formatStorageBytes(report.totalBytes),
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            tr('其中可清理 {size}', {
                              'size': formatStorageBytes(report.clearableBytes),
                            }),
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: tr('刷新'),
                      onPressed: busy ? null : _load,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy || report.clearableBytes == 0
                            ? null
                            : _clearAll,
                        icon: _busyId == 'all'
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cleaning_services_outlined),
                        label: Text(tr('一键清理缓存')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : _vacuum,
                        icon: _busyId == 'vacuum'
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.compress_outlined),
                        label: Text(tr('压缩数据库')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _categoryTile(BuildContext context, StorageCategoryInfo cat) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _busyId != null;
    final isBusy = _busyId == cat.id;
    return ListTile(
      leading: Icon(_categoryIcon(cat.id)),
      title: Text(_categoryLabel(cat.id)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_categoryDesc(cat.id)),
          const SizedBox(height: 2),
          Text(
            tr('{n} 个文件', {'n': '${cat.files}'}),
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatStorageBytes(cat.bytes),
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (cat.clearable) ...[
            const SizedBox(width: 6),
            if (isBusy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              TextButton(
                onPressed: busy || cat.bytes == 0
                    ? null
                    : () => _clearCategory(cat),
                child: Text(tr('清理')),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _report == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    final report = _report;
    if (report == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error ?? tr('读取失败'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: Text(tr('重试'))),
            ],
          ),
        ),
      );
    }
    final grouped = report.grouped();
    final children = <Widget>[
      _summaryCard(context, report),
      if (error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            error,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      for (final group in _groupOrder)
        if ((grouped[group] ?? const <StorageCategoryInfo>[]).isNotEmpty) ...[
          _sectionHeader(context, _groupLabel(group)),
          CardGroup(
            children: [
              for (final cat in grouped[group]!) _categoryTile(context, cat),
            ],
          ),
        ],
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
        child: Text(
          tr('清理缓存不会删除本地音乐、歌单和设置。若播放中的在线歌曲被中断，重新播放即可重新缓存。'),
          style: TextStyle(
            fontSize: 11.5,
            color: Theme.of(
              context,
            ).colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
          ),
        ),
      ),
    ];

    if (widget.embedded) {
      final panelBand = landscapePanelBand(context, ref);
      return ListView(
        key: const PageStorageKey('storage-management'),
        padding: EdgeInsets.fromLTRB(16, panelBand + 8, 16, 24),
        children: children,
      );
    }
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            GlassTopBar.height(context),
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: children,
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: GlassTopBar(
            leading: const BackButton(),
            title: Text(tr('存储管理')),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return _buildBody(context);
    }
    final settings = ref.watch(settingsProvider).valueOrNull;
    final ready = settings != null;
    return Scaffold(
      backgroundColor: ready
          ? appScaffoldBackground(context, ref)
          : Theme.of(context).scaffoldBackgroundColor,
      resizeToAvoidBottomInset: false,
      body: _buildBody(context),
    );
  }
}
