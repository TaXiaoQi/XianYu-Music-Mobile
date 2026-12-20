import 'dart:io';

import 'package:path/path.dart' as p;

import 'application_logger.dart';

/// 清理某临时目录下指定前缀的文件：
/// - 超过 [maxAge] 的删除；
/// - 其余按修改时间保留最新 [maxFiles] 个，淘汰更旧文件。
///
/// 供通知封面等临时物化缓存使用，避免长时间播放/浏览后磁盘无界增长。
Future<void> pruneTempFiles(
  Directory dir, {
  required String prefix,
  int maxFiles = 64,
  Duration maxAge = const Duration(days: 7),
  DateTime? now,
}) async {
  if (maxFiles < 0) return;
  try {
    if (!await dir.exists()) return;
    final cutoff = (now ?? DateTime.now()).subtract(maxAge);
    final kept = <(File, DateTime)>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (!p.basename(entity.path).startsWith(prefix)) continue;
      try {
        final stat = await entity.stat();
        if (stat.type == FileSystemEntityType.notFound) continue;
        if (stat.modified.isBefore(cutoff)) {
          await entity.delete();
          continue;
        }
        kept.add((entity, stat.modified));
      } catch (e) {
        AppLog.debug('cache', '临时缓存文件检查失败: $e');
      }
    }
    if (kept.length <= maxFiles) return;
    kept.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (file, _) in kept.skip(maxFiles)) {
      try {
        await file.delete();
      } catch (e) {
        AppLog.debug('cache', '临时缓存文件清理失败: $e');
      }
    }
  } catch (e) {
    AppLog.debug('cache', '临时缓存目录清理失败: $e');
  }
}
