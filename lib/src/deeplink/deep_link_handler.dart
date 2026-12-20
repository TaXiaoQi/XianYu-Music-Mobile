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

part 'deep_link_handler.static1.dart';
part 'deep_link_handler.static2.dart';
part 'deep_link_handler.static3.dart';
part 'deep_link_handler.static4.dart';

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
