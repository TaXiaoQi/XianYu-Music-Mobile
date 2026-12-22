import '../core/json_safe.dart';
import '../core/queue_item.dart';

// 下载任务/历史/状态模型（从 download_provider.dart 拆出的独立 library，
// 保持 provider 主 library 在行数预算内；download_provider 继续 re-export）。

enum DownloadStatus { waiting, downloading, done, failed }

class DownloadTask {
  final String songPath;
  final String title;
  final String artist;
  final String album;
  final String quality;
  final String? coverUrl;
  final String? source;
  final String? onlineSongJson;
  final String? onlineInfoJson;

  /// 网盘歌曲播放上下文（cloud:// 任务专用，_performCloudDownload 用）。
  final String? cloudInfoJson;
  final int durationMs;
  final DownloadStatus status;
  final String? error;
  final String? filePath;
  final int startedAt;
  final int progressPercent;

  const DownloadTask({
    required this.songPath,
    required this.title,
    required this.artist,
    required this.album,
    required this.quality,
    this.coverUrl,
    this.source,
    this.onlineSongJson,
    this.onlineInfoJson,
    this.cloudInfoJson,
    this.durationMs = 0,
    this.status = DownloadStatus.downloading,
    this.error,
    this.filePath,
    required this.startedAt,
    this.progressPercent = 0,
  });

  DownloadTask copyWith({
    DownloadStatus? status,
    String? error,
    String? filePath,
    int? progressPercent,
  }) {
    return DownloadTask(
      songPath: songPath,
      title: title,
      artist: artist,
      album: album,
      quality: quality,
      coverUrl: coverUrl,
      source: source,
      onlineSongJson: onlineSongJson,
      onlineInfoJson: onlineInfoJson,
      cloudInfoJson: cloudInfoJson,
      durationMs: durationMs,
      status: status ?? this.status,
      error: error ?? this.error,
      filePath: filePath ?? this.filePath,
      startedAt: startedAt,
      progressPercent: progressPercent ?? this.progressPercent,
    );
  }
}

class DownloadHistoryEntry {
  final String songPath;
  final String filePath;
  final String fileName;
  final String quality;
  final int downloadedAt;
  final String? title;
  final String? artist;
  final int durationMs;

  const DownloadHistoryEntry({
    required this.songPath,
    required this.filePath,
    required this.fileName,
    required this.quality,
    required this.downloadedAt,
    this.title,
    this.artist,
    this.durationMs = 0,
  });

  Map<String, dynamic> toJson() => {
    'songPath': songPath,
    'filePath': filePath,
    'fileName': fileName,
    'quality': quality,
    'downloadedAt': downloadedAt,
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
    if (durationMs > 0) 'durationMs': durationMs,
  };

  factory DownloadHistoryEntry.fromJson(Map<String, dynamic> j) =>
      DownloadHistoryEntry(
        songPath: jsonString(j['songPath']),
        filePath: jsonString(j['filePath']),
        fileName: jsonString(j['fileName']),
        quality: jsonString(j['quality']),
        downloadedAt: jsonInt(j['downloadedAt']),
        title: jsonNullableString(j['title']),
        artist: jsonNullableString(j['artist']),
        durationMs: jsonInt(j['durationMs']),
      );

  QueueItem toQueueItem() => QueueItem(
    path: filePath,
    title: title ?? fileName,
    artist: artist ?? '',
    album: '',
  );
}

class DownloadState {
  final List<DownloadTask> tasks;
  final List<DownloadHistoryEntry> history;
  final bool loading;

  const DownloadState({
    this.tasks = const [],
    this.history = const [],
    this.loading = false,
  });

  DownloadState copyWith({
    List<DownloadTask>? tasks,
    List<DownloadHistoryEntry>? history,
    bool? loading,
  }) {
    return DownloadState(
      tasks: tasks ?? this.tasks,
      history: history ?? this.history,
      loading: loading ?? this.loading,
    );
  }
}
