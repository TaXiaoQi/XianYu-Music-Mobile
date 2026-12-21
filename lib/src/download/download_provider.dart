import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/json_safe.dart';
import '../library/saf_channel.dart';
import 'download_notification_service.dart';
import 'media_store_writer.dart';
import '../widgets/app_toast.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_registry.dart';
import '../cloud/cloud_types.dart';
import '../cloud/direct_link_cache.dart';
import '../core/db_path.dart';
import '../core/application_logger.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../player/player_provider.dart';
import '../player/media_url.dart';
import '../player/mv_source.dart';
import '../player/online_quality_probe.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_dispatch.dart';
import '../plugin/plugin_backup_import.dart' show lxSourceKeyForPlatform;
import '../plugin/fallback_modules/registry.dart';
import '../plugin/fallback_modules/types.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../lyrics/lyrics_repository.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import '../i18n/i18n.dart';
import '../online/cover_proxy.dart';
part 'download_provider.ext1.dart';
part 'download_provider.ext2.dart';
part 'download_provider.ext3.dart';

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

class DownloadManager extends StateNotifier<DownloadState> {
  DownloadState get _extState => state;
  set _extState(DownloadState value) => state = value;

  DownloadManager(this._ref) : super(const DownloadState()) {
    _loadHistory();
  }

  final Ref _ref;

  final List<DownloadTask> _pending = [];

  int _active = 0;

  // 下载历史读写串行化：并发完成的下载会各自基于旧 state 写盘，
  // 后写者会丢掉前者新增的历史条目
  Future<void> _historyQueue = Future<void>.value();

  /// 匹配归一化：小写 + 去所有空白。刻意不去括号内容——"歌名 (DJ版)"
  /// 与"歌名"是不同录音，模糊匹配不能跨版本错配。
  static String _normForMatch(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

  static String _mediaRelativePath(String dir) {
    final norm = dir.replaceAll('\\', '/');
    final m = RegExp(
      r'/storage/[^/]+/(Music|Download)(/.*)?$',
    ).firstMatch(norm);
    if (m != null) {
      final sub = (m.group(2) ?? '').replaceAll(RegExp(r'^/+|/+$'), '');
      return sub.isEmpty ? '${m.group(1)}/弦予' : '${m.group(1)}/$sub';
    }
    return 'Music/弦予';
  }

  static String _mimeFromExtension(String ext) {
    switch (ext.toLowerCase()) {
      case '.mp3':
        return 'audio/mpeg';
      case '.m4a':
      case '.mp4':
        return 'audio/mp4';
      case '.ogg':
      case '.opus':
        return 'audio/ogg';
      case '.wav':
        return 'audio/wav';
      case '.flac':
        return 'audio/flac';
      case '.ape':
        return 'audio/x-ape';
      case '.wma':
        return 'audio/x-ms-wma';
      case '.dsf':
      case '.dff':
        return 'audio/x-dsd';
      default:
        return 'application/octet-stream';
    }
  }

  static const List<String> _qualityLadder = [
    'mgg',
    '128k',
    '192k',
    '320k',
    'flac',
    'flac24bit',
    'hires',
    'vinyl',
    'dolby',
    'dts',
    'atmos',
    'atmos_plus',
    'atmos_pro',
    'master',
  ];

  static List<String> _qualityCandidates(
    String preferred,
    String fallbackBehavior,
  ) {
    final desc = _qualityLadder.reversed.toList();
    final i = desc.indexOf(preferred);
    if (i < 0) return [preferred, ...desc];
    if (fallbackBehavior == 'higher') {
      final asc = _qualityLadder.indexOf(preferred);
      return asc < 0 ? [preferred, ...desc] : _qualityLadder.sublist(asc);
    }
    return desc.sublist(i);
  }

  static String _convertLyricsFormat(String text, String format) {
    if (text.isEmpty) return text;
    if (format == 'txt') {
      return text
          .replaceAll(RegExp(r'\[\d{1,2}:\d{1,2}(?:[.:]\d{1,3})?\]'), '')
          .replaceAll(RegExp(r'<\d+,\d+>'), '')
          .replaceAll(RegExp(r'\[\d+,\d+\]'), '')
          .trim();
    }
    return text.trim();
  }
}

String fileNameFromPath(String filePath) {
  final parts = filePath.split(RegExp(r'[\\/]'));
  return parts.last.isNotEmpty ? parts.last : filePath;
}

final downloadProvider = StateNotifierProvider<DownloadManager, DownloadState>((
  ref,
) {
  return DownloadManager(ref);
});

extension DownloadManagerPart4 on DownloadManager {
  Future<void> clearHistory({bool deleteFiles = false}) {
    return _runHistorySerialized(() async {
      if (deleteFiles) {
        for (final entry in _extState.history) {
          try {
            if (entry.filePath.isNotEmpty) {
              await _deleteDownloadedFile(entry.filePath);
              final dot = entry.filePath.lastIndexOf('.');
              if (dot != -1) {
                final base = entry.filePath.substring(0, dot);
                await _deleteDownloadedFile('$base.lrc');
                await _deleteDownloadedFile('$base.cover');
              }
            }
          } catch (e) {
            AppLog.debug('download', '清理已下载文件失败: $e');
          }
        }
      }
      final dataDir = await _ref.read(appDataDirProvider.future);
      await writeDownloadHistory(dataDir: dataDir, content: '{}');
      _extState = _extState.copyWith(history: const []);
    });
  }

  Future<void> _deleteDownloadedFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (e) {
      AppLog.debug('download', '删除下载文件失败: $e');
    }
    if (await File(path).exists()) {
      await MediaStoreWriter.deleteMedia(path);
    }
  }

  void clearFinishedTasks() {
    _extState = _extState.copyWith(
      tasks: _extState.tasks
          .where(
            (t) =>
                t.status == DownloadStatus.waiting ||
                t.status == DownloadStatus.downloading,
          )
          .toList(),
    );
    _syncNotificationProgress();
  }

  /// 只移除单条已完成/失败任务，不触碰进行中的下载
  void removeTask(String songPath) {
    _extState = _extState.copyWith(
      tasks: _extState.tasks
          .where(
            (t) =>
                !(t.songPath == songPath &&
                    t.status != DownloadStatus.waiting &&
                    t.status != DownloadStatus.downloading),
          )
          .toList(),
    );
    _syncNotificationProgress();
  }
}
