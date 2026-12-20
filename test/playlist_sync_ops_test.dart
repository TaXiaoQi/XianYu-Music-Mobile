import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;

import 'package:xianyu_music_mobile/src/playlist/playlist_store.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_backup_import.dart';
import 'package:xianyu_music_mobile/src/sync/playlist_sync_ops.dart';

// ==================== applySyncOps 单测（对齐桌面端 playlistOpsApply.test.ts） ====================
// Rust Core（playlist_sync_ops，c91c401）可用时优先走 Core（桌面口径），
// 不可用时回退 Dart 本地实现；两条路径共用同一组行为用例，
// 已知行为差异（Core=桌面口径）在文件尾单独锁定。

final dllPath =
    Platform.environment['XIANYU_DLL'] ??
    p.join('rust', 'target', 'debug', 'xianyu_core.dll');
final hasDll = File(dllPath).existsSync();

/// 带「本地曲库路径解析」的 resolver：path 直查，miss 后按 title|artist 兜底
ImportedSong Function(Map<String, dynamic>) makeResolver(
  List<ImportedSong> library,
) {
  final byPath = {for (final s in library) s.path: s};
  final byMeta = <String, List<ImportedSong>>{};
  for (final s in library) {
    byMeta.putIfAbsent('${s.title}|${s.artist}', () => []).add(s);
  }
  return (payload) {
    final s = ImportedSong.fromJson(payload);
    if (byPath.containsKey(s.path)) return s;
    final candidates = byMeta['${s.title}|${s.artist}'];
    if (candidates == null || candidates.isEmpty) return s;
    return ImportedSong(
      title: s.title,
      artist: s.artist,
      album: s.album,
      duration: s.duration,
      coverUrl: s.coverUrl,
      localPath: candidates.first.path,
      path: candidates.first.path,
    );
  };
}

class _Env {
  final SyncOpsTarget target;
  final List<ImportedPlaylist> playlists;
  final Map<String, Set<String>> kept;
  final Map<String, Set<String>> pending;

  _Env._(this.target, this.playlists, this.kept, this.pending);

  /// [useCore] 为 true 时注入 Core 路径所需的曲库/墓碑快照
  /// （Rust 桥不可用时 applySyncOps 内部自动回退 Dart 实现）。
  factory _Env({
    List<ImportedSong> library = const [],
    Map<String, Set<String>> kept = const {},
    Map<String, Set<String>> pending = const {},
    bool useCore = true,
    ImportedSong Function(Map<String, dynamic>)? resolver,
  }) {
    final playlists = <ImportedPlaylist>[];
    final resolve = resolver ?? makeResolver(library);
    final target = SyncOpsTarget(
      playlists: playlists,
      resolveSong: resolve,
      isSongKept: (cloudId, path) => kept[cloudId]?.contains(path) ?? false,
      isSongPendingDeleted: (cloudId, path) =>
          pending[cloudId]?.contains(path) ?? false,
      librarySnapshot: useCore
          ? [
              for (final s in library)
                {
                  'path': s.path,
                  'title': s.title,
                  'artist': s.artist,
                  'duration': s.duration,
                },
            ]
          : null,
      cloudKeep: useCore
          ? {for (final e in kept.entries) e.key: e.value.toSet()}
          : null,
      pendingDeleted: useCore
          ? {for (final e in pending.entries) e.key: e.value.toSet()}
          : null,
    );
    return _Env._(target, playlists, kept, pending);
  }

  void addPlaylist(ImportedPlaylist pl) => playlists.add(pl);
}

ImportedSong song(
  String path,
  String title,
  String artist, {
  int duration = 180,
}) => ImportedSong(
  title: title,
  artist: artist,
  album: '',
  duration: duration,
  path: path,
);

Map<String, dynamic> payload(String path, String title, String artist) =>
    ImportedSong(
      title: title,
      artist: artist,
      album: '',
      duration: 180,
      path: path,
    ).toJson();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  test('create_playlist 新建歌单并解析本地路径', () async {
    final env = _Env(library: [song('C:/Music/a.mp3', 'Song A', 'Artist')]);
    final outcome = await applySyncOps([
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-1',
          'name': '云端歌单',
          'cloudId': 'c-1',
          'cloudCoverUrl': 'http://cover',
          'songs': [payload('C:/Music/a.mp3', 'Song A', 'Artist')],
        },
      },
    ], env.target);

    expect(outcome.createdPlaylists, 1);
    expect(env.playlists, hasLength(1));
    final pl = env.playlists.first;
    expect(pl.cloudId, 'c-1');
    expect(pl.isCloud, true);
    expect(pl.songs.map((s) => s.path), ['C:/Music/a.mp3']);
  });

  test('create_playlist 按 cloudId 命中既有歌单时走合并而非重复建单', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('C:/Music/old.mp3', 'Old', 'A')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-1',
          'name': '云端歌单',
          'cloudId': 'c-1',
          'songs': [payload('C:/Music/new.mp3', 'New', 'A')],
        },
      },
    ], env.target);

    expect(outcome.createdPlaylists, 0);
    expect(outcome.mergedPlaylists, 1);
    expect(env.playlists.first.songs.map((s) => s.path), [
      'C:/Music/old.mp3',
      'C:/Music/new.mp3',
    ]);
    expect(env.playlists.first.isCloud, true);
  });

  test('create_playlist 在 cloudId 缺失时按本地 id 兜底匹配并回写 cloudId', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(id: 'pl-1', name: '已有', songs: [], importedAt: 1),
    );
    final outcome = await applySyncOps([
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-1',
          'name': '云端歌单',
          'cloudId': 'c-1',
          'songs': <dynamic>[],
        },
      },
    ], env.target);

    expect(outcome.createdPlaylists, 0);
    expect(outcome.mergedPlaylists, 1);
    expect(env.playlists.first.cloudId, 'c-1');
  });

  test('create_playlist 合并时按 deletedSongPaths 过滤既有歌曲（含路径展开）', () async {
    final env = _Env(library: [song('D:/Music/local.mp3', 'Del', 'A')]);
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('D:/Music/local.mp3', 'Del', 'A')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    await applySyncOps([
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-1',
          'name': '云端歌单',
          'cloudId': 'c-1',
          'deletedSongPaths': ['C:/Music/local.mp3'],
          'songs': [payload('C:/Music/local.mp3', 'Del', 'A')],
        },
      },
    ], env.target);

    // 云端墓碑路径 C:/Music/local.mp3 经曲库解析展开为 D:/Music/local.mp3，
    // 既有同名歌被移除，载荷自身也被墓碑拦截
    expect(env.playlists.first.songs, isEmpty);
  });

  test('add_songs 只追加本地没有的歌曲并按 path 去重', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('C:/Music/a.mp3', 'Song A', 'Artist')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [
          payload('C:/Music/a.mp3', 'Song A', 'Artist'),
          payload('C:/Music/b.mp3', 'Song B', 'Artist'),
        ],
      },
    ], env.target);

    expect(outcome.addedSongs, 1);
    expect(env.playlists.first.songs.map((s) => s.path), [
      'C:/Music/a.mp3',
      'C:/Music/b.mp3',
    ]);
  });

  test('add_songs 过滤 cloudKeep 与 pendingDeleted 中的歌曲', () async {
    final env = _Env(
      kept: {
        'c-1': {'keep://1'},
      },
      pending: {
        'c-1': {'pending://1'},
      },
    );
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [
          payload('keep://1', 'K', 'A'),
          payload('pending://1', 'P', 'A'),
          payload('lx://ok/1', 'Ok', 'A'),
        ],
      },
    ], env.target);

    expect(env.playlists.first.songs.map((s) => s.path), ['lx://ok/1']);
    expect(outcome.addedSongs, 1);
  });

  test('add_songs 无命中歌单时跳过', () async {
    final env = _Env();
    final outcome = await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'missing',
        'songs': [payload('lx://x/1', 'X', 'A')],
      },
    ], env.target);

    expect(outcome.mergedPlaylists, 0);
    expect(env.playlists, isEmpty);
  });

  test('add_songs 在 cloudId 未命中时按 id 字段兜底匹配并回写 cloudId', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(id: 'pl-1', name: '已有', songs: [], importedAt: 1),
    );
    await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'id': 'pl-1',
        'songs': <dynamic>[],
      },
    ], env.target);
    expect(env.playlists.first.cloudId, 'c-1');

    // 已有一致 cloudId 时不重复写
    final env2 = _Env();
    env2.addPlaylist(
      ImportedPlaylist(
        id: 'pl-2',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-9',
      ),
    );
    await applySyncOps([
      {'type': 'add_songs', 'cloudId': 'c-9', 'songs': <dynamic>[]},
    ], env2.target);
    expect(env2.playlists.first.cloudId, 'c-9');
  });

  test('remove_songs 过滤墓碑路径', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('a', 'A', 'x'), song('b', 'B', 'x'), song('c', 'C', 'x')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'remove_songs',
        'cloudId': 'c-1',
        'paths': ['a', 'c'],
      },
    ], env.target);

    expect(outcome.removedSongs, 2);
    expect(env.playlists.first.songs.map((s) => s.path), ['b']);
  });

  test('update_playlist_meta 只应用 patch 中出现的字段', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('a', 'A', 'x')],
        importedAt: 1,
        cloudId: 'c-1',
        sourcePluginId: 'p1',
      ),
    );
    await applySyncOps([
      {
        'type': 'update_playlist_meta',
        'cloudId': 'c-1',
        'sourceUrl': 'http://s',
      },
    ], env.target);

    expect(env.playlists.first.sourceUrl, 'http://s');
    expect(env.playlists.first.sourcePluginId, 'p1');
    expect(env.playlists.first.songs.map((s) => s.path), ['a']);
  });

  test('混合 ops 顺序应用且相互独立', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('old', 'Old', 'x')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'update_playlist_meta',
        'cloudId': 'c-1',
        'sourceUrl': 'http://cover',
      },
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [payload('lx://1', 'S1', 'x')],
      },
      {
        'type': 'remove_songs',
        'cloudId': 'c-1',
        'paths': ['old'],
      },
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-2',
          'name': '新歌单',
          'cloudId': 'c-2',
          'songs': <dynamic>[],
        },
      },
    ], env.target);

    expect(outcome.mergedPlaylists, 1);
    expect(outcome.createdPlaylists, 1);
    expect(outcome.removedSongs, 1);
    expect(env.playlists.first.songs.map((s) => s.path), ['lx://1']);
    expect(env.playlists.first.sourceUrl, 'http://cover');
    expect(env.playlists.last.isCloud, true);
  });

  test('song_hash 分类：在线协议头带 path，本地传 null（hash 本体由 Core 测试覆盖）', () {
    // 在线：lx:// plugin:// http:// https:// 均按 path 参与 md5
    expect(
      buildSyncSongHashEntry(song('lx://wy/1', 'T', 'A'))['path'],
      'lx://wy/1',
    );
    expect(
      buildSyncSongHashEntry(song('plugin://a/1', 'T', 'A'))['path'],
      'plugin://a/1',
    );
    expect(
      buildSyncSongHashEntry(song('https://x/1', 'T', 'A'))['path'],
      'https://x/1',
    );
    // 本地：path 不参与（跨设备按元数据对齐）
    final local = buildSyncSongHashEntry(song('C:/m/f.mp3', 'T', 'A'));
    expect(local['path'], isNull);
    expect(local['name'], 'T');
    expect(local['artist'], 'A');
    // 协议哈希值等价性由 xianyu_core host_crypto::playlist_song_hash 测试保证
    // （Core 用例对照了桌面旧版 computeSongHash 与本模块历史 md5 输出）。
  });

  // ==================== Core 可用性探测与已知行为差异锁定（Core=桌面口径） ====================

  /// Core 桥是否真实可用（有 DLL 且 Rust 调用成功）
  Future<bool> coreAvailable() async {
    if (!hasDll) return false;
    try {
      await applySyncOps(const [], _Env().target);
      return true;
    } catch (_) {
      return false;
    }
  }

  test('行为差异①：plugin:// → lx:// 转换（Core=桌面口径转换，Dart 回退保留原路径）', () async {
    if (!await coreAvailable()) {
      markTestSkipped('需要可用的 Rust Core 动态库');
      return;
    }
    const pluginPayload = {
      'path': 'plugin://%E7%BD%91%E6%98%93%E4%BA%91%E9%9F%B3%E4%B9%90/12345',
      'title': '在线歌',
      'artist': 'A',
      'musicInfo': {'songmid': 'mid-1'},
    };
    // Core 路径
    final coreEnv = _Env();
    coreEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [pluginPayload],
      },
    ], coreEnv.target);
    expect(coreEnv.playlists.first.songs.single.path, 'lx://wy/mid-1');

    // Dart 回退路径：保留 plugin:// 原路径
    final dartEnv = _Env(useCore: false);
    dartEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [pluginPayload],
      },
    ], dartEnv.target);
    expect(
      dartEnv.playlists.first.songs.single.path,
      'plugin://%E7%BD%91%E6%98%93%E4%BA%91%E9%9F%B3%E4%B9%90/12345',
    );
  });

  test(
    '行为差异②：duration 换算启发式（Core 仅 >10000 视为毫秒，Dart resolveSong 一律 /1000）',
    () async {
      if (!await coreAvailable()) {
        markTestSkipped('需要可用的 Rust Core 动态库');
        return;
      }
      Map<String, dynamic> pl(String dur) => {
        'path': 'lx://wy/1',
        'title': 'T',
        'artist': 'A',
        'duration': num.parse(dur),
      };
      // Dart 侧 resolveSong（sync_provider._songFromSyncPayload）的毫秒换算口径
      ImportedSong dartResolve(Map<String, dynamic> payload) =>
          ImportedSong.fromJson({
            ...payload,
            'duration': (((payload['duration'] as num?) ?? 0) / 1000).round(),
          });
      // Core 路径：5000 保持原值
      final coreEnv = _Env();
      coreEnv.addPlaylist(
        ImportedPlaylist(
          id: 'pl-1',
          name: '已有',
          songs: [],
          importedAt: 1,
          cloudId: 'c-1',
        ),
      );
      await applySyncOps([
        {
          'type': 'add_songs',
          'cloudId': 'c-1',
          'songs': [pl('5000')],
        },
      ], coreEnv.target);
      expect(coreEnv.playlists.first.songs.single.duration, 5000);

      // Dart 回退路径：resolveSong 毫秒换算口径 5000/1000 → 5
      final dartEnv = _Env(useCore: false, resolver: dartResolve);
      dartEnv.addPlaylist(
        ImportedPlaylist(
          id: 'pl-1',
          name: '已有',
          songs: [],
          importedAt: 1,
          cloudId: 'c-1',
        ),
      );
      await applySyncOps([
        {
          'type': 'add_songs',
          'cloudId': 'c-1',
          'songs': [pl('5000')],
        },
      ], dartEnv.target);
      expect(dartEnv.playlists.first.songs.single.duration, 5);
    },
  );

  test('行为差异③：缺失 artist 时 Core 桌面口径补「未知歌手」，Dart 回退保留空串', () async {
    if (!await coreAvailable()) {
      markTestSkipped('需要可用的 Rust Core 动态库');
      return;
    }
    // Core 路径
    final coreEnv = _Env();
    coreEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [
          {'path': 'lx://wy/1', 'title': 'T'},
        ],
      },
    ], coreEnv.target);
    expect(coreEnv.playlists.first.songs.single.artist, '未知歌手');

    // Dart 回退路径
    final dartEnv = _Env(useCore: false);
    dartEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    await applySyncOps([
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [
          {'path': 'lx://wy/1', 'title': 'T'},
        ],
      },
    ], dartEnv.target);
    expect(dartEnv.playlists.first.songs.single.artist, '');
  });

  test(
    '行为差异④：cloud 载荷 localPath 解析（Dart resolveSong 优先 localPath，Core=桌面按原始 path+曲库匹配）',
    () async {
      if (!await coreAvailable()) {
        markTestSkipped('需要可用的 Rust Core 动态库');
        return;
      }
      Map<String, dynamic> pl() => {
        'path': 'C:/cloud/x.mp3',
        'localPath': 'D:/local/x.mp3',
        'syncType': 'local',
        'title': 'T',
        'artist': 'A',
      };
      // Dart 回退路径：resolveSong（_songFromSyncPayload）优先取 localPath
      // （复刻 sync_provider._songFromSyncPayload 的 localPath 优先口径）
      ImportedSong dartResolve(Map<String, dynamic> payload) {
        final rawPath = payload['path'] as String? ?? '';
        final isOnline =
            rawPath.startsWith('lx://') ||
            rawPath.startsWith('plugin://') ||
            rawPath.startsWith('http://') ||
            rawPath.startsWith('https://');
        if (isOnline) return ImportedSong.fromJson(payload);
        final localPath = payload['localPath'] as String?;
        return ImportedSong.fromJson({
          ...payload,
          'path': (localPath != null && localPath.isNotEmpty)
              ? localPath
              : rawPath,
        });
      }

      final dartEnv = _Env(useCore: false, resolver: dartResolve);
      dartEnv.addPlaylist(
        ImportedPlaylist(
          id: 'pl-1',
          name: '已有',
          songs: [],
          importedAt: 1,
          cloudId: 'c-1',
        ),
      );
      await applySyncOps([
        {
          'type': 'add_songs',
          'cloudId': 'c-1',
          'songs': [pl()],
        },
      ], dartEnv.target);
      expect(dartEnv.playlists.first.songs.single.path, 'D:/local/x.mp3');

      // Core 路径：忽略 localPath，本地路径无法命中空曲库 → 保留原始 path
      final coreEnv = _Env();
      coreEnv.addPlaylist(
        ImportedPlaylist(
          id: 'pl-1',
          name: '已有',
          songs: [],
          importedAt: 1,
          cloudId: 'c-1',
        ),
      );
      await applySyncOps([
        {
          'type': 'add_songs',
          'cloudId': 'c-1',
          'songs': [pl()],
        },
      ], coreEnv.target);
      expect(coreEnv.playlists.first.songs.single.path, 'C:/cloud/x.mp3');
    },
  );

  test('新建歌单沿用云端快照 id（无冲突时 Core 与 Dart 口径一致）', () async {
    final env = _Env();
    env.addPlaylist(
      ImportedPlaylist(
        id: 'pl-9',
        name: '已有',
        songs: [],
        importedAt: 1,
        cloudId: 'c-8',
      ),
    );
    final outcome = await applySyncOps([
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-1',
          'name': '云端歌单',
          'cloudId': 'c-9',
          'songs': <dynamic>[],
        },
      },
    ], env.target);
    expect(outcome.createdPlaylists, 1);
    expect(env.playlists, hasLength(2));
    expect(env.playlists.first.id, 'pl-9');
    expect(env.playlists.last.id, 'pl-1');
    expect(env.playlists.last.cloudId, 'c-9');
    expect(env.playlists.last.isCloud, true);
  });

  test('两条路径计数与歌曲序列一致（不含已知差异触发场景）', () async {
    final ops = [
      {
        'type': 'create_playlist',
        'playlist': {
          'id': 'pl-2',
          'name': '新歌单',
          'cloudId': 'c-2',
          'songs': [payload('lx://wy/2', 'S2', 'A2')],
        },
      },
      {
        'type': 'add_songs',
        'cloudId': 'c-1',
        'songs': [payload('lx://wy/1', 'S1', 'A1')],
      },
      {
        'type': 'remove_songs',
        'cloudId': 'c-1',
        'paths': ['old'],
      },
    ];
    final coreEnv = _Env();
    coreEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('old', 'Old', 'x')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final coreOutcome = await applySyncOps(ops, coreEnv.target);

    final dartEnv = _Env(useCore: false);
    dartEnv.addPlaylist(
      ImportedPlaylist(
        id: 'pl-1',
        name: '已有',
        songs: [song('old', 'Old', 'x')],
        importedAt: 1,
        cloudId: 'c-1',
      ),
    );
    final dartOutcome = await applySyncOps(ops, dartEnv.target);

    expect(coreOutcome.createdPlaylists, dartOutcome.createdPlaylists);
    expect(coreOutcome.mergedPlaylists, dartOutcome.mergedPlaylists);
    expect(coreOutcome.addedSongs, dartOutcome.addedSongs);
    expect(coreOutcome.removedSongs, dartOutcome.removedSongs);
    expect(
      coreEnv.playlists.first.songs.map((s) => s.path),
      dartEnv.playlists.first.songs.map((s) => s.path),
    );
    expect(
      coreEnv.playlists.last.songs.map((s) => s.path),
      dartEnv.playlists.last.songs.map((s) => s.path),
    );
  });
}
