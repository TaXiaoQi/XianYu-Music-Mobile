part of 'account_settings_page.dart';

void _openSubPanel(BuildContext context, WidgetRef ref, String path) {
  if (MediaQuery.orientationOf(context) == Orientation.landscape) {
    ref.read(landscapeSettingsCategoryProvider.notifier).state = path;
  } else {
    context.push(path);
  }
}

/// 覆盖对比行：label 域名 / unit 计数单位 / cloud、local 双端数量
typedef OverwriteStatRow = ({String label, String unit, int cloud, int local});

/// 手动覆盖同步确认弹窗：手动按钮=强制覆盖（上传覆盖云端/下载覆盖本地），
/// 自动同步仍走对比合并。文案与桌面端 SettingsAccount 完全一致。
/// [compare] 在弹窗内异步取「云端 vs 本地」数量对比，取数失败仅提示、
/// 不阻断覆盖；[sourceIsCloud]=true 表示下载（云端是覆盖源），覆盖源
/// 全为 0 时红字警告"覆盖后将被清空"，避免云端空数据误覆盖本地。
Future<void> _confirmOverwriteSync(
  BuildContext context, {
  required String title,
  required String message,
  required Future<void> Function() action,
  Future<List<OverwriteStatRow>> Function()? compare,
  bool sourceIsCloud = false,
}) async {
  // Future 必须在 builder 外创建：弹窗路由的 widget 子树可能因
  // PredictiveBack 事件、MediaQuery 抖动等因素被重建，每次重建
  // 会重新调用 builder，compare?.call() 若在 builder 内会生成
  // 全新的 Future 对象，导致 FutureBuilder 从 done 重置回 waiting
  // —— 用户看到的就是「正在获取…」和覆盖文案之间疯狂来回抽搐。
  final compareFuture = compare?.call();
  final ok = await showPredictiveDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: SingleChildScrollView(
        child: _OverwriteConfirmBody(
          message: message,
          compareFuture: compareFuture,
          sourceIsCloud: sourceIsCloud,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('确认覆盖')),
        ),
      ],
    ),
  );
  if (ok == true) await action();
}

/// 手动同步进度浮层（桌面端同款「可取消的小进度提示」）：手动入口挂桥，
/// 插件域逐项推进文案与进度，取消后服务在下一项边界软停止（已完成项保留）；
/// 自动同步/登录同步不经过这里，保持静默只写行内状态
Future<void> _runManualSync(
  BuildContext context, {
  required String label,
  required bool cancellable,
  required SyncItemState Function(SyncState st) pick,
  required Future<void> Function(SyncManualCtx? manual) action,
}) async {
  // 跨域互斥：任一域在途时拒绝发起新同步（对齐桌面端 anyDomainSyncing），
  // 并发会互踩行内状态且进度消息串门
  final container = ProviderScope.containerOf(context, listen: false);
  final st0 = container.read(syncProvider);
  final busy =
      st0.playlistSync.syncing ||
      st0.favoritesSync.syncing ||
      st0.pluginSync.syncing ||
      st0.settingsSync.syncing;
  if (busy) {
    showXianYuToast(context, tr('已有同步任务进行中，请稍候'));
    return;
  }
  XianYuProgressToastHandle? toastRef;
  final manual = cancellable
      ? SyncManualCtx(
          onStep: (done, total, name) {
            toastRef?.update(
              tr('正在同步插件 "{name}" ({done}/{total})...', {
                'name': name,
                'done': done,
                'total': total,
              }),
              progress: done / total,
            );
          },
        )
      : null;
  final handle = showXianYuProgressToast(
    context,
    label,
    onCancel: manual == null ? null : () => manual.cancelled = true,
  );
  toastRef = handle;
  try {
    await action(manual);
    final st = container.read(syncProvider);
    final item = pick(st);
    if (manual?.cancelled == true) {
      handle.complete(tr('已取消同步'));
    } else if (item.errors.isNotEmpty) {
      handle.fail(item.errors.first);
    } else {
      handle.complete(item.lastSummary ?? tr('同步完成'));
    }
  } catch (_) {
    handle.fail(tr('同步失败，请稍后重试'));
  }
}

/// 歌单对比：本地读 PlaylistStore，云端走 file_sync_download 快照
Future<List<OverwriteStatRow>> _playlistCompareStats(WidgetRef ref) async {
  final local = await PlaylistStore().loadAll();
  final localSongs = local.fold<int>(0, (n, p) => n + p.songs.length);
  final data = await ref.read(accountApiProvider).fileSyncDownload();
  final cloudPls = jsonMapList(data?['playlists']);
  final cloudSongs = cloudPls.fold<int>(
    0,
    (n, pl) => n + ((pl['songs'] as List?) ?? const []).length,
  );
  return [
    (label: '歌单', unit: '个', cloud: cloudPls.length, local: local.length),
    (label: '歌曲', unit: '首', cloud: cloudSongs, local: localSongs),
  ];
}

/// 收藏对比
Future<List<OverwriteStatRow>> _favoritesCompareStats(WidgetRef ref) async {
  final localCount = ref.read(favoritesProvider).entries.length;
  final cloud = await ref.read(accountApiProvider).downloadFavorites();
  return [
    (label: '歌曲', unit: '首', cloud: cloud.favorites.length, local: localCount),
  ];
}

/// 插件对比（不含内置插件，口径与覆盖下载清除范围一致）
Future<List<OverwriteStatRow>> _pluginsCompareStats(WidgetRef ref) async {
  final localPlugins = ref
      .read(pluginManagerProvider)
      .sources
      .where((p) => !p.isBuiltin)
      .length;
  final localSubs = ref.read(pluginSubscriptionsProvider).length;
  final snapshot = await ref.read(accountApiProvider).downloadPluginSnapshot();
  return [
    (
      label: '插件',
      unit: '个',
      cloud: ((snapshot['plugins'] as List?) ?? const []).length,
      local: localPlugins,
    ),
    (
      label: '订阅',
      unit: '条',
      cloud: ((snapshot['subscriptions'] as List?) ?? const []).length,
      local: localSubs,
    ),
  ];
}
