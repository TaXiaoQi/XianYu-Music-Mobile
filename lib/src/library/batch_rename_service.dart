import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db_path.dart';
import '../rust/api.dart';

/// 批量重命名服务：封装预览/应用/刷新目录的 Rust FFI 调用。
class BatchRenameService {
  BatchRenameService(this._ref);

  final Ref _ref;

  Future<String> preview(String folder, String configJson) =>
      previewRename(rootPath: folder, configJson: configJson);

  Future<int> apply(String operationsJson) =>
      applyRename(operationsJson: operationsJson);

  Future<void> refreshFolder(String folder) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    await refreshFolderSongs(dbPath: dbPath, folderPath: folder);
  }
}

final batchRenameServiceProvider = Provider<BatchRenameService>(
  (ref) => BatchRenameService(ref),
);
