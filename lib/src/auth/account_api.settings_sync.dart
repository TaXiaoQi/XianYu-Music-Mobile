part of 'account_api.dart';

// ==================== 设置同步三层模型 ====================
//
//   1) 公共层 settings_common.json：三端共有设置，canonical 键逐字段 LWW；
//   2) 平台层 settings_mobile.json：移动端特有设置（端内多设备同步）；
//   3) 设备本地：不同步。
//
// canonical 键定义见腕上端 settings_sync.dart 的 kCommonSettingKeys 注释；
// 移动端字段映射：onlineQuality ↔ AppSettings.onlineDefaultQuality，
// 其余键名与 AppSettings 字段一致。

const List<String> kCommonSettingKeys = [
  'volume',
  'playMode',
  'keepScreenOn',
  'onlineQuality',
  'libraryMinDurationSeconds',
  'libraryMinFileSizeMb',
  'showLyricsTranslation',
  'lyricFontSize',
  'lyricOffsetMs',
  'streamCacheSizeMB',
  'autoResumeAfterInterruption',
  'showRealQualitySizes',
];

/// Core 单点路由（settings_sync::section_ledger_layer）：公共 canonical 键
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
    volume: (pick('volume') as num?)?.toDouble() ?? local.volume,
    playMode: (pick('playMode') as num?)?.toInt() ?? local.playMode,
    keepScreenOn: (pick('keepScreenOn') as bool?) ?? local.keepScreenOn,
    onlineDefaultQuality:
        (pick('onlineQuality') as String?) ?? local.onlineDefaultQuality,
    libraryMinDurationSeconds:
        (pick('libraryMinDurationSeconds') as num?)?.toInt() ??
        local.libraryMinDurationSeconds,
    libraryMinFileSizeMb:
        (pick('libraryMinFileSizeMb') as num?)?.toDouble() ??
        local.libraryMinFileSizeMb,
    showLyricsTranslation:
        (pick('showLyricsTranslation') as bool?) ?? local.showLyricsTranslation,
    lyricFontSize:
        ((pick('lyricFontSize') as num?)?.toInt())?.clamp(0, 3) ??
        local.lyricFontSize,
    lyricOffsetMs:
        ((pick('lyricOffsetMs') as num?)?.toInt())?.clamp(-100, 100) ??
        local.lyricOffsetMs,
    streamCacheSizeMB:
        ((pick('streamCacheSizeMB') as num?)?.toInt())?.clamp(0, 2000) ??
        local.streamCacheSizeMB,
    autoResumeAfterInterruption:
        (pick('autoResumeAfterInterruption') as bool?) ??
        local.autoResumeAfterInterruption,
    showRealQualitySizes:
        (pick('showRealQualitySizes') as bool?) ?? local.showRealQualitySizes,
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

// ==================== mobileExtras 编解码 ====================
//
// 覆盖移动端 AppSettings 中除以下字段外的全部设置：
//   1) settingsToSyncMap 已有的扁平 15 字段 / audio 分节 / sharePlaybackFailureBehavior
//      （避免同一字段双份真值）；
//   2) 设备本地字段，恒以本端为准，刻意不同步：lastTab（会话状态）、
//      customBackground（本地资源）、downloadPath（设备目录）、
//      lyricFontName/lyricFontPath（本机文件）、usbExclusiveDeviceId（设备绑定）、
//      floatingLyricsX/Y（屏幕尺寸相关坐标）、appLockEnabled（本机生物识别）、
//      scanFormats（本机曲库）、watchLinkCloudKey（密钥不上云）、
//      watchLinkAskGranted（本机授权）。
// 枚举按 .name 编解码，解码失败回落本地值（copyWith 传 null 即保持原值）。

class _ExtraField {
  final String key;
  final Object? Function(AppSettings) get;
  final AppSettings Function(AppSettings base, Object? cloud) set;
  const _ExtraField(this.key, this.get, this.set);
}

bool? _bOf(Object? v) => v is bool ? v : null;
int? _iOf(Object? v) => v is num ? v.toInt() : null;
double? _dOf(Object? v) => v is num ? v.toDouble() : null;
String? _sOf(Object? v) => v is String ? v : null;
List<String>? _lOf(Object? v) =>
    v is List ? v.map((e) => e.toString()).toList() : null;

T _eOf<T extends Enum>(List<T> values, Object? v, T fallback) =>
    v is String ? (values.asNameMap()[v] ?? fallback) : fallback;

final List<_ExtraField> _mobileExtrasCodec = [
  // --- 通用 / 列表 ---
  _ExtraField(
    'enableScrollToTopButton',
    (s) => s.enableScrollToTopButton,
    (s, v) => s.copyWith(enableScrollToTopButton: _bOf(v)),
  ),
  _ExtraField(
    'showLyricsRomaji',
    (s) => s.showLyricsRomaji,
    (s, v) => s.copyWith(showLyricsRomaji: _bOf(v)),
  ),
  _ExtraField(
    'lyricBlur',
    (s) => s.lyricBlur,
    (s, v) => s.copyWith(lyricBlur: _bOf(v)),
  ),
  _ExtraField(
    'songClickAction',
    (s) => s.songClickAction,
    (s, v) => s.copyWith(songClickAction: _sOf(v)),
  ),
  _ExtraField(
    'enablePredictiveBack',
    (s) => s.enablePredictiveBack,
    (s, v) => s.copyWith(enablePredictiveBack: _bOf(v)),
  ),
  _ExtraField(
    'language',
    (s) => s.language.name,
    (s, v) =>
        s.copyWith(language: _eOf(AppLanguage.values, v, AppLanguage.system)),
  ),
  _ExtraField(
    'listSize',
    (s) => s.listSize.name,
    (s, v) => s.copyWith(listSize: _eOf(ListSize.values, v, ListSize.medium)),
  ),
  _ExtraField(
    'fontSize',
    (s) => s.fontSize.name,
    (s, v) =>
        s.copyWith(fontSize: _eOf(AppFontSize.values, v, AppFontSize.system)),
  ),
  _ExtraField(
    'uiScaleIndex',
    (s) => s.uiScaleIndex,
    (s, v) => s.copyWith(uiScaleIndex: _iOf(v)),
  ),
  _ExtraField(
    'uiScaleUnified',
    (s) => s.uiScaleUnified,
    (s, v) => s.copyWith(uiScaleUnified: _bOf(v)),
  ),
  _ExtraField(
    'uiScaleIndexLandscape',
    (s) => s.uiScaleIndexLandscape,
    (s, v) => s.copyWith(uiScaleIndexLandscape: _iOf(v)),
  ),
  _ExtraField(
    'hapticStrength',
    (s) => s.hapticStrength,
    (s, v) => s.copyWith(hapticStrength: _iOf(v)),
  ),
  _ExtraField(
    'performanceMode',
    (s) => s.performanceMode.name,
    (s, v) => s.copyWith(
      performanceMode: _eOf(PerformanceMode.values, v, PerformanceMode.auto),
    ),
  ),
  _ExtraField(
    'updateCheckMode',
    (s) => s.updateCheckMode,
    (s, v) => s.copyWith(updateCheckMode: _sOf(v)),
  ),
  // --- 外观 / 玻璃质感 ---
  _ExtraField(
    'liquidGlass',
    (s) => s.liquidGlass,
    (s, v) => s.copyWith(liquidGlass: _bOf(v)),
  ),
  _ExtraField(
    'playerLiquidGlass',
    (s) => s.playerLiquidGlass,
    (s, v) => s.copyWith(playerLiquidGlass: _bOf(v)),
  ),
  _ExtraField(
    'playerFlowingBackground',
    (s) => s.playerFlowingBackground,
    (s, v) => s.copyWith(playerFlowingBackground: _bOf(v)),
  ),
  _ExtraField(
    'frostedGlass',
    (s) => s.frostedGlass,
    (s, v) => s.copyWith(frostedGlass: _bOf(v)),
  ),
  _ExtraField(
    'frostedGlassLevel',
    (s) => s.frostedGlassLevel.name,
    (s, v) => s.copyWith(
      frostedGlassLevel: _eOf(
        FrostedGlassLevel.values,
        v,
        FrostedGlassLevel.medium,
      ),
    ),
  ),
  _ExtraField(
    'liquidGlassQuality',
    (s) => s.liquidGlassQuality.name,
    (s, v) => s.copyWith(
      liquidGlassQuality: _eOf(
        LiquidGlassQuality.values,
        v,
        LiquidGlassQuality.medium,
      ),
    ),
  ),
  _ExtraField(
    'playerStyle',
    (s) => s.playerStyle.name,
    (s, v) => s.copyWith(
      playerStyle: _eOf(PlayerStyle.values, v, PlayerStyle.traditional),
    ),
  ),
  _ExtraField(
    'immersiveCover',
    (s) => s.immersiveCover,
    (s, v) => s.copyWith(immersiveCover: _bOf(v)),
  ),
  // --- 导航 / 布局 ---
  _ExtraField(
    'floatingNavBar',
    (s) => s.floatingNavBar,
    (s, v) => s.copyWith(floatingNavBar: _bOf(v)),
  ),
  _ExtraField(
    'floatingSearchBar',
    (s) => s.floatingSearchBar,
    (s, v) => s.copyWith(floatingSearchBar: _bOf(v)),
  ),
  _ExtraField(
    'navShowPlugins',
    (s) => s.navShowPlugins,
    (s, v) => s.copyWith(navShowPlugins: _bOf(v)),
  ),
  _ExtraField(
    'navOrderPortrait',
    (s) => s.navOrderPortrait,
    (s, v) => s.copyWith(navOrderPortrait: _lOf(v)),
  ),
  _ExtraField(
    'navOrderLandscape',
    (s) => s.navOrderLandscape,
    (s, v) => s.copyWith(navOrderLandscape: _lOf(v)),
  ),
  _ExtraField(
    'navBarPosition',
    (s) => s.navBarPosition.name,
    (s, v) => s.copyWith(
      navBarPosition: _eOf(NavBarPosition.values, v, NavBarPosition.bottom),
    ),
  ),
  _ExtraField(
    'pageTransitionStyle',
    (s) => s.pageTransitionStyle.name,
    (s, v) => s.copyWith(
      pageTransitionStyle: _eOf(
        PageTransitionStyle.values,
        v,
        PageTransitionStyle.cover,
      ),
    ),
  ),
  _ExtraField(
    'landscapeTransitionEnabled',
    (s) => s.landscapeTransitionEnabled,
    (s, v) => s.copyWith(landscapeTransitionEnabled: _bOf(v)),
  ),
  _ExtraField(
    'sideBarExpandDirection',
    (s) => s.sideBarExpandDirection.name,
    (s, v) => s.copyWith(
      sideBarExpandDirection: _eOf(
        SideBarExpandDirection.values,
        v,
        SideBarExpandDirection.down,
      ),
    ),
  ),
  _ExtraField(
    'landscapeAutoHideChrome',
    (s) => s.landscapeAutoHideChrome,
    (s, v) => s.copyWith(landscapeAutoHideChrome: _bOf(v)),
  ),
  _ExtraField(
    'landscapeTapToHideChrome',
    (s) => s.landscapeTapToHideChrome,
    (s, v) => s.copyWith(landscapeTapToHideChrome: _bOf(v)),
  ),
  _ExtraField(
    'landscapeBarSize',
    (s) => s.landscapeBarSize,
    (s, v) => s.copyWith(landscapeBarSize: _iOf(v)),
  ),
  _ExtraField(
    'miniBarLockPortrait',
    (s) => s.miniBarLockPortrait,
    (s, v) => s.copyWith(miniBarLockPortrait: _bOf(v)),
  ),
  _ExtraField(
    'miniBarLockLandscape',
    (s) => s.miniBarLockLandscape,
    (s, v) => s.copyWith(miniBarLockLandscape: _bOf(v)),
  ),
  // --- 歌词 ---
  _ExtraField(
    'lyricAlignment',
    (s) => s.lyricAlignment,
    (s, v) => s.copyWith(lyricAlignment: _sOf(v)),
  ),
  // --- 桌面歌词 ---
  _ExtraField(
    'floatingLyricsEnabled',
    (s) => s.floatingLyricsEnabled,
    (s, v) => s.copyWith(floatingLyricsEnabled: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsLocked',
    (s) => s.floatingLyricsLocked,
    (s, v) => s.copyWith(floatingLyricsLocked: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsTextColor',
    (s) => s.floatingLyricsTextColor,
    (s, v) => s.copyWith(floatingLyricsTextColor: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsUnplayedColor',
    (s) => s.floatingLyricsUnplayedColor,
    (s, v) => s.copyWith(floatingLyricsUnplayedColor: _iOf(v)),
  ),
  _ExtraField(
    'lyricsPlayedColor',
    (s) => s.lyricsPlayedColor,
    (s, v) => s.copyWith(lyricsPlayedColor: _iOf(v)),
  ),
  _ExtraField(
    'lyricsUnplayedColor',
    (s) => s.lyricsUnplayedColor,
    (s, v) => s.copyWith(lyricsUnplayedColor: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsOpacity',
    (s) => s.floatingLyricsOpacity,
    (s, v) => s.copyWith(floatingLyricsOpacity: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsFontScale',
    (s) => s.floatingLyricsFontScale,
    (s, v) => s.copyWith(floatingLyricsFontScale: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsSecondaryScale',
    (s) => s.floatingLyricsSecondaryScale,
    (s, v) => s.copyWith(floatingLyricsSecondaryScale: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowTranslation',
    (s) => s.floatingLyricsShowTranslation,
    (s, v) => s.copyWith(floatingLyricsShowTranslation: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowNextLine',
    (s) => s.floatingLyricsShowNextLine,
    (s, v) => s.copyWith(floatingLyricsShowNextLine: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowRomanization',
    (s) => s.floatingLyricsShowRomanization,
    (s, v) => s.copyWith(floatingLyricsShowRomanization: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsShowBackground',
    (s) => s.floatingLyricsShowBackground,
    (s, v) => s.copyWith(floatingLyricsShowBackground: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsHideWhenPaused',
    (s) => s.floatingLyricsHideWhenPaused,
    (s, v) => s.copyWith(floatingLyricsHideWhenPaused: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsHideInLandscape',
    (s) => s.floatingLyricsHideInLandscape,
    (s, v) => s.copyWith(floatingLyricsHideInLandscape: _bOf(v)),
  ),
  _ExtraField(
    'floatingLyricsWidthPercent',
    (s) => s.floatingLyricsWidthPercent,
    (s, v) => s.copyWith(floatingLyricsWidthPercent: _iOf(v)),
  ),
  _ExtraField(
    'floatingLyricsUseLyricFont',
    (s) => s.floatingLyricsUseLyricFont,
    (s, v) => s.copyWith(floatingLyricsUseLyricFont: _bOf(v)),
  ),
  _ExtraField(
    'statusBarLyricsEnabled',
    (s) => s.statusBarLyricsEnabled,
    (s, v) => s.copyWith(statusBarLyricsEnabled: _bOf(v)),
  ),
  // --- 蓝牙 / 播放行为 ---
  _ExtraField(
    'bluetoothLyricsEnabled',
    (s) => s.bluetoothLyricsEnabled,
    (s, v) => s.copyWith(bluetoothLyricsEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bluetoothLyricsAutoEnabled',
    (s) => s.bluetoothLyricsAutoEnabled,
    (s, v) => s.copyWith(bluetoothLyricsAutoEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bluetoothAutoResumeEnabled',
    (s) => s.bluetoothAutoResumeEnabled,
    (s, v) => s.copyWith(bluetoothAutoResumeEnabled: _bOf(v)),
  ),
  _ExtraField(
    'autoPlayOnLaunch',
    (s) => s.autoPlayOnLaunch,
    (s, v) => s.copyWith(autoPlayOnLaunch: _bOf(v)),
  ),
  _ExtraField(
    'simultaneousPlaybackEnabled',
    (s) => s.simultaneousPlaybackEnabled,
    (s, v) => s.copyWith(simultaneousPlaybackEnabled: _bOf(v)),
  ),
  // --- 播放引擎（除 audio 分节已含字段外） ---
  _ExtraField(
    'usbExclusiveOutput',
    (s) => s.usbExclusiveOutput,
    (s, v) => s.copyWith(usbExclusiveOutput: _bOf(v)),
  ),
  _ExtraField(
    'dspEngineEnabled',
    (s) => s.dspEngineEnabled,
    (s, v) => s.copyWith(dspEngineEnabled: _bOf(v)),
  ),
  _ExtraField(
    'bitPerfectOutput',
    (s) => s.bitPerfectOutput,
    (s, v) => s.copyWith(bitPerfectOutput: _bOf(v)),
  ),
  _ExtraField(
    'dsdNativePassthrough',
    (s) => s.dsdNativePassthrough,
    (s, v) => s.copyWith(dsdNativePassthrough: _bOf(v)),
  ),
  _ExtraField(
    'honorHiResEnabled',
    (s) => s.honorHiResEnabled,
    (s, v) => s.copyWith(honorHiResEnabled: _bOf(v)),
  ),
  _ExtraField(
    'volumeBalanceEnabled',
    (s) => s.volumeBalanceEnabled,
    (s, v) => s.copyWith(volumeBalanceEnabled: _bOf(v)),
  ),
  _ExtraField(
    'volumeBalanceGainOffsetDb',
    (s) => s.volumeBalanceGainOffsetDb,
    (s, v) => s.copyWith(volumeBalanceGainOffsetDb: _dOf(v)),
  ),
  _ExtraField(
    'volumeBalancePreventClipping',
    (s) => s.volumeBalancePreventClipping,
    (s, v) => s.copyWith(volumeBalancePreventClipping: _bOf(v)),
  ),
  // --- 在线播放 ---
  _ExtraField(
    'onlineFailureBehavior',
    (s) => s.onlineFailureBehavior,
    (s, v) => s.copyWith(onlineFailureBehavior: _sOf(v)),
  ),
  _ExtraField(
    'onlineQualityFallbackBehavior',
    (s) => s.onlineQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'preferredOnlineSource',
    (s) => s.preferredOnlineSource,
    (s, v) => s.copyWith(preferredOnlineSource: _sOf(v)),
  ),
  _ExtraField(
    'showRealSourceName',
    (s) => s.showRealSourceName,
    (s, v) => s.copyWith(showRealSourceName: _bOf(v)),
  ),
  // --- 下载 ---
  _ExtraField(
    'downloadConcurrency',
    (s) => s.downloadConcurrency,
    (s, v) => s.copyWith(downloadConcurrency: _iOf(v)),
  ),
  _ExtraField(
    'overwriteExisting',
    (s) => s.overwriteExisting,
    (s, v) => s.copyWith(overwriteExisting: _bOf(v)),
  ),
  _ExtraField(
    'downloadFileNameStyle',
    (s) => s.downloadFileNameStyle,
    (s, v) => s.copyWith(downloadFileNameStyle: _sOf(v)),
  ),
  _ExtraField(
    'embedDownloadMetadata',
    (s) => s.embedDownloadMetadata,
    (s, v) => s.copyWith(embedDownloadMetadata: _bOf(v)),
  ),
  _ExtraField(
    'embedDownloadLyrics',
    (s) => s.embedDownloadLyrics,
    (s, v) => s.copyWith(embedDownloadLyrics: _bOf(v)),
  ),
  _ExtraField(
    'embedDownloadCover',
    (s) => s.embedDownloadCover,
    (s, v) => s.copyWith(embedDownloadCover: _bOf(v)),
  ),
  _ExtraField(
    'downloadBehavior',
    (s) => s.downloadBehavior,
    (s, v) => s.copyWith(downloadBehavior: _sOf(v)),
  ),
  _ExtraField(
    'downloadQualityFallbackBehavior',
    (s) => s.downloadQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'onlineDefaultMvQuality',
    (s) => s.onlineDefaultMvQuality,
    (s, v) => s.copyWith(onlineDefaultMvQuality: _sOf(v)),
  ),
  _ExtraField(
    'onlineMvQualityFallbackBehavior',
    (s) => s.onlineMvQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineMvQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'downloadMvQuality',
    (s) => s.downloadMvQuality,
    (s, v) => s.copyWith(downloadMvQuality: _sOf(v)),
  ),
  _ExtraField(
    'downloadMvQualityFallbackBehavior',
    (s) => s.downloadMvQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadMvQualityFallbackBehavior: _sOf(v)),
  ),
  _ExtraField(
    'keepSourceFilename',
    (s) => s.keepSourceFilename,
    (s, v) => s.copyWith(keepSourceFilename: _bOf(v)),
  ),
  _ExtraField(
    'downloadLyricsFormat',
    (s) => s.downloadLyricsFormat,
    (s, v) => s.copyWith(downloadLyricsFormat: _sOf(v)),
  ),
  _ExtraField(
    'downloadLyricsStyle',
    (s) => s.downloadLyricsStyle,
    (s, v) => s.copyWith(downloadLyricsStyle: _sOf(v)),
  ),
  // --- 缓存 / 分享 / 投放 ---
  _ExtraField(
    'shareLinkValidityMinutes',
    (s) => s.shareLinkValidityMinutes,
    (s, v) => s.copyWith(shareLinkValidityMinutes: _iOf(v)),
  ),
  _ExtraField(
    'dlnaRendererEnabled',
    (s) => s.dlnaRendererEnabled,
    (s, v) => s.copyWith(dlnaRendererEnabled: _bOf(v)),
  ),
  _ExtraField(
    'dlnaRendererName',
    (s) => s.dlnaRendererName,
    (s, v) => s.copyWith(dlnaRendererName: _sOf(v)),
  ),
  // --- 手表联动 ---
  _ExtraField(
    'watchLinkageEnabled',
    (s) => s.watchLinkageEnabled,
    (s, v) => s.copyWith(watchLinkageEnabled: _bOf(v)),
  ),
  _ExtraField(
    'watchLinkTransferMode',
    (s) => s.watchLinkTransferMode,
    (s, v) => s.copyWith(watchLinkTransferMode: _sOf(v)),
  ),
  _ExtraField(
    'watchLinkAutoTransfer',
    (s) => s.watchLinkAutoTransfer,
    (s, v) => s.copyWith(watchLinkAutoTransfer: _bOf(v)),
  ),
  _ExtraField(
    'watchLinkAskDate',
    (s) => s.watchLinkAskDate,
    (s, v) => s.copyWith(watchLinkAskDate: _sOf(v)),
  ),
  _ExtraField(
    'watchLinkCloudEnabled',
    (s) => s.watchLinkCloudEnabled,
    (s, v) => s.copyWith(watchLinkCloudEnabled: _bOf(v)),
  ),
];

/// mobileExtras 分节载荷（枚举按 .name 序列化）
Map<String, dynamic> mobileExtrasToSyncMap(AppSettings s) => {
  for (final f in _mobileExtrasCodec) f.key: f.get(s),
};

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
    'crossfadeSeconds':
        (pick('crossfadeSeconds', 'audio.crossfadeSeconds') as num?)?.toInt(),
    'skipSilenceEnabled': boolOf(
      pick('skipSilenceEnabled', 'audio.skipSilenceEnabled'),
    ),
    'skipSilenceThresholdDb':
        (pick('skipSilenceThresholdDb', 'audio.skipSilenceThresholdDb') as num?)
            ?.toDouble(),
    'skipSilenceKeepMs':
        (pick('skipSilenceKeepMs', 'audio.skipSilenceKeepMs') as num?)?.toInt(),
    'sharePlaybackFailureBehavior': strOf(pick('sharePlaybackFailureBehavior')),
    'mobileExtras': cloud['mobileExtras'] is Map
        ? (cloud['mobileExtras'] as Map).cast<String, dynamic>()
        : null,
  };
}

AppSettings applySyncedSettings(AppSettings local, Map<String, dynamic> cloud) {
  final m = normalizeCloudSettingsMap(cloud);
  // mobileExtras 分节先按编解码表逐字段落地（缺失/非法字段保持本地值），
  // 再由下方 copyWith 链覆盖扁平字段。
  var base = local;
  final extras = m['mobileExtras'] as Map<String, dynamic>?;
  if (extras != null) {
    for (final f in _mobileExtrasCodec) {
      if (!extras.containsKey(f.key)) continue;
      base = f.set(base, extras[f.key]);
    }
  }
  final themeIdx = m['themeMode'] as int?;
  final maxIdx = ThemeModePreference.values.length - 1;
  return base.copyWith(
    lyricsKeepScreenOn:
        (m['lyricsKeepScreenOn'] as bool?) ?? base.lyricsKeepScreenOn,
    themeMode: themeIdx == null
        ? base.themeMode
        : ThemeModePreference.values[themeIdx.clamp(0, maxIdx)],
    accentColor: (m['accentColor'] as int?) ?? base.accentColor,
    showQualityBadges:
        (m['showQualityBadges'] as bool?) ?? base.showQualityBadges,
    enableWordEffect: (m['enableWordEffect'] as bool?) ?? base.enableWordEffect,
    downloadQuality: (m['downloadQuality'] as String?) ?? base.downloadQuality,
    downloadLyrics: (m['downloadLyrics'] as bool?) ?? base.downloadLyrics,
    organizeRule: (m['organizeRule'] as String?) ?? base.organizeRule,
    crossfadeEnabled: (m['crossfadeEnabled'] as bool?) ?? base.crossfadeEnabled,
    crossfadeSeconds: (m['crossfadeSeconds'] as int?) ?? base.crossfadeSeconds,
    skipSilenceEnabled:
        (m['skipSilenceEnabled'] as bool?) ?? base.skipSilenceEnabled,
    skipSilenceThresholdDb:
        (m['skipSilenceThresholdDb'] as double?) ?? base.skipSilenceThresholdDb,
    skipSilenceKeepMs:
        (m['skipSilenceKeepMs'] as int?) ?? base.skipSilenceKeepMs,
    sharePlaybackFailureBehavior:
        (m['sharePlaybackFailureBehavior'] as String?) ??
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

// ==================== 设置分节时间戳账本（对齐桌面端 sectionChangeTracker） ====================
//
// 设置分节 LWW 账本（对齐桌面端 sectionChangeTracker），三层模型：
//   - 公共层 settings_common.json：kCommonSettingKeys 逐字段 LWW（账本
//     xianyu_common_ts_v1，键为 canonical 字段名）；
//   - 平台层 settings_mobile.json：移动端特有分节（扁平字段 + audio +
//     mobileExtras，账本 xianyu_settings_section_ts_v1）；
//   - 设备本地字段不参与同步。
//
// 设置按分节做 LWW（新者优先）：本端 patch 过的
// 分节记为「本地较新」，上传时账本以 __sectionTs__ 随载荷带到云端；下载时逐分节
// 对比时间戳，云端较新的分节才落地本地，避免旧端全量上传反向覆盖他端新改的设置。
// 云端下载合并与整机恢复走 SettingsStore.save（不经 [markSettingsSectionsChanged]），
// 不会把云端值误标成本地变更。

const String _settingsSectionTsKey = 'xianyu_settings_section_ts_v1';
const String _commonSectionTsKey = 'xianyu_common_ts_v1';

/// 云端快照里的分节时间戳账本（宽松清洗，非法条目丢弃）
Map<String, int>? sanitizeSectionTs(Object? candidate) {
  if (candidate is! Map) return null;
  final table = <String, int>{};
  candidate.forEach((key, value) {
    if (key is String && key.isNotEmpty && value is num && value > 0) {
      table[key] = value.toInt();
    }
  });
  return table.isEmpty ? null : table;
}

Future<Map<String, int>> readSettingsSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_settingsSectionTsKey);
  // 必须返回可变 map：writeSettingsSectionTs / markSettingsSectionsChanged
  // 会原地写入，const {} 会让首次写账本抛
  // "Unsupported operation: Cannot modify unmodifiable map"（移动端设置
  // 上传因此永久失败，用户反馈 bin283543：PC 上传设置后移动端卡上传）
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

/// 分节打点防抖：每次设置变更都会打点（SettingsStore.update），高频变更
/// （拖滑条/批量恢复）下逐次「读表-改-写表」×2 造成大量 prefs IO 且并发
/// 调用存在读改写竞态。改为 pending 集合合并 + 250ms 尾随落账；同步流程
/// 读账本前须先 [flushPendingSectionMarks]。
final Map<String, int> _pendingCommonSectionMarks = {};
final Map<String, int> _pendingPlatformSectionMarks = {};
Timer? _sectionMarkFlushTimer;

/// 记录分节本地变更（同一批 keys 共用同一时间戳）；keys 为空时不动账本。
/// 公共字段（canonical 键）路由到公共层账本，其余写平台层账本。
/// 实际落账由 [flushPendingSectionMarks] 合并执行（250ms 尾随防抖）。
void markSettingsSectionsChanged(Iterable<String> keys, {int? at}) {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  var scheduled = false;
  for (final k in keys) {
    if (k.isEmpty) continue;
    if (isCommonSettingKey(k)) {
      _pendingCommonSectionMarks[k] = ts;
    } else {
      _pendingPlatformSectionMarks[k] = ts;
    }
    scheduled = true;
  }
  if (!scheduled) return;
  _sectionMarkFlushTimer ??= Timer(const Duration(milliseconds: 250), () {
    unawaited(flushPendingSectionMarks());
  });
}

/// 把 pending 打点合并落账（同步流程读账本前调用；返回完成即账本最新）。
Future<void> flushPendingSectionMarks() async {
  _sectionMarkFlushTimer?.cancel();
  _sectionMarkFlushTimer = null;
  if (_pendingCommonSectionMarks.isEmpty &&
      _pendingPlatformSectionMarks.isEmpty) {
    return;
  }
  final common = Map<String, int>.from(_pendingCommonSectionMarks);
  final platform = Map<String, int>.from(_pendingPlatformSectionMarks);
  _pendingCommonSectionMarks.clear();
  _pendingPlatformSectionMarks.clear();
  if (common.isNotEmpty) {
    final commonTable = Map<String, int>.from(await readCommonSectionTs());
    commonTable.addAll(common);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_commonSectionTsKey, jsonEncode(commonTable));
  }
  if (platform.isEmpty) return;
  final table = Map<String, int>.from(await readSettingsSectionTs());
  table.addAll(platform);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(table));
}

/// 公共层账本（canonical 字段 → 最近一次本端变更/采纳时刻）
Future<Map<String, int>> readCommonSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_commonSectionTsKey);
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

Future<void> writeCommonSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readCommonSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_commonSectionTsKey, jsonEncode(merged));
}

/// 按映射写入分节时间戳（合并语义，用于同步后对齐账本）；非法值忽略
Future<void> writeSettingsSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readSettingsSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(merged));
}

/// 全分节时间戳（本端时刻），用于「保留本地」整体上传前对齐账本
Future<Map<String, int>> buildFullSettingsSectionTs(
  AppSettings settings, {
  int? at,
}) async {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  return {for (final key in settingsToSyncMap(settings).keys) key: ts};
}

/// 对比两次设置快照，返回实际变更的同步分节（供本地变更打点）。
/// 嵌套 map 分节（audio）按内容深比较，避免 Dart map 引用相等导致误打点。
List<String> changedSyncableSettingKeys(AppSettings prev, AppSettings next) {
  final a = settingsToSyncMap(prev);
  final b = settingsToSyncMap(next);
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  return [
    for (final entry in a.entries)
      if (!sameValue(b[entry.key], entry.value)) entry.key,
  ];
}
