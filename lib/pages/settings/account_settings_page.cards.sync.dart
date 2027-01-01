part of 'account_settings_page.dart';

class _ManualSyncCard extends ConsumerWidget {
  const _ManualSyncCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(
      syncProvider.select(
        (s) => (s.playlistSync, s.favoritesSync, s.pluginSync, s.settingsSync),
      ),
    );

    return _GlassCard(
      children: [
        _SyncActionTile(
          title: tr('歌单'),
          state: sync.$1,
          onUpload: () => _confirmOverwriteSync(
            context,
            title: '覆盖上传歌单',
            message: '将用本地歌单全量覆盖云端，云端多出的歌单会被移除，操作不可逆，确定继续吗？',
            compare: () => _playlistCompareStats(ref),
            action: () => _runManualSync(
              context,
              label: tr('正在上传歌单...'),
              cancellable: false,
              pick: (s) => s.playlistSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {
                  SyncV3Domain.playlists,
                  SyncV3Domain.playlistSongs,
                },
                forceUpload: true,
              ),
            ),
          ),
          onDownload: () => _confirmOverwriteSync(
            context,
            title: '覆盖下载歌单',
            message: '将用云端歌单全量覆盖本地，本地多出的歌单会被移除，操作不可逆，确定继续吗？',
            compare: () => _playlistCompareStats(ref),
            sourceIsCloud: true,
            action: () => _runManualSync(
              context,
              label: tr('正在下载歌单...'),
              cancellable: false,
              pick: (s) => s.playlistSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {},
                resetPullDomains: const {
                  SyncV3Domain.playlists,
                  SyncV3Domain.playlistSongs,
                },
              ),
            ),
          ),
        ),
        _SyncActionTile(
          title: tr('收藏'),
          state: sync.$2,
          onUpload: () => _confirmOverwriteSync(
            context,
            title: '覆盖上传收藏',
            message: '将用本地收藏全量覆盖云端，云端多出的收藏会被移除，操作不可逆，确定继续吗？',
            compare: () => _favoritesCompareStats(ref),
            action: () => _runManualSync(
              context,
              label: tr('正在上传收藏...'),
              cancellable: false,
              pick: (s) => s.favoritesSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {SyncV3Domain.favorites},
                forceUpload: true,
              ),
            ),
          ),
          onDownload: () => _confirmOverwriteSync(
            context,
            title: '覆盖下载收藏',
            message: '将用云端收藏全量覆盖本地，本地多出的收藏会被移除，操作不可逆，确定继续吗？',
            compare: () => _favoritesCompareStats(ref),
            sourceIsCloud: true,
            action: () => _runManualSync(
              context,
              label: tr('正在下载收藏...'),
              cancellable: false,
              pick: (s) => s.favoritesSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {},
                resetPullDomains: const {SyncV3Domain.favorites},
              ),
            ),
          ),
        ),
        _SyncActionTile(
          title: tr('插件'),
          state: sync.$3,
          onUpload: () => _confirmOverwriteSync(
            context,
            title: '覆盖上传插件',
            message: '将用本地插件全量覆盖云端，云端多出的插件与订阅会被移除，操作不可逆，确定继续吗？',
            compare: () => _pluginsCompareStats(ref),
            action: () => _runManualSync(
              context,
              label: tr('正在上传插件...'),
              cancellable: true,
              pick: (s) => s.pluginSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {
                  SyncV3Domain.plugins,
                  SyncV3Domain.subscriptions,
                },
                forceUpload: true,
              ),
            ),
          ),
          onDownload: () => _confirmOverwriteSync(
            context,
            title: '覆盖下载插件',
            message: '将清空本地插件与订阅，并按云端内容重新安装，操作不可逆，确定继续吗？',
            compare: () => _pluginsCompareStats(ref),
            sourceIsCloud: true,
            action: () => _runManualSync(
              context,
              label: tr('正在恢复插件...'),
              cancellable: true,
              pick: (s) => s.pluginSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {},
                resetPullDomains: const {
                  SyncV3Domain.plugins,
                  SyncV3Domain.subscriptions,
                },
              ),
            ),
          ),
        ),
        _SyncActionTile(
          title: tr('设置'),
          state: sync.$4,
          onUpload: () => _confirmOverwriteSync(
            context,
            title: '覆盖上传设置',
            message: '将用本地设置覆盖云端设置，操作不可逆，确定继续吗？',
            action: () => _runManualSync(
              context,
              label: tr('正在上传设置...'),
              cancellable: false,
              pick: (s) => s.settingsSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {SyncV3Domain.settings},
                forceUpload: true,
              ),
            ),
          ),
          onDownload: () => _confirmOverwriteSync(
            context,
            title: '覆盖下载设置',
            message: '将用云端设置覆盖本地设置，操作不可逆，确定继续吗？',
            action: () => _runManualSync(
              context,
              label: tr('正在下载设置...'),
              cancellable: false,
              pick: (s) => s.settingsSync,
              action: (m) => ref.read(syncV3RunProvider)(
                uploadDomains: const {},
                resetPullDomains: const {SyncV3Domain.settings},
              ),
            ),
          ),
        ),
        // 网盘账号无手动同步按钮（对齐桌面端）：登录后变更实时触发上传
      ],
    );
  }
}

class _AutoSyncCard extends ConsumerWidget {
  const _AutoSyncCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(syncProvider.notifier);
    final config = ref.watch(syncProvider.select((s) => s.autoSyncConfig));
    final upload = ref.watch(syncProvider.select((s) => s.uploadConfig));

    return _GlassCard(
      children: [
        _SwitchTile(
          title: tr('启用自动同步'),
          subtitle: tr('后台定时增量同步'),
          value: config.enabled,
          onChanged: (v) =>
              notifier.updateAutoSyncConfig(config.copyWith(enabled: v)),
        ),
        // 自动同步内容开关（对齐桌面端）：随「启用自动同步」展开/收起，仅约束自动同步范围，手动同步不受限制
        if (config.enabled) ...[
          _SwitchTile(
            title: tr('歌单'),
            subtitle: tr('自动同步本地创建与编辑的歌单'),
            value: upload.playlists,
            onChanged: (v) =>
                notifier.updateUploadConfig(upload.copyWith(playlists: v)),
          ),
          _SwitchTile(
            title: tr('收藏'),
            subtitle: tr('自动同步我的收藏歌曲'),
            value: upload.favorites,
            onChanged: (v) =>
                notifier.updateUploadConfig(upload.copyWith(favorites: v)),
          ),
          _SwitchTile(
            title: tr('插件'),
            subtitle: tr('自动同步已安装的插件配置'),
            value: upload.plugins,
            onChanged: (v) =>
                notifier.updateUploadConfig(upload.copyWith(plugins: v)),
          ),
          _SwitchTile(
            title: tr('本地设置'),
            subtitle: tr('自动同步播放设置、歌词设置等偏好配置'),
            value: upload.settings,
            onChanged: (v) =>
                notifier.updateUploadConfig(upload.copyWith(settings: v)),
          ),
          _DropdownTile(
            title: tr('同步间隔'),
            value: config.syncIntervalSeconds,
            values: const [1800, 3600, 7200, 21600],
            labels: [tr('30 分钟'), tr('1 小时'), tr('2 小时'), tr('6 小时')],
            onChanged: (v) => notifier.updateAutoSyncConfig(
              config.copyWith(syncIntervalSeconds: v),
            ),
          ),
          _DropdownTile(
            title: tr('繁忙延后上限'),
            value: config.maxDelayMinutes,
            values: const [15, 30, 60],
            labels: [tr('15 分钟'), tr('30 分钟'), tr('1 小时')],
            onChanged: (v) => notifier.updateAutoSyncConfig(
              config.copyWith(maxDelayMinutes: v),
            ),
          ),
        ],
      ],
    );
  }
}

class _GlassCard extends ConsumerWidget {
  const _GlassCard({required this.children});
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
            indent: 58,
            endIndent: 14,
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
      child: Column(children: items),
    );
  }
}

class _SyncActionTile extends ConsumerWidget {
  const _SyncActionTile({
    required this.title,
    required this.state,
    required this.onUpload,
    required this.onDownload,
  });

  final String title;
  final SyncItemState state;
  final VoidCallback onUpload;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final lastTimeStr = state.lastTime != null
        ? '${state.lastTime!.month.toString().padLeft(2, '0')}-${state.lastTime!.day.toString().padLeft(2, '0')} ${state.lastTime!.hour.toString().padLeft(2, '0')}:${state.lastTime!.minute.toString().padLeft(2, '0')}'
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Row(
                children: [
                  FilledButton.tonal(
                    onPressed: state.syncing ? null : onUpload,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(tr('上传'), style: const TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: state.syncing ? null : onDownload,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(tr('下载'), style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
          if (state.syncing)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              // 后台同步（登录同步/自动同步）与手动同步共用 syncing 标志，
              // 有来源标注时区分显示，避免误以为手动同步被自动调用
              child: Text(() {
                final bg = ref.watch(bgSyncSourceProvider);
                return bg != null ? '$bg中...' : tr('正在同步...');
              }(), style: const TextStyle(fontSize: 12, color: Colors.blue)),
            )
          else if (state.lastSummary != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tr('上次：{summary}{time}', {
                  'summary': state.lastSummary ?? '',
                  'time': lastTimeStr != null ? ' · $lastTimeStr' : '',
                }),
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                ),
              ),
            ),
          if (state.errors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                state.errors.first,
                style: TextStyle(fontSize: 12, color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 11)),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _DropdownTile extends StatelessWidget {
  const _DropdownTile({
    required this.title,
    required this.value,
    required this.values,
    required this.labels,
    required this.onChanged,
  });
  final String title;
  final int value;
  final List<int> values;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = values.contains(value) ? value : values.first;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('后台定时增量同步时使用'),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<int>(
            value: v,
            underline: const SizedBox.shrink(),
            items: [
              for (var i = 0; i < values.length; i++)
                DropdownMenuItem(value: values[i], child: Text(labels[i])),
            ],
            onChanged: (nv) {
              if (nv != null) onChanged(nv);
            },
          ),
        ],
      ),
    );
  }
}
