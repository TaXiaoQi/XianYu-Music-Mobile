import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_credentials_store.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_registry.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_scan_cache_store.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_scoped_query.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_types.dart';

class _FakeScanCacheStore extends CloudScanCacheStore {
  _FakeScanCacheStore(this.cached);

  CachedScan? cached;
  int saves = 0;

  @override
  Future<CachedScan?> loadFresh(String providerId, String accountId) async =>
      cached;

  @override
  Future<void> save(
    String providerId,
    String accountId,
    List<CloudFile> files,
  ) async {
    saves++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('cloudKeywordSearchAudio cache-first', () {
    test('缓存命中时直接过滤返回且不写缓存', () async {
      final store = _FakeScanCacheStore(
        CachedScan(DateTime.now(), const [
          CloudFile(id: 'a', name: 'Song One.mp3'),
          CloudFile(id: 'b', name: 'other.flac'),
          CloudFile(id: 'c', name: 'song dir', isDir: true),
        ]),
      );
      final provider = createCloudProviders(CloudCredentialsStore()).first;
      final out = await cloudKeywordSearchAudio(
        provider: provider,
        cred: const {},
        accountId: 'acc',
        selectedRoots: const [],
        keyword: 'song',
        scanCacheStore: store,
      );
      expect(out.map((f) => f.id).toList(), ['a']);
      expect(store.saves, 0);
    });

    test('空关键词直接返回空列表且不访问缓存', () async {
      final store = _FakeScanCacheStore(null);
      final provider = createCloudProviders(CloudCredentialsStore()).first;
      final out = await cloudKeywordSearchAudio(
        provider: provider,
        cred: const {},
        accountId: 'acc',
        selectedRoots: const ['/music'],
        keyword: '   ',
        scanCacheStore: store,
      );
      expect(out, isEmpty);
      expect(store.saves, 0);
    });
  });
}
