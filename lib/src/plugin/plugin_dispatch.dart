import 'package:xianyu_client_shared/plugin_dispatch_core.dart';

import '../core/media_url.dart';
import 'baka_plugin_manager.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

/// 唯一按 format 分流入口：baka 系走 baka arm，其余沙箱格式走 mf arm。
Future<ResolvedMediaUrl?> pluginGetMediaUrl(
  PluginEngine engine,
  PluginSource source,
  Map<String, dynamic> songInfo, {
  String preferred = '320k',
  String fallback = 'lower',
}) {
  return dispatchPluginMediaUrl(
    routeToBaka: bakaManager.shouldRouteToBaka(engine, source),
    getBakaUrl: () => bakaManager.getMediaSource(
      engine,
      source,
      songInfo,
      preferred: preferred,
      fallback: fallback,
    ),
    getMfUrl: () => engine.getMusicFreeUrl(
      source,
      songInfo,
      preferred: preferred,
      fallback: fallback,
    ),
  );
}
