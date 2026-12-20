import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as frb;

/// 插件/在线详情页的原生能力封装。
class PluginNativeService {
  const PluginNativeService();

  Future<String> lxAlbumSongs({
    required String source,
    required String albumId,
    required int page,
    required int limit,
  }) => frb.lxAlbumSongs(
    source: source,
    albumId: albumId,
    page: page,
    limit: limit,
  );
}

final pluginNativeServiceProvider = Provider<PluginNativeService>(
  (ref) => const PluginNativeService(),
);
