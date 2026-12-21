part of 'download_provider.dart';

extension DownloadManagerPart4 on DownloadManager {
  Future<void> clearHistory({bool deleteFiles = false}) {
    return _runHistorySerialized(() async {
      if (deleteFiles) {
        for (final entry in _extState.history) {
          try {
            if (entry.filePath.isNotEmpty) {
              await _deleteDownloadedFile(entry.filePath);
              final dot = entry.filePath.lastIndexOf('.');
              if (dot != -1) {
                final base = entry.filePath.substring(0, dot);
                await _deleteDownloadedFile('$base.lrc');
                await _deleteDownloadedFile('$base.cover');
              }
            }
          } catch (e) {
            AppLog.debug('download', '清理已下载文件失败: $e');
          }
        }
      }
      final dataDir = await _ref.read(appDataDirProvider.future);
      await writeDownloadHistory(dataDir: dataDir, content: '{}');
      _extState = _extState.copyWith(history: const []);
    });
  }

  Future<void> _deleteDownloadedFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (e) {
      AppLog.debug('download', '删除下载文件失败: $e');
    }
    if (await File(path).exists()) {
      await MediaStoreWriter.deleteMedia(path);
    }
  }

  void clearFinishedTasks() {
    _extState = _extState.copyWith(
      tasks: _extState.tasks
          .where(
            (t) =>
                t.status == DownloadStatus.waiting ||
                t.status == DownloadStatus.downloading,
          )
          .toList(),
    );
    _syncNotificationProgress();
  }

  /// 只移除单条已完成/失败任务，不触碰进行中的下载
  void removeTask(String songPath) {
    _extState = _extState.copyWith(
      tasks: _extState.tasks
          .where(
            (t) =>
                !(t.songPath == songPath &&
                    t.status != DownloadStatus.waiting &&
                    t.status != DownloadStatus.downloading),
          )
          .toList(),
    );
    _syncNotificationProgress();
  }
}
