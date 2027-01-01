import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/app_paths.dart';
import '../core/json_safe.dart';
import '../core/db_path.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../core/queue_item.dart';
import '../favorites/favorites_provider.dart';
import '../plugin/plugin_backup_import.dart';
import '../playlist/playlist_provider.dart';
import '../rust/api.dart';
import 'ios_folder_channel.dart';
import 'library_bundle_codec.dart';
import '../core/saf_channel.dart';

LibraryState _stateFromBundleJson(LibraryBundleJson data, List<Song> songs) =>
    LibraryState(
      songs: songs,
      folders: data.folders,
      artists: data.artists.map(ArtistInfo.fromJson).toList(),
      albums: data.albums.map(AlbumInfo.fromJson).toList(),
      folderRoot: data.folderRoot.map(FolderNodeData.fromJson).toList(),
      loading: false,
    );
class FolderUnauthorizedException implements Exception {
  final String folder;
  const FolderUnauthorizedException(this.folder);
  @override
  String toString() => '「$folder」授权已失效，请重新授权';
}

class Song {
  final String path;
  final String title;
  final String artist;
  final String album;
  final String albumKey;
  final int duration;
  final String format;
  final String? coverThumbPath;

  /// 源文件采样率（Hz，0=未知）。Rust 扫描时就已入库，直接取自 `sample_rate`。
  final int sampleRate;
  /// 源文件位深（bit，null=未知：如 MP3 这类无损压缩容器没有固定位深）。
  final int? bitDepth;

  /// 实际编码格式（如 flac / alac / mp3），比容器 format 更精确，可为空。
  final String? codec;
  const Song({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumKey,
    required this.duration,
    required this.format,
    this.coverThumbPath,
    this.sampleRate = 0,
    this.bitDepth,
    this.codec,
  });

  factory Song.fromJson(Map<String, dynamic> j) => Song(
    path: jsonNullableString(j['path']) ?? '',
    title: jsonNullableString(j['title']) ?? '',
    artist: jsonNullableString(j['artist']) ?? '',
    album: jsonNullableString(j['album']) ?? '',
    albumKey: jsonNullableString(j['album_key']) ?? '',
    duration: jsonInt(j['duration'], 0),
    format: jsonNullableString(j['format']) ?? '',
    coverThumbPath: jsonNullableString(j['cover_thumb_path']),
    sampleRate: jsonInt(j['sample_rate'], 0),
    bitDepth: jsonNullableInt(j['bit_depth']),
    codec: jsonNullableString(j['codec']),
  );
  QueueItem toQueueItem() => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: duration * 1000,
    coverPath: coverThumbPath,
  );
}

class ArtistInfo {
  final int id;
  final String name;
  final int count;
  final String? avatarPath;
  final String firstSongPath;
  const ArtistInfo({
    required this.id,
    required this.name,
    required this.count,
    this.avatarPath,
    this.firstSongPath = '',
  });

  factory ArtistInfo.fromJson(Map<String, dynamic> j) => ArtistInfo(
    id: jsonInt(j['id'], 0),
    name: jsonNullableString(j['name']) ?? '',
    count: jsonInt(j['count'], 0),
    avatarPath: jsonNullableString(j['avatar_path'] ?? j['avatarPath']),
    firstSongPath: jsonString(j['first_song_path'] ?? j['firstSongPath']),
  );
}
class AlbumInfo {
  final String key;
  final String name;
  final int count;
  final String artist;
  final String firstSongPath;
  const AlbumInfo({
    required this.key,
    required this.name,
    required this.count,
    required this.artist,
    required this.firstSongPath,
  });

  factory AlbumInfo.fromJson(Map<String, dynamic> j) => AlbumInfo(
    key: jsonNullableString(j['key']) ?? '',
    name: jsonNullableString(j['name']) ?? '',
    count: jsonInt(j['count'], 0),
    artist: jsonNullableString(j['artist']) ?? '',
    firstSongPath: jsonString(j['first_song_path'] ?? j['firstSongPath']),
  );
}

class FolderNodeData {
  final String name;
  final String path;
  final List<FolderNodeData> children;
  final int childCount;
  final int songCount;
  const FolderNodeData({
    required this.name,
    required this.path,
    required this.children,
    required this.childCount,
    this.songCount = 0,
  });
  factory FolderNodeData.fromJson(Map<String, dynamic> j) => FolderNodeData(
    name: jsonNullableString(j['name']) ?? '',
    path: jsonNullableString(j['path']) ?? '',
    children: jsonMapList(j['children']).map(FolderNodeData.fromJson).toList(),
    childCount: jsonInt(j['child_count'] ?? j['childCount']),
    songCount: jsonInt(j['song_count'] ?? j['songCount']),
  );
}

class LibraryState {
  final List<Song> songs;
  final List<String> folders;
  final List<ArtistInfo> artists;
  final List<AlbumInfo> albums;
  final List<FolderNodeData> folderRoot;
  final bool loading;
  final String? error;
  final List<String> unauthorizedFolders;
  const LibraryState({
    this.songs = const [],
    this.folders = const [],
    this.artists = const [],
    this.albums = const [],
    this.folderRoot = const [],
    this.loading = true,
    this.error,
    this.unauthorizedFolders = const [],
  });

  LibraryState copyWith({
    List<Song>? songs,
    List<String>? folders,
    List<ArtistInfo>? artists,
    List<AlbumInfo>? albums,
    List<FolderNodeData>? folderRoot,
    bool? loading,
    String? error,
    List<String>? unauthorizedFolders,
  }) {
    return LibraryState(
      songs: songs ?? this.songs,
      folders: folders ?? this.folders,
      artists: artists ?? this.artists,
      albums: albums ?? this.albums,
      folderRoot: folderRoot ?? this.folderRoot,
      loading: loading ?? this.loading,
      error: error ?? this.error,
      unauthorizedFolders: unauthorizedFolders ?? this.unauthorizedFolders,
    );
  }
}
class LibraryNotifier extends StateNotifier<LibraryState> {
  LibraryNotifier(this._ref) : super(const LibraryState()) {
    load();
  }

  final Ref _ref;
  Future<void>? _inflightLoad;

  /// 并发调用复用同一趟加载（构造函数预加载与页面触发不再重复跑 5 个库查询）。
  Future<void> load() {
    final running = _inflightLoad;
    if (running != null) return running;
    late final Future<void> tracked;
    tracked = _loadOnce().whenComplete(() {
      if (identical(_inflightLoad, tracked)) _inflightLoad = null;
    });
    _inflightLoad = tracked;
    return tracked;
  }
  bool _triedSnapshotSeed = false;
  String? _appliedSnapshotHash;

  Future<void> _loadOnce() async {
    final String dbPath =
        AppPaths.dbPath ?? (await _ref.read(dbPathProvider.future));
    try {
      var seeded = false;
      if (!_triedSnapshotSeed) {
        _triedSnapshotSeed = true;
        final snapFile = File(librarySnapshotPathForDb(dbPath));
        if (await snapFile.exists()) {
          try {
            final bytes = await snapFile.readAsBytes();
            final snap = await Isolate.run(
              () => decodeLibrarySnapshotBytes(bytes),
            );
            state = _stateFromBundleJson(
              snap,
              await _applyCustomOrder(snap.songs.map(Song.fromJson).toList()),
            );
            _appliedSnapshotHash = snap.hash;
            seeded = true;
          } catch (e) {
            AppLog.warn('library', '读取曲库快照失败，回退数据库: $e');
          }
        }
      }
      if (!seeded) state = state.copyWith(loading: true, error: null);
      final bundle = await libraryLoadBundle(dbPath: dbPath);
      final hash = bundle.length >= 6 ? bundle[5] : '';
      if (!seeded || hash != _appliedSnapshotHash) {
        final parsed = await Isolate.run(() => decodeLibraryBundleJson(bundle));
        state = _stateFromBundleJson(
          parsed,
          await _applyCustomOrder(parsed.songs.map(Song.fromJson).toList()),
        );
        _appliedSnapshotHash = hash;
        if (bundle.length >= 6) {
          unawaited(
            guardFuture(
              writeLibrarySnapshot(
                snapshotPath: librarySnapshotPathForDb(dbPath),
                bundle: bundle,
              ),
              tag: 'library_provider:writeSnapshot',
            ),
          );
        }
      }
      await checkSafFolderAuthorization();
      if (Platform.isIOS && state.folders.isNotEmpty) {
        _ref.read(iosFolderChannelProvider).restoreAccess(state.folders);
      }
    } catch (e) {
      if (state.songs.isNotEmpty) {
        state = state.copyWith(loading: false, error: null);
      } else {
        state = state.copyWith(loading: false, error: e.toString());
      }
    }
  }

  Future<void> checkSafFolderAuthorization() async {
    final safFolders = state.folders
        .where((f) => SafChannel.isSafTree(f))
        .toList();
    if (safFolders.isEmpty) {
      if (state.unauthorizedFolders.isNotEmpty) {
        state = state.copyWith(unauthorizedFolders: const []);
      }
      return;
    }
    final lost = <String>[];
    for (final f in safFolders) {
      if (!await SafChannel.isTreeAvailable(f)) lost.add(f);
    }
    state = state.copyWith(unauthorizedFolders: lost);
  }
  List<Song> _parseSongs(String json) =>
      jsonMapList(jsonDecode(json)).map(Song.fromJson).toList();

  static const _customOrderKey = 'localSongsCustomOrder';

  Future<List<String>> _readCustomOrder() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_customOrderKey) ?? const [];
  }
  Future<List<Song>> _applyCustomOrder(List<Song> songs) async {
    final saved = await _readCustomOrder();
    if (saved.isEmpty) return songs;
    final set = saved.toSet();
    final byPath = {for (final s in songs) s.path: s};
    return <Song>[
      for (final p in saved)
        if (byPath.containsKey(p)) byPath[p]!,
      for (final s in songs)
        if (!set.contains(s.path)) s,
    ];
  }

  Future<void> reorderLocalSongs(List<String> orderedPaths) async {
    final current = state.songs;
    final pathSet = orderedPaths.toSet();
    final byPath = {for (final s in current) s.path: s};
    final reordered = <Song>[
      for (final p in orderedPaths)
        if (byPath.containsKey(p)) byPath[p]!,
      for (final s in current)
        if (!pathSet.contains(s.path)) s,
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _customOrderKey,
      reordered.map((s) => s.path).toList(),
    );
    state = state.copyWith(songs: reordered);
  }

  static const _formatExtensions = <String, List<String>>{
    'flac': ['flac'],
    'mp3': ['mp3'],
    'wav': ['wav'],
    'aac': ['aac'],
    'm4a': ['m4a', 'm4b', 'mp4'],
    'ogg': ['ogg', 'oga'],
    'opus': ['opus'],
    'aiff': ['aif', 'aiff'],
    'dsf': ['dsf', 'dff'],
    'ape': ['ape'],
    'wv': ['wv'],
    'qmc': [
      'mgg',
      'mgg0',
      'mggl',
      'mflac',
      'mflac0',
      'qmc0',
      'qmc2',
      'qmc3',
      'qmcflac',
      'qmcogg',
    ],
  };
  Future<void> _reloadSongsFromDb() async {
    try {
      final dbPath = await _ref.read(dbPathProvider.future);
      final songsJson = await getLibrarySongsCached(dbPath: dbPath);
      final parsed = _parseSongs(songsJson);
      state = state.copyWith(
        songs: await _applyCustomOrder(parsed),
        loading: false,
        error: null,
      );
    } catch (e) {
      AppLog.warn('library', '从数据库重载歌曲失败: $e');
    }
  }

  Future<int> scanAllFolders() async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final settings = _ref.read(settingsProvider).valueOrNull;
    final selectedFormats = settings?.scanFormats ?? kSupportedScanFormats;
    final minDuration = settings?.libraryMinDurationSeconds ?? 0;
    final minFileSizeMb = settings?.libraryMinFileSizeMb ?? 0;
    final minFileSizeBytes = (minFileSizeMb * 1024 * 1024).round();

    final allowed = <String>[
      for (final f in selectedFormats) ...(_formatExtensions[f] ?? [f]),
    ];
    final foldersJson = await getLibraryFolders(dbPath: dbPath);
    final folders = jsonMapList(
      jsonDecode(foldersJson),
    ).map((e) => jsonString(e['path'])).where((p) => p.isNotEmpty).toList();

    final tmp = await getTemporaryDirectory();
    final safScanRoot = p.join(tmp.path, 'saf_scan');
    await SafChannel.clearScannedCopiesRoot(safScanRoot);

    var total = 0;
    final errors = <String>[];
    for (final folder in folders) {
      try {
        total += await _scanFolder(
          dbPath,
          folder,
          allowed,
          minDuration,
          minFileSizeBytes,
        );
      } on FolderUnauthorizedException catch (e) {
        errors.add(e.toString());
      } catch (e) {
        // 每目录失败落日志：toast 容量有限会被截断（URI 占满后真实错误
        // 不可见），导出日志又过滤 debug 级别，无此行远程无法定位根因
        final friendly = SafChannel.friendlyFolderName(folder);
        AppLog.warn('library', '扫描目录失败 $friendly: $e');
        errors.add('$friendly: $e');
      }
      await _reloadSongsFromDb();
    }
    // iOS 重装/换签名后容器 UUID 会变，旧绝对路径全部失效，扫描永远
    // 碰不到它们成为僵尸记录。清理「文件已不存在且不在任何登记目录下」
    // 的死路径；登记目录可能只是临时失联（iCloud 未挂载等），不在此列
    if (Platform.isIOS && errors.isEmpty) {
      try {
        await _pruneDeadPaths(dbPath, folders);
      } catch (e) {
        AppLog.warn('library', '清理失效曲库路径失败: $e');
      }
    }
    await load();
    // 收藏对账（2026-12-05 用户定稿）：库已按重扫结果收敛（SAF 删除对账
    // + 路径扫描 ENOENT），把收藏 path 快照对齐到新库——文件改名/搬移的
    // 重绑定，删掉且无法重匹配的标失效保留（绝不自动移除，QQ 音乐同款）。
    // 死收藏此前恒显示「本地」角标且播放必失败（用户反馈根因）
    try {
      final records = [
        for (final s in state.songs)
          (
            path: s.path,
            title: s.title,
            artist: s.artist,
            durationMs: s.duration * 1000,
          ),
      ];
      await _ref.read(favoritesProvider.notifier).reconcileWithLibrary(records);
      // 歌单对账：同规则——重绑定、无法重匹配的标失效保留，绝不删条目
      await _ref
          .read(playlistManagerProvider.notifier)
          .reconcileWithLibrary(records);
    } catch (e) {
      AppLog.warn('library', '收藏/歌单重扫对账失败: $e');
    }
    if (total == 0 && errors.isNotEmpty) {
      throw Exception('扫描失败：${errors.first}');
    }
    return total;
  }
  /// 清理文件已不存在的死路径歌曲（iOS 容器 UUID 变化后的僵尸记录）。
  /// 只处理不在任何登记目录下的路径；按父目录整目录删除，且要求该目录
  /// 下所有已知歌曲全部失效才执行，防止误删仍健在的文件。
  Future<void> _pruneDeadPaths(String dbPath, List<String> folders) async {
    final songsJson = await getLibrarySongsCached(dbPath: dbPath);
    final all = jsonMapList(jsonDecode(songsJson))
        .map((e) => jsonString(e['path']))
        .where((s) => s.startsWith('/'))
        .toList();
    bool registered(String path) =>
        folders.any((r) => path == r || path.startsWith('$r/'));
    Future<bool> exists(String path) async {
      try {
        return await File(path).exists();
      } catch (e) {
        AppLog.debug('library', '检查曲库文件失败: $e');
        return false;
      }
    }

    final missing = <String>[];
    for (final s in all) {
      if (registered(s)) continue;
      if (!await exists(s)) missing.add(s);
    }
    if (missing.isEmpty) return;
    for (final root in missing.map(p.dirname).toSet()) {
      // 该目录下仍有文件健在 → 不整目录删除
      var hasSurvivor = false;
      for (final s in all) {
        if (s.startsWith('$root/') && await exists(s)) {
          hasSurvivor = true;
          break;
        }
      }
      if (hasSurvivor) continue;
      await removeLibraryFolder(dbPath: dbPath, path: root);
      AppLog.info('library', '已清理失效曲库目录: $root');
    }
  }

  Future<int> _scanFolder(
    String dbPath,
    String folder,
    List<String> allowed,
    int minDuration,
    int minFileSizeBytes,
  ) async {
    // 分派读能力矩阵（scan_strategy），不再按平台硬编码：
    // - enumerate_tree_docs：SAF 文档逐条解析（Android）
    // - recursive_walk：真实路径递归（桌面/Android 直读/iOS 书签解析后/手表）
    // - materialize_then_walk：已复制进沙盒的目录，本质上也是递归
    // - none：无本地扫描能力
    final caps = PlatformCaps.libraryCaps;
    if (caps.scanStrategy == 'none') return 0;
    if (caps.canEnumerateTree &&
        SafChannel.isSafTree(folder) &&
        caps.scanStrategy == 'enumerate_tree_docs') {
      return _scanSafTree(
        dbPath,
        folder,
        allowed,
        minDuration,
        minFileSizeBytes,
      );
    }
    // 授权目录（iOS 安全作用域书签）：扫描前拉起访问授权；解析出的真实路径
    // 可能与登记路径不同（iCloud 重新挂载），按解析路径扫描。失败 → 目录失效。
    var scanPath = folder;
    if (caps.folderAccess == 'security_scope_bookmark' && Platform.isIOS) {
      final resolved = await _ref
          .read(iosFolderChannelProvider)
          .ensureAccess(folder);
      if (resolved == null) {
        throw FolderUnauthorizedException(folder);
      }
      scanPath = resolved;
    }
    final songsJson = await scanMusicFolder(
      dbPath: dbPath,
      folderPath: scanPath,
      minimumDurationSeconds: minDuration > 0 ? minDuration : null,
      minimumFileSizeBytes: minFileSizeBytes > 0 ? minFileSizeBytes : null,
      allowedFormats: allowed,
    );
    return jsonList(jsonDecode(songsJson)).length;
  }
  Future<int> _scanSafTree(
    String dbPath,
    String treeUri,
    List<String> allowed,
    int minDuration,
    int minFileSizeBytes,
  ) async {
    // 存储的 URI 可能带 Dart 无法解析的非法百分号编码（Kotlin 宽松/Dart
    // 严格），提前拦截给出可操作提示，避免扫描中途抛 Invalid argument
    // 且真实原因被 URI 全文淹没
    if (!SafChannel.canParseUri(treeUri)) {
      throw FolderUnauthorizedException(
        '${SafChannel.friendlyFolderName(treeUri)}（目录信息异常，请删除后重新添加）',
      );
    }
    if (!await SafChannel.isTreeAvailable(treeUri)) {
      throw FolderUnauthorizedException(
        await SafChannel.friendlyTreeName(treeUri),
      );
    }
    final files = await SafChannel.listAudioTree(treeUri, allowed);
    if (files.isEmpty) return 0;
    final folderKey = SafChannel.treeRootPath(treeUri);
    // 本轮 Documents 枚举的音频全集（含解析失败但真实存在的文件）：
    // 交给 commit 侧做删除对账——全集外的 content:// 记录即已删除文件。
    // 解析颗粒度会受 fd 打开失败/损坏文件影响，不能拿解析结果对账
    final enumeratedPaths = [
      for (final f in files) SafChannel.songPath(treeUri, f.docId),
    ];
    final songs = <Map<String, dynamic>>[];
    final cacheRoot = await _ref.read(coverCacheRootProvider.future);
    final tmp = await getTemporaryDirectory();
    final scanDir = p.join(tmp.path, 'saf_scan');

    for (final f in files) {
      final path = SafChannel.songPath(treeUri, f.docId);
      final fd = await SafChannel.openFd(treeUri, f.docId);
      if (fd < 0) continue;
      try {
        var parsed = <String, dynamic>{};
        var fdOk = false;
        try {
          final songJson = await parseAudioFromFdAndroid(
            fd: fd,
            fileName: f.name,
            pathKey: path,
            format: f.ext,
          );
          parsed = jsonMap(jsonDecode(songJson)) ?? const <String, dynamic>{};
          fdOk = jsonInt(parsed['duration']) > 0;
        } catch (_) {
          fdOk = false;
        }

        String? coverPath;
        if (fdOk) {
          try {
            coverPath = await extractSongCoverThumbnailFromFd(
              cacheRoot: cacheRoot,
              path: path,
              fd: fd,
            );
          } catch (e) {
            AppLog.debug('library', '提取歌曲封面失败: $e');
          }
        } else {
          final localCopy = await SafChannel.copyTreeDocToInternal(
            treeUri,
            f.docId,
            scanDir,
          );
          if (localCopy.isNotEmpty && await File(localCopy).exists()) {
            try {
              final songJson = await parseAudioFromPathAndroid(
                filePath: localCopy,
                fileName: f.name,
                pathKey: path,
                format: f.ext,
              );
              final reparsed =
                  jsonMap(jsonDecode(songJson)) ?? const <String, dynamic>{};
              if (jsonInt(reparsed['duration']) > 0) {
                parsed = reparsed;
              }
              try {
                coverPath = await extractSongCoverThumbnailFromPath(
                  cacheRoot: cacheRoot,
                  sourceKey: path,
                  realPath: localCopy,
                );
              } catch (e) {
                AppLog.debug('library', '提取歌曲封面(本地副本)失败: $e');
              }
            } catch (e) {
              AppLog.debug('library', '解析本地副本音频失败: $e');
            } finally {
              try {
                final file = File(localCopy);
                if (await file.exists()) await file.delete();
              } catch (e) {
                AppLog.debug('library', '删除临时副本失败: $e');
              }
            }
          }
        }
        if (parsed.isEmpty) continue;
        if (coverPath != null && coverPath.isNotEmpty) {
          parsed['cover_thumb_path'] = coverPath;
        }
        songs.add(parsed);
      } finally {
        await SafChannel.closeFd(fd);
      }
    }
    // songs 为空（全部解析失败）也提交：枚举全集对账只清理已删除文件的
    // 死条目，枚举到的文件一律保留，不解析不再意味着丢库
    await scanSafSongsCommit(
      dbPath: dbPath,
      folderKey: folderKey,
      songsJson: jsonEncode(songs),
      minimumDurationSeconds: minDuration > 0 ? minDuration : null,
      minimumFileSizeBytes: minFileSizeBytes > 0 ? minFileSizeBytes : null,
      enumeratedPaths: enumeratedPaths,
    );
    return songs.length;
  }
  Future<List<Song>> songsByArtist(String name) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsByArtist(
      dbPath: dbPath,
      artistName: name,
    );
    final paths = jsonList(jsonDecode(pathsJson)).whereType<String>().toList();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByAlbum(String key) async {
    if (!state.loading && state.songs.isNotEmpty) {
      final hit = state.songs.where((s) => s.albumKey == key).toList();
      if (hit.isNotEmpty) return hit;
    }
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsByAlbum(
      dbPath: dbPath,
      albumKey: key,
    );
    final paths = jsonList(jsonDecode(pathsJson)).whereType<String>().toList();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByFolder(String path) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsForFolderView(
      dbPath: dbPath,
      folderPath: path,
      query: null,
      sortMode: 'title',
    );
    final paths = jsonList(jsonDecode(pathsJson)).whereType<String>().toList();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByPaths(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final dbPath = await _ref.read(dbPathProvider.future);
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<int> importFolderAsPlaylist(String path, {String? name}) async {
    final songs = await songsByFolder(path);
    if (songs.isEmpty) return 0;
    final folderName = path.split(RegExp(r'[\\/]')).last;
    final playlistName = (name == null || name.trim().isEmpty)
        ? folderName
        : name.trim();
    final pm = _ref.read(playlistManagerProvider.notifier);
    await pm.create(playlistName);
    final created = _ref.read(playlistManagerProvider).playlists;
    if (created.isEmpty) return 0;
    final id = created.last.id;
    final imported = songs
        .map(
          (s) => ImportedSong(
            title: s.title,
            artist: s.artist,
            album: s.album,
            duration: s.duration,
            coverThumbPath: s.coverThumbPath,
            localPath: s.path,
            path: s.path,
          ),
        )
        .toList();
    await pm.addSongs(id, imported);
    return songs.length;
  }
}

final libraryProvider = StateNotifierProvider<LibraryNotifier, LibraryState>(
  (ref) => LibraryNotifier(ref),
);

/// path → Song 索引。播放页按当前曲目查源格式（采样率/位深/编码）用，
/// 只在曲库列表变更时重建，不被播放进度之类的刷新带着跑。
final songByPathProvider = Provider<Map<String, Song>>((ref) {
  final songs = ref.watch(libraryProvider.select((s) => s.songs));
  return {for (final s in songs) s.path: s};
});

/// 曲库维护/检索统一出口：页面不直接调用 Rust FFI。
extension LibraryMaintenance on LibraryNotifier {
  Future<int> setSongsHidden(List<String> paths, {required bool hidden}) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    return setLibrarySongsHidden(dbPath: dbPath, paths: paths, hidden: hidden);
  }

  Future<List<Song>> searchSongs(String query, {int limit = 10}) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final json = await searchLibrarySongs(
      dbPath: dbPath,
      query: query,
      limit: BigInt.from(limit),
    );
    return jsonMapList(jsonDecode(json)).map(Song.fromJson).toList();
  }
}
