part of 'deep_link_handler.dart';

Future<void> _playBySearch(
  ProviderContainer container,
  GoRouter router,
  String name,
  String artist,
  String source,
  int durationSec,
  Song? localSong,
) async {
  try {
    if (localSong != null) {
      AppLog.info('deeplink', '本地匹配命中分享曲: ${localSong.path}');
      final playerNotifier = container.read(playerProvider.notifier);
      try {
        await playerNotifier.playQueue([
          localSong.toQueueItem(),
        ], startIndex: 0);
      } catch (e) {
        AppLog.warn('deeplink', '本地播放分享曲失败: $e');
      }
      _openPlayerOnce(router);
      return;
    }

    final searchNotifier = container.read(onlineSearchProvider.notifier);
    final matchedPlugin = _matchPlugin(container, source);
    if (matchedPlugin != null) {
      final item = await _searchViaPlugin(
        container,
        matchedPlugin,
        name,
        artist,
      );
      if (item != null) {
        final playerNotifier = container.read(playerProvider.notifier);
        try {
          await playerNotifier.playQueue(
            [item],
            startIndex: 0,
            shareLinkPlayback: true,
          );
          _openPlayerOnce(router);
        } catch (e) {
          AppLog.warn('deeplink', '播放分享歌曲失败: $e');
          _openPlayerOnce(router);
        }
        return;
      }
    }

    final src = kOnlineSources.any((s) => s.id == source) ? source : 'kw';
    await searchNotifier.setSource(src);

    final keyword = artist.isEmpty ? name : '$name $artist';
    try {
      await searchNotifier.search(keyword);
    } catch (e) {
      AppLog.warn('deeplink', '分享歌曲在线搜索失败: $e');
      return;
    }

    final results = container.read(onlineSearchProvider).results;
    if (results.isEmpty) return;

    final index = _bestMatch(
      [for (final t in results) (t.title, t.artist)],
      name,
      artist,
    );
    final track = results[index];
    final playerNotifier = container.read(playerProvider.notifier);
    try {
      await playerNotifier.playQueue(
        [track.toQueueItem()],
        startIndex: 0,
        shareLinkPlayback: true,
      );
      _openPlayerOnce(router);
    } catch (e) {
      AppLog.warn('deeplink', '播放分享歌曲失败: $e');
      _openPlayerOnce(router);
    }
  } catch (e, st) {
    AppLog.warn('deeplink', '分享深链处理异常: $e\n$st');
  }
}

Future<void> _playNext(
  ProviderContainer container,
  OverlayState overlay,
  String name,
  String artist,
  String source,
  int durationSec,
  Song? localSong,
) async {
  try {
    final playerNotifier = container.read(playerProvider.notifier);
    if (localSong != null) {
      AppLog.info('deeplink', '本地匹配命中分享曲(下一首): ${localSong.path}');
      await playerNotifier.playNextShare(localSong.toQueueItem());
      showXianYuToastByOverlay(overlay, tr('已添加至下一首播放'));
      return;
    }

    final matchedPlugin = _matchPlugin(container, source);
    if (matchedPlugin != null) {
      final item = await _searchViaPlugin(
        container,
        matchedPlugin,
        name,
        artist,
      );
      if (item != null) {
        await playerNotifier.playNextShare(item);
        showXianYuToastByOverlay(overlay, tr('已添加至下一首播放'));
        return;
      }
    }

    final searchNotifier = container.read(onlineSearchProvider.notifier);
    final src = kOnlineSources.any((s) => s.id == source) ? source : 'kw';
    await searchNotifier.setSource(src);
    final keyword = artist.isEmpty ? name : '$name $artist';
    try {
      await searchNotifier.search(keyword);
    } catch (e) {
      AppLog.warn('deeplink', '分享歌曲在线搜索失败: $e');
      showXianYuToastByOverlay(overlay, tr('未找到分享的歌曲'));
      return;
    }
    final results = container.read(onlineSearchProvider).results;
    if (results.isEmpty) {
      showXianYuToastByOverlay(overlay, tr('未找到分享的歌曲'));
      return;
    }
    final index = _bestMatch(
      [for (final t in results) (t.title, t.artist)],
      name,
      artist,
    );
    final track = results[index];
    await playerNotifier.playNextShare(track.toQueueItem());
    showXianYuToastByOverlay(overlay, tr('已添加至下一首播放'));
  } catch (e, st) {
    AppLog.warn('deeplink', '添加到下一首播放异常: $e\n$st');
  }
}

void _openPlayerOnce(GoRouter router) {
  if (playerOpenNotifier.value) {
    return;
  }
  openPlayer();
}

Future<void> _importOpenedPlugin(
  ProviderContainer container,
  GoRouter router,
  String filePath,
  String rawName,
) async {
  AppLog.info('deeplink', '系统打开插件脚本: $filePath');
  try {
    final probe = File(filePath);
    if (await probe.length() > 8 * 1024 * 1024) {
      AppLog.warn('deeplink', '插件脚本文件过大，已拒绝导入');
      return;
    }
    final bytes = await probe.readAsBytes();
    final script = utf8.decode(bytes, allowMalformed: true);
    final fileName = rawName.trim().isNotEmpty
        ? rawName.trim()
        : filePath.replaceAll('\\', '/').split('/').last;
    final source = await container
        .read(pluginManagerProvider.notifier)
        .installFromScript(script, fileName: fileName);
    await _waitNavigatorContext();
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) {
      final shownName = source.name.trim();
      showXianYuToastByOverlay(
        overlay,
        shownName.isEmpty
            ? tr('插件已导入')
            : tr('插件已导入：{name}', {'name': shownName}),
      );
    }
    // /plugin 已是 shell 第三分支页签，管理 cover 是独立路由，push 不会
    // 与页签 pageKey 撞车；导入完成后恒进管理页展示结果
    router.push('/plugin-manage');
  } catch (e, st) {
    AppLog.warn('deeplink', '导入系统打开的插件脚本失败: $e\n$st');
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) {
      final where = st.toString().split('\n').take(2).join('  ');
      showXianYuToastByOverlay(overlay, '${tr('插件导入失败')}: $e\n$where');
    }
  }
}

/// 系统打开主题包（.json）：导入并应用后跳主题中心（与主题中心本地导入
/// 同源 importJson；「应用」与其 _activate 一致）。鸿蒙 EntryAbility /
/// Android MainActivity 物化缓存后经 target=theme 深链进入。
Future<void> _importOpenedTheme(
  ProviderContainer container,
  GoRouter router,
  String filePath,
  String rawName,
) async {
  AppLog.info('deeplink', '系统打开主题包文件: $filePath');
  String content;
  try {
    final probe = File(filePath);
    if (await probe.length() > 5 * 1024 * 1024) {
      AppLog.warn('deeplink', '主题包文件过大，已拒绝导入');
      return;
    }
    content = await probe.readAsString();
  } catch (e, st) {
    AppLog.warn('deeplink', '读取系统打开的主题包失败: $e\n$st');
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) {
      showXianYuToastByOverlay(overlay, tr('无法读取所选文件'));
    }
    return;
  }
  try {
    final pkg = await container
        .read(themeLibraryProvider.notifier)
        .importJson(content);
    await _waitNavigatorContext();
    final overlay = appNavigatorKey.currentState?.overlay;
    if (pkg == null) {
      if (overlay != null) {
        showXianYuToastByOverlay(overlay, tr('主题包格式不正确（需 mobile 版 v2/v3）'));
      }
      return;
    }
    // 导入即应用：与主题中心「应用」一致
    await container.read(themeLibraryProvider.notifier).activate(pkg.id);
    if (overlay != null) {
      showXianYuToastByOverlay(
        overlay,
        tr('已导入并应用《{name}》', {'name': pkg.name}),
      );
    }
    if (router.routerDelegate.currentConfiguration.uri.toString() != '/theme') {
      router.push('/theme');
    }
  } catch (e, st) {
    AppLog.warn('deeplink', '导入系统打开的主题包失败: $e\n$st');
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay != null) {
      showXianYuToastByOverlay(overlay, '${tr('主题导入失败')}: $e');
    }
  }
}

Future<void> _playOpenedFile(
  ProviderContainer container,
  GoRouter router,
  String filePath,
  String rawName,
) async {
  AppLog.info('deeplink', '系统打开本地音乐: $filePath');
  var title = rawName.trim();
  if (title.isEmpty) {
    final seg = filePath.replaceAll('\\', '/').split('/').last;
    title = seg;
  }
  final dot = title.lastIndexOf('.');
  if (dot > 0) title = title.substring(0, dot);
  if (title.isEmpty) title = tr('未知歌曲');

  // 对齐 QQ/网易云：系统「用其他应用打开」进来时提供 导入曲库/直接播放 两个选项；
  // 导入会把文件拷进沙盒扫描目录并入库，播放用沙盒副本保证持久可用
  var playPath = filePath;
  final action = await _askOpenedFileAction(title);
  if (action == true) {
    final imported = await _importOpenedFileToLibrary(container, filePath);
    if (imported != null) playPath = imported;
  }

  final item = QueueItem(path: playPath, title: title, artist: '', album: '');
  final playerNotifier = container.read(playerProvider.notifier);
  try {
    await playerNotifier.playQueue(
      [item],
      startIndex: 0,
      shareLinkPlayback: true,
    );
    _openPlayerOnce(router);
  } catch (e, st) {
    AppLog.warn('deeplink', '播放系统打开的本地音乐失败: $e\n$st');
  }
}

/// 返回 true=导入曲库；false/null=仅播放
Future<bool?> _askOpenedFileAction(String title) async {
  final ctx = appNavigatorKey.currentContext;
  if (ctx == null) return false;
  if (!ctx.mounted) return false;
  return showModalBottomSheet<bool>(
    context: ctx,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: Text(tr('导入到曲库')),
            onTap: () => Navigator.pop(sheetCtx, true),
          ),
          ListTile(
            leading: const Icon(Icons.play_circle_outline),
            title: Text(tr('立即播放')),
            onTap: () => Navigator.pop(sheetCtx, false),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
