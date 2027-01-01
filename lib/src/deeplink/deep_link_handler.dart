import '../core/json_safe.dart';
import '../core/text_norm.dart';
import 'dart:collection';
import 'dart:io';
import 'dart:convert';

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
import '../core/navigation_keys.dart'
    show appNavigatorKey, openPlayer, playerOpenNotifier;
import '../online/online_search_provider.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import '../core/rust_init.dart';
import '../theme/theme_store.dart';
import '../ui/app_toast.dart';
import 'share_link_dialog.dart';
import '../i18n/i18n.dart';
part 'deep_link_handler.static2.dart';
part 'deep_link_handler.static3.dart';
part 'deep_link_handler.static4.dart';

class XianYuDeepLink {
  static const MethodChannel _channel = MethodChannel('xianyu/deeplink');

  static bool _initialized = false;

  static bool _busy = false;

  static final Queue<String> _pendingShareLinks = Queue<String>();

  static final List<({String raw, DateTime at})> _recentLinks = [];

  /// 500ms 窗口内完全相同深链去重：防系统/分享重复投递导致 toggle 忽播忽停
  /// 或同一文件弹两次导入确认。
  static bool _isDuplicateLink(String raw) {
    final now = DateTime.now();
    _recentLinks.removeWhere(
      (entry) => now.difference(entry.at) > const Duration(milliseconds: 500),
    );
    if (_recentLinks.any((entry) => entry.raw == raw)) return true;
    _recentLinks.add((raw: raw, at: now));
    if (_recentLinks.length > 16) {
      _recentLinks.removeRange(0, _recentLinks.length - 16);
    }
    return false;
  }

  static void init(ProviderContainer container, GoRouter router) {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink') {
        final raw = jsonNullableString(call.arguments);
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
}

Future<void> _handle(
  ProviderContainer container,
  GoRouter router,
  String raw,
) async {
  if (XianYuDeepLink._isDuplicateLink(raw)) return;
  // play/song/open/plugin/theme/file 与分享深链统一进同一串行队列，避免并发
  // 到达时相互打断或静默丢弃；队列保留最新 8 条防止外部高频拉起占满内存。
  XianYuDeepLink._pendingShareLinks.add(raw);
  while (XianYuDeepLink._pendingShareLinks.length > 8) {
    XianYuDeepLink._pendingShareLinks.removeFirst();
  }
  if (XianYuDeepLink._busy) return;
  XianYuDeepLink._busy = true;
  try {
    while (XianYuDeepLink._pendingShareLinks.isNotEmpty) {
      final next = XianYuDeepLink._pendingShareLinks.removeFirst();
      try {
        await _dispatch(container, router, next);
      } catch (e, st) {
        AppLog.warn('deeplink', '深链解析异常: $e\n$st');
      }
    }
  } finally {
    XianYuDeepLink._busy = false;
  }
}

Future<void> _dispatch(
  ProviderContainer container,
  GoRouter router,
  String raw,
) async {
  final playUri = Uri.tryParse(raw);
  if (playUri != null && playUri.host == 'play') {
    final action = playUri.path.replaceFirst('/', '');
    final notifier = container.read(playerProvider.notifier);
    switch (action) {
      case 'play':
        // 幂等播放：已在播则不动，暂停才恢复，绝不翻转暂停状态
        await notifier.resumeFromSystem();
      case 'toggle':
        await notifier.toggle(origin: 'deeplink');
      case 'previous':
        await notifier.previous();
      case 'next':
        await notifier.next();
      // 桌面小组件冷启动回退（原生 messenger 失效时以 xianyu://play/<动作>
      // 拉起 App）：与 PlayerWidgetController._onControl 保持同一动作语义。
      case 'cyclePlayMode':
        await notifier.cyclePlayMode();
      case 'toggleFavorite':
        await notifier.toggleFavoriteFromSystem();
      case 'toggleFloatingLyrics':
        final cur =
            container
                .read(settingsProvider)
                .valueOrNull
                ?.floatingLyricsEnabled ??
            false;
        await container
            .read(settingsProvider.notifier)
            .setFloatingLyricsEnabled(!cur);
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
  await _run(container, router, raw);
}

/// Spotlight / Handoff 接续播放：仅允许播放曲库中确实存在的曲目，
/// 不再对外部传入的任意本地路径做兜底播放。
Future<void> _playLibrarySong(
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

Future<BuildContext?> _waitNavigatorContext() async {
  for (var i = 0; i < 20; i++) {
    final ctx = appNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) return ctx;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}
