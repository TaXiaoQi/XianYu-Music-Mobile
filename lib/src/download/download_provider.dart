import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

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
        songPath: j['songPath'] as String? ?? '',
        filePath: j['filePath'] as String? ?? '',
        fileName: j['fileName'] as String? ?? '',
        quality: j['quality'] as String? ?? '',
        downloadedAt: (j['downloadedAt'] as num?)?.toInt() ?? 0,
        title: j['title'] as String?,
        artist: j['artist'] as String?,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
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
  DownloadManager(this._ref) : super(const DownloadState()) {
    _loadHistory();
  }

  final Ref _ref;

  final List<DownloadTask> _pending = [];
  int _active = 0;
  // 下载历史读写串行化：并发完成的下载会各自基于旧 state 写盘，
  // 后写者会丢掉前者新增的历史条目
  Future<void> _historyQueue = Future<void>.value();

  Future<void> _runHistorySerialized(Future<void> Function() task) {
    final result = _historyQueue.then((_) => task());
    _historyQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _loadHistory() async {
    try {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final json = await readDownloadHistory(dataDir: dataDir);
      final map = jsonDecode(json) as Map<String, dynamic>;
      final history =
          map.values
              .whereType<Map>()
              .map(
                (e) => DownloadHistoryEntry.fromJson(e.cast<String, dynamic>()),
              )
              .toList()
            ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
      state = state.copyWith(history: history, loading: false);
    } catch (_) {
      state = state.copyWith(loading: false);
    }
  }

  Future<String> _downloadDir() async {
    if (Platform.isIOS || PlatformCaps.isOhos) {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'Downloads'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    }
    final settings = _ref.read(settingsProvider).valueOrNull;
    final custom = settings?.downloadPath ?? '';
    if (custom.isNotEmpty) return custom;
    try {
      final d = await getDownloadsDirectory();
      if (d != null) return d.path;
    } catch (e) {
      AppLog.debug('download', '获取系统下载目录失败: $e');
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'Downloads'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  /// Android 受分区存储限制必须显式选目录；iOS/鸿蒙固定写沙盒下载目录
  /// （见 _downloadDir 分支），桌面端用系统默认下载目录，均无需自定义。
  bool get hasCustomDownloadDir =>
      !Platform.isAndroid ||
      PlatformCaps.isOhos ||
      (_ref.read(settingsProvider).valueOrNull?.downloadPath ?? '').isNotEmpty;

  Future<String> downloadMvVideo({
    required QueueItem item,
    required MvSource source,
    required String qualityKey,
  }) async {
    final settings = _ref.read(settingsProvider).valueOrNull;
    final dir = await _downloadDir();
    final base = await buildDownloadBasename(
      title: item.title,
      artist: item.artist,
      album: item.album,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
    );
    final destPath = await resolveDownloadPath(
      directory: dir,
      fileName: '$base ($qualityKey).mp4',
      overwriteExisting: settings?.overwriteExisting ?? false,
    );
    final headersJson = jsonEncode(source.headers);
    Object? lastError;
    for (final candidate in [source.url, ...source.backupUrls]) {
      try {
        await downloadOnlineSong(
          url: candidate,
          destPath: destPath,
          headersJson: headersJson,
        );
        return destPath;
      } catch (e) {
        lastError = e;
        ApplicationLogManager.instance.warn('下载', 'MV 直链下载失败，尝试备用链：$e');
      }
    }
    throw lastError ?? StateError(tr('MV 下载失败'));
  }

  Future<bool> requireDownloadDir(BuildContext context) async {
    if (Platform.isIOS || PlatformCaps.isOhos) return true;
    if (!hasCustomDownloadDir) {
      showXianYuToast(context, tr('请先前往设置下载目录'));
      return false;
    }
    if (Platform.isAndroid) {
      final status = await Permission.manageExternalStorage.status;
      if (!context.mounted) return false;
      if (!status.isGranted) {
        showXianYuToast(context, tr('未授予所有文件访问权限，将尝试兼容模式写入'));
      }
    }
    return true;
  }

  Future<void> download(QueueItem item, {String? quality}) async {
    if (!item.isOnline) return;
    if (!hasCustomDownloadDir) return;
    if (state.tasks.any(
      (t) =>
          t.songPath == item.path &&
          (t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.downloading),
    )) {
      return;
    }

    final settings = _ref.read(settingsProvider).valueOrNull;
    final q =
        quality ?? settings?.downloadQuality ?? item.onlineQuality ?? '320k';

    final task = DownloadTask(
      songPath: item.path,
      title: item.title,
      artist: item.artist,
      album: item.album,
      quality: q,
      coverUrl: item.coverUrl,
      source: item.source,
      onlineSongJson: item.onlineSongJson,
      onlineInfoJson: item.onlineInfoJson,
      durationMs: item.durationMs,
      status: DownloadStatus.waiting,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    state = state.copyWith(
      tasks: [task, ...state.tasks.where((t) => t.songPath != item.path)],
    );
    _pending.add(task);
    _drain();
  }

  /// 网盘歌曲下载：直链（复用播放直链缓存）→ 复用 rust 流式下载与
  /// 下载历史/任务管线；网盘文件即原始音质，无音质候选。
  /// 直链/凭据错误抛 CloudException（文案面向用户），调用方负责展示。
  Future<void> downloadCloud(QueueItem item) async {
    if (!item.path.startsWith('cloud://')) return;
    if (!hasCustomDownloadDir) return;
    if (state.tasks.any(
      (t) =>
          t.songPath == item.path &&
          (t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.downloading),
    )) {
      return;
    }
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) {
      throw const CloudException('网盘歌曲信息缺失，请重新添加');
    }

    final task = DownloadTask(
      songPath: item.path,
      title: p.basenameWithoutExtension(ctx.file.name).trim(),
      artist: '',
      album: '',
      quality: 'source',
      source: item.source,
      cloudInfoJson: item.cloudInfoJson,
      durationMs: 0,
      status: DownloadStatus.waiting,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    state = state.copyWith(
      tasks: [task, ...state.tasks.where((t) => t.songPath != item.path)],
    );
    _pending.add(task);
    _drain();
  }

  /// 网盘直链解析（下载用）：凭据/分享上下文对齐播放链路 _playCloud，
  /// 优先复用播放直链缓存，解析结果回写缓存。
  Future<CloudDirectLink> _resolveCloudLinkForDownload(QueueItem item) async {
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) {
      throw StateError(tr('网盘歌曲信息缺失，请重新添加'));
    }
    final provider = cloudProviderById(ctx.provider);
    if (provider == null) throw StateError(tr('该网盘暂未支持'));

    final cached = await DirectLinkCache.instance.get(
      item.path,
      provider.directLinkTtl,
    );
    if (cached != null) return cached;

    var cred = ctx.accountId == '_' || ctx.accountId.isEmpty
        ? null
        : await CloudCredentialsStore.instance.credFor(
            provider.id,
            ctx.accountId,
          );
    cred ??= await CloudCredentialsStore.instance.soleCredFor(provider.id);
    final fromShare = ctx.share != null && ctx.share!.directPlayable;
    if (cred == null && !fromShare) {
      throw StateError(tr('网盘账号未绑定或已失效'));
    }
    final link = fromShare
        ? await provider.getShareDirectLink(cred, ctx.share!, ctx.file)
        : await provider.getDirectLink(
            cred ?? const <String, String>{},
            ctx.file,
          );
    DirectLinkCache.instance.put(item.path, link);
    return link;
  }

  /// 网盘歌曲实际下载：直链 + headers 复用 rust 流式下载与 MediaStore 回退；
  /// 无在线音源元数据，跳过歌词/封面/元数据收尾（网盘文件自带内嵌标签）。
  Future<(String, String)> _performCloudDownload(
    DownloadTask task,
    AppSettings? settings,
  ) async {
    final item = QueueItem(
      path: task.songPath,
      title: task.title,
      artist: task.artist,
      album: task.album,
      source: task.source,
      cloudInfoJson: task.cloudInfoJson,
    );
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) throw StateError(tr('网盘歌曲信息缺失，请重新添加'));
    final link = await _resolveCloudLinkForDownload(item);

    _updateTask(task.songPath, progressPercent: 40);

    final dir = await _downloadDir();
    // 伪 URL 仅用于 rust 侧扩展名推断（网盘文件名自带正确扩展名；
    // 直链 URL 文件名多为 hash，不可作文件名来源）。
    final extUrl =
        'https://cloud-download.local/${Uri.encodeComponent(ctx.file.name)}';
    final headersJson = jsonEncode(link.headers);
    final (destPath, resolveFallback) = await _resolveDestPath(
      dir: dir,
      title: task.title,
      artist: task.artist,
      album: task.album,
      url: extUrl,
      quality: 'source',
      keepSourceFilename: false,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
      overwriteExisting: settings?.overwriteExisting ?? false,
    );

    // 直写目录不可用（不存在/无权限）：跳过直写，直接走 MediaStore 兼容写入
    if (resolveFallback) {
      final fallback = await _mediaStoreFallback(
        url: link.url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: const {},
        settings: settings,
        headersJson: headersJson,
      );
      if (fallback == null) {
        ApplicationLogManager.instance.error(
          '下载',
          'MediaStore 回退也失败：目录 $dir 不可用',
        );
        throw StateError(tr('下载目录不可用，请重新选择'));
      }
      ApplicationLogManager.instance.warn(
        '下载',
        '已回退写入：$fallback（目标目录 ${p.basename(dir)}）',
      );
      _updateTask(task.songPath, progressPercent: 95);
      return (fallback, 'source');
    }

    _updateTask(task.songPath, progressPercent: 60);

    var finalPath = destPath;
    try {
      await downloadOnlineSong(
        url: link.url,
        destPath: destPath,
        headersJson: headersJson,
      );
    } catch (e) {
      final msg = e.toString();
      final directWriteFailure =
          msg.contains('创建目标文件失败') ||
          msg.contains('写入文件失败') ||
          msg.contains('创建下载目录失败');
      if (!directWriteFailure) rethrow;
      ApplicationLogManager.instance.warn(
        '下载',
        '直写 $destPath 失败，回退 MediaStore 兼容模式：$msg',
      );
      final fallback = await _mediaStoreFallback(
        url: link.url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: const {},
        settings: settings,
        headersJson: headersJson,
      );
      if (fallback == null) {
        ApplicationLogManager.instance.error('下载', 'MediaStore 回退也失败：$msg');
        rethrow;
      }
      ApplicationLogManager.instance.warn(
        '下载',
        '已回退写入：$fallback（目标目录 ${p.basename(dir)}）',
      );
      finalPath = fallback;
    }

    // 网盘文件可能自带内嵌标签：收尾按开关走，且仅缺标题时才补写，
    // 已有标签（含封面/歌词）的原文件保持原样
    if (finalPath == destPath) {
      _updateTask(task.songPath, progressPercent: 85);
      await _finalizeExtras(
        item,
        finalPath,
        const {},
        settings,
        onlyIfMissing: true,
      );
    }

    _updateTask(task.songPath, progressPercent: 95);

    return (finalPath, 'source');
  }

  Future<bool> isAlreadyDownloaded(String songPath) async {
    final matched =
        state.history
            .where((h) => h.songPath == songPath && h.filePath.isNotEmpty)
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in matched) {
      try {
        if (await File(h.filePath).exists()) return true;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return false;
  }

  /// 已下载且本地文件仍存在的最新文件路径；无则返回 null。
  /// 供播放链路做"本地优先"（对齐桌面端：有本地下载就不走在线解析），
  /// 未下载的歌零磁盘 IO（先内存匹配再验文件）。
  Future<String?> localFileFor(String songPath) async {
    if (songPath.isEmpty) return null;
    final matched =
        state.history
            .where((h) => h.songPath == songPath && h.filePath.isNotEmpty)
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in matched) {
      try {
        final f = File(h.filePath);
        if (await f.exists() && await f.length() > 0) return h.filePath;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return null;
  }

  /// 跨源模糊匹配兜底：同一首歌从不同源（kw/wy/tx...）加入歌单/收藏时
  /// 播链键不同，精确匹配 [localFileFor] 命不中其他源的本地文件。
  /// 规则（保守，宁缺勿错）：标题归一化后完全相等 + 歌手归一化相等或
  /// 互为包含（合作曲 "/"、"："）+ 双方都有时长时差值 ≤3s；
  /// 多条命中取最新且文件存在。未命中零磁盘 IO。
  Future<String?> localFileFuzzyFor({
    required String title,
    String? artist,
    int? durationMs = 0,
    String? excludeSongPath,
  }) async {
    final normTitle = _normForMatch(title);
    if (normTitle.isEmpty) return null;
    final normArtist = _normForMatch(artist ?? '');
    final candidates =
        state.history
            .where(
              (h) =>
                  h.filePath.isNotEmpty &&
                  h.songPath != excludeSongPath &&
                  _normForMatch(h.title ?? h.fileName) == normTitle,
            )
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in candidates) {
      final hArtist = _normForMatch(h.artist ?? '');
      final artistOk =
          normArtist.isEmpty ||
          hArtist.isEmpty ||
          hArtist == normArtist ||
          hArtist.contains(normArtist) ||
          normArtist.contains(hArtist);
      if (!artistOk) continue;
      final hDur = h.durationMs;
      if (hDur > 0 && (durationMs ?? 0) > 0) {
        if ((hDur - durationMs!).abs() > 3000) continue;
      }
      try {
        final f = File(h.filePath);
        if (await f.exists() && await f.length() > 0) return h.filePath;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return null;
  }

  /// 匹配归一化：小写 + 去所有空白。刻意不去括号内容——"歌名 (DJ版)"
  /// 与"歌名"是不同录音，模糊匹配不能跨版本错配。
  static String _normForMatch(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

  void _drain() {
    final settings = _ref.read(settingsProvider).valueOrNull;
    final limit = (settings?.downloadConcurrency ?? 3).clamp(1, 5);
    while (_active < limit && _pending.isNotEmpty) {
      final task = _pending.removeAt(0);
      _active++;
      _updateTask(task.songPath, status: DownloadStatus.downloading);
      _execute(task);
    }
  }

  Future<void> _execute(DownloadTask task) async {
    try {
      _updateTask(
        task.songPath,
        status: DownloadStatus.downloading,
        progressPercent: 15,
      );
      final settings = _ref.read(settingsProvider).valueOrNull;
      final (filePath, usedQuality) = task.songPath.startsWith('cloud://')
          ? await _performCloudDownload(task, settings)
          : await _performDownload(task, settings);
      final entry = DownloadHistoryEntry(
        songPath: task.songPath,
        filePath: filePath,
        fileName: fileNameFromPath(filePath),
        quality: usedQuality,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
        title: task.title,
        artist: task.artist,
        durationMs: task.durationMs,
      );
      await _recordHistory(entry);
      _updateTask(
        task.songPath,
        status: DownloadStatus.done,
        filePath: filePath,
        progressPercent: 100,
      );
    } catch (e) {
      _updateTask(
        task.songPath,
        status: DownloadStatus.failed,
        error: e is PluginEngineException
            ? e.message
            : tr('下载失败：{e}', {'e': e.toString()}),
      );
    } finally {
      _active--;
      _drain();
    }
  }

  Future<(String, String)> _performDownload(
    DownloadTask task,
    AppSettings? settings,
  ) async {
    final item = QueueItem(
      path: task.songPath,
      title: task.title,
      artist: task.artist,
      album: task.album,
      coverUrl: task.coverUrl,
      source: task.source,
      onlineSongJson: task.onlineSongJson,
      onlineInfoJson: task.onlineInfoJson,
    );
    final songJson = item.onlineSongJson ?? item.onlineInfoJson;
    if (songJson == null || songJson.isEmpty) {
      throw StateError(tr('在线歌曲信息缺失'));
    }
    final parsed = jsonDecode(songJson) as Map<String, dynamic>;

    var usedQuality = task.quality;
    String? url;
    Map<String, String>? urlHeaders;
    String? ekey;
    String? cek;
    // 劣质插件一轮全组超时就要 8~30s，顺着音质梯子串行拖几分钟，期间
    // 网络与插件引擎被占满，整机表现为「下载时格外卡顿」。这里加
    // 单候选 20s + 整曲 90s 硬上限，与播放链路 8s 超时同一套防御。
    final resolveDeadline = DateTime.now().add(const Duration(seconds: 90));
    for (final q in _qualityCandidates(
      task.quality,
      settings?.downloadQualityFallbackBehavior ?? 'lower',
    )) {
      if (DateTime.now().isAfter(resolveDeadline)) {
        AppLog.warn('download', '直链解析超预算（90s）提前终止: ${task.title}');
        break;
      }
      ResolvedMediaUrl? tried;
      try {
        tried =
            await (parsed.containsKey('pluginId')
                    ? _resolvePluginUrl(parsed, q)
                    : _resolveLxUrl(songJson, q))
                .timeout(const Duration(seconds: 20));
      } on TimeoutException {
        AppLog.warn('download', '直链解析单候选超时（20s）跳过 $q: ${task.title}');
        continue;
      } on PluginEngineException catch (e) {
        if (PluginEngine.isAuthFailureMessage(e.message)) rethrow;
        continue;
      }
      if (tried == null) continue;
      final u = tried.url;
      final reported = tried.quality ?? q;
      final effective = resolveActualQuality(reported, u);
      if (effective != reported) {
        continue;
      }
      url = u;
      urlHeaders = tried.headers;
      ekey = tried.ekey;
      cek = tried.cek;
      usedQuality = effective;
      break;
    }
    if (url == null) throw StateError(tr('直链解析失败'));

    final dlHeaders = await withBilibiliStreamCookie(
      url,
      normalizeMediaRequestHeaders(url, urlHeaders),
      dataDir: _ref.read(appDataDirProvider.future),
    );
    final headersJson = jsonEncode(dlHeaders ?? <String, String>{});

    _updateTask(task.songPath, progressPercent: 40);

    final dir = await _downloadDir();
    final (destPath, resolveFallback) = await _resolveDestPath(
      dir: dir,
      title: item.title,
      artist: item.artist,
      album: item.album,
      url: url,
      quality: usedQuality,
      keepSourceFilename: settings?.keepSourceFilename ?? false,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
      overwriteExisting: settings?.overwriteExisting ?? false,
      cek: cek,
    );

    // 直写目录不可用（不存在/无权限）：跳过直写，直接走 MediaStore 兼容写入
    if (resolveFallback) {
      final fallback = await _mediaStoreFallback(
        url: url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: parsed,
        settings: settings,
        headersJson: headersJson,
        ekey: ekey,
        cek: cek,
      );
      if (fallback == null) {
        ApplicationLogManager.instance.error(
          '下载',
          'MediaStore 回退也失败：目录 $dir 不可用',
        );
        throw StateError(tr('下载目录不可用，请重新选择'));
      }
      ApplicationLogManager.instance.warn(
        '下载',
        '已回退写入：$fallback（目标目录 ${p.basename(dir)}）',
      );
      _updateTask(task.songPath, progressPercent: 95);
      return (fallback, usedQuality);
    }

    _updateTask(task.songPath, progressPercent: 60);

    var finalPath = destPath;
    try {
      await downloadOnlineSong(
        url: url,
        destPath: destPath,
        ekey: ekey,
        cek: cek,
        headersJson: headersJson,
      );
    } catch (e) {
      final msg = e.toString();
      final directWriteFailure =
          msg.contains('创建目标文件失败') ||
          msg.contains('写入文件失败') ||
          msg.contains('创建下载目录失败');
      if (!directWriteFailure) rethrow;
      ApplicationLogManager.instance.warn(
        '下载',
        '直写 $destPath 失败，回退 MediaStore 兼容模式：$msg',
      );
      final fallback = await _mediaStoreFallback(
        url: url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: parsed,
        settings: settings,
        headersJson: headersJson,
        ekey: ekey,
        cek: cek,
      );
      if (fallback == null) {
        ApplicationLogManager.instance.error('下载', 'MediaStore 回退也失败：$msg');
        rethrow;
      }
      ApplicationLogManager.instance.warn(
        '下载',
        '已回退写入：$fallback（目标目录 ${p.basename(dir)}）',
      );
      finalPath = fallback;
    }

    _updateTask(task.songPath, progressPercent: 85);

    // 收尾项（嵌入/独立歌词）由 _finalizeExtras 内部按开关统一判断
    if (finalPath == destPath) {
      await _finalizeExtras(item, destPath, parsed, settings);
    }

    _updateTask(task.songPath, progressPercent: 95);

    return (finalPath, usedQuality);
  }

  /// 解析下载目标路径；目录不可写/不存在（如未授予「所有文件访问」）时，
  /// 改在应用缓存目录（恒可写）解析文件名并返回回退标记，
  /// 由调用方改走 MediaStore 兼容写入（与直写失败同一条回退链）。
  Future<(String, bool)> _resolveDestPath({
    required String dir,
    required String title,
    required String artist,
    required String album,
    required String url,
    required String quality,
    required bool keepSourceFilename,
    required String fileNameStyle,
    required bool overwriteExisting,
    String? cek,
  }) async {
    try {
      final destPath = await resolveDownloadFullPath(
        directory: dir,
        title: title,
        artist: artist,
        album: album,
        url: url,
        quality: quality,
        keepSourceFilename: keepSourceFilename,
        fileNameStyle: fileNameStyle,
        overwriteExisting: overwriteExisting,
        cek: cek,
      );
      return (destPath, false);
    } catch (e) {
      final msg = e.toString();
      if (!msg.contains('创建下载目录失败')) rethrow;
      ApplicationLogManager.instance.warn(
        '下载',
        '解析直写路径失败，回退 MediaStore 兼容模式：$msg',
      );
      final cache = await getTemporaryDirectory();
      final destPath = await resolveDownloadFullPath(
        directory: cache.path,
        title: title,
        artist: artist,
        album: album,
        url: url,
        quality: quality,
        keepSourceFilename: keepSourceFilename,
        fileNameStyle: fileNameStyle,
        overwriteExisting: overwriteExisting,
        cek: cek,
      );
      return (destPath, true);
    }
  }

  Future<String?> _mediaStoreFallback({
    required String url,
    required String dir,
    required String destPath,
    required QueueItem item,
    required Map<String, dynamic> parsed,
    AppSettings? settings,
    required String headersJson,
    String? ekey,
    String? cek,
  }) async {
    if (!Platform.isAndroid) return null;
    if (!await MediaStoreWriter.available) return null;
    try {
      final cache = await getTemporaryDirectory();
      final ext = p.extension(destPath);
      final tempPath = p.join(
        cache.path,
        'dl_fallback_${DateTime.now().microsecondsSinceEpoch}$ext',
      );
      await downloadOnlineSong(
        url: url,
        destPath: tempPath,
        ekey: ekey,
        cek: cek,
        headersJson: headersJson,
      );

      final saveLyricsFile = settings?.downloadLyrics ?? true;
      // 收尾项由 _finalizeExtras 内部按开关统一判断；
      // 网盘任务仅缺标题才补写（防覆盖原文件标签）
      await _finalizeExtras(
        item,
        tempPath,
        parsed,
        settings,
        onlyIfMissing: item.path.startsWith('cloud://'),
      );

      final relativePath = _mediaRelativePath(dir);
      final finalPath = await MediaStoreWriter.writeFromPath(
        relativePath: relativePath,
        displayName: p.basename(destPath),
        mime: _mimeFromExtension(ext),
        srcPath: tempPath,
      );
      if (finalPath == null) return null;

      final baseNoExt = tempPath.substring(0, tempPath.length - ext.length);
      final fmt = settings?.downloadLyricsFormat ?? 'lrc';
      final tempLyrics = File('$baseNoExt.$fmt');
      if (saveLyricsFile && await tempLyrics.exists()) {
        await MediaStoreWriter.writeFromPath(
          relativePath: 'Download/弦予',
          displayName: '${p.basenameWithoutExtension(destPath)}.$fmt',
          mime: 'application/octet-stream',
          srcPath: tempLyrics.path,
        );
      }
      for (final f in [File(tempPath), tempLyrics, File('$baseNoExt.cover')]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (e) {
          AppLog.debug('download', '清理临时文件失败: $e');
        }
      }
      return finalPath;
    } catch (_) {
      return null;
    }
  }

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

  Future<void> _finalizeExtras(
    QueueItem item,
    String filePath,
    Map<String, dynamic> parsed,
    AppSettings? settings, {
    bool onlyIfMissing = false,
  }) async {
    try {
      final embedMetadata = settings?.embedDownloadMetadata ?? true;
      final embedLyrics = settings?.embedDownloadLyrics ?? false;
      final embedCover = settings?.embedDownloadCover ?? true;
      final saveLyricsFile = settings?.downloadLyrics ?? true;

      if (!embedMetadata && !embedLyrics && !embedCover && !saveLyricsFile) {
        return;
      }

      final wordByWord =
          (settings?.downloadLyricsStyle ?? 'word-by-word') != 'line-by-line';
      String? lyricsText;
      if (onlyIfMissing) {
        // 网盘任务：无在线歌词来源，不抓取（盘名不是 lx 源，请求必败）
        lyricsText = '';
      } else if (saveLyricsFile || embedLyrics) {
        if (parsed.containsKey('pluginId')) {
          lyricsText = await _fetchPluginLyric(parsed, wordByWord: wordByWord);
          // 插件不支持 lyric action 时回退原生歌词抓取（与播放链路兜底同源）
          lyricsText ??= await _fetchNativeLyricsForDownload(
            item,
            wordByWord: wordByWord,
          );
        } else {
          final source = item.source ?? parsed['source'] ?? '';
          if (source.isNotEmpty) {
            lyricsText = await _fetchLxLyric(
              source,
              item.onlineInfoJson ?? '',
              wordByWord: wordByWord,
            );
          }
        }
        lyricsText ??= '';
      }

      final dot = filePath.lastIndexOf('.');
      final base = dot == -1 ? filePath : filePath.substring(0, dot);
      final lyricsFormat = settings?.downloadLyricsFormat ?? 'lrc';
      final convertedLyrics = _convertLyricsFormat(
        lyricsText ?? '',
        lyricsFormat,
      );
      // 封面仅在内存中用于嵌入，不单独写 .cover 文件。
      // 嵌入用高清升级 URL（与通知封面同一套规则），原 URL 留作回退。
      String? coverUrl;
      String? coverFallbackUrl;
      final originalCover = item.coverUrl;
      if (embedCover && originalCover != null && originalCover.isNotEmpty) {
        final hd = CoverMaterializer(
          _ref.read(coverProxyProvider),
        ).hdCoverUrl(originalCover);
        coverUrl = hd ?? originalCover;
        coverFallbackUrl = hd != null ? originalCover : null;
      }
      final request = jsonEncode({
        // 独立歌词文件仅在该开关开启时落盘，否则传 null（对齐桌面端口径）
        'lyricsText': (saveLyricsFile && convertedLyrics.isNotEmpty)
            ? convertedLyrics
            : null,
        'lyricsPath': saveLyricsFile ? '$base.$lyricsFormat' : null,
        'coverUrl': coverUrl,
        'coverFallbackUrl': coverFallbackUrl,
        'coverPath': null,
        'metadata': embedMetadata
            ? {
                'filePath': filePath,
                'title': item.title.isEmpty ? null : item.title,
                'artist': item.artist.isEmpty ? null : item.artist,
                'album': item.album.isEmpty ? null : item.album,
                if (embedLyrics && convertedLyrics.isNotEmpty)
                  'lyrics': convertedLyrics,
              }
            : null,
        'embedCover': embedCover,
        'onlyIfEmptyTitle': onlyIfMissing,
      });
      final resJson = await finalizeDownloadExtras(requestJson: request);
      // rust 返回的嵌入结果此前被整体丢弃：嵌入失败用户无感知、日志也无线索
      try {
        final res = (jsonDecode(resJson) as Map).cast<String, dynamic>();
        final metaErr = res['metadata_error'] as String?;
        final metaDone = res['metadata_embedded'] == true;
        if (metaErr != null && metaErr.isNotEmpty) {
          AppLog.warn('download', '元数据嵌入失败: $metaErr');
        } else if (onlyIfMissing) {
          // 网盘防覆盖模式：meta=false 即文件已有内嵌标题，属预期结果
          AppLog.info(
            'download',
            metaDone ? '网盘文件缺内嵌标题，已补写' : '网盘文件已有内嵌标签，保持原样',
          );
        } else if (embedMetadata) {
          AppLog.info(
            'download',
            '收尾完成 lyrics=${res['lyrics_saved']} meta=$metaDone',
          );
        }
      } catch (_) {
        // 结果解析失败不影响收尾本身
      }
    } catch (e) {
      AppLog.warn('download', '下载收尾（歌词/封面/元数据）失败: $e');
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

  Future<ResolvedMediaUrl?> _resolveLxUrl(
    String songJson,
    String quality,
  ) async {
    final info = (jsonDecode(songJson) as Map).cast<String, dynamic>();
    // qs 源走原生取流（带 CENC cek），不依赖 lx 源脚本
    if (info['source'] == 'qs') {
      return resolveQsUrl(quality, info);
    }
    final engine = await _ref.read(pluginEngineProvider.future);
    final resolved = await engine.resolveLxUrl(info, quality);
    final url = resolved?['url'] as String?;
    return (url == null || url.isEmpty) ? null : ResolvedMediaUrl(url: url);
  }

  Future<ResolvedMediaUrl?> _resolvePluginUrl(
    Map<String, dynamic> songJson,
    String quality,
  ) async {
    final pluginId = songJson['pluginId'] as String?;
    final sourceKey = songJson['source'] as String? ?? '';
    final musicInfo = songJson['musicInfo'] as Map<String, dynamic>? ?? {};
    final format = songJson['format'] as String? ?? 'lx';
    if (pluginId == null || pluginId.isEmpty) throw StateError(tr('插件信息缺失'));

    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final source = sources.where((s) => s.id == pluginId).toList();
    if (source.isEmpty) {
      // 入库插件快照失效（插件被禁用/删除/指纹变化）不再直接抛「插件未
      // 启用」终止整曲下载——播放链路 resolveLxUrl 本就按平台键在全部
      // 启用 lx 插件间轮转，下载回退同款：任一插件解析出直链即用。
      // 此前 10 首批量下载只成 1 首，即快照失效歌全在此处抛错跳过
      AppLog.warn('download', '入库插件快照失效 pluginId=$pluginId，回退全插件解析');
      final mapped = lxSourceKeyForPlatform(sourceKey);
      final base = <String, dynamic>{...musicInfo};
      final cands = <String>{
        if (mapped.isNotEmpty) mapped,
        lxSourceKeyForPlatform(musicInfo['source']?.toString() ?? ''),
        lxSourceKeyForPlatform(musicInfo['platform']?.toString() ?? ''),
      }.toList()..remove('');
      if (cands.isEmpty) cands.add(sourceKey);
      for (final cand in cands) {
        base['source'] = cand;
        try {
          final resolved = await engine
              .resolveLxUrl(base, quality)
              .timeout(const Duration(seconds: 20));
          final url = resolved?['url'] as String?;
          if (url == null || url.isEmpty) continue;
          final type = resolved?['type'];
          final reported = type is String && type.isNotEmpty
              ? PluginEngine.normalizeQualityKey(type)
              : null;
          return ResolvedMediaUrl(
            url: url,
            quality: reported,
            headers: resolved?['headers'] as Map<String, String>?,
          );
        } on TimeoutException {
          continue;
        } on PluginEngineException catch (e) {
          if (PluginEngine.isAuthFailureMessage(e.message)) rethrow;
          continue;
        } catch (_) {
          continue;
        }
      }
      return null;
    }

    if (usesMfSandboxValue(format)) {
      return pluginGetMediaUrl(
        engine,
        source.first,
        musicInfo,
        preferred: quality,
      );
    }

    // 存量导入歌单的 songJson 缺顶层 source：LX 聚合源取链依赖平台键。
    // 曲目 platform/source 归一化优先，仍无则按插件声明平台逐个兜底
    var platformCandidates = <String>[];
    final mapped = lxSourceKeyForPlatform(sourceKey);
    if (mapped.isNotEmpty) {
      platformCandidates = [mapped];
    } else {
      platformCandidates = {
        for (final v in [
          musicInfo['source']?.toString() ?? '',
          musicInfo['platform']?.toString() ?? '',
        ])
          lxSourceKeyForPlatform(v),
      }.toList()..remove('');
      if (platformCandidates.isEmpty) {
        platformCandidates = source.first.sources.toList();
      }
    }

    for (final cand in platformCandidates) {
      final result = await engine.getMusicUrl(
        source.first,
        cand,
        musicInfo,
        quality,
      );
      final url = result?['url'] as String? ?? '';
      if (url.isEmpty || !RegExp(r'^https?://').hasMatch(url)) continue;
      final type = result?['type'];
      final reported = type is String && type.isNotEmpty
          ? PluginEngine.normalizeQualityKey(type)
          : null;
      return ResolvedMediaUrl(url: url, quality: reported);
    }
    return null;
  }

  Future<String?> _fetchLxLyric(
    String source,
    String songInfoJson, {
    required bool wordByWord,
  }) async {
    if (songInfoJson.isEmpty) return null;
    // lx_lyric 链路固定原生实现；服务端签名配置可关闭该链路
    if (fallbackMethodDisabled(kFallbackModuleLxLyric, 'fetchLyric')) {
      return null;
    }
    final raw = await fetchLyricFromSource(
      source: source,
      songInfoJson: songInfoJson,
    );
    if (raw.isEmpty || raw == 'null') return null;
    final obj = jsonDecode(raw) as Map<String, dynamic>;
    final text = wordByWord
        ? (obj['lxlyric'] ?? obj['yrc'] ?? obj['qrc'] ?? obj['lyric'])
                  as String? ??
              ''
        : (obj['lyric'] as String?) ?? '';
    return text.isEmpty ? null : text;
  }

  Future<String?> _fetchPluginLyric(
    Map<String, dynamic> songJson, {
    required bool wordByWord,
  }) async {
    final pluginId = songJson['pluginId'] as String?;
    final sourceKey = songJson['source'] as String? ?? '';
    final musicInfo = songJson['musicInfo'] as Map<String, dynamic>? ?? {};
    if (pluginId == null || pluginId.isEmpty) return null;

    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final source = sources.where((s) => s.id == pluginId).toList();
    if (source.isEmpty) return null;

    final lyric = await engine.getLyric(source.first, sourceKey, musicInfo);
    if (lyric == null) return null;
    final text = wordByWord
        ? (lyric['lxlyric'] ??
                      lyric['yrc'] ??
                      lyric['qrc'] ??
                      lyric['eslrc'] ??
                      lyric['lyric'] ??
                      lyric['rawLrc'])
                  as String? ??
              ''
        : ((lyric['lyric'] ?? lyric['rawLrc']) as String?) ?? '';
    if (text.isEmpty || pluginLyricLooksEncrypted(text)) return null;
    return text;
  }

  /// 插件歌词为空时的原生歌词兜底（与播放链路 fetchNativeLyricResult 同源），
  /// 返回 null 表示无可用歌词。
  Future<String?> _fetchNativeLyricsForDownload(
    QueueItem item, {
    required bool wordByWord,
  }) async {
    try {
      final repo = _ref.read(lyricsRepositoryProvider);
      final native = await repo.fetchNativeLyricResult(item);
      if (native == null) return null;
      final text = wordByWord
          ? (native['lxlyric'] ??
                    native['yrc'] ??
                    native['qrc'] ??
                    native['eslrc'] ??
                    native['lyric'] ??
                    native['rawLrc']) ??
                ''
          : (native['lyric'] ?? native['rawLrc']) ?? '';
      if (text.isEmpty) return null;
      if (!pluginLyricLooksEncrypted(text)) return text;
      final decrypted = await repo.decryptEncryptedLyric(text);
      return (decrypted != null && decrypted.trim().isNotEmpty)
          ? decrypted
          : null;
    } catch (e) {
      AppLog.warn('download', '原生歌词兜底失败: $e');
      return null;
    }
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

  Future<void> _recordHistory(DownloadHistoryEntry entry) {
    return _runHistorySerialized(() async {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final map = <String, dynamic>{};
      for (final e in state.history) {
        if (e.songPath != entry.songPath) map[e.songPath] = e.toJson();
      }
      map[entry.songPath] = entry.toJson();
      await writeDownloadHistory(dataDir: dataDir, content: jsonEncode(map));
      state = state.copyWith(
        history: [
          entry,
          ...state.history.where((e) => e.songPath != entry.songPath),
        ],
      );
    });
  }

  void _updateTask(
    String songPath, {
    DownloadStatus? status,
    String? error,
    String? filePath,
    int? progressPercent,
  }) {
    state = state.copyWith(
      tasks: state.tasks.map((t) {
        if (t.songPath != songPath) return t;
        return t.copyWith(
          status: status ?? t.status,
          error: error,
          filePath: filePath,
          progressPercent: progressPercent ?? t.progressPercent,
        );
      }).toList(),
    );
    _syncNotificationProgress();
  }

  void _syncNotificationProgress() {
    final activeTasks = state.tasks
        .where(
          (t) =>
              t.status == DownloadStatus.downloading ||
              t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.done ||
              t.status == DownloadStatus.failed,
        )
        .toList();

    if (activeTasks.isEmpty) {
      DownloadNotificationService.dismiss();
      return;
    }

    final totalCount = activeTasks.length;
    final doneCount = activeTasks
        .where((t) => t.status == DownloadStatus.done)
        .length;

    DownloadTask currentTask;
    final downloadingList = activeTasks
        .where((t) => t.status == DownloadStatus.downloading)
        .toList();
    if (downloadingList.isNotEmpty) {
      currentTask = downloadingList.first;
    } else {
      currentTask = activeTasks.first;
    }

    final isAllDone = doneCount == totalCount && totalCount > 0;

    DownloadNotificationService.update(
      currentTitle: currentTask.title,
      currentArtist: currentTask.artist,
      doneCount: doneCount,
      totalCount: totalCount,
      progressPercent: isAllDone
          ? 100
          : (currentTask.status == DownloadStatus.done
                ? 100
                : currentTask.progressPercent),
      isFinished: isAllDone,
      isFailed: currentTask.status == DownloadStatus.failed,
    );
  }

  Future<void> removeHistory(String songPath) {
    return _runHistorySerialized(() async {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final map = <String, dynamic>{};
      for (final e in state.history) {
        if (e.songPath != songPath) map[e.songPath] = e.toJson();
      }
      await writeDownloadHistory(dataDir: dataDir, content: jsonEncode(map));
      state = state.copyWith(
        history: state.history.where((e) => e.songPath != songPath).toList(),
      );
    });
  }

  Future<void> clearHistory({bool deleteFiles = false}) {
    return _runHistorySerialized(() async {
      if (deleteFiles) {
        for (final entry in state.history) {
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
      state = state.copyWith(history: const []);
    });
  }

  Future<void> _deleteDownloadedFile(String path) async {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (e) {
      AppLog.debug('download', '删除下载文件失败: $e');
    }
    if (await File(path).exists()) {
      await MediaStoreWriter.deleteMedia(path);
    }
  }

  void clearFinishedTasks() {
    state = state.copyWith(
      tasks: state.tasks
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
    state = state.copyWith(
      tasks: state.tasks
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

String fileNameFromPath(String filePath) {
  final parts = filePath.split(RegExp(r'[\\/]'));
  return parts.last.isNotEmpty ? parts.last : filePath;
}

final downloadProvider = StateNotifierProvider<DownloadManager, DownloadState>((
  ref,
) {
  return DownloadManager(ref);
});
