// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：网盘凭据账本 + 播放本地优先决策
// vs Core 生成的 fixture（test/fixtures/core/creds_ledger_vectors.json /
// local_first_vectors.json）。Core 单点：XianYu-Music-Core
// src/cloud/creds_ledger.rs 与 src/music/local_first.rs；
// 参照 core_sync_trigger_fixture_test.dart 模式：运行时保持 Mobile 本地实现，
// 用 fixture 锁语义 + 源码锁常量。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final credsFixture = loadFixture('creds_ledger_vectors.json');
final localFirstFixture = loadFixture('local_first_vectors.json');

/// 读取 player_provider 主库及同目录所有 player_provider.* 库的合并源码：
/// 源码锁检查的是逻辑实现，允许实现拆分为同目录的独立 library 文件。
String readPlayerLibrarySource() {
  final dir = Directory('lib/src/player');
  final files = <File>[
    File('${dir.path}/player_provider.dart'),
    ...dir.listSync().whereType<File>().where((f) {
      final name = f.uri.pathSegments.last;
      return name.startsWith('player_provider.') && name.endsWith('.dart');
    }),
  ]..sort((a, b) => a.path.compareTo(b.path));
  return files.map((f) => f.readAsStringSync()).join('\n');
}

void main() {
  group('网盘凭据账本与 Core fixture 一致（creds_ledger_vectors.json）', () {
    test('常量单点：防抖 3s / 密封前缀 / 保留键与源码锁一致', () {
      expect(credsFixture['constants']['upload_debounce_secs'], 3);
      expect(credsFixture['constants']['seal_prefix'], 'xy1:');
      expect(
        (credsFixture['constants']['reserved_keys'] as List).cast<String>(),
        ['__ts__', '__fsel__', '__fnames__'],
      );
      // Mobile 源码锁：密封前缀与保留键常量
      final source = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(source, contains("'xy1:'"));
      expect(source, contains("const String _kTsSyncKey = '__ts__';"));
      expect(source, contains("'xianyu.cloud.creds.sync_meta.v1'"));
    });

    test('3s 防抖常量锁：Mobile sync_provider.dart 凭据落盘防抖 3s', () {
      final source = File('lib/src/sync/sync_provider.dart').readAsStringSync();
      expect(source, contains('Duration(seconds: 3)'));
      expect(source, contains('防抖 3s'));
    });

    test('双时钟待上传门控：needsUpload = changeAt 非空且未与 syncedAt 对齐', () {
      // Mobile needsUpload 语义（cloud_credentials_store.dart:213）：
      // _changeAt != null && _changeAt != _syncedAt——与 Core needs_upload
      // 去掉防抖窗口后的时钟判定一致（防抖由端上 timer 承担）。
      expect(credsFixture['needs_upload_vectors'], isNotEmpty);
      final source = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(source, contains('_changeAt != null && _changeAt != _syncedAt'));
    });

    test('v2 LWW：本地较新跳过 / v1 旧格式并集合并的源码锁', () {
      final source = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      // 本地较新跳过（cloudTs < changeAt）
      expect(source, contains('cloudTs < localChangeAt'));
      // 旧格式并集合并路径存在（upsert by accountId）
      expect(source, contains('indexWhere((x) => x.accountId == a.accountId)'));
      // 已知分叉记录：Desktop 合并后做同昵称去重，Mobile 不做（Core 采用桌面超集）
      expect(
        (credsFixture['known_divergences'] as List).cast<String>(),
        anyElement(contains('同昵称去重')),
      );
    });

    test('遗留兜底账号 ID 判定向量：12 位小写 hex', () {
      final source = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(source, contains(r"RegExp(r'^[0-9a-f]{12}$')"));
      for (final v in credsFixture['legacy_id_vectors'] as List) {
        final id = v['account_id'] as String;
        final isMatch = RegExp(r'^[0-9a-f]{12}$').hasMatch(id);
        expect(isMatch, v['expected'] as bool, reason: 'id=$id');
      }
    });
  });

  group('播放本地优先决策与 Core fixture 一致（local_first_vectors.json）', () {
    test('档位并集：两端当前仅 auto 档（off/offline_only 为 Core 预留）', () {
      expect((localFirstFixture['pref_values'] as List).cast<String>(), [
        'off',
        'auto',
        'offline_only',
      ]);
      expect(
        localFirstFixture['pref_semantics']['auto'],
        contains('两端当前唯一在用档'),
      );
    });

    test('本地优先总闸源码锁：在线/网盘歌已下载且本地文件仍在 → 换本地源', () {
      final source = readPlayerLibrarySource();
      expect(source, contains('本地优先总闸'));
      // 适用面：isOnline 或 cloud://；精确匹配 localFileFor；在线歌再走跨源模糊匹配
      expect(
        source,
        contains("item.isOnline || item.path.startsWith('cloud://')"),
      );
      expect(source, contains('dl.localFileFor(item.path)'));
      expect(source, contains('localFileFuzzyFor'));
    });

    test('QueueItem.withLocalFile 语义：换本地源后不再走在线播放管线', () {
      const online = QueueItem(
        path: 'lx://kw/123',
        title: 'T',
        artist: 'A',
        album: 'AL',
        durationMs: 180000,
        onlineInfoJson: '{}',
        coverUrl: 'http://c',
      );
      expect(online.isOnline, isTrue);
      final local = online.withLocalFile('/storage/emulated/0/Music/song.mp3');
      expect(local.path, '/storage/emulated/0/Music/song.mp3');
      // 清空在线信息 → isOnline 判定走本地播放管线
      expect(local.isOnline, isFalse);
      // 展示元数据保留
      expect(local.title, 'T');
      expect(local.artist, 'A');
      expect(local.durationMs, 180000);
      expect(local.coverUrl, 'http://c');
    });

    test('网盘歌只做精确匹配（模糊匹配仅在线播链，两端一致）', () {
      final source = readPlayerLibrarySource();
      // Mobile 模糊匹配包在 `if (item.isOnline)` 分支内，cloud:// 不参与
      expect(localFirstFixture['kind_vectors'], isNotEmpty);
      final cloud = (localFirstFixture['kind_vectors'] as List).firstWhere(
        (v) => v['expected_kind'] == 'cloud',
      );
      expect(cloud['fuzzy_allowed'], isFalse);
      expect(source, contains('if (item.isOnline)'));
    });

    test('下载完成联运源码锁：正在播的在线/网盘歌刚下载完成 → 保进度换本地源', () {
      final source = readPlayerLibrarySource();
      expect(source, contains('switchCurrentToLocalAfterDownload'));
      expect(
        source,
        contains(
          "if (!cur.isOnline && !cur.path.startsWith('cloud://')) return",
        ),
      );
    });

    test('已知分叉记录：Desktop prepareOnlinePlayback 位置不同、判定等价', () {
      expect(
        (localFirstFixture['known_divergences'] as List).cast<String>(),
        anyElement(contains('位置不同、判定等价')),
      );
    });
  });
}
