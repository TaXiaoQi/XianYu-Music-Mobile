import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xianyu_client_shared/db_path.dart' show resolveCoverCacheRoot;

/// 启动时一次解析的应用目录路径（热路径同步读取，不再每行 await path_provider）。
///
/// main() 在 `runApp` 前调用 [init]；测试或其它未走 main 的入口可调 [ensureInitialized]
/// 或 [seedForTesting]。
class AppPaths {
  AppPaths._();

  static String? supportDir;
  static String? appDataDir;
  static String? dbPath;
  static String? coverCacheRoot;
  static String? snapshotPath;
  static Future<void>? _initializing;

  static bool get ready =>
      appDataDir != null &&
      dbPath != null &&
      coverCacheRoot != null &&
      snapshotPath != null;

  /// main() 启动阶段调用：解析并创建目录一次，之后所有字段同步可读。
  static Future<void> init() => ensureInitialized();

  static Future<void> ensureInitialized() {
    if (ready) return Future<void>.value();
    return _initializing ??= _doInit().whenComplete(() {
      if (!ready) _initializing = null;
    });
  }

  static Future<void> _doInit() async {
    final support = await getApplicationSupportDirectory();
    final appData = p.join(support.path, 'xianyu');
    await Directory(appData).create(recursive: true);
    final coverRoot = await resolveCoverCacheRoot(appData);
    supportDir = support.path;
    appDataDir = appData;
    dbPath = p.join(appData, 'library.db');
    coverCacheRoot = coverRoot;
    snapshotPath = p.join(appData, 'library_snapshot.bin');
  }

  /// 纯内存填充路径（供测试不触碰 path_provider 时直接使用）。
  static void seedForTesting({required String rootDir}) {
    final appData = p.join(rootDir, 'xianyu');
    supportDir = rootDir;
    appDataDir = appData;
    dbPath = p.join(appData, 'library.db');
    coverCacheRoot = p.join(appData, 'cover_cache');
    snapshotPath = p.join(appData, 'library_snapshot.bin');
  }

  static void resetForTesting() {
    supportDir = null;
    appDataDir = null;
    dbPath = null;
    coverCacheRoot = null;
    snapshotPath = null;
    _initializing = null;
  }
}
