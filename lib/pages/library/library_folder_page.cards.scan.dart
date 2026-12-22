part of 'library_folder_page.dart';

class _ScanHero extends StatelessWidget {
  const _ScanHero({
    required this.scanning,
    required this.onScan,
    this.onSafFallback,
  });

  final bool scanning;
  final VoidCallback onScan;
  final VoidCallback? onSafFallback;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final light = Color.lerp(scheme.primary, Colors.white, 0.35)!;
    return Column(
      children: [
        const SizedBox(height: 20),
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: const Alignment(-0.3, -0.4),
              colors: [light, scheme.primary],
            ),
            boxShadow: [
              BoxShadow(
                color: scheme.primary.withValues(alpha: 0.35),
                blurRadius: 22,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(
            Icons.library_music_rounded,
            color: Colors.white,
            size: 40,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          tr('一键扫描手机内的歌曲文件'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: 220,
          height: 46,
          child: FilledButton(
            onPressed: scanning ? null : onScan,
            style: FilledButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
              shape: const StadiumBorder(),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (scanning)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  const Icon(Icons.play_arrow_rounded, size: 22),
                const SizedBox(width: 6),
                Text(
                  scanning ? tr('正在扫描…') : tr('开始扫描'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (onSafFallback != null) ...[
          const SizedBox(height: 4),
          TextButton(
            onPressed: onSafFallback,
            style: TextButton.styleFrom(
              foregroundColor: scheme.primary,
              textStyle: const TextStyle(fontSize: 12),
            ),
            child: Text(tr('看不到部分歌曲？试试系统选择器添加目录')),
          ),
        ],
      ],
    );
  }
}

class _FilterCard extends ConsumerWidget {
  const _FilterCard({
    required this.minDuration,
    required this.minFileSizeMb,
    required this.onToggle,
    required this.onPick,
    required this.onToggleSize,
    required this.onPickSize,
  });

  final int minDuration;
  final double minFileSizeMb;
  final ValueChanged<bool> onToggle;
  final VoidCallback onPick;
  final ValueChanged<bool> onToggleSize;
  final VoidCallback onPickSize;

  /// 1.0 → "1"，1.5 → "1.5"，避免界面上出现多余的 ".0"。
  static String _formatMb(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final card = Material(
      color: appCardFill(context, ref),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide.none,
      ),
      child: Column(
        children: [
          ListTile(
            leading: Icon(Icons.timer_outlined, color: scheme.primary),
            title: Text(tr('按时长过滤')),
            subtitle: Text(
              minDuration > 0
                  ? tr('已过滤时长小于 {n} 秒的音频文件', {'n': minDuration})
                  : tr('可过滤掉时长过短的音频文件（点按调整阈值）'),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            trailing: Switch(value: minDuration > 0, onChanged: onToggle),
            onTap: onPick,
          ),
          Divider(height: 1, indent: 56, color: scheme.outlineVariant),
          ListTile(
            leading: Icon(Icons.sd_storage_outlined, color: scheme.primary),
            title: Text(tr('按文件大小过滤')),
            subtitle: Text(
              minFileSizeMb > 0
                  ? tr('已过滤小于 {n} MB 的音频文件', {'n': _formatMb(minFileSizeMb)})
                  : tr('可过滤掉体积过小的音频文件（点按调整阈值）'),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            trailing: Switch(value: minFileSizeMb > 0, onChanged: onToggleSize),
            onTap: onPickSize,
          ),
        ],
      ),
    );
    return PressableScale(child: card);
  }
}

class _ScanFoldersCard extends ConsumerWidget {
  const _ScanFoldersCard({
    required this.folders,
    required this.lost,
    required this.adding,
    this.importMode = false,
    required this.onAdd,
    required this.onRemove,
    required this.onReauthorize,
  });

  final List<ScanFolder> folders;
  final List<String> lost;
  final bool adding;
  final bool importMode;

  /// 「+」添加目录：安卓走 SAF 树选择；沙盒模式（鸿蒙/iOS）走
  /// 文件夹选择（鸿蒙物化 / iOS 书签直读）。
  final VoidCallback? onAdd;
  final void Function(String path) onRemove;
  final void Function(String path) onReauthorize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: appCardFill(context, ref),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide.none,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(
              children: [
                Icon(
                  Icons.folder_copy_outlined,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  folders.isEmpty ? tr('音乐文件夹') : '音乐文件夹 · ${folders.length}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    tooltip: tr('添加文件夹'),
                    onPressed: onAdd,
                    icon: adding
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add),
                  ),
                ),
              ],
            ),
          ),
          if (folders.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Text(
                importMode
                    ? tr('点「+」添加音乐文件夹；已添加的文件夹会自动扫描入库')
                    : tr('还没有扫描目录，点击右上角「+」选择包含音乐的文件夹\n（仅首次需要授予音乐读取权限）'),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            )
          else
            for (var i = 0; i < folders.length; i++)
              Builder(
                builder: (context) {
                  final f = folders[i];
                  final isLost = lost.contains(f.path);
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      isLost ? Icons.folder_off : Icons.folder,
                      color: isLost ? scheme.error : scheme.primary,
                    ),
                    title: FutureBuilder<String>(
                      future: _friendlyFolderName(f.path),
                      builder: (context, snap) => Text(
                        snap.data ?? f.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    subtitle: isLost
                        ? Text(
                            tr('授权已失效，点击钥匙重新授权'),
                            style: TextStyle(fontSize: 12, color: scheme.error),
                          )
                        : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isLost)
                          PressableScale(
                            pressScale: 0.88,
                            child: IconButton(
                              tooltip: tr('重新授权'),
                              icon: Icon(
                                Icons.key,
                                color: scheme.error,
                                size: 20,
                              ),
                              onPressed: () => onReauthorize(f.path),
                            ),
                          ),
                        PressableScale(
                          pressScale: 0.88,
                          child: IconButton(
                            tooltip: tr('移除'),
                            icon: Icon(
                              Icons.delete_outline,
                              color: scheme.error,
                              size: 20,
                            ),
                            onPressed: () => onRemove(f.path),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
        ],
      ),
    );
  }
}

Future<String> _friendlyFolderName(String path) async {
  final hit = _folderNameCache[path];
  if (hit != null) return hit;
  if (!SafChannel.isSafTree(path)) return path;
  final name = await SafChannel.friendlyTreeName(path);
  _folderNameCache[path] = name;
  return name;
}

final BoundedCache<String, String> _folderNameCache = BoundedCache(256);

class _UnauthorizedBanner extends StatelessWidget {
  final List<String> lost;
  const _UnauthorizedBanner({required this.lost});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.folder_off, size: 20, color: scheme.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('{n} 个目录授权已失效，可在下方重新授权', {'n': lost.length}),
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onErrorContainer,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RemoteLibraryCard extends ConsumerWidget {
  const _RemoteLibraryCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    final card = Material(
      color: appCardFill(context, ref),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide.none,
      ),
      child: ListTile(
        leading: Icon(Icons.cloud_outlined, color: scheme.primary),
        title: Text(tr('远程音乐库 (WebDAV)')),
        subtitle: Text(
          tr('访问 WebDAV 服务器上的音乐资源'),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        trailing: Icon(Icons.chevron_right, color: scheme.outline),
        onTap: () {
          // 横屏：内嵌右容器详情面板；竖屏走路由
          if (useLandscape(ref)) {
            ref.read(landscapeDetailProvider.notifier).state =
                const LandscapeRemoteLibraryDetail();
          } else {
            context.push('/remote-library');
          }
        },
      ),
    );
    return PressableScale(child: card);
  }
}
