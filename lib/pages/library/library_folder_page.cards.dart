part of 'library_folder_page.dart';

/// 网盘入口卡：逐个已绑定账号直达浏览页，无绑定时引导去绑定页。
/// 已绑定网盘卡：横屏文件夹页里点网盘项内嵌到右列展示已选文件夹
/// （桌面端树形态）；竖屏保持点按直接打开全盘浏览页
class _CloudDrivesCard extends ConsumerStatefulWidget {
  const _CloudDrivesCard({this.selectedKey, this.onSelect, this.rev});

  /// 当前右列正在展示的网盘键（'providerId|accountId'），null = 未选中
  final String? selectedKey;

  /// 横屏点选回调：传入网盘项 = 展示其已选文件夹，传 null = 收起。
  /// 竖屏不传，保持原全屏浏览行为
  final ValueChanged<MapEntry<CloudProvider, CloudAccount>?>? onSelect;

  /// 已选文件夹版本号：右列选择器保存/移除后变化，据此重读计数
  final int? rev;

  @override
  ConsumerState<_CloudDrivesCard> createState() => _CloudDrivesCardState();
}

class _CloudDrivesCardState extends ConsumerState<_CloudDrivesCard> {
  List<MapEntry<CloudProvider, CloudAccount>> _bound = const [];
  Map<String, int> _selectedCounts = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant _CloudDrivesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rev != oldWidget.rev) _reload();
  }

  Future<void> _reload() async {
    final bound = <MapEntry<CloudProvider, CloudAccount>>[];
    final counts = <String, int>{};
    for (final p in ref.read(cloudProvidersProvider)) {
      final accounts = await ref
          .read(cloudCredentialsStoreProvider)
          .accountsFor(p.id);
      for (final a in accounts) {
        bound.add(MapEntry(p, a));
        final selected = await ref
            .read(cloudFolderSelectionStoreProvider)
            .pathsFor(p.id, a.accountId);
        counts['${p.id}|${a.accountId}'] = selected.length;
      }
    }
    if (!mounted) return;
    setState(() {
      _bound = bound;
      _selectedCounts = counts;
      _loading = false;
    });
  }

  /// 浏览页返回后重载，反映绑定变化
  Future<void> _openBrowser(CloudProvider p, CloudAccount a) async {
    await context.push('/cloud/browser/${p.id}?account=${a.accountId}');
    _reload();
  }

  Future<void> _openBind() async {
    // 横屏：内嵌右容器详情面板，面板收起后重读绑定列表；竖屏走路由
    if (useLandscape(ref)) {
      ProviderSubscription<LandscapeDetail?>? sub;
      sub = ref.listenManual(landscapeDetailProvider, (prev, next) {
        if (next != null) return;
        sub?.close();
        _reload();
      });
      ref.read(landscapeDetailProvider.notifier).state =
          const LandscapeCloudManageDetail();
      return;
    }
    await context.push('/cloud');
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final card = Material(
      color: appCardFill(context, ref),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide.none,
      ),
      child: _loading
          ? ListTile(
              leading: Icon(Icons.cloud_outlined, color: scheme.primary),
              title: Text(tr('网盘')),
            )
          : Column(
              children: [
                for (final e in _bound)
                  Builder(
                    builder: (context) {
                      final key = '${e.key.id}|${e.value.accountId}';
                      final count = _selectedCounts[key] ?? 0;
                      final inline = widget.onSelect != null;
                      final selected = inline && widget.selectedKey == key;
                      return ListTile(
                        selected: selected,
                        leading: Icon(
                          Icons.cloud_outlined,
                          color: scheme.primary,
                        ),
                        title: Text(e.key.displayName),
                        subtitle: Text(
                          // 桌面端树形态：已选文件夹数；未选时展示账号昵称
                          count > 0
                              ? tr('{n} 个文件夹', {'n': '$count'})
                              : e.value.nickname,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        trailing: Icon(
                          selected ? Icons.expand_less : Icons.chevron_right,
                          color: scheme.outline,
                        ),
                        onTap: () => inline
                            ? widget.onSelect!(selected ? null : e)
                            : _openBrowser(e.key, e.value),
                      );
                    },
                  ),
                ListTile(
                  leading: Icon(
                    _bound.isEmpty ? Icons.add_link : Icons.settings_outlined,
                    color: scheme.primary,
                  ),
                  title: Text(_bound.isEmpty ? tr('绑定网盘') : tr('管理网盘')),
                  subtitle: _bound.isEmpty
                      ? Text(
                          tr('绑定后可在此浏览网盘音乐'),
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : null,
                  trailing: Icon(Icons.chevron_right, color: scheme.outline),
                  onTap: _openBind,
                ),
              ],
            ),
    );
    return PressableScale(child: card);
  }
}

/// 横屏文件夹页右列：单个网盘的已选文件夹管理（对齐桌面端树形态——
/// 网盘节点下直接列出已选文件夹，点选择器保存/移除后经 onChanged
/// 通知宿主 bump rev，左右两列同步重读）。
class _CloudSelectedFoldersPane extends ConsumerStatefulWidget {
  const _CloudSelectedFoldersPane({
    super.key,
    required this.drive,
    required this.rev,
    required this.onClose,
    required this.onChanged,
  });

  final MapEntry<CloudProvider, CloudAccount> drive;
  final int rev;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  @override
  ConsumerState<_CloudSelectedFoldersPane> createState() =>
      _CloudSelectedFoldersPaneState();
}

class _CloudSelectedFoldersPaneState
    extends ConsumerState<_CloudSelectedFoldersPane> {
  List<String> _paths = const [];
  Map<String, String> _names = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CloudSelectedFoldersPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rev != widget.rev) _load();
  }

  Future<void> _load() async {
    final p = widget.drive.key;
    final a = widget.drive.value;
    final paths = await ref
        .read(cloudFolderSelectionStoreProvider)
        .pathsFor(p.id, a.accountId);
    final names = await ref
        .read(cloudFolderNameCacheProvider)
        .namesFor(p.id, a.accountId);
    if (!mounted) return;
    setState(() {
      _paths = paths;
      _names = names;
      _loading = false;
    });
  }

  /// id 型盘的 path 是 id 串：优先名称缓存，回退末段/原串
  String _nameOf(String path) {
    final n = _names[path];
    if (n != null && n.isNotEmpty) return n;
    final idx = path.lastIndexOf('/');
    return idx >= 0 && idx < path.length - 1 ? path.substring(idx + 1) : path;
  }

  Future<void> _remove(String path) async {
    final p = widget.drive.key;
    final a = widget.drive.value;
    await ref
        .read(cloudFolderSelectionStoreProvider)
        .setPaths(p.id, a.accountId, _paths.where((e) => e != path).toList());
    widget.onChanged();
  }

  Future<void> _pick() async {
    final p = widget.drive.key;
    final a = widget.drive.value;
    // 横屏：内嵌右容器详情面板，面板收起后通知宿主刷新；竖屏走路由
    if (useLandscape(ref)) {
      ProviderSubscription<LandscapeDetail?>? sub;
      sub = ref.listenManual(landscapeDetailProvider, (prev, next) {
        if (next != null) return;
        sub?.close();
        widget.onChanged();
      });
      ref.read(landscapeDetailProvider.notifier).state =
          LandscapeCloudPickerDetail(providerId: p.id, accountId: a.accountId);
      return;
    }
    await context.push('/cloud/folder-picker/${p.id}?account=${a.accountId}');
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playerVisible = ref.watch(
      playerProvider.select((s) => s.current != null),
    );
    final bottomPad =
        (playerVisible ? 92.0 : 16.0) + MediaQuery.paddingOf(context).bottom;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        8,
        8,
        16,
        0,
      ).copyWith(bottom: bottomPad),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        // 标题行：收起 + 网盘名 + 选择文件夹入口
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: tr('返回本地目录'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '${widget.drive.key.displayName} · ${tr('已选文件夹')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _loading ? null : _pick,
                icon: const Icon(Icons.folder_open, size: 18),
                label: Text(tr('选择文件夹'), style: const TextStyle(fontSize: 13)),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(0, 34),
                ),
              ),
            ],
          ),
        ),
        Material(
          color: appCardFill(context, ref),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide.none,
          ),
          child: _loading
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                )
              : _paths.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 28,
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.folder_off_outlined,
                        size: 28,
                        color: scheme.outline,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        tr('未选择文件夹'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('未选择时将扫描整个网盘，点右上角「选择文件夹」可缩小范围'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    for (final path in _paths)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          Icons.folder_outlined,
                          color: scheme.primary,
                        ),
                        title: Text(
                          _nameOf(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: tr('移除'),
                          icon: const Icon(Icons.delete_outline, size: 20),
                          color: scheme.error,
                          onPressed: () => _remove(path),
                        ),
                      ),
                  ],
                ),
        ),
        if (!_loading && _paths.isNotEmpty) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 13, color: scheme.outline),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    tr('范围内的文件夹才会进入「网盘音乐」列表'),
                    style: TextStyle(fontSize: 11.5, color: scheme.outline),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
