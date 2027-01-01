import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_music_mobile/src/core/settings_sync_maps.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_cloud_creds.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_favorites.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_history.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_playlist_songs.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_rules.dart';

void main() {
  group('Sync V3 record_id 契约', () {
    test('favorites 在线按 path md5，本地按 title|artist|local md5', () {
      final online = favoriteV3RecordId('https://example.com/a.mp3', 'A', 'B');
      expect(online, 'fav_${syncV3Md5Hex('https://example.com/a.mp3')}');
      final local = favoriteV3RecordId('C:/a.mp3', ' 晴天 ', ' 周杰伦 ');
      expect(local, 'fav_${syncV3Md5Hex('晴天|周杰伦|local')}');
    });

    test('subscriptions record_id = sub_ + md5(url)', () {
      expect(
        syncV3SubscriptionRecordId('https://a.b/c.js'),
        'sub_${syncV3Md5Hex('https://a.b/c.js')}',
      );
    });

    test('playlist_songs record_id = ps:cloudId:songHash 且 <=191', () {
      final id = syncV3PlaylistSongRecordId('cloud-1', 'a' * 32);
      expect(id, 'ps:cloud-1:${'a' * 32}');
      expect(syncV3PlaylistSongRecordId('x' * 300, 'b' * 32).length, 191);
    });

    test('playlists record_id 优先 cloudId，缺失回退本地 id', () {
      expect(syncV3PlaylistRecordId('cid', 'local'), 'cid');
      expect(syncV3PlaylistRecordId(' ', 'local'), 'local');
      expect(syncV3PlaylistRecordId(null, 'local'), 'local');
    });

    test('history record_id = hist:md5(jsonEncode(item)) 且 <=64', () {
      final item = historyV3Item('/music/a.flac', 1700000000000);
      expect(historyV3RecordIdCheck(item), isTrue);
      final id = syncV3HistoryRecordId(item);
      expect(id, 'hist:${syncV3Md5Hex(jsonEncode(item))}');
      expect(id.length <= 64, isTrue);
    });

    test('cloud_creds record_id 固定 default', () {
      expect(cloudCredsV3RecordId, 'default');
      expect(SyncV3Domain.cloudCreds, 'cloud_creds');
    });
  });

  group('Sync V3 payload 与纯函数规则', () {
    test('playlist_songs payload 为 {playlist, pos, song}', () {
      final song = <String, Object?>{
        'song_hash': 'h' * 32,
        'title': '歌',
        'path': '/s',
      };
      final payload = playlistSongV3Payload(
        playlistCloudId: 'cid',
        pos: 2,
        song: song,
      );
      expect(payload['playlist'], 'cid');
      expect(payload['pos'], 2);
      final inner = payload['song'];
      expect(inner is Map && inner['title'] == '歌', isTrue);
    });

    test('mutation_id 稳定且不同 baseRev/tag 区分', () {
      final a = syncV3MutationId('p', 'r1', 3, 't');
      expect(a, syncV3MutationId('p', 'r1', 3, 't'));
      expect(a == syncV3MutationId('p', 'r1', 4, 't'), isFalse);
    });

    test('settings 12 个 canonical 键与契约一致，payload 存原值', () {
      const keys = {
        'volume',
        'playMode',
        'keepScreenOn',
        'onlineQuality',
        'libraryMinDurationSeconds',
        'libraryMinFileSizeMb',
        'showLyricsTranslation',
        'lyricFontSize',
        'lyricOffsetMs',
        'streamCacheSizeMB',
        'autoResumeAfterInterruption',
        'showRealQualitySizes',
      };
      expect(keys.every(isCommonSettingKey), isTrue);
      final rawSectionValue = <String, Object?>{'value': 0.5};
      expect(
        syncV3PayloadHash(rawSectionValue),
        syncV3PayloadHash(<String, Object?>{'value': 0.5}),
      );
    });

    test('HLC 与冲突判定：本地修改时间晚于 lastRemote 才重推', () {
      expect(syncV3ShouldRebaseLocal(localMs: 200, lastRemoteMs: 100), isTrue);
      expect(syncV3ShouldRebaseLocal(localMs: 50, lastRemoteMs: 100), isFalse);
      expect(syncV3HlcLocalWins(100, 'b', 100, 'a'), isTrue);
      expect(syncV3HlcLocalWins(100, 'a', 100, 'b'), isFalse);
      expect(syncV3HlcLocalWins(200, 'a', 100, 'z'), isTrue);
    });

    test('覆盖下载全量 active 集合：墓碑剔除、同 record 取最大 seq', () {
      final active = syncV3ActiveIdsByDomain(<SyncV3Record>[
        const SyncV3Record(
          domain: 'favorites',
          recordId: 'keep',
          seq: 1,
          rev: 1,
          deleted: false,
          payload: null,
        ),
        const SyncV3Record(
          domain: 'favorites',
          recordId: 'deleted',
          seq: 5,
          rev: 2,
          deleted: true,
          payload: null,
        ),
        const SyncV3Record(
          domain: 'favorites',
          recordId: 'revived',
          seq: 2,
          rev: 1,
          deleted: true,
          payload: null,
        ),
        const SyncV3Record(
          domain: 'favorites',
          recordId: 'revived',
          seq: 6,
          rev: 2,
          deleted: false,
          payload: null,
        ),
      ]);
      expect(active['favorites'], <String>{'keep', 'revived'});
    });

    test('覆盖下载清理集合：删除本地云端缺失项，onlyIds 保护未跟踪项', () {
      expect(
        syncV3IdsToDeleteOnDownload(
          localIds: const ['a', 'b', 'c'],
          cloudActiveIds: const {'b'},
        ),
        <String>{'a', 'c'},
      );
      expect(
        syncV3IdsToDeleteOnDownload(
          localIds: const ['a', 'b', 'c'],
          cloudActiveIds: const {'b'},
          onlyIds: const {'a'},
        ),
        <String>{'a'},
      );
    });
  });
}

bool historyV3RecordIdCheck(Map<String, Object?> item) =>
    syncV3HistoryRecordId(item).length <= 64;
