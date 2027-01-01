part of 'library_folder_page.dart';

extension _LibraryFolderPageActions on _LibraryFolderPageState {
  /// 原生通道异常转可读文案：PlatformException 只保留 message/code，
  /// 避免出现「PlatformException(LIST_FAILED, …, null, null)」这类原始文本。
  String _importErrorText(Object e) {
    if (e is PlatformException) {
      final msg = (e.message ?? '').trim();
      return msg.isEmpty ? e.code : msg;
    }
    return '$e';
  }

  Future<void> _seedSandboxFolders() async {
    if (!PlatformCaps.supportsSandboxLibrary) return;
    final existing = ref.read(scanFoldersProvider).valueOrNull;
    if (existing == null || existing.isNotEmpty) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      for (final sub in const ['Downloads', 'Music']) {
        final dir = Directory(p.join(docs.path, sub));
        await dir.create(recursive: true);
        await ref.read(scanFoldersProvider.notifier).addFolder(dir.path);
      }
    } catch (e) {
      AppLog.warn('library', '初始化沙盒音乐目录失败: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    showXianYuToast(context, msg, duration: const Duration(seconds: 2));
  }

  /// 「导入文件夹」：
  /// - 鸿蒙：系统 folder picker 临时授权 → 递归列音频 → 复制进沙盒
  ///   `Music/<folderName>/`
  /// - iOS：目录选择器选一次 → 原生生成 security-scoped bookmark（持久
  ///   授权凭证）→ 登记扫描目录（直接扫原目录，不复制、不占双份空间）；
  ///   扫描/播放前按书签拉起访问授权，冷启动时自动恢复。
  Future<void> _importFolder() async {
    _pageSetState(() => _adding = true);
    try {
      // 目录授权模型决定走哪条原生通道（来自共享能力矩阵，不再写平台分支）
      if (PlatformCaps.libraryCaps.folderAccess == 'security_scope_bookmark') {
        final picked = await ref.read(iosFolderChannelProvider).pickFolder();
        if (picked == null || !mounted) return;
        // 先登记书签再拉起授权（ensureAccess 依赖书签存在）；解析出的
        // 真实路径可能与所选路径不同（iCloud 挂载点），书签同步到新 key
        await ref
            .read(iosFolderChannelProvider)
            .setBookmark(picked.path, picked.bookmark);
        final resolved =
            await ref
                .read(iosFolderChannelProvider)
                .ensureAccess(picked.path) ??
            picked.path;
        if (resolved != picked.path) {
          await ref
              .read(iosFolderChannelProvider)
              .setBookmark(resolved, picked.bookmark);
        }
        _toast(tr('已添加扫描目录，开始扫描'));
        await ref.read(scanFoldersProvider.notifier).addFolder(resolved);
        await _startScan();
        return;
      }
      final uri = await OhosFolderChannel.pickFolder();
      if (uri == null || !mounted) return;
      final docs = await getApplicationDocumentsDirectory();
      final segs = Uri.parse(uri).pathSegments.where((s) => s.isNotEmpty);
      final folderName = segs.isEmpty ? 'imported' : segs.last;
      final destDir = Directory(p.join(docs.path, 'Music', folderName));
      await destDir.create(recursive: true);
      final files = await OhosFolderChannel.listAudioFiles(
        uri,
        _LibraryFolderPageState._audioExts,
      );
      if (!mounted) return;
      if (files.isEmpty) {
        _toast(tr('该文件夹内没有受支持的音频文件'));
        return;
      }
      final imported = await OhosFolderChannel.importFiles(
        folderUri: uri,
        rels: [for (final f in files) f.rel],
        destDir: destDir.path,
      );
      if (!mounted) return;
      if (imported == 0) {
        _toast(tr('导入失败，文件可能已被移动或删除'));
        return;
      }
      _toast(tr('{n} 个文件已导入，开始扫描', {'n': imported}));
      await ref.read(scanFoldersProvider.notifier).addFolder(destDir.path);
      await _startScan();
    } catch (e) {
      _toast(_importErrorText(e));
    } finally {
      if (mounted) _pageSetState(() => _adding = false);
    }
  }

  Future<bool> _ensureStoragePermission() async {
    // 只有 SAF tree 模型需要 Android 媒体/存储运行时权限
    if (PlatformCaps.libraryCaps.folderAccess != 'saf_tree') return true;
    final sdkInt = await SafChannel.androidSdkInt();
    final perm = sdkInt >= 33 ? Permission.audio : Permission.storage;
    if (await perm.isGranted) return true;
    final status = await perm.request();
    if (!status.isPermanentlyDenied) return status.isGranted;
    await openAppSettings();
    // 先让出 800ms 完成切后台动画，再轮询回前台（60s 超时），复查前落窗 300ms 防 SAF 叠跳。
    await Future<void>.delayed(const Duration(milliseconds: 800));
    for (var w = 0; w < 60000 && mounted; w += 200) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return mounted && await perm.isGranted;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<void> _addFolder() async {
    if (_adding) return;
    if (!PlatformCaps.supportsFolderScan) {
      _toast(tr('当前平台不支持扫描本地文件夹'));
      return;
    }
    // 横屏：下钻到右列容器内嵌的目录勾选面板（与二级详情同机制），
    // 保存后面板自行 toast 并清 landscapeDetailProvider 回到本页
    if (ref.watch(landscapeLibraryProvider) != null) {
      ref.read(landscapeDetailProvider.notifier).state =
          const LandscapeFolderPickerDetail();
      return;
    }
    _pageSetState(() => _adding = true);
    try {
      if (PlatformCaps.libraryCaps.folderAccess == 'saf_tree') {
        final granted = await _ensureStoragePermission();
        if (!mounted) return;
        if (granted) {
          final count = await Navigator.of(context, rootNavigator: true)
              .push<int>(
                coverPageRoute<int>(context, (_) => const FolderPickerPage()),
              );
          if (count != null && count > 0 && mounted) {
            _toast(count > 1 ? '已添加 $count 个扫描目录' : tr('已添加扫描目录'));
          }
          return;
        }
        await _addFolderViaSaf(lockHeld: true);
        return;
      }
      final dir = await FilePicker.getDirectoryPath();
      if (dir == null) return;
      if (dir.startsWith('content://')) {
        _toast(tr('该位置无法直接访问，请选择本地存储（如音乐、Download）下的文件夹'));
        return;
      }
      await ref.read(scanFoldersProvider.notifier).addFolder(dir);
      _toast(tr('已添加扫描目录'));
    } catch (e) {
      _toast('添加失败：$e');
    } finally {
      if (mounted) _pageSetState(() => _adding = false);
    }
  }

  Future<void> _addFolderViaSaf({bool lockHeld = false}) async {
    if (_adding && !lockHeld) return;
    if (!lockHeld) _pageSetState(() => _adding = true);
    try {
      final treeUri = await SafChannel.chooseFolderTree();
      if (treeUri == null || treeUri.isEmpty) return;
      await SafChannel.persistPermission(treeUri);
      await ref.read(scanFoldersProvider.notifier).addFolder(treeUri);
      if (mounted) _toast('已添加扫描目录');
    } catch (e) {
      if (mounted) _toast(tr('添加失败：{e}', {'e': e}));
    } finally {
      if (!lockHeld && mounted) _pageSetState(() => _adding = false);
    }
  }

  Future<void> _reauthorize(String treeUri) async {
    _pageSetState(() => _adding = true);
    try {
      final newUri = await SafChannel.chooseFolderTree();
      if (newUri == null) return;
      await SafChannel.persistPermission(newUri);
      if (newUri != treeUri) {
        await SafChannel.releasePermission(treeUri);
        await ref.read(scanFoldersProvider.notifier).removeFolder(treeUri);
        await ref.read(scanFoldersProvider.notifier).addFolder(newUri);
      }
      if (mounted) _toast(tr('重新授权成功'));
    } catch (e) {
      if (mounted) _toast(tr('重新授权失败：{e}', {'e': e}));
    } finally {
      if (mounted) _pageSetState(() => _adding = false);
    }
  }

  Future<void> _removeFolder(String path) async {
    final name = await _friendlyFolderName(path);
    if (!mounted) return;
    final ok = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('移除扫描目录')),
        content: Text(tr('确定移除该目录吗？\n{name}', {'name': name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('移除')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(scanFoldersProvider.notifier).removeFolder(path);
      if (SafChannel.isSafTree(path)) {
        await SafChannel.releasePermission(path);
      }
      if (PlatformCaps.libraryCaps.folderAccess == 'security_scope_bookmark') {
        await ref.read(iosFolderChannelProvider).removeBookmark(path);
      }
      _toast(tr('已移除'));
    } catch (e) {
      _toast(tr('移除失败：{e}', {'e': e}));
    }
  }

  Future<void> _importAsPlaylist(FolderNodeData node) async {
    final count = await ref
        .read(libraryProvider.notifier)
        .importFolderAsPlaylist(node.path);
    if (!mounted) return;
    final name = node.name.isNotEmpty ? node.name : node.path.split('/').last;
    showXianYuToast(
      context,
      count > 0
          ? tr('已将 {n} 首歌曲导入到歌单「{name}」', {'n': count, 'name': name})
          : tr('「{name}」下没有可导入的歌曲', {'name': name}),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _onRefresh() => _startScan();

  Future<void> _startScan() async {
    if (_scanning) return;
    final localFolders =
        ref.read(scanFoldersProvider).valueOrNull ?? const <ScanFolder>[];
    final remoteSources = ref.read(remoteLibraryProvider).sources;
    if (localFolders.isEmpty && remoteSources.isEmpty) {
      showXianYuToast(context, tr('请先添加本地或远程文件夹，再开始扫描'));
      return;
    }
    _pageSetState(() => _scanning = true);
    try {
      final count = await ref.read(libraryProvider.notifier).scanAllFolders();
      if (!mounted) return;
      showXianYuToast(
        context,
        tr('扫描完成，共 {n} 首', {'n': count}),
        duration: const Duration(seconds: 2),
      );
    } catch (e) {
      AppLog.warn('library', '一键扫描失败: $e');
      if (!mounted) return;
      showXianYuToast(
        context,
        tr('扫描失败：{e}', {'e': e}),
        duration: const Duration(seconds: 4),
      );
    } finally {
      if (mounted) _pageSetState(() => _scanning = false);
    }
  }

  Future<void> _pickMinDuration(int cur) async {
    final choice = await showSheetDialog<int>(
      context,
      (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('按时长过滤'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                tr('过滤掉时长小于阈值的音频文件，重新扫描后生效'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.outline,
                ),
              ),
              const SizedBox(height: 12),
              for (final v in const [0, 10, 30, 60])
                ListTile(
                  title: Text(switch (v) {
                    0 => tr('不排除'),
                    _ => tr('{v} 秒', {'v': v}),
                  }),
                  trailing: cur == v
                      ? Icon(
                          Icons.check,
                          color: Theme.of(ctx).colorScheme.primary,
                        )
                      : null,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => Navigator.pop(ctx, v),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice > 0) _lastDuration = choice;
    await ref
        .read(settingsProvider.notifier)
        .setLibraryMinDurationSeconds(choice);
  }

  Future<void> _pickMinFileSize(double cur) async {
    final choice = await showSheetDialog<double>(
      context,
      (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('按文件大小过滤'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                tr('过滤掉小于阈值的音频文件，重新扫描后生效'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.outline,
                ),
              ),
              const SizedBox(height: 12),
              for (final v in const [0.0, 1.0, 2.0, 5.0, 10.0])
                ListTile(
                  title: Text(v <= 0 ? tr('不排除') : '${v.toInt()} MB'),
                  trailing: cur == v
                      ? Icon(
                          Icons.check,
                          color: Theme.of(ctx).colorScheme.primary,
                        )
                      : null,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => Navigator.pop(ctx, v),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice > 0) _lastFileSizeMb = choice;
    await ref.read(settingsProvider.notifier).setLibraryMinFileSizeMb(choice);
  }
}
