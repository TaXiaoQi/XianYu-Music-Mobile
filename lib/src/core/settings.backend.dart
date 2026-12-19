part of 'settings.dart';

// ===========================================================================
// 设置统一后端（xianyu_core settings_store）：三端同构的 kv 存储。
// - 键 = Dart 字段名（与同步 payload / 分节账本同键空间，一源三用）
// - 值 = jsonEncode(prefs 原始值)（bool/int/double/String/List 直存）
// - SQLite settings_kv 表，与统计/曲库共用 library.db；批量 upsert 单事务
// 过渡期双写：SharedPreferences 仍是加载事实源（兼容回滚），core kv 为
// 权威镜像；启动时 core 有数据则镜像优先（并回填本端 prefs 语义读取），
// 首启/老用户首次进入本版则把 prefs 全量迁移进 core。
// ===========================================================================

/// 设置库路径（与 dbPathProvider 同库，但不依赖 riverpod：
/// SettingsStore 在 Notifier 之外构造，路径解析保持纯函数）
Future<String> _settingsDbPath() async {
  final base = await getApplicationSupportDirectory();
  final dir = p.join(base.path, 'xianyu');
  final d = Directory(dir);
  if (!d.existsSync()) d.createSync(recursive: true);
  return p.join(dir, 'library.db');
}

/// 当前设置 → 统一后端 kv 条目（149 键，由 persist() 清单机械生成）
// 由 tool/gen_settings_kv.py 从 persist() 机械生成（149 键），勿手改；
// persist() 清单变更后重跑脚本。键名与加载侧 prefs.getX 一一对应，
// 值 = jsonEncode(prefs 原始值)，与统一后端 settings_kv 表（键=Dart 字段名）
// 约定一致。
String _settingsKvEntriesJson(AppSettings next) =>
    jsonEncode({
      'volume': jsonEncode(next.volume),
      'playMode': jsonEncode(next.playMode),
      'lastTab': jsonEncode(next.lastTab),
      'keepScreenOn': jsonEncode(next.keepScreenOn),
      'lyricsKeepScreenOn': jsonEncode(next.lyricsKeepScreenOn),
      'themeMode': jsonEncode(next.themeMode.index),
      'accentColor': jsonEncode(next.accentColor),
      'showQualityBadges': jsonEncode(next.showQualityBadges),
      'enableScrollToTopButton': jsonEncode(next.enableScrollToTopButton),
      'onlineDefaultQuality': jsonEncode(next.onlineDefaultQuality),
      'libraryMinDurationSeconds': jsonEncode(next.libraryMinDurationSeconds),
      'libraryMinFileSizeMb': jsonEncode(next.libraryMinFileSizeMb),
      'showLyricsTranslation': jsonEncode(next.showLyricsTranslation),
      'showLyricsRomaji': jsonEncode(next.showLyricsRomaji),
      'lyricBlur': jsonEncode(next.lyricBlur),
      'lyricFontName': jsonEncode(next.lyricFontName),
      'lyricFontPath': jsonEncode(next.lyricFontPath),
      'enableWordEffect': jsonEncode(next.enableWordEffect),
      'downloadPath': jsonEncode(next.downloadPath),
      'downloadQuality': jsonEncode(next.downloadQuality),
      'downloadLyrics': jsonEncode(next.downloadLyrics),
      'downloadConcurrency': jsonEncode(next.downloadConcurrency),
      'overwriteExisting': jsonEncode(next.overwriteExisting),
      'downloadFileNameStyle': jsonEncode(next.downloadFileNameStyle),
      'embedDownloadMetadata': jsonEncode(next.embedDownloadMetadata),
      'embedDownloadLyrics': jsonEncode(next.embedDownloadLyrics),
      'embedDownloadCover': jsonEncode(next.embedDownloadCover),
      'downloadBehavior': jsonEncode(next.downloadBehavior),
      'downloadQualityFallbackBehavior': jsonEncode(next.downloadQualityFallbackBehavior),
      'onlineDefaultMvQuality': jsonEncode(next.onlineDefaultMvQuality),
      'onlineMvQualityFallbackBehavior': jsonEncode(next.onlineMvQualityFallbackBehavior),
      'downloadMvQuality': jsonEncode(next.downloadMvQuality),
      'downloadMvQualityFallbackBehavior': jsonEncode(next.downloadMvQualityFallbackBehavior),
      'keepSourceFilename': jsonEncode(next.keepSourceFilename),
      'downloadLyricsFormat': jsonEncode(next.downloadLyricsFormat),
      'downloadLyricsStyle': jsonEncode(next.downloadLyricsStyle),
      'organizeRule': jsonEncode(next.organizeRule),
      'lyricFontSize': jsonEncode(next.lyricFontSize),
      'lyricOffsetMs': jsonEncode(next.lyricOffsetMs),
      'lyricAlignment': jsonEncode(next.lyricAlignment),
      'liquidGlass': jsonEncode(next.liquidGlass),
      'frostedGlass': jsonEncode(next.frostedGlass),
      'frostedGlassLevel': jsonEncode(next.frostedGlassLevel.name),
      'playerLiquidGlass': jsonEncode(next.playerLiquidGlass),
      'playerFlowingBackground': jsonEncode(next.playerFlowingBackground),
      'liquidGlassQuality': jsonEncode(next.liquidGlassQuality.name),
      'performanceMode': jsonEncode(next.performanceMode.name),
      'hapticStrength': jsonEncode(next.hapticStrength),
      'updateCheckMode': jsonEncode(next.updateCheckMode),
      'streamCacheSizeMB': jsonEncode(next.streamCacheSizeMB),
      'scanFormats': jsonEncode(next.scanFormats),
      'floatingNavBar': jsonEncode(next.floatingNavBar),
      'floatingSearchBar': jsonEncode(next.floatingSearchBar),
      'navShowPlugins': jsonEncode(next.navShowPlugins),
      'navOrderPortrait': jsonEncode(next.navOrderPortrait),
      'navOrderLandscape': jsonEncode(next.navOrderLandscape),
      'navBarPosition': jsonEncode(next.navBarPosition.name),
      'pageTransitionStyle': jsonEncode(next.pageTransitionStyle.name),
      'landscapeTransitionEnabled': jsonEncode(next.landscapeTransitionEnabled),
      'sideBarExpandDirection': jsonEncode(next.sideBarExpandDirection.name),
      'usbExclusiveOutput': jsonEncode(next.usbExclusiveOutput),
      'dspEngineEnabled': jsonEncode(next.dspEngineEnabled),
      'bitPerfectOutput': jsonEncode(next.bitPerfectOutput),
      'dsdNativePassthrough': jsonEncode(next.dsdNativePassthrough),
      'honorHiResEnabled': jsonEncode(next.honorHiResEnabled),
      'skipSilenceEnabled': jsonEncode(next.skipSilenceEnabled),
      'skipSilenceThresholdDb': jsonEncode(next.skipSilenceThresholdDb),
      'skipSilenceKeepMs': jsonEncode(next.skipSilenceKeepMs),
      'gaplessEnabled': jsonEncode(next.gaplessEnabled),
      'crossfadeEnabled': jsonEncode(next.crossfadeEnabled),
      'crossfadeSeconds': jsonEncode(next.crossfadeSeconds),
      'volumeBalanceEnabled': jsonEncode(next.volumeBalanceEnabled),
      'volumeBalanceGainOffsetDb': jsonEncode(next.volumeBalanceGainOffsetDb),
      'volumeBalancePreventClipping': jsonEncode(next.volumeBalancePreventClipping),
      'autoResumeAfterInterruption': jsonEncode(next.autoResumeAfterInterruption),
      'showRealQualitySizes': jsonEncode(next.showRealQualitySizes),
      'onlineFailureBehavior': jsonEncode(next.onlineFailureBehavior),
      'onlineQualityFallbackBehavior': jsonEncode(next.onlineQualityFallbackBehavior),
      'preferredOnlineSource': jsonEncode(next.preferredOnlineSource),
      'usbExclusiveDeviceId': jsonEncode(next.usbExclusiveDeviceId),
      'songClickAction': jsonEncode(next.songClickAction),
      'enablePredictiveBack': jsonEncode(next.enablePredictiveBack),
      'language': jsonEncode(next.language.name),
      'listSize': jsonEncode(next.listSize.name),
      'fontSize': jsonEncode(next.fontSize.name),
      'uiScaleIndex': jsonEncode(next.uiScaleIndex),
      'uiScaleUnified': jsonEncode(next.uiScaleUnified),
      'uiScaleIndexLandscape': jsonEncode(next.uiScaleIndexLandscape),
      'shareLinkValidityMinutes': jsonEncode(next.shareLinkValidityMinutes),
      'sharePlaybackFailureBehavior': jsonEncode(next.sharePlaybackFailureBehavior),
      'playerStyle': jsonEncode(next.playerStyle.name),
      'immersiveCover': jsonEncode(next.immersiveCover),
      'landscapeAutoHideChrome': jsonEncode(next.landscapeAutoHideChrome),
      'landscapeTapToHideChrome': jsonEncode(next.landscapeTapToHideChrome),
      'floatingLyricsEnabled': jsonEncode(next.floatingLyricsEnabled),
      'floatingLyricsLocked': jsonEncode(next.floatingLyricsLocked),
      'floatingLyricsTextColor': jsonEncode(next.floatingLyricsTextColor),
      'floatingLyricsUnplayedColor': jsonEncode(next.floatingLyricsUnplayedColor),
      'lyricsPlayedColor': jsonEncode(next.lyricsPlayedColor),
      'lyricsUnplayedColor': jsonEncode(next.lyricsUnplayedColor),
      'floatingLyricsOpacity': jsonEncode(next.floatingLyricsOpacity),
      'floatingLyricsFontScale': jsonEncode(next.floatingLyricsFontScale),
      'floatingLyricsSecondaryScale': jsonEncode(next.floatingLyricsSecondaryScale),
      'floatingLyricsShowTranslation': jsonEncode(next.floatingLyricsShowTranslation),
      'floatingLyricsShowNextLine': jsonEncode(next.floatingLyricsShowNextLine),
      'floatingLyricsShowRomanization': jsonEncode(next.floatingLyricsShowRomanization),
      'floatingLyricsShowBackground': jsonEncode(next.floatingLyricsShowBackground),
      'floatingLyricsHideWhenPaused': jsonEncode(next.floatingLyricsHideWhenPaused),
      'floatingLyricsHideInLandscape': jsonEncode(next.floatingLyricsHideInLandscape),
      'landscapeBarSize': jsonEncode(next.landscapeBarSize),
      'miniBarLockPortrait': jsonEncode(next.miniBarLockPortrait),
      'miniBarLockLandscape': jsonEncode(next.miniBarLockLandscape),
      'floatingLyricsWidthPercent': jsonEncode(next.floatingLyricsWidthPercent),
      'floatingLyricsUseLyricFont': jsonEncode(next.floatingLyricsUseLyricFont),
      'statusBarLyricsEnabled': jsonEncode(next.statusBarLyricsEnabled),
      'bluetoothLyricsEnabled': jsonEncode(next.bluetoothLyricsEnabled),
      'bluetoothLyricsAutoEnabled': jsonEncode(next.bluetoothLyricsAutoEnabled),
      'bluetoothAutoResumeEnabled': jsonEncode(next.bluetoothAutoResumeEnabled),
      'autoPlayOnLaunch': jsonEncode(next.autoPlayOnLaunch),
      'appLockEnabled': jsonEncode(next.appLockEnabled),
      'simultaneousPlaybackEnabled': jsonEncode(next.simultaneousPlaybackEnabled),
      'floatingLyricsX': jsonEncode(next.floatingLyricsX),
      'floatingLyricsY': jsonEncode(next.floatingLyricsY),
      'watchLinkageEnabled': jsonEncode(next.watchLinkageEnabled),
      'watchLinkTransferMode': jsonEncode(next.watchLinkTransferMode),
      'watchLinkAutoTransfer': jsonEncode(next.watchLinkAutoTransfer),
      'watchLinkAskDate': jsonEncode(next.watchLinkAskDate),
      'watchLinkAskGranted': jsonEncode(next.watchLinkAskGranted),
      'watchLinkCloudEnabled': jsonEncode(next.watchLinkCloudEnabled),
      'watchLinkCloudKey': jsonEncode(next.watchLinkCloudKey),
      'dlnaRendererEnabled': jsonEncode(next.dlnaRendererEnabled),
      'dlnaRendererName': jsonEncode(next.dlnaRendererName),
      'showRealSourceName': jsonEncode(next.showRealSourceName),
      'removeFileOnDelete': jsonEncode(next.removeFileOnDelete),
      'customBackgroundEnabled': jsonEncode(next.customBackground.enabled),
      'customBackgroundImagePath': jsonEncode(next.customBackground.imagePath),
      'customBackgroundMediaType': jsonEncode(next.customBackground.mediaType.index),
      'customBackgroundMotionVideoPath': jsonEncode(next.customBackground.motionVideoPath),
      'customBackgroundBlur': jsonEncode(next.customBackground.blur),
      'customBackgroundOpacity': jsonEncode(next.customBackground.opacity),
      'customBackgroundMaskAlpha': jsonEncode(next.customBackground.maskAlpha),
      'customBackgroundScale': jsonEncode(next.customBackground.scale),
      'customBackgroundTranslateX': jsonEncode(next.customBackground.translateX),
      'customBackgroundTranslateY': jsonEncode(next.customBackground.translateY),
      'customBackgroundLandscapeScale': jsonEncode(next.customBackground.landscapeScale),
      'customBackgroundLandscapeTranslateX': jsonEncode(next.customBackground.landscapeTranslateX),
      'customBackgroundLandscapeTranslateY': jsonEncode(next.customBackground.landscapeTranslateY),
      'customBackgroundTextMode': jsonEncode(next.customBackground.textMode.index),
      'customBackgroundWidgetAlpha': jsonEncode(next.customBackground.widgetAlpha),
    });

/// 写入统一后端（失败不阻断主流程：core 未就绪/迁移期异常仅告警）
Future<void> _persistKvBackend(AppSettings next) async {
  try {
    final dbPath = await _settingsDbPath();
    await frb.settingsKvSet(
      dbPath: dbPath,
      entriesJson: _settingsKvEntriesJson(next),
    );
  } catch (e) {
    AppLog.warn('settings', '统一后端 kv 写入失败（不影响本端持久化）: $e');
  }
}

/// 读取统一后端全量 kv；未初始化/无数据返回 null（走本端 prefs 路径）
Future<Map<String, dynamic>?> _loadKvBackend() async {
  try {
    final dbPath = await _settingsDbPath();
    final raw = await frb.settingsKvGetAll(dbPath: dbPath);
    if (raw.isEmpty) return null;
    final doc = jsonDecode(raw);
    if (doc is! Map || doc.isEmpty) return null;
    return Map<String, dynamic>.from(doc);
  } catch (e) {
    AppLog.warn('settings', '统一后端 kv 读取失败（回退本端 prefs）: $e');
    return null;
  }
}

/// 首次接入：把本端 SharedPreferences 全量迁移进统一后端（幂等，
/// 之后由 persist 双写保持新鲜）
Future<void> _migratePrefsIntoKvBackend(SharedPreferences prefs) async {
  try {
    final entries = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      final v = prefs.get(key);
      if (v == null) continue;
      entries[key] = jsonEncode(v);
    }
    if (entries.isEmpty) return;
    final dbPath = await _settingsDbPath();
    await frb.settingsKvSet(
      dbPath: dbPath,
      entriesJson: jsonEncode(entries),
    );
  } catch (e) {
    AppLog.warn('settings', 'prefs → 统一后端迁移失败（下次启动重试）: $e');
  }
}

/// 统一后端 kv → 本端 prefs 读取语义的适配视图：加载侧代码
/// （_loadFromPrefs 内联的 getX 链）零改动跑在 core 数据上。
/// 值均为 jsonEncode 存储的原始值，按 prefs 类型口径取回。
class KvPrefsReader implements SettingsPrefsReader {
  KvPrefsReader(this._map);
  final Map<String, dynamic> _map;

  Object? _raw(String key) {
    final v = _map[key];
    if (v is! String) return v; // 迁移期防御：直存原始值也可读
    try {
      return jsonDecode(v);
    } catch (_) {
      return v;
    }
  }

  @override
  bool? getBool(String key) {
    final v = _raw(key);
    return v is bool ? v : (v is num ? v != 0 : null);
  }

  @override
  int? getInt(String key) {
    final v = _raw(key);
    return v is int ? v : (v is num ? v.toInt() : null);
  }

  @override
  double? getDouble(String key) {
    final v = _raw(key);
    return v is double ? v : (v is num ? v.toDouble() : null);
  }

  @override
  String? getString(String key) {
    final v = _raw(key);
    return v is String ? v : null;
  }

  @override
  List<String>? getStringList(String key) {
    final v = _raw(key);
    if (v is List) return v.map((e) => e.toString()).toList();
    return null;
  }
}

/// 加载侧读取抽象：core kv（KvPrefsReader）与本端 prefs（PrefsReader）
/// 同一接口，build() 的 getX 链对数据源无感。
abstract class SettingsPrefsReader {
  bool? getBool(String key);
  int? getInt(String key);
  double? getDouble(String key);
  String? getString(String key);
  List<String>? getStringList(String key);
}

/// 本端 SharedPreferences 适配（迁移期/回退路径）
class PrefsReader implements SettingsPrefsReader {
  PrefsReader(this._prefs);
  final SharedPreferences _prefs;

  @override
  bool? getBool(String key) => _prefs.getBool(key);
  @override
  int? getInt(String key) => _prefs.getInt(key);
  @override
  double? getDouble(String key) => _prefs.getDouble(key);
  @override
  String? getString(String key) => _prefs.getString(key);
  @override
  List<String>? getStringList(String key) => _prefs.getStringList(key);
}