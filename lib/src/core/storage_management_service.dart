import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xianyu_client_shared/storage_management_bridge.dart';
import 'package:xianyu_client_shared/storage_management_service.dart';

import '../rust/api.dart' as frb;
import 'app_paths.dart';
import 'cover_index_service.dart';
import 'application_logger.dart';
import 'network_cover_store.dart';
import 'safe_image_cache.dart';

/// 绑定共享 Dart 存储服务的 Rust 桥（RustLib.init 完成后调用一次，幂等）。
void bindStorageManagementBridge() {
  bindStorageRustBridge(
    storageReport: ({required String pathsJson}) =>
        frb.storageReport(pathsJson: pathsJson),
    clearStorageCategory:
        ({required String pathsJson, required String categoryId}) => frb
            .clearStorageCategory(pathsJson: pathsJson, categoryId: categoryId),
    clearAllStorageCaches: ({required String pathsJson}) =>
        frb.clearAllStorageCaches(pathsJson: pathsJson),
    vacuumLibraryDb: ({required String dbPath}) =>
        frb.vacuumLibraryDb(dbPath: dbPath),
  );
}

/// 汇总各平台私有缓存目录（字段名对齐 Core `StoragePaths` camelCase）。
Future<Map<String, String>> buildMobileStoragePaths() async {
  await AppPaths.ensureInitialized();
  final temp = await getTemporaryDirectory();
  final cache = await getApplicationCacheDirectory();
  final support = AppPaths.supportDir!;
  return <String, String>{
    // streamCacheDir 留给 Rust 包装层用 Core 当前生效目录自动补齐
    // （rust_init 会调用 setStreamCacheDir 覆盖到 appData/stream_cache）。
    'remoteAudioDir': p.join(temp.path, 'remote-audio'),
    'videoBackgroundDir': p.join(cache.path, 'video-background'),
    'coverCacheDir': AppPaths.coverCacheRoot!,
    'onlineImagesDir': p.join(temp.path, 'xianyu_safe_image_cache_v1'),
    'artworkCacheDir': p.join(temp.path, 'cached_network_image_ce'),
    'sheetCacheDir': p.join(support, 'sheet_cache'),
    // 只指向本应用专属解密临时目录，绝不把缓存根目录整体交出去删。
    'tempDir': p.join(temp.path, 'xianyu_decrypt'),
    'openedDir': p.join(cache.path, 'opened'),
    'snapshotPath': AppPaths.snapshotPath!,
    'dbPath': AppPaths.dbPath!,
  };
}

Future<void> _onAfterClearStorage(String categoryId) async {
  if (categoryId == 'cover_cache') {
    CoverIndexService.instance.invalidateAll();
    return;
  }
  if (categoryId != 'online_images') return;
  try {
    await safeImageCacheManager.emptyCache();
  } catch (e) {
    AppLog.warn('storage', '清理图片缓存管理器失败: $e');
  }
  await NetworkCoverStore.instance.clear();
}

final storageManagementServiceProvider = Provider<StorageManagementService>(
  (ref) => StorageManagementService(
    buildPaths: buildMobileStoragePaths,
    onAfterClear: _onAfterClearStorage,
  ),
);
