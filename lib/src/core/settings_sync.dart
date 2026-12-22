// 设置同步账本 / 序列化 / 分节打点（原定义在 auth/account_api*.dart）。
// 下移到 core 后，core/settings 不再反向依赖 auth，auth/account_api 仅 re-export 保持既有 API。
export 'settings_sync_codec.dart';
export 'settings_sync_codec_base.dart';
export 'settings_sync_codec1.dart';
export 'settings_sync_codec2.dart';
export 'settings_sync_extras.dart';
export 'settings_sync_maps.dart';
export 'settings_sync_sections.dart';
