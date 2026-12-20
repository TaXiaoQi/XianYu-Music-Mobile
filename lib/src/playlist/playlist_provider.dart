import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../player/player_provider.dart';
import '../rust/api.dart' as rust;
import '../sync/sync_trigger.dart';
import 'playlist_store.dart';

class ImportedPlaylistState {
  final List<ImportedPlaylist> playlists;
  final bool loading;

  const ImportedPlaylistState({this.playlists = const [], this.loading = true});

  ImportedPlaylistState copyWith({
    List<ImportedPlaylist>? playlists,
    bool? loading,
  }) {
    return ImportedPlaylistState(
      playlists: playlists ?? this.playlists,
      loading: loading ?? this.loading,
    );
  }
}

class PlaylistManager extends StateNotifier<ImportedPlaylistState> {
  PlaylistManager(this._ref) : super(const ImportedPlaylistState()) {
    refresh();
  }

  final Ref _ref;
  final PlaylistStore _store = PlaylistStore();

  Future<void> refresh() async {
    final playlists = await _store.loadAll();
    state = ImportedPlaylistState(playlists: playlists, loading: false);
  }

  Future<List<ImportedPlaylist>> addFromBackup(
    PreparedPluginBackupImport prepared,
  ) async {
    final playlists = await _store.addPlaylists(prepared.playlists);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
    return playlists;
  }

  Future<void> remove(String id) async {
    final playlists = await _store.removePlaylist(id);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> detachCloud(String id) async {
    final playlists = await _store.setCloudId(id, null);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
  }

  Future<void> reorder(List<String> orderedIds) async {
    final current = state.playlists;
    final idSet = orderedIds.toSet();
    final byId = {for (final p in current) p.id: p};
    final result = <ImportedPlaylist>[
      for (final id in orderedIds)
        if (byId.containsKey(id)) byId[id]!,
      for (final p in current)
        if (!idSet.contains(p.id)) p,
    ];
    await _store.saveAll(result);
    state = ImportedPlaylistState(playlists: result, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> create(String name) async {
    final playlists = await _store.createPlaylist(name);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> rename(String id, String name) async {
    final playlists = await _store.renamePlaylist(id, name);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> addSongs(String id, List<ImportedSong> songs) async {
    final playlists = await _store.addSongsTo(id, songs);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> setSource(
    String id, {
    required String sourcePluginId,
    String? sourceUrl,
    Map<String, dynamic>? sourceRaw,
  }) async {
    final playlists = await _store.setSource(
      id,
      sourcePluginId: sourcePluginId,
      sourceUrl: sourceUrl,
      sourceRaw: sourceRaw,
    );
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> applySourceSync(
    String id, {
    required List<ImportedSong> sourceSongs,
    required bool fullSync,
  }) async {
    final playlists = await _store.applySourceSync(
      id,
      sourceSongs: sourceSongs,
      fullSync: fullSync,
    );
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> removeSong(String id, String path) async {
    final playlists = await _store.removeSong(id, path);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> reorderSongs(String id, List<String> orderedPaths) async {
    final playlists = await _store.reorderSongs(id, orderedPaths);
    state = ImportedPlaylistState(playlists: playlists, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
  }

  Future<void> play(ImportedPlaylist playlist, int index) async {
    final items = playlist.songs.map((s) => _toQueueItem(s)).toList();
    await _ref
        .read(playerProvider.notifier)
        .playQueue(items, startIndex: index);
  }

  /// 点播歌单曲目，返回是否已开始播放。已标失效的本地条目（文件丢失）先
  /// 尝试插件转在线：命中即把歌单条目改写为在线形态并持久化（歌单不丢、
  /// 不删条目），随后按在线链路播放；无插件/未命中返回 false 由 UI 提示。
  Future<bool> playActivated(ImportedPlaylist playlist, int index) async {
    final songs = playlist.songs;
    if (index < 0 || index >= songs.length) return false;
    var playSongs = songs;
    final target = songs[index];
    if (target.stale && target.isLocal) {
      final activated = await _activateStaleViaPlugin(target);
      if (activated == null) return false;
      final nextSongs = [...songs];
      nextSongs[index] = activated;
      final updated = playlist.copyWith(songs: nextSongs);
      await _store.updatePlaylist(updated);
      state = ImportedPlaylistState(
        playlists: [
          for (final p in state.playlists) p.id == updated.id ? updated : p,
        ],
        loading: false,
      );
      SyncTrigger.markDirty(const {SyncTrigger.playlists});
      AppLog.info('playlist', '失效歌单曲目已转在线激活: ${target.title}');
      playSongs = nextSongs;
    }
    final items = playSongs.map((s) => _toQueueItem(s)).toList();
    await _ref
        .read(playerProvider.notifier)
        .playQueue(items, startIndex: index);
    return true;
  }

  /// 失效本地条目转在线：插件搜索「曲名 歌手」，标题归一化全等才采纳
  ///（防张冠李戴），按插件顺序取首个命中。返回在线形态条目；无插件/
  /// 未命中/异常返回 null。
  Future<ImportedSong?> _activateStaleViaPlugin(ImportedSong song) async {
    try {
      final manager = _ref.read(pluginManagerProvider);
      if (!manager.sources.any((s) => s.enabled)) return null;
      final engine = await _ref.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, manager.sources);
      final keyword = song.artist.trim().isEmpty
          ? song.title
          : '${song.title} ${song.artist}';
      final all = await service.searchAll(keyword, limit: 10);
      // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
      String norm(String s) {
        try {
          return rust.simpleNorm(text: s);
        } catch (e) {
          AppLog.debug('app', 'playlist_provider 忽略异常: $e');
        }
        return s.trim().toLowerCase();
      }

      final title = norm(song.title);
      for (final (source, items) in all) {
        for (final r in items) {
          if (norm(r.name) != title) continue;
          final qi = service.toQueueItem(source, r);
          Map<String, dynamic> info = {};
          try {
            final decoded = jsonDecode(qi.onlineSongJson ?? '{}');
            if (decoded is Map) info = decoded.cast<String, dynamic>();
          } catch (e) {
            AppLog.debug('app', 'playlist_provider 忽略异常: $e');
          }
          final musicInfo = info['musicInfo'];
          return ImportedSong(
            title: song.title,
            artist: song.artist,
            album: qi.album.isNotEmpty ? qi.album : song.album,
            duration: qi.durationMs > 0 ? qi.durationMs ~/ 1000 : song.duration,
            coverUrl: qi.coverUrl ?? song.coverUrl,
            coverThumbPath: song.coverThumbPath,
            lyricsRaw: song.lyricsRaw,
            localPath: null,
            pluginId: (info['pluginId'] as String?) ?? source.id,
            source: (info['source'] as String?) ?? qi.source,
            format: info['format'] as String?,
            musicInfo: musicInfo is Map
                ? musicInfo.cast<String, dynamic>()
                : null,
            addedInApp: song.addedInApp,
            addedAt: song.addedAt,
            path: qi.path,
          );
        }
      }
    } catch (e) {
      AppLog.warn('playlist', '失效歌单曲目插件转在线失败: $e');
    }
    return null;
  }

  /// 曲库重扫完成后由 scanAllFolders 调用（与收藏对账同规则，2026-12-05
  /// 用户定稿：用户歌单条目绝不自动移除，QQ 音乐同款标灰保留）：
  /// - 本地条目 path 仍在库中：保留，已标失效的自动恢复激活；
  /// - path 失效：按「曲名一致 + 时长±2s（未知则放行）+ 歌手加分」在库内
  ///   重匹配（文件改名/搬移/重新下载场景），命中改写 path，歌单不丢；
  /// - 无法重匹配：标失效（stale）保留，UI 标灰 +「失效」角标，等重扫
  ///   匹配或点播时插件转在线。
  /// 在线/网盘条目不参与（path 不是本地文件系统概念）。返回是否变更。
  Future<bool> reconcileWithLibrary(
    List<({String path, String title, String artist, int durationMs})> library,
  ) async {
    // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
    String norm(String s) {
      try {
        return rust.simpleNorm(text: s);
      } catch (e) {
        AppLog.debug('app', 'playlist_provider 忽略异常: $e');
      }
      return s.trim().toLowerCase();
    }

    final byPath = {for (final s in library) s.path: true};
    // 曲库候选快照 JSON 化一次，整批重绑定共用（避免逐条重复序列化）。
    // 匹配核心在 Rust core（rebind_match::rebind_pick），失败/未加载时回退
    // 内联实现；仅 path 失效条目进入匹配，通常为少量条目。
    final libraryJson = jsonEncode([
      for (final s in library)
        {
          'path': s.path,
          'title': s.title,
          'artist': s.artist,
          'durationMs': s.durationMs,
        },
    ]);
    var coreRebindOk = true;
    int? corePick(String title, String artist, int durationMs) {
      if (!coreRebindOk) return null;
      try {
        return rust
            .rebindPick(
              title: title,
              artist: artist,
              durationMs: durationMs,
              libraryJson: libraryJson,
              fields: const ['title', 'artist', 'durationMs'],
            )
            ?.toInt();
      } catch (_) {
        coreRebindOk = false;
        return null;
      }
    }

    var changed = false;
    var rebound = 0;
    var staled = 0;
    final next = <ImportedPlaylist>[];
    for (final p in state.playlists) {
      var songsChanged = false;
      final songs = <ImportedSong>[];
      for (final s in p.songs) {
        // 在线/网盘条目不依赖本地文件系统；path 回到库中的恢复激活
        if (!s.isLocal || byPath.containsKey(s.path)) {
          if (s.stale) {
            songs.add(_copyWithStale(s, false));
            songsChanged = true;
          } else {
            songs.add(s);
          }
          continue;
        }
        // path 已不在库中：曲名一致 + 时长门槛内找替身
        ImportedSong? best;
        final picked = corePick(s.title, s.artist, (s.duration * 1000).round());
        if (picked != null) {
          final cand = library[picked];
          best = ImportedSong(
            title: s.title,
            artist: s.artist,
            album: s.album,
            duration: s.duration,
            coverUrl: s.coverUrl,
            coverThumbPath: s.coverThumbPath,
            lyricsRaw: s.lyricsRaw,
            localPath: cand.path,
            pluginId: s.pluginId,
            source: s.source,
            format: s.format,
            musicInfo: s.musicInfo,
            addedInApp: s.addedInApp,
            addedAt: s.addedAt,
            path: cand.path,
          );
        } else if (!coreRebindOk) {
          // Dart fallback：与 Core rebind_pick 语义对齐的原始实现
          var bestScore = -1;
          for (final cand in library) {
            if (cand.title.trim().isEmpty ||
                norm(cand.title) != norm(s.title)) {
              continue;
            }
            final diff = (cand.durationMs - s.duration * 1000).abs();
            final durOk =
                s.duration <= 0 || cand.durationMs <= 0 || diff <= 2000;
            if (!durOk) continue;
            final artistHit =
                s.artist.trim().isEmpty ||
                cand.artist.trim().isEmpty ||
                norm(cand.artist).contains(norm(s.artist)) ||
                norm(s.artist).contains(norm(cand.artist));
            final score = (artistHit ? 1000000 : 0) - diff;
            if (score > bestScore) {
              bestScore = score;
              best = ImportedSong(
                title: s.title,
                artist: s.artist,
                album: s.album,
                duration: s.duration,
                coverUrl: s.coverUrl,
                coverThumbPath: s.coverThumbPath,
                lyricsRaw: s.lyricsRaw,
                localPath: cand.path,
                pluginId: s.pluginId,
                source: s.source,
                format: s.format,
                musicInfo: s.musicInfo,
                addedInApp: s.addedInApp,
                addedAt: s.addedAt,
                path: cand.path,
              );
            }
          }
        }
        if (best != null) {
          songs.add(best);
          rebound++;
          songsChanged = true;
        } else {
          // 无法重匹配：保留并标失效，绝不删条目
          if (!s.stale) {
            songs.add(_copyWithStale(s, true));
            staled++;
            songsChanged = true;
          } else {
            songs.add(s);
          }
        }
      }
      if (songsChanged) {
        next.add(p.copyWith(songs: songs));
        changed = true;
      } else {
        next.add(p);
      }
    }
    if (!changed) return false;
    await _store.saveAll(next);
    state = ImportedPlaylistState(playlists: next, loading: false);
    SyncTrigger.markDirty(const {SyncTrigger.playlists});
    AppLog.info(
      'playlist',
      '重扫歌单对账：重绑定 $rebound 条，标失效 $staled 条（保留条目，'
          '等重扫匹配或插件转在线恢复）',
    );
    return true;
  }

  ImportedSong _copyWithStale(ImportedSong s, bool stale) => ImportedSong(
    title: s.title,
    artist: s.artist,
    album: s.album,
    duration: s.duration,
    coverUrl: s.coverUrl,
    coverThumbPath: s.coverThumbPath,
    lyricsRaw: s.lyricsRaw,
    localPath: s.localPath,
    pluginId: s.pluginId,
    source: s.source,
    format: s.format,
    musicInfo: s.musicInfo,
    addedInApp: s.addedInApp,
    addedAt: s.addedAt,
    path: s.path,
    stale: stale,
  );

  QueueItem _toQueueItem(ImportedSong song) => importedSongToQueueItem(song);
}

/// ImportedSong → QueueItem 公开转换：播放器媒体会话（Android Auto 浏览树）
/// 与歌单 UI 共用，保证线上歌渲染元数据口径一致。
QueueItem importedSongToQueueItem(ImportedSong song) {
  // 网盘条目：path 自描述（cloud://盘/账号/文件），反解出播放上下文即可
  // 复用网盘播放管线；封面沿用入库时的远端地址
  if (song.path.startsWith('cloud://')) {
    final ctx = CloudPlayContext.fromPath(song.path);
    return QueueItem(
      path: song.path,
      title: song.title,
      artist: song.artist,
      album: song.album,
      durationMs: song.duration * 1000,
      coverUrl: song.coverUrl,
      cloudInfoJson: ctx == null ? null : jsonEncodeSafe(ctx.toJson()),
    );
  }
  if (song.isLocal) {
    return QueueItem(
      path: song.path,
      title: song.title,
      artist: song.artist,
      album: song.album,
      durationMs: song.duration * 1000,
      // 导入期提取的封面缩略图/内嵌歌词：SAF content URI 播放期无法按
      // 路径直读，靠这里透传给播放页与歌词管线兜底
      coverPath: song.coverThumbPath,
      localLyricsRaw: song.lyricsRaw,
    );
  }
  final songJson = <String, dynamic>{
    'pluginId': song.pluginId,
    'source': song.source,
    'format': song.format,
    'musicInfo': song.musicInfo,
  };
  return QueueItem(
    path: song.path,
    title: song.title,
    artist: song.artist,
    album: song.album,
    durationMs: song.duration * 1000,
    coverUrl: song.coverUrl,
    onlineSongJson: jsonEncodeSafe(songJson),
    onlineQuality: '320k',
    source: song.source,
    onlineInfoJson: jsonEncodeSafe(song.musicInfo ?? <String, dynamic>{}),
  );
}

String jsonEncodeSafe(Map<String, dynamic> map) {
  try {
    return jsonEncode(map);
  } catch (_) {
    return '{}';
  }
}

final playlistManagerProvider =
    StateNotifierProvider<PlaylistManager, ImportedPlaylistState>((ref) {
      return PlaylistManager(ref);
    });
