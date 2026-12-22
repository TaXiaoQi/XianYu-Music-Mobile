import '../rust/api.dart';
import 'download_provider.dart';

/// 下载文件删除统一出口：页面不直接调用 Rust FFI。
extension DownloadFileMaintenance on DownloadManager {
  Future<void> deleteDownloadedFile(String path) => deleteMusicFile(path: path);
}
