import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/cloud_credentials_store.dart';

import 'cloud_folder_selection_store.dart';

export 'package:xianyu_client_shared/cloud_credentials_store.dart';

final cloudCredentialsStoreProvider = Provider<CloudCredentialsStore>((ref) {
  final folderSelectionStore = ref.watch(cloudFolderSelectionStoreProvider);
  final store = CloudCredentialsStore(
    folderSelectionStore: folderSelectionStore,
    folderNameCache: ref.watch(cloudFolderNameCacheProvider),
  );
  folderSelectionStore.noteLocalChange = store.noteLocalChange;
  return store;
});
