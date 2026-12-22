import 'dart:convert';
import 'json_safe.dart';
import 'settings.dart';
import 'settings_sync_codec.dart';
import 'settings_sync_maps.dart';

Map<String, Object?> normalizeCloudSettingsMap(Map<String, dynamic> cloud) {
  Object? pick(String flatKey, [String? nestedPath]) {
    final flat = cloud[flatKey];
    if (flat != null) return flat;
    if (nestedPath == null) return null;
    Object? cur = cloud;
    for (final p in nestedPath.split('.')) {
      if (cur is Map) {
        cur = cur[p];
      } else {
        return null;
      }
    }
    return cur;
  }

  int? accentColorOf(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) {
      var hex = v.trim().replaceFirst('#', '').replaceFirst('0x', '');
      if (hex.length == 6) hex = 'FF$hex';
      return int.tryParse(hex, radix: 16);
    }
    return null;
  }

  int? themeModeOf(Object? v) {
    if (v is int) return v;
    if (v is String) {
      return switch (v) {
        'light' => 1,
        'dark' => 2,
        'system' => 0,
        _ => null,
      };
    }
    return null;
  }

  bool? boolOf(Object? v) => v is bool ? v : null;
  String? strOf(Object? v) => v is String ? v : null;

  return {
    // 平台层字段（公共 12 字段走 settings_common.json，见 applyCommonSettings）
    'lyricsKeepScreenOn': boolOf(pick('lyricsKeepScreenOn')),
    'themeMode': themeModeOf(pick('themeMode', 'theme.mode')),
    'accentColor': accentColorOf(pick('accentColor', 'theme.accentColor')),
    'showQualityBadges': boolOf(pick('showQualityBadges')),
    'enableWordEffect': boolOf(
      pick('enableWordEffect', 'lyrics.enableWordEffect'),
    ),
    'downloadQuality': strOf(pick('downloadQuality', 'download.quality')),
    'downloadLyrics': boolOf(pick('downloadLyrics')),
    'organizeRule': strOf(pick('organizeRule')),
    'crossfadeEnabled': boolOf(
      pick('crossfadeEnabled', 'audio.crossfadeEnabled'),
    ),
    'crossfadeSeconds': (jsonNullableInt(
      pick('crossfadeSeconds', 'audio.crossfadeSeconds'),
    )),
    'skipSilenceEnabled': boolOf(
      pick('skipSilenceEnabled', 'audio.skipSilenceEnabled'),
    ),
    'skipSilenceThresholdDb': jsonNullableDouble(
      pick('skipSilenceThresholdDb', 'audio.skipSilenceThresholdDb'),
    ),
    'skipSilenceKeepMs': (jsonNullableInt(
      pick('skipSilenceKeepMs', 'audio.skipSilenceKeepMs'),
    )),
    'sharePlaybackFailureBehavior': strOf(pick('sharePlaybackFailureBehavior')),
    'mobileExtras': cloud['mobileExtras'] is Map
        ? (jsonMap(cloud['mobileExtras']) ?? const <String, dynamic>{})
        : null,
  };
}

AppSettings applySyncedSettings(AppSettings local, Map<String, dynamic> cloud) {
  final m = normalizeCloudSettingsMap(cloud);
  // mobileExtras 分节先按编解码表逐字段落地（缺失/非法字段保持本地值），
  // 再由下方 copyWith 链覆盖扁平字段。
  var base = local;
  final extras = jsonMap(m['mobileExtras']);
  if (extras != null) {
    for (final f in mobileExtrasCodec) {
      if (!extras.containsKey(f.key)) continue;
      base = f.set(base, extras[f.key]);
    }
  }
  final themeIdx = jsonNullableInt(m['themeMode']);
  final maxIdx = ThemeModePreference.values.length - 1;
  return base.copyWith(
    lyricsKeepScreenOn:
        (jsonNullableBool(m['lyricsKeepScreenOn'])) ?? base.lyricsKeepScreenOn,
    themeMode: themeIdx == null
        ? base.themeMode
        : ThemeModePreference.values[themeIdx.clamp(0, maxIdx)],
    accentColor: jsonNullableInt(m['accentColor']) ?? base.accentColor,
    showQualityBadges:
        (jsonNullableBool(m['showQualityBadges'])) ?? base.showQualityBadges,
    enableWordEffect:
        (jsonNullableBool(m['enableWordEffect'])) ?? base.enableWordEffect,
    downloadQuality:
        (jsonNullableString(m['downloadQuality'])) ?? base.downloadQuality,
    downloadLyrics:
        (jsonNullableBool(m['downloadLyrics'])) ?? base.downloadLyrics,
    organizeRule: (jsonNullableString(m['organizeRule'])) ?? base.organizeRule,
    crossfadeEnabled:
        (jsonNullableBool(m['crossfadeEnabled'])) ?? base.crossfadeEnabled,
    crossfadeSeconds:
        jsonNullableInt(m['crossfadeSeconds']) ?? base.crossfadeSeconds,
    skipSilenceEnabled:
        (jsonNullableBool(m['skipSilenceEnabled'])) ?? base.skipSilenceEnabled,
    skipSilenceThresholdDb:
        jsonNullableDouble(m['skipSilenceThresholdDb']) ??
        base.skipSilenceThresholdDb,
    skipSilenceKeepMs:
        jsonNullableInt(m['skipSilenceKeepMs']) ?? base.skipSilenceKeepMs,
    sharePlaybackFailureBehavior:
        (jsonNullableString(m['sharePlaybackFailureBehavior'])) ??
        base.sharePlaybackFailureBehavior,
  );
}

bool areSettingsEqual(AppSettings local, Map<String, dynamic> cloud) {
  final localMap = settingsToSyncMap(local);
  final m = normalizeCloudSettingsMap(cloud);
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  for (final entry in localMap.entries) {
    final cloudVal = m[entry.key];
    if (cloudVal == null) continue;
    if (!sameValue(cloudVal, entry.value)) return false;
  }
  return true;
}
