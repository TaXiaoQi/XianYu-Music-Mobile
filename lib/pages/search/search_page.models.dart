import '../../src/library/library_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_catalog.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/playlist/playlist_store.dart';
import '../../src/i18n/i18n.dart';

// ==================== 来源模型 ====================

enum SourceType { local, musicfree, lx, cloud }

class SourceItem {
  final String id;
  final String name;
  final SourceType type;
  final PluginSource? plugin;
  final String? lxKey;

  /// 网盘来源（type == cloud）的注册 id（cloud_registry）。
  final String? cloudProviderId;

  const SourceItem({
    required this.id,
    required this.name,
    required this.type,
    this.plugin,
    this.lxKey,
    this.cloudProviderId,
  });

  bool get isLocal => type == SourceType.local;
}

/// 网盘来源待插入条目：sortIndex 为前方插件数（null=末尾）。
class CloudSourceEntry {
  final int? sortIndex;
  final SourceItem item;

  const CloudSourceEntry({required this.sortIndex, required this.item});
}

const validLxSources = {'kw', 'kg', 'tx', 'wy', 'mg', 'qs'};
// 平台显示名与榜单页共用（lxPlatformDisplayNames），tr() 每次求值保运行时切语言
Map<String, String> get lxSourceNames => lxPlatformDisplayNames();

// ==================== 结果模型 ====================

class TrackEntry {
  final bool isLocal;
  final Song? localSong;
  final PluginSource? pluginSource;
  final PluginSearchResult? pluginResult;

  /// 网盘条目（cloud 来源）：预构造的可播放 QueueItem，
  /// title/artist 兼作展示字段（title=解析歌名、artist=解析歌手或盘名）。
  final QueueItem? cloudItem;

  const TrackEntry({
    required this.isLocal,
    this.localSong,
    this.pluginSource,
    this.pluginResult,
    this.cloudItem,
  });
}

enum CatalogKind { artist, album, playlist }

String formatPlayCount(num n) {
  if (n >= 100000000) {
    return tr('{n}亿', {'n': (n / 100000000).toStringAsFixed(1)});
  }
  if (n >= 10000) return tr('{n}万', {'n': (n / 10000).toStringAsFixed(1)});
  return '$n';
}

class CatalogItem {
  final String kind;
  final String title;
  final String subtitle;
  final String? coverUrl;
  final String sourceTag;
  final ArtistInfo? localArtist;
  final AlbumInfo? localAlbum;
  final ImportedPlaylist? localPlaylist;
  final PluginSource? onlinePlugin;
  final Map<String, dynamic>? onlineRaw;
  final PluginSource? directSource;
  final List<PluginSearchResult> directSongs;

  CatalogItem({
    required this.kind,
    required this.title,
    this.subtitle = '',
    this.coverUrl,
    required this.sourceTag,
    this.localArtist,
    this.localAlbum,
    this.localPlaylist,
    this.onlinePlugin,
    this.onlineRaw,
    this.directSource,
    List<PluginSearchResult>? directSongs,
  }) : directSongs = directSongs ?? [];

  bool get isLocalEntry =>
      localArtist != null || localAlbum != null || localPlaylist != null;
  bool get isDirectPlay => directSource != null && directSongs.isNotEmpty;
}
