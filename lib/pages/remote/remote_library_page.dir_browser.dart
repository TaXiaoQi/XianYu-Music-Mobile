part of 'remote_library_page.dart';

class _RemoteDirBrowserSheet extends StatefulWidget {
  const _RemoteDirBrowserSheet({
    required this.fetcher,
    required this.initialPath,
  });

  final Future<List<RemoteDirEntryInfo>> Function(String path) fetcher;
  final String initialPath;

  @override
  State<_RemoteDirBrowserSheet> createState() => _RemoteDirBrowserSheetState();
}

class _RemoteDirBrowserSheetState extends State<_RemoteDirBrowserSheet> {
  late String _path = widget.initialPath;
  List<RemoteDirEntryInfo> _dirs = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.fetcher(_path);
      if (!mounted) return;
      final dirs = entries.where((e) => e.isDir).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      setState(() => _dirs = dirs);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = tr('加载失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _parentPath {
    var p = _path;
    if (p.isEmpty || p == '/') return '/';
    if (p.endsWith('/')) p = p.substring(0, p.length - 1);
    final idx = p.lastIndexOf('/');
    return idx <= 0 ? '/' : p.substring(0, idx);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('选择根目录'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (_path != '/' && _path.isNotEmpty)
                    PressableScale(
                      pressScale: 0.88,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.arrow_upward, size: 20),
                        tooltip: tr('上级目录'),
                        onPressed: _loading
                            ? null
                            : () {
                                setState(() => _path = _parentPath);
                                _load();
                              },
                      ),
                    ),
                  Expanded(
                    child: Text(
                      _path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // 固定高列表区：外层统一滚动后无需 Flexible 包裹（无界 Column 下
        // flex 会抛异常），SizedBox 直接给出 320 高视口
        SizedBox(
          width: double.maxFinite,
          height: 320,
          child: _loading
              ? const Center(
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                )
              : _error != null
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Center(
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: scheme.error),
                    ),
                  ),
                )
              : _dirs.isEmpty
              ? Center(
                  child: Text(
                    tr('此目录下没有子目录'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: _dirs.length,
                  itemBuilder: (_, i) {
                    final dir = _dirs[i];
                    return PressableScale(
                      child: ListTile(
                        dense: true,
                        leading: Icon(
                          Icons.folder_outlined,
                          size: 22,
                          color: scheme.primary,
                        ),
                        title: Text(
                          dir.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () {
                          setState(() => _path = dir.remotePath);
                          _load();
                        },
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            children: [
              Expanded(
                child: PressableScale(
                  pressScale: 0.92,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('取消')),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: PressableScale(
                  pressScale: 0.92,
                  child: FilledButton.icon(
                    onPressed: _loading
                        ? null
                        : () => Navigator.pop(context, _path),
                    icon: const Icon(Icons.check, size: 18),
                    label: Text(tr('选择此目录')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
