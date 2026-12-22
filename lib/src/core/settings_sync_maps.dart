import 'json_safe.dart';
import 'settings.dart';
import 'settings_section_map.generated.dart' show kCoreCommonSettingKeys;
import 'settings_sync_codec.dart';

/// 判定收敛到 Core 生成的 kCoreCommonSettingKeys（settings_section_map.generated.dart，
/// fixture 锁 test/settings_section_map_test.dart）；kCommonSettingKeys 原表
/// 保留作 fallback 数据源，测试锁定两者一致。
bool isCommonSettingKey(String key) => kCoreCommonSettingKeys.contains(key);

/// 公共层载荷（canonical 键）
Map<String, dynamic> commonSettingsToSyncMap(AppSettings s) => {
  'volume': s.volume,
  'playMode': s.playMode,
  'keepScreenOn': s.keepScreenOn,
  'onlineQuality': s.onlineDefaultQuality,
  'libraryMinDurationSeconds': s.libraryMinDurationSeconds,
  'libraryMinFileSizeMb': s.libraryMinFileSizeMb,
  'showLyricsTranslation': s.showLyricsTranslation,
  'lyricFontSize': s.lyricFontSize,
  'lyricOffsetMs': s.lyricOffsetMs,
  'streamCacheSizeMB': s.streamCacheSizeMB,
  'autoResumeAfterInterruption': s.autoResumeAfterInterruption,
  'showRealQualitySizes': s.showRealQualitySizes,
};

/// 公共层落地（缺失/非法字段回落本地值，clamp 对齐加载器/构造器）
AppSettings applyCommonSettings(AppSettings local, Map<String, dynamic> cloud) {
  Object? pick(String key) => cloud[key];
  return local.copyWith(
    volume: jsonNullableDouble(pick('volume')) ?? local.volume,
    playMode: jsonNullableInt(pick('playMode')) ?? local.playMode,
    keepScreenOn: jsonNullableBool(pick('keepScreenOn')) ?? local.keepScreenOn,
    onlineDefaultQuality:
        jsonNullableString(pick('onlineQuality')) ?? local.onlineDefaultQuality,
    libraryMinDurationSeconds:
        jsonNullableInt(pick('libraryMinDurationSeconds')) ??
        local.libraryMinDurationSeconds,
    libraryMinFileSizeMb:
        jsonNullableDouble(pick('libraryMinFileSizeMb')) ??
        local.libraryMinFileSizeMb,
    showLyricsTranslation:
        jsonNullableBool(pick('showLyricsTranslation')) ??
        local.showLyricsTranslation,
    lyricFontSize:
        jsonNullableInt(pick('lyricFontSize'))?.clamp(0, 3) ??
        local.lyricFontSize,
    lyricOffsetMs:
        jsonNullableInt(pick('lyricOffsetMs'))?.clamp(-100, 100) ??
        local.lyricOffsetMs,
    streamCacheSizeMB:
        jsonNullableInt(pick('streamCacheSizeMB'))?.clamp(0, 2000) ??
        local.streamCacheSizeMB,
    autoResumeAfterInterruption:
        jsonNullableBool(pick('autoResumeAfterInterruption')) ??
        local.autoResumeAfterInterruption,
    showRealQualitySizes:
        jsonNullableBool(pick('showRealQualitySizes')) ??
        local.showRealQualitySizes,
  );
}

/// 对比两次快照，返回实际变更的公共字段（供本地变更打点）
List<String> changedCommonSettingKeys(AppSettings prev, AppSettings next) {
  final a = commonSettingsToSyncMap(prev);
  final b = commonSettingsToSyncMap(next);
  return [
    for (final entry in a.entries)
      if (b[entry.key] != entry.value) entry.key,
  ];
}

Map<String, dynamic> settingsToSyncMap(AppSettings s) => {
  // 平台层：移动端特有设置（公共 12 字段走 settings_common.json）
  'lyricsKeepScreenOn': s.lyricsKeepScreenOn,
  'themeMode': s.themeMode.index,
  'accentColor': s.accentColor,
  'showQualityBadges': s.showQualityBadges,
  'enableWordEffect': s.enableWordEffect,
  'downloadQuality': s.downloadQuality,
  'downloadLyrics': s.downloadLyrics,
  'organizeRule': s.organizeRule,
  // 播放引擎字段以嵌套 audio 分节上云，对齐桌面端 AppSettings.audio 的
  // 分节 LWW 粒度（桌面按顶层 section 整体合并）；mobile 本地恢复时经
  // [normalizeCloudSettingsMap] 拍平回扁平键。
  'audio': {
    'crossfadeEnabled': s.crossfadeEnabled,
    'crossfadeSeconds': s.crossfadeSeconds,
    'gaplessEnabled': s.gaplessEnabled,
    'skipSilenceEnabled': s.skipSilenceEnabled,
    'skipSilenceThresholdDb': s.skipSilenceThresholdDb,
    'skipSilenceKeepMs': s.skipSilenceKeepMs,
  },
  'sharePlaybackFailureBehavior': s.sharePlaybackFailureBehavior,
  // 移动端其余可同步设置打包成一个嵌套分节（桌面端按不透明 section
  // 处理，不影响其自身 LWW）；设备本地字段见 [_mobileExtrasCodec] 注释。
  'mobileExtras': mobileExtrasToSyncMap(s),
};
