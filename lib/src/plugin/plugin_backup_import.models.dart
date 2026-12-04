part of 'plugin_backup_import.dart';

class ImportedSong {
  final String title;
  final String artist;
  final String album;
  final int duration;
  final String? coverUrl;
  final String? coverThumbPath;
  /// 导入期从音频内嵌标签提取的歌词原文（本地文件导入专用）：
  /// SAF content URI 播放期无法按路径读内嵌歌词，随歌单持久化兜底
  final String? lyricsRaw;
  final String? localPath;
  final String? pluginId;
  final String? source;
  final String? format;
  final Map<String, dynamic>? musicInfo;
  final bool addedInApp;
  final DateTime? addedAt;
  final String path;
  /// 本地条目文件丢失且重扫无法重匹配：标灰保留（QQ 音乐同款），
  /// 重扫匹配/插件转在线后自动清除
  final bool stale;

  ImportedSong({
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    this.coverUrl,
    this.coverThumbPath,
    this.lyricsRaw,
    this.localPath,
    this.pluginId,
    this.source,
    this.format,
    this.musicInfo,
    this.addedInApp = false,
    this.addedAt,
    required this.path,
    this.stale = false,
  });

  bool get isLocal => localPath != null && localPath!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'album': album,
        'duration': duration,
        'coverUrl': coverUrl,
        'coverThumbPath': coverThumbPath,
        'lyricsRaw': lyricsRaw,
        'localPath': localPath,
        'pluginId': pluginId,
        'source': source,
        'format': format,
        'musicInfo': musicInfo,
        if (addedInApp) 'addedInApp': true,
        'addedAt': addedAt?.millisecondsSinceEpoch,
        'path': path,
        if (stale) 'stale': true,
      };

  factory ImportedSong.fromJson(Map<String, dynamic> j) => ImportedSong(
        title: j['title'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        album: j['album'] as String? ?? '',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        coverUrl: j['coverUrl'] as String?,
        coverThumbPath: j['coverThumbPath'] as String?,
        lyricsRaw: j['lyricsRaw'] as String?,
        localPath: j['localPath'] as String?,
        pluginId: j['pluginId'] as String?,
        source: j['source'] as String?,
        format: j['format'] as String?,
        musicInfo: j['musicInfo'] is Map
            ? (j['musicInfo'] as Map).cast<String, dynamic>()
            : null,
        addedInApp: j['addedInApp'] == true,
        addedAt: (j['addedAt'] as num?) == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (j['addedAt'] as num).toInt(),
              ),
        path: j['path'] as String? ?? '',
        stale: j['stale'] == true,
      );

  ImportedSong copyWith({
    String? pluginId,
    String? source,
    String? format,
    String? lyricsRaw,
    Map<String, dynamic>? musicInfo,
    bool? addedInApp,
    DateTime? addedAt,
  }) => ImportedSong(
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        coverUrl: coverUrl,
        coverThumbPath: coverThumbPath,
        lyricsRaw: lyricsRaw ?? this.lyricsRaw,
        localPath: localPath,
        pluginId: pluginId ?? this.pluginId,
        source: source ?? this.source,
        format: format ?? this.format,
        musicInfo: musicInfo ?? this.musicInfo,
        addedInApp: addedInApp ?? this.addedInApp,
        addedAt: addedAt ?? this.addedAt,
        path: path,
      );
}

class PluginBackupPlaylist {
  final String name;
  final List<ImportedSong> songs;
  final int originalSongCount;
  final String? cloudId;
  final bool isCloud;
  final String? sourcePluginId;
  final String? sourceUrl;
  final Map<String, dynamic>? sourceRaw;
  /// 云端改名时间戳（毫秒）：v1 快照下载合并改名 LWW 用，本地导入缺省 0
  final int renamedAt;

  PluginBackupPlaylist({
    required this.name,
    required this.songs,
    required this.originalSongCount,
    this.cloudId,
    this.isCloud = false,
    this.sourcePluginId,
    this.sourceUrl,
    this.sourceRaw,
    this.renamedAt = 0,
  });
}

class PluginBackupFailedSong {
  final String playlist;
  final String title;
  final String artist;
  final String platform;
  final String reason;
  final String reasonCode;

  PluginBackupFailedSong({
    required this.playlist,
    required this.title,
    required this.artist,
    required this.platform,
    required this.reason,
    required this.reasonCode,
  });
}

class PluginBackupAssociation {
  final String pluginId;
  final String pluginName;
  final String pluginFormat;
  final bool enabled;
  final String platform;
  int songCount;

  PluginBackupAssociation({
    required this.pluginId,
    required this.pluginName,
    required this.pluginFormat,
    required this.enabled,
    required this.platform,
    required this.songCount,
  });
}

class MissingBackupPlugin {
  final String platform;
  final int songCount;

  MissingBackupPlugin({required this.platform, required this.songCount});
}

class PreparedPluginBackupImport {
  final String format;
  final int sourcePlaylistCount;
  final int totalSongCount;
  final int importedSongCount;
  final List<PluginBackupPlaylist> playlists;
  final List<PluginBackupFailedSong> failures;
  final List<PluginBackupAssociation> associations;
  final List<MissingBackupPlugin> missingPlugins;
  final int? backupVersion;
  final bool migratedTrackIds;
  final int migratedTrackIdCount;

  PreparedPluginBackupImport({
    required this.format,
    required this.sourcePlaylistCount,
    required this.totalSongCount,
    required this.importedSongCount,
    required this.playlists,
    required this.failures,
    required this.associations,
    required this.missingPlugins,
    this.backupVersion,
    required this.migratedTrackIds,
    required this.migratedTrackIdCount,
  });
}
