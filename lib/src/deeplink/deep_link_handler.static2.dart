part of 'deep_link_handler.dart';

Future<void> _run(
  ProviderContainer container,
  GoRouter router,
  String raw,
) async {
  try {
    final openUri = Uri.tryParse(raw);
    if (openUri != null && openUri.host == 'open') {
      if (openUri.queryParameters['target'] == 'file') {
        final file = openUri.queryParameters['file'] ?? '';
        final name = openUri.queryParameters['name'] ?? '';
        if (file.isNotEmpty && await _isAllowedOpenedPath(file)) {
          await _playOpenedFile(container, router, file, name);
        }
        return;
      }
      if (openUri.queryParameters['target'] == 'plugin') {
        final file = openUri.queryParameters['file'] ?? '';
        final name = openUri.queryParameters['name'] ?? '';
        if (file.isNotEmpty &&
            await _isAllowedOpenedPath(file) &&
            await _confirmOpenedImport(
              tr('导入插件确认'),
              tr('即将导入插件脚本「{name}」，是否继续？', {
                'name': name.isEmpty ? p.basename(file) : name,
              }),
            )) {
          await _importOpenedPlugin(container, router, file, name);
        }
        return;
      }
      if (openUri.queryParameters['target'] == 'theme') {
        final file = openUri.queryParameters['file'] ?? '';
        final name = openUri.queryParameters['name'] ?? '';
        if (file.isNotEmpty &&
            await _isAllowedOpenedPath(file) &&
            await _confirmOpenedImport(
              tr('导入主题确认'),
              tr('即将导入并应用主题包「{name}」，是否继续？', {
                'name': name.isEmpty ? p.basename(file) : name,
              }),
            )) {
          await _importOpenedTheme(container, router, file, name);
        }
        return;
      }
      final target = openUri.queryParameters['target'] ?? '';
      if (target == 'recognize' &&
          router.routerDelegate.currentConfiguration.uri.toString() !=
              '/recognize') {
        router.push('/recognize');
        return;
      }
      if (target == 'share') {
        if (router.routerDelegate.currentConfiguration.uri.toString() !=
            '/shareBridge') {
          router.push('/shareBridge');
        }
        return;
      }
      return;
    }

    final songParams = _parseSong(raw);
    final name = songParams['name'] ?? '';
    if (name.isEmpty) return;
    AppLog.info('deeplink', '收到分享深链: $raw');

    final artist = songParams['artist'] ?? '';
    final source = songParams['source'] ?? '';
    final durationSec = int.tryParse(songParams['duration'] ?? '') ?? 0;
    final cover = songParams['cover'] ?? '';

    final ready = await _ensureReady(container);
    if (!ready) {
      AppLog.warn('deeplink', 'Rust 引擎初始化失败，无法播放分享歌曲');
      return;
    }
    final localSong = _tryLocalMatch(container, name, artist, durationSec);
    final isLocalShare = source == 'local' || source.isEmpty;

    final ctx = await _waitNavigatorContext();
    if (ctx == null || !ctx.mounted) {
      AppLog.warn('deeplink', '等待导航上下文超时，跳过分享预览窗');
      return;
    }
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) {
      AppLog.warn('deeplink', '根 Overlay 未就绪，跳过分享预览窗');
      return;
    }

    if (localSong != null) {
      final action = await showShareLinkPreviewDialog(
        context: ctx,
        name: name,
        artist: artist,
        sourceLabel: tr('本地音乐'),
        cover: cover,
      );
      if (action == ShareLinkPreviewAction.cancel) return;

      if (action == ShareLinkPreviewAction.playNext) {
        await _playNext(
          container,
          overlay,
          name,
          artist,
          source,
          durationSec,
          localSong,
        );
        return;
      }
      await _playBySearch(
        container,
        router,
        name,
        artist,
        source,
        durationSec,
        localSong,
      );
      return;
    }

    if (isLocalShare) {
      final online = await _searchOnlineShare(
        container,
        name,
        artist,
        source,
        durationSec,
      );
      if (!ctx.mounted) return;
      if (online != null) {
        final action = await showShareLinkPreviewDialog(
          context: ctx,
          name: name,
          artist: artist,
          sourceLabel: tr('本地无音源'),
          cover: cover,
          mode: ShareLinkDialogMode.online,
        );
        if (action == ShareLinkPreviewAction.cancel) return;

        if (action == ShareLinkPreviewAction.playNext) {
          await container.read(playerProvider.notifier).playNextShare(online);
          showXianYuToastByOverlay(overlay, tr('已添加至下一首播放'));
          return;
        }
        await _playOnlineOnce(container, router, online);
        return;
      }

      final action = await showShareLinkPreviewDialog(
        context: ctx,
        name: name,
        artist: artist,
        sourceLabel: tr('未找到在线音源'),
        cover: cover,
        mode: ShareLinkDialogMode.import,
      );
      if (action == ShareLinkPreviewAction.cancel) return;
      if (action == ShareLinkPreviewAction.import) {
        router.push('/plugin-manage');
      }
      return;
    }

    final ability = XianYuDeepLink._resolveShareAbility(container, source);

    if (ability.specified) {
      if (!ctx.mounted) return;
      final action = await showShareLinkPreviewDialog(
        context: ctx,
        name: name,
        artist: artist,
        sourceLabel: _sourceLabel(container, source),
        cover: cover,
      );
      if (action == ShareLinkPreviewAction.cancel) return;
      if (action == ShareLinkPreviewAction.playNext) {
        await _playNext(
          container,
          overlay,
          name,
          artist,
          source,
          durationSec,
          localSong,
        );
        return;
      }
      await _playBySearch(
        container,
        router,
        name,
        artist,
        source,
        durationSec,
        localSong,
      );
      return;
    }

    if (ability.any) {
      if (!ctx.mounted) return;
      final action = await showShareLinkPreviewDialog(
        context: ctx,
        name: name,
        artist: artist,
        sourceLabel: tr('无指定音源'),
        cover: cover,
        mode: ShareLinkDialogMode.online,
        onlineActionLabel: tr('无指定音源，前往在线播放'),
      );
      if (action == ShareLinkPreviewAction.cancel) return;
      await _playFallback(container, router, name, artist, source, durationSec);
      return;
    }

    if (!ctx.mounted) return;
    final action = await showShareLinkPreviewDialog(
      context: ctx,
      name: name,
      artist: artist,
      sourceLabel: tr('无可用音源'),
      cover: cover,
      mode: ShareLinkDialogMode.import,
    );
    if (action == ShareLinkPreviewAction.cancel) return;
    if (action == ShareLinkPreviewAction.import) {
      router.push('/plugin-manage');
    }
  } catch (e, st) {
    AppLog.warn('deeplink', '分享深链解析异常: $e\n$st');
    AppLog.error('deeplink', '深链处理异常: $e');
  }
}

/// 仅允许处理原生侧物化到应用临时/缓存目录的受控文件，
/// 防止外部深链携带任意绝对路径读取应用私有文件。
Future<bool> _isAllowedOpenedPath(String filePath) async {
  try {
    final roots = <String>[];
    final temp = await getTemporaryDirectory();
    roots.add(await Directory(temp.path).resolveSymbolicLinks());
    // iOS 原生 SceneDelegate 把「用其他应用打开」/分享收件箱物化到
    // NSTemporaryDirectory()，而 path_provider 在 iOS 的
    // getTemporaryDirectory() 返回 NSCachesDirectory，需同时放行 tmp。
    if (Platform.isIOS) {
      roots.add(await Directory.systemTemp.resolveSymbolicLinks());
    }
    final file = File(filePath);
    if (!await file.exists()) return false;
    final target = await file.resolveSymbolicLinks();
    if (!roots.any((root) => p.isWithin(root, target))) {
      AppLog.warn('deeplink', '拒绝临时目录外的文件路径: $filePath');
      return false;
    }
    return true;
  } catch (e) {
    AppLog.warn('deeplink', '校验待打开文件失败: $filePath ($e)');
    return false;
  }
}

Future<bool> _confirmOpenedImport(String title, String message) async {
  final ctx = await _waitNavigatorContext();
  if (ctx == null || !ctx.mounted) return false;
  final ok = await showDialog<bool>(
    context: ctx,
    builder: (dialogCtx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, false),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogCtx, true),
          child: Text(tr('继续导入')),
        ),
      ],
    ),
  );
  return ok == true;
}

Map<String, String> _parseSong(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null) return const {};
  final q = uri.queryParameters;
  return {
    'id': q['id'] ?? '',
    'hash': q['hash'] ?? '',
    'name': q['name'] ?? '',
    'artist': q['artist'] ?? '',
    'duration': q['duration'] ?? '0',
    'source': q['source'] ?? '',
    'cover': q['cover'] ?? '',
  };
}

PluginSource? _matchPlugin(ProviderContainer container, String source) {
  if (source.isEmpty) return null;
  for (final p in container.read(pluginManagerProvider).sources) {
    if (!p.enabled) continue;
    if (p.id == source || p.name == source || p.sources.contains(source)) {
      return p;
    }
  }
  return null;
}

String _sourceLabel(ProviderContainer container, String source) {
  if (source == 'local') return tr('本地音乐');
  for (final s in kOnlineSources) {
    if (s.id == source) return s.label;
  }
  final plugin = _matchPlugin(container, source);
  if (plugin != null) return plugin.name;
  if (source.isNotEmpty) return source;
  return tr('在线搜索');
}

Future<bool> _ensureReady(ProviderContainer container) async {
  try {
    await container.read(rustInitProvider.future);
  } catch (_) {
    return false;
  }
  if (container.read(libraryProvider).songs.isEmpty) {
    try {
      await container.read(libraryProvider.notifier).load();
    } catch (e) {
      AppLog.debug('deeplink', '深链兜底加载媒体库失败: $e');
    }
  }
  return true;
}
