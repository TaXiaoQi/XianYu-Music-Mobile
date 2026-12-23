export 'package:xianyu_client_shared/cloud_scan_cache_store.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/cloud_scan_cache_store.dart';

final cloudScanCacheStoreProvider = Provider<CloudScanCacheStore>(
  (ref) => CloudScanCacheStore(),
);
