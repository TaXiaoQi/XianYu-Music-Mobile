import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/core/application_logger.dart';
import '../../src/core/json_safe.dart';
import '../../src/library/local_import_service.dart';

/// 本地导入解析辅助（从 playlist_import_page.local.dart 提取为独立 library）。
Future<String?> extractLocalCoverFromFd(
  WidgetRef ref,
  String path,
  int fd,
  String cacheRoot,
) async {
  try {
    final p = await ref
        .read(localImportServiceProvider)
        .extractCoverFromFd(cacheRoot: cacheRoot, path: path, fd: fd);
    return p.isEmpty ? null : p;
  } catch (e) {
    AppLog.debug('playlist', '提取封面失败: $e');
    return null;
  }
}

Future<String?> extractLocalCoverFromPath(
  WidgetRef ref,
  String realPath,
  String cacheRoot,
) async {
  try {
    final p = await ref
        .read(localImportServiceProvider)
        .extractCoverFromPath(
          cacheRoot: cacheRoot,
          sourceKey: realPath,
          realPath: realPath,
        );
    return p.isEmpty ? null : p;
  } catch (e) {
    AppLog.debug('playlist', '提取封面失败: $e');
    return null;
  }
}

Future<String?> extractLocalLyricsFromFd(WidgetRef ref, int fd) async {
  try {
    final editJson = await ref
        .read(localImportServiceProvider)
        .lyricsForEdit('/proc/self/fd/$fd');
    final edit = jsonMap(jsonDecode(editJson)) ?? const <String, dynamic>{};
    final lyrics = jsonNullableString(edit['lyrics'])?.trim() ?? '';
    return lyrics.isEmpty ? null : lyrics;
  } catch (_) {
    return null;
  }
}
