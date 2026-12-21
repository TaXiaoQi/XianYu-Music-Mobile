part of 'settings_category_page.dart';

class _AppBackupGroup extends ConsumerStatefulWidget {
  const _AppBackupGroup();

  @override
  ConsumerState<_AppBackupGroup> createState() => _AppBackupGroupState();
}

class _AppBackupGroupState extends ConsumerState<_AppBackupGroup> {
  bool _busy = false;

  void _toast(String msg) {
    showXianYuToast(context, msg, duration: const Duration(seconds: 2));
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    final selection = await _pickExportSelection();
    if (selection == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final service = ref.read(appBackupProvider);
      final json = await service.exportJson(
        includePlaylists: selection.$1,
        includeFavorites: selection.$2,
        includePlugins: selection.$3,
        includeSettings: selection.$4,
      );

      if (SafChannel.isSupported) {
        final treeUri = await SafChannel.chooseFolderTree(persist: false);
        if (treeUri == null || !mounted) return;
        final docId = await SafChannel.createTreeFile(
          treeUri,
          backupFileName(),
          json,
        );
        if (!mounted) return;
        if (docId.isEmpty) {
          _toast(tr('导出失败：无法写入所选文件夹'));
          return;
        }
        final folder = await SafChannel.friendlyTreeName(treeUri);
        if (mounted) _toast(tr('备份已导出到 {folder}', {'folder': folder}));
        return;
      }

      final docs = await getApplicationDocumentsDirectory();
      final path = await writeBackupFile(docs.path, json);
      if (!mounted) return;
      _toast(tr('备份已导出'));
      try {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(path)], text: tr('弦予音乐应用备份')),
        );
      } on MissingPluginException {
        // 分享实现缺失：备份 JSON 已落盘，复制路径供用户自取
        await Clipboard.setData(ClipboardData(text: path));
        if (mounted) _toast(tr('分享面板不可用，文件已保存，路径已复制'));
      }
    } catch (e) {
      if (!mounted) return;
      _toast(tr('导出失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(bool, bool, bool, bool)?> _pickExportSelection() {
    var playlists = true;
    var favorites = true;
    var plugins = true;
    var settings = true;
    return showPredictiveDialog<(bool, bool, bool, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(tr('导出应用备份')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('选择要导出到备份文件的内容，可单独开关每一项。'),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              _backupCheck(
                tr('歌单'),
                playlists,
                true,
                (v) => setDialog(() => playlists = v ?? false),
              ),
              _backupCheck(
                tr('收藏'),
                favorites,
                true,
                (v) => setDialog(() => favorites = v ?? false),
              ),
              _backupCheck(
                tr('插件'),
                plugins,
                true,
                (v) => setDialog(() => plugins = v ?? false),
              ),
              _backupCheck(
                tr('设置'),
                settings,
                true,
                (v) => setDialog(() => settings = v ?? false),
              ),
            ],
          ),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('取消')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, (
                  playlists,
                  favorites,
                  plugins,
                  settings,
                )),
                child: Text(tr('导出')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _askBackupPassword() async {
    final controller = TextEditingController();
    try {
      return await showPredictiveDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('加密备份')),
          content: TextField(
            controller: controller,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(hintText: tr('输入导出时设置的密码')),
          ),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('取消')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  controller.text.isEmpty ? null : controller.text,
                ),
                child: Text(tr('确认')),
              ),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _importBackup() async {
    if (_busy) return;
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty) return;
      final file = files.first;

      String content = '';
      final path = file.path ?? '';
      if (path.isNotEmpty && await File(path).exists()) {
        content = await File(path).readAsString();
      } else {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          _toast(tr('无法读取所选文件'));
          return;
        }
        content = utf8.decode(bytes);
      }

      final service = ref.read(appBackupProvider);
      Map<String, dynamic> backup;
      try {
        backup = service.parse(content);
      } on BackupPasswordRequiredException {
        // 加密备份：先输入密码再解析
        final password = await _askBackupPassword();
        if (password == null) return;
        try {
          backup = service.parse(content, password: password);
        } on FormatException catch (e) {
          if (!mounted) return;
          _toast(e.message);
          return;
        }
      }
      final options = await _confirmBackupImport(service.summarize(backup));
      if (options == null) return;

      setState(() => _busy = true);
      final result = await service.import(
        backup,
        includePlaylists: options.$1,
        includeFavorites: options.$2,
        includePlugins: options.$3,
        includeSettings: options.$4,
      );
      if (!mounted) return;
      final parts = <String>[
        if (options.$1) tr('歌单 {n}', {'n': result.importedPlaylists}),
        if (options.$2) tr('收藏 {n}', {'n': result.importedFavorites}),
        if (options.$3)
          tr('插件 {n}', {'n': result.importedPlugins}) +
              (result.skippedPlugins > 0
                  ? tr('（跳过 {n}）', {'n': result.skippedPlugins})
                  : ''),
        if (options.$4 && result.settingsApplied) tr('设置'),
      ];
      _toast(
        parts.isEmpty
            ? tr('未导入任何内容')
            : tr('导入完成：{parts}', {'parts': parts.join('，')}),
      );
      if (result.errors.isNotEmpty && mounted) {
        await showPredictiveDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('部分内容导入失败')),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final e in result.errors)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(e, style: const TextStyle(fontSize: 12.5)),
                    ),
                ],
              ),
            ),
            actions: [
              PressableScale(
                pressScale: 0.92,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('知道了')),
                ),
              ),
            ],
          ),
        );
      }
    } on FormatException catch (e) {
      if (!mounted) return;
      _toast(e.message);
    } catch (e) {
      if (!mounted) return;
      _toast(tr('导入失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<(bool, bool, bool, bool)?> _confirmBackupImport(
    AppBackupSummary summary,
  ) {
    var playlists = true;
    var favorites = true;
    var plugins = true;
    var settings = false;
    return showPredictiveDialog<(bool, bool, bool, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(tr('导入应用备份')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (summary.createdAt.isNotEmpty)
                Text(
                  tr('备份时间：{time}', {
                    'time': summary.createdAt.length >= 19
                        ? summary.createdAt
                              .substring(0, 19)
                              .replaceAll('T', ' ')
                        : summary.createdAt,
                  }),
                  style: const TextStyle(fontSize: 12.5),
                ),
              const SizedBox(height: 6),
              Text(
                tr('歌单 {n} 个（{songs} 首）\n', {
                      'n': summary.playlistCount,
                      'songs': summary.totalSongs,
                    }) +
                    tr('收藏 {n} 首、收藏集 {m} 个\n', {
                      'n': summary.favoriteCount,
                      'm': summary.favoriteCollectionCount,
                    }) +
                    tr('插件 {n} 个', {'n': summary.pluginCount}) +
                    (summary.hasSettings ? tr('\n含设置') : ''),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              Text(tr('选择导入内容：'), style: TextStyle(fontSize: 12.5)),
              _backupCheck(
                tr('歌单'),
                playlists,
                summary.playlistCount > 0,
                (v) => setDialog(() => playlists = v ?? false),
              ),
              _backupCheck(
                tr('收藏'),
                favorites,
                summary.favoriteCount + summary.favoriteCollectionCount > 0,
                (v) => setDialog(() => favorites = v ?? false),
              ),
              _backupCheck(
                tr('插件'),
                plugins,
                summary.pluginCount > 0,
                (v) => setDialog(() => plugins = v ?? false),
              ),
              _backupCheck(
                tr('设置（覆盖当前设置）'),
                settings,
                summary.hasSettings,
                (v) => setDialog(() => settings = v ?? false),
              ),
            ],
          ),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('取消')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, (
                  playlists,
                  favorites,
                  plugins,
                  settings,
                )),
                child: Text(tr('导入')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backupCheck(
    String label,
    bool value,
    bool enabled,
    ValueChanged<bool?> onChanged,
  ) {
    return PressableScale(
      child: CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(label, style: const TextStyle(fontSize: 13.5)),
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trailing = _busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(Icons.chevron_right, size: 18, color: scheme.onSurfaceVariant);
    return _CardGroup(
      children: [
        PressableScale(
          child: ListTile(
            leading: const Icon(Icons.archive_outlined),
            title: Text(tr('导出应用备份')),
            subtitle: Text(tr('选择导出内容，每次指定文件夹保存')),
            trailing: trailing,
            onTap: _busy ? null : _exportBackup,
          ),
        ),
        PressableScale(
          child: ListTile(
            leading: const Icon(Icons.settings_backup_restore_outlined),
            title: Text(tr('导入应用备份')),
            subtitle: Text(tr('从备份文件恢复（支持选择导入内容）')),
            trailing: trailing,
            onTap: _busy ? null : _importBackup,
          ),
        ),
      ],
    );
  }
}
