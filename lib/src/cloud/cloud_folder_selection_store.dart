export 'package:xianyu_client_shared/cloud_folder_selection_store.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/cloud_folder_selection_store.dart';

import 'cloud_scan_cache_store.dart';

final cloudFolderNameCacheProvider = Provider<CloudFolderNameCache>(
  (ref) => CloudFolderNameCache(),
);

final cloudFolderSelectionStoreProvider = Provider<CloudFolderSelectionStore>((
  ref,
) {
  return CloudFolderSelectionStore(
    scanCacheStore: ref.watch(cloudScanCacheStoreProvider),
  );
});
