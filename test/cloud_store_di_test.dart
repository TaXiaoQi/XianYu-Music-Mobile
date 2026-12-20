import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_credentials_store.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_folder_selection_store.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_registry.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_scan_cache_store.dart';
import 'package:xianyu_music_mobile/src/cloud/providers/http_login_support.dart';

void main() {
  group('Cloud store providers', () {
    test('同一容器内单例、不同容器隔离且依赖共享挂载', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final creds = container.read(cloudCredentialsStoreProvider);
      expect(
        identical(creds, container.read(cloudCredentialsStoreProvider)),
        isTrue,
      );

      final folders = container.read(cloudFolderSelectionStoreProvider);
      expect(
        identical(folders, container.read(cloudFolderSelectionStoreProvider)),
        isTrue,
      );
      expect(folders.noteLocalChange, isNotNull);

      final names = container.read(cloudFolderNameCacheProvider);
      expect(
        identical(names, container.read(cloudFolderNameCacheProvider)),
        isTrue,
      );

      final scanCache = container.read(cloudScanCacheStoreProvider);
      expect(
        identical(scanCache, container.read(cloudScanCacheStoreProvider)),
        isTrue,
      );

      final other = ProviderContainer();
      addTearDown(other.dispose);
      expect(
        identical(creds, other.read(cloudCredentialsStoreProvider)),
        isFalse,
      );
      expect(
        identical(folders, other.read(cloudFolderSelectionStoreProvider)),
        isFalse,
      );
      expect(
        identical(names, other.read(cloudFolderNameCacheProvider)),
        isFalse,
      );
      expect(
        identical(scanCache, other.read(cloudScanCacheStoreProvider)),
        isFalse,
      );
    });

    test('cloudProvidersProvider 全部 provider 共享容器凭据 store', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final creds = container.read(cloudCredentialsStoreProvider);
      final providers = container.read(cloudProvidersProvider);
      expect(providers, isNotEmpty);
      expect(
        providers.every((p) => identical(p.credentialsStore, creds)),
        isTrue,
      );
      expect(providers.map((p) => p.id).toSet().length, providers.length);
      expect(
        cloudProviderByIdIn(providers, providers.first.id),
        same(providers.first),
      );
      expect(cloudProviderByIdIn(providers, '__missing__'), isNull);
    });

    test('HttpLoginGate provider 容器内复用、跨容器隔离', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final gate = container.read(httpLoginGateProvider);
      expect(identical(gate, container.read(httpLoginGateProvider)), isTrue);
      final other = ProviderContainer();
      addTearDown(other.dispose);
      expect(identical(gate, other.read(httpLoginGateProvider)), isFalse);
    });
  });
}
