import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart';

/// 本地文件导入解析服务：封装音频解析/封面缩略图/内嵌歌词读取的 Rust FFI。
class LocalImportService {
  Future<String> parseAudioFromFdAndroid({
    required int fd,
    required String fileName,
    required String pathKey,
    required String format,
  }) => parseAudioFromFdAndroid(
    fd: fd,
    fileName: fileName,
    pathKey: pathKey,
    format: format,
  );

  Future<String> parseAudioFromPathAndroid({
    required String filePath,
    required String fileName,
    required String pathKey,
    required String format,
  }) => parseAudioFromPathAndroid(
    filePath: filePath,
    fileName: fileName,
    pathKey: pathKey,
    format: format,
  );

  Future<String> extractCoverFromFd({
    required String cacheRoot,
    required String path,
    required int fd,
  }) =>
      extractSongCoverThumbnailFromFd(cacheRoot: cacheRoot, path: path, fd: fd);

  Future<String> extractCoverFromPath({
    required String cacheRoot,
    required String sourceKey,
    required String realPath,
  }) => extractSongCoverThumbnailFromPath(
    cacheRoot: cacheRoot,
    sourceKey: sourceKey,
    realPath: realPath,
  );

  Future<String> lyricsForEdit(String path) => getSongLyricsForEdit(path: path);
}

final localImportServiceProvider = Provider<LocalImportService>(
  (ref) => LocalImportService(),
);
