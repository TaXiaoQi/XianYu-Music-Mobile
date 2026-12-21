// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：移动端歌单歌曲排序（playlists_page.songs.dart
// _playlistSortCompare 本地实现镜像）vs Core 生成的 fixture
// （test/fixtures/core/playlist_sort_vectors.json）。
// 移动端保持本地实现（frb codegen 不重跑）+ fixture 锁死；Core 侧
// src/music/playlist_sort.rs 变更后重生成 fixture 并复制到本目录。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('playlist_sort_vectors.json');

// 最小歌曲视图（ImportedSong 的排序相关字段）
class VecSong {
  final String title;
  final String name;
  final String artist;
  final String path;
  final int? addedAtMs;
  VecSong(this.title, this.name, this.artist, this.path, this.addedAtMs);

  factory VecSong.fromJson(Map<String, dynamic> j) => VecSong(
    j['title'] as String,
    j['name'] as String,
    j['artist'] as String,
    j['path'] as String,
    j['added_at_ms'] as int?,
  );
}

// —— _playlistSortCompare 本地镜像（与 lib/pages/playlist/
//    playlists_page.songs.dart 语义逐条一致；改这里须同步 Core） ——
String _baseName(String path) {
  var v = path.split('/').last;
  if (v.contains('\\')) v = v.split('\\').last;
  return v;
}

bool _isDesc(String mode) =>
    mode == 'titleDesc' ||
    mode == 'nameDesc' ||
    mode == 'artistDesc' ||
    mode == 'addedAtDesc';

String _dim(String mode) => mode.startsWith('title')
    ? 'title'
    : mode.startsWith('name')
    ? 'name'
    : mode.startsWith('artist')
    ? 'artist'
    : mode.startsWith('addedAt')
    ? 'addedAt'
    : 'custom';

int compareSongs(String mode, VecSong a, VecSong b) {
  final desc = _isDesc(mode);
  switch (_dim(mode)) {
    case 'title':
      final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return desc ? -c : c;
    case 'artist':
      final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      return desc ? -c : c;
    case 'name':
      final c = _baseName(
        a.path,
      ).toLowerCase().compareTo(_baseName(b.path).toLowerCase());
      return desc ? -c : c;
    case 'addedAt':
      final aa = a.addedAtMs;
      final bb = b.addedAtMs;
      if (aa == null && bb == null) return 0;
      if (aa == null) return 1; // 无时间戳沉底（不随方向翻转）
      if (bb == null) return -1;
      final c = aa.compareTo(bb);
      return desc ? -c : c;
    default:
      return 0; // custom：稳定排序保持原序
  }
}

List<String> orderLocal(List<VecSong> songs, List<String> ids, String mode) {
  final indexed = List.generate(songs.length, (i) => i);
  indexed.sort((x, y) => compareSongs(mode, songs[x], songs[y]));
  return indexed.map((i) => ids[i]).toList();
}

void main() {
  group('移动端歌单排序与 Core fixture 一致（playlist_sort_vectors.json）', () {
    test('持久化档位名解析一致（player_playlist_sort_mode）', () {
      final modes = [
        'custom',
        'titleAsc',
        'titleDesc',
        'nameAsc',
        'nameDesc',
        'artistAsc',
        'artistDesc',
        'addedAtAsc',
        'addedAtDesc',
      ];
      for (final v in fixture['vectors'] as List) {
        expect(
          modes.contains(v['mode'] as String),
          isTrue,
          reason: 'mode ${v['mode']} 应为 Mobile 枚举 name',
        );
      }
    });

    test('共享向量逐条一致（纯 ASCII 交集样本）', () {
      final songs = (fixture['songs'] as List)
          .map((s) => VecSong.fromJson(s as Map<String, dynamic>))
          .toList();
      final ids = (fixture['songs'] as List)
          .map((s) => s['id'] as String)
          .toList();
      for (final v in fixture['vectors'] as List) {
        expect(
          orderLocal(songs, ids, v['mode'] as String),
          (v['expected_order'] as List).cast<String>(),
          reason: 'mode ${v['mode']}',
        );
      }
    });

    test('基名向量一致', () {
      for (final v in fixture['base_name_vectors'] as List) {
        expect(
          _baseName(v['path'] as String),
          v['expected'] as String,
          reason: 'path ${v['path']}',
        );
      }
    });

    test('mobile_only 向量：added_at 空值恒沉底（asc 与 desc 均沉底）', () {
      final songsJson = (fixture['songs'] as List)
          .map((s) => Map<String, dynamic>.from(s as Map<String, dynamic>))
          .toList();
      songsJson.add({
        'id': 's5',
        'title': 'NoStamp',
        'name': 'nostamp.mp3',
        'artist': 'ada',
        'path': 'lib/5/nostamp.mp3',
        'added_at_ms': null,
      });
      final songs = songsJson.map((s) => VecSong.fromJson(s)).toList();
      final ids = songsJson.map((s) => s['id'] as String).toList();
      for (final v in fixture['mobile_only_vectors'] as List) {
        expect(
          orderLocal(songs, ids, v['mode'] as String),
          (v['expected_order'] as List).cast<String>(),
          reason: 'mode ${v['mode']}',
        );
      }
    });

    test('locale 分歧样本：移动端码点序独立断言（桌面 zh-CN 拼音序相反）', () {
      final d = fixture['locale_divergence'] as Map<String, dynamic>;
      final songs = (d['songs'] as List)
          .map(
            (s) => VecSong.fromJson(
              Map<String, dynamic>.from(s as Map<String, dynamic>),
            ),
          )
          .toList();
      final ids = (d['songs'] as List).map((s) => s['id'] as String).toList();
      expect(
        orderLocal(songs, ids, d['mode'] as String),
        (d['core_and_mobile_expected_order'] as List).cast<String>(),
      );
      expect(
        d['core_and_mobile_expected_order'],
        isNot(d['desktop_zh_cn_expected_order']),
      );
    });
  });
}
