import 'dart:collection';
import 'dart:io';
import 'dart:convert';

import '../rust/api.dart';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart'
    show
        AlertDialog,
        FilledButton,
        Icons,
        ListTile,
        SafeArea,
        TextButton,
        showDialog,
        showModalBottomSheet;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../library/library_provider.dart';
import '../library/scan_settings_provider.dart';
import '../navigation/routes.dart'
    show appNavigatorKey, openPlayer, playerOpenNotifier;
import '../online/online_search_provider.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../core/application_logger.dart';
import '../core/rust_init.dart';
import '../theme/theme_store.dart';
import '../widgets/app_toast.dart';
import 'share_link_dialog.dart';
import '../i18n/i18n.dart';

class XianYuDeepLink {
  static const MethodChannel _channel = MethodChannel('xianyu/deeplink');

  static bool _initialized = false;

  static bool _busy = false;

  static final Queue<String> _pendingShareLinks = Queue<String>();

  static void init(ProviderContainer container, GoRouter router) {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink') {
        final raw = call.arguments as String?;
        if (raw != null && raw.isNotEmpty) {
          _handle(container, router, raw);
        }
      }
      return null;
    });

    _channel
        .invokeMethod<String>('getInitialDeepLink')
        .then((raw) {
          if (raw != null && raw.isNotEmpty) {
            _handle(container, router, raw);
          }
        })
        .catchError((Object e) {
          AppLog.debug('async', '忽略异步异常: $e');
        });
  }

  static Future<void> _handle(
    ProviderContainer container,
    GoRouter router,
    String raw,
  ) async {
    final playUri = Uri.tryParse(raw);
    if (playUri != null && playUri.host == 'play') {
      final action = playUri.path.replaceFirst('/', '');
      final notifier = container.read(playerProvider.notifier);
      switch (action) {
        case 'toggle':
          notifier.toggle(origin: 'deeplink');
        case 'previous':
          notifier.previous();
        case 'next':
          notifier.next();
      }
      return;
    }
    if (playUri != null && playUri.host == 'song') {
      // Spotlight 结果点击 / Handoff 跨设备接续（原生 SceneDelegate 转入）
      final path = playUri.queryParameters['path'] ?? '';
      if (path.isNotEmpty) {
        await _playLibrarySong(container, router, path);
      }
      return;
    }
    // 串行处理分享深链，避免并发到达时静默丢弃；队列保留最新 8 条防止外部高频拉起占满内存
    _pendingShareLinks.add(raw);
    while (_pendingShareLinks.length > 8) {
      _pendingShareLinks.removeFirst();
    }
    if (_busy) return;
    _busy = true;
    try {
      while (_pendingShareLinks.isNotEmpty) {
        final next = _pendingShareLinks.removeFirst();
        try {
          await _run(container, router, next);
        } catch (e, st) {
          AppLog.warn('deeplink', '分享深链解析异常: $e\n$st');
        }
      }
    } finally {
      _busy = false;
    }
  }

  /// Spotlight / Handoff 接续播放：仅允许播放曲库中确实存在的曲目，
  /// 不再对外部传入的任意本地路径做兜底播放。
  static Future<void> _playLibrarySong(
    ProviderContainer container,
    GoRouter router,
    String path,
  ) async {
    AppLog.info('deeplink', 'Spotlight/Handoff 接续播放: $path');
    final ready = await _ensureReady(container);
    if (!ready) return;

    final songs = container.read(libraryProvider).songs;
    Song? song;
    for (final s in songs) {
      if (s.path == path) {
        song = s;
        break;
      }
    }
    if (song == null) {
      // 兼容 /var 与 /private/var 等路径前缀/符号链接差异，仍只认曲库内文件
      try {
        final target = await File(path).resolveSymbolicLinks();
        for (final s in songs) {
          try {
            if (await File(s.path).resolveSymbolicLinks() == target) {
              song = s;
              break;
            }
          } catch (e) {
            AppLog.debug('app', 'deep_link_handler 忽略异常: $e');
          }
        }
      } catch (e) {
        AppLog.debug('app', 'deep_link_handler 忽略异常: $e');
      }
    }
    if (song == null) {
      AppLog.warn('deeplink', '接续播放路径不在曲库中，已拒绝: $path');
      return;
    }

    final songPath = song.path;
    final notifier = container.read(playerProvider.notifier);
    try {
      final idx = container
          .read(playerProvider)
          .queue
          .indexWhere((q) => q.path == songPath || q.path == path);
      if (idx >= 0) {
        await notifier.playQueueItem(idx);
      } else {
        await notifier.playQueue([song.toQueueItem()], startIndex: 0);
      }
    } catch (e, st) {
      AppLog.warn('deeplink', 'Spotlight/Handoff 播放失败: $e\n$st');
    }
    _openPlayerOnce(router);
  }

  static Future<BuildContext?> _waitNavigatorContext() async {
    for (var i = 0; i < 20; i++) {
      final ctx = appNavigatorKey.currentContext;
      if (ctx != null && ctx.mounted) return ctx;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  static Future<void> _run(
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

      final ability = _resolveShareAbility(container, source);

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
        await _playFallback(
          container,
          router,
          name,
          artist,
          source,
          durationSec,
        );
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
  static Future<bool> _isAllowedOpenedPath(String filePath) async {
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

  static Future<bool> _confirmOpenedImport(String title, String message) async {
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

  static Map<String, String> _parseSong(String raw) {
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

  static PluginSource? _matchPlugin(
    ProviderContainer container,
    String source,
  ) {
    if (source.isEmpty) return null;
    for (final p in container.read(pluginManagerProvider).sources) {
      if (!p.enabled) continue;
      if (p.id == source || p.name == source || p.sources.contains(source)) {
        return p;
      }
    }
    return null;
  }

  static String _sourceLabel(ProviderContainer container, String source) {
    if (source == 'local') return tr('本地音乐');
    for (final s in kOnlineSources) {
      if (s.id == source) return s.label;
    }
    final plugin = _matchPlugin(container, source);
    if (plugin != null) return plugin.name;
    if (source.isNotEmpty) return source;
    return tr('在线搜索');
  }

  static Future<bool> _ensureReady(ProviderContainer container) async {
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

  static Future<void> _playBySearch(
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

  static Future<void> _playNext(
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

  static void _openPlayerOnce(GoRouter router) {
    if (playerOpenNotifier.value) {
      return;
    }
    openPlayer();
  }

  static Future<void> _importOpenedPlugin(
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
  static Future<void> _importOpenedTheme(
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
      if (router.routerDelegate.currentConfiguration.uri.toString() !=
          '/theme') {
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

  static Future<void> _playOpenedFile(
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
  static Future<bool?> _askOpenedFileAction(String title) async {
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
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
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

  /// 拷入沙盒扫描目录 Documents/Music（重名自动加序号）→ 注册扫描目录
  /// （幂等）→ 全量扫描，返回沙盒内最终路径；失败返回 null 走原路径播放
  static Future<String?> _importOpenedFileToLibrary(
    ProviderContainer container,
    String filePath,
  ) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final destDir = Directory(p.join(docs.path, 'Music'));
      if (!destDir.existsSync()) destDir.createSync(recursive: true);
      final base = p.basename(filePath);
      final dot = base.lastIndexOf('.');
      final stem = dot > 0 ? base.substring(0, dot) : base;
      final ext = dot > 0 ? base.substring(dot) : '';
      var dest = p.join(destDir.path, base);
      var i = 1;
      while (File(dest).existsSync()) {
        dest = p.join(destDir.path, '$stem (${i++})$ext');
      }
      await File(filePath).copy(dest);
      final folders =
          container.read(scanFoldersProvider).valueOrNull ?? const [];
      final already = folders.any((f) => f.path == destDir.path);
      if (!already) {
        await container
            .read(scanFoldersProvider.notifier)
            .addFolder(destDir.path);
      }
      final count = await container
          .read(libraryProvider.notifier)
          .scanAllFolders();
      AppLog.info('deeplink', '深链导入曲库完成: $dest, 扫描入库 $count 首');
      final overlay = appNavigatorKey.currentState?.overlay;
      if (overlay != null) {
        showXianYuToastByOverlay(overlay, tr('已导入到曲库'));
      }
      return dest;
    } catch (e, st) {
      AppLog.warn('deeplink', '深链导入曲库失败: $e\n$st');
      return null;
    }
  }

  static Future<QueueItem?> _searchOnlineShare(
    ProviderContainer container,
    String name,
    String artist,
    String source,
    int durationSec,
  ) async {
    final keyword = artist.isEmpty ? name : '$name $artist';

    final searchNotifier = container.read(onlineSearchProvider.notifier);
    final src = kOnlineSources.any((s) => s.id == source) ? source : 'kw';
    try {
      await searchNotifier.setSource(src);
      await searchNotifier.search(keyword);
    } catch (e) {
      AppLog.debug('deeplink', '在线搜索分享曲失败: $e');
    }
    final results = container.read(onlineSearchProvider).results;
    if (results.isNotEmpty) {
      return results[_bestMatch(
            [for (final t in results) (t.title, t.artist)],
            name,
            artist,
          )]
          .toQueueItem();
    }

    try {
      final manager = container.read(pluginManagerProvider);
      final engine = await container.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, manager.sources);
      final all = await service.searchAll(keyword, limit: 30);
      for (final (ps, items) in all) {
        if (items.isNotEmpty) return service.toQueueItem(ps, items.first);
      }
    } catch (e) {
      AppLog.debug('deeplink', '插件搜索分享曲失败: $e');
    }
    return null;
  }

  static Future<void> _playOnlineOnce(
    ProviderContainer container,
    GoRouter router,
    QueueItem item,
  ) async {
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
  }

  static ({bool specified, bool any}) _resolveShareAbility(
    ProviderContainer container,
    String source,
  ) {
    final plugins = container
        .read(pluginManagerProvider)
        .sources
        .where((p) => p.enabled)
        .toList();
    if (plugins.isEmpty) return (specified: false, any: false);
    var specified = false;
    if (source.isNotEmpty) {
      for (final p in plugins) {
        if (p.name == source || p.id == source || p.sources.contains(source)) {
          specified = true;
          break;
        }
      }
    }
    return (specified: specified, any: true);
  }

  static Future<QueueItem?> _searchViaPlugin(
    ProviderContainer container,
    PluginSource plugin,
    String name,
    String artist,
  ) async {
    try {
      final engine = await container.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, [plugin]);
      final keyword = artist.isEmpty ? name : '$name $artist';
      final all = await service.searchAll(keyword, limit: 30);
      for (final (_, items) in all) {
        if (items.isEmpty) continue;
        final idx = _bestMatch(
          [for (final r in items) (r.name, r.singer)],
          name,
          artist,
        );
        return service.toQueueItem(plugin, items[idx]);
      }
    } catch (e) {
      AppLog.warn('deeplink', '插件搜索分享曲失败: $e');
    }
    return null;
  }

  static Future<void> _playFallback(
    ProviderContainer container,
    GoRouter router,
    String name,
    String artist,
    String source,
    int durationSec,
  ) async {
    final online = await _searchOnlineShare(
      container,
      name,
      artist,
      source,
      durationSec,
    );
    if (online == null) return;
    await _playOnlineOnce(container, router, online);
  }

  static int _bestMatch(
    List<(String, String)> results,
    String name,
    String artist,
  ) {
    final ln = name.trim().toLowerCase();
    int best = 0;
    int bestScore = -1;
    for (var i = 0; i < results.length; i++) {
      final tn = results[i].$1.trim().toLowerCase();
      final ta = results[i].$2.trim().toLowerCase();
      var score = 0;
      if (tn == ln) {
        score += 3;
      } else if (tn.contains(ln)) {
        score += 2;
      } else if (ln.contains(tn)) {
        score += 1;
      }
      if (artist.isNotEmpty && ta.contains(artist.trim().toLowerCase())) {
        score += 2;
      }
      if (score > bestScore) {
        bestScore = score;
        best = i;
      }
    }
    return best;
  }

  static Song? _tryLocalMatch(
    ProviderContainer container,
    String name,
    String artist,
    int durationSec,
  ) {
    final library = container.read(libraryProvider);
    if (library.songs.isEmpty) return null;
    final key = '${_normMeta(name)}|${_normMeta(artist)}';
    final candidates = <Song>[];
    for (final s in library.songs) {
      if ('${_normMeta(s.title)}|${_normMeta(s.artist)}' == key) {
        candidates.add(s);
      }
    }
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;
    if (durationSec <= 0) return candidates.first;
    Song? best;
    var bestDiff = 5;
    for (final c in candidates) {
      final diff = (c.duration - durationSec).abs();
      if (diff <= bestDiff) {
        bestDiff = diff;
        best = c;
      }
    }
    return best;
  }

  static String _normMeta(String s) {
    // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
    try {
      return simpleNorm(text: s);
    } catch (e) {
      AppLog.debug('app', 'deep_link_handler 忽略异常: $e');
    }
    return s.trim().toLowerCase();
  }
}
