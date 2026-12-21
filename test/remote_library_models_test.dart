import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/remote/remote_library_service.dart';

void main() {
  group('Remote library 模型边界', () {
    test('各 fromJson 对缺省与错误类型回退', () {
      final source = RemoteSourceInfo.fromJson(const {
        'id': 1,
        'name': null,
        'provider': null,
        'baseUrl': 2,
        'username': 3,
        'rootPath': null,
        'enabled': 'yes',
        'lastSyncAt': '10',
        'lastSyncError': 4,
      });
      expect(source.id, '1');
      expect(source.name, '');
      expect(source.provider, 'webdav');
      expect(source.baseUrl, '2');
      expect(source.username, '3');
      expect(source.rootPath, '/');
      expect(source.enabled, isTrue);
      expect(source.lastSyncAt, 10);
      expect(source.lastSyncError, '4');
      expect(source.lastSyncText, isNotEmpty);

      final cache = RemoteCacheUsageInfo.fromJson(const {
        'bytes': '2048',
        'files': 3.7,
      });
      expect(cache.bytes, 2048);
      expect(cache.files, 3);
      expect(cache.bytesText, '2 KB');
      expect(
        const RemoteCacheUsageInfo(bytes: 512, files: 0).bytesText,
        '512.0 B',
      );
      expect(
        const RemoteCacheUsageInfo(bytes: 1572864, files: 1).bytesText,
        '1.5 MB',
      );

      final sync = RemoteSyncResultInfo.fromJson(const {
        'sourceId': 9,
        'indexedFiles': '10',
        'audioFiles': 2.2,
        'parsedSongs': null,
      });
      expect(sync.sourceId, '9');
      expect(sync.indexedFiles, 10);
      expect(sync.audioFiles, 2);
      expect(sync.parsedSongs, 0);

      final dir = RemoteDirEntryInfo.fromJson(const {
        'name': null,
        'remotePath': 1,
        'isDir': 1,
        'size': '99',
      });
      expect(dir.name, '');
      expect(dir.remotePath, '1');
      expect(dir.isDir, isFalse);
      expect(dir.size, 99);

      final transcode = TranscodeResultInfo.fromJson(const {
        'path': 5,
        'decodedNow': true,
      });
      expect(transcode.path, '5');
      expect(transcode.decodedNow, isTrue);
    });

    test('RemotePlaybackPlan headers/cached/stream 行为', () {
      const cached = RemotePlaybackPlan.cached('/cache/a.mp3');
      expect(cached.isCached, isTrue);
      expect(cached.headers, isNull);

      const anon = RemotePlaybackPlan.stream(url: 'https://example.com/a.mp3');
      expect(anon.isCached, isFalse);
      expect(anon.headers, isNull);

      const auth = RemotePlaybackPlan.stream(
        url: 'https://example.com/a.mp3',
        username: 'user',
        password: 'pass',
      );
      expect(auth.isCached, isFalse);
      expect(auth.headers, {
        'Authorization': 'Basic ${base64Encode(utf8.encode('user:pass'))}',
      });
    });

    test('RemoteLibraryState.copyWith 可清除 syncingSourceId', () {
      const state = RemoteLibraryState(syncingSourceId: 's1', loading: true);
      final updated = state.copyWith(loading: false);
      expect(updated.loading, isFalse);
      expect(updated.syncingSourceId, 's1');
      final cleared = state.copyWith(clearSyncing: true);
      expect(cleared.syncingSourceId, isNull);
    });
  });
}
