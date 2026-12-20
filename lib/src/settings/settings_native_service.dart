import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as frb;

/// 设置页系统能力封装：服务端连接配置与流缓存管理。
class SettingsNativeService {
  const SettingsNativeService();

  Future<void> authSetBaseUrl({
    required String dataDir,
    required String baseUrl,
  }) => frb.authSetBaseUrl(dataDir: dataDir, baseUrl: baseUrl);

  Future<void> authSetApiSecret({
    required String dataDir,
    required String apiSecret,
  }) => frb.authSetApiSecret(dataDir: dataDir, apiSecret: apiSecret);

  Future<BigInt> streamCacheCurrentBytes() => frb.streamCacheCurrentBytes();

  Future<BigInt> streamCacheMaxBytes() => frb.streamCacheMaxBytes();

  Future<void> setStreamCacheMaxSizeBytes({required BigInt bytes}) =>
      frb.setStreamCacheMaxSizeBytes(bytes: bytes);

  Future<void> clearStreamCache() => frb.clearStreamCache();
}

final settingsNativeServiceProvider = Provider<SettingsNativeService>(
  (ref) => const SettingsNativeService(),
);
