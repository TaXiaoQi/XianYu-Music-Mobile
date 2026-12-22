import '../core/settings.dart';
import 'account_api.settings_sync.extras.dart';

final List<ExtraField> mobileExtrasCodecPart2 = <ExtraField>[
  ExtraField(
    'floatingLyricsFontScale',
    (s) => s.floatingLyricsFontScale,
    (s, v) => s.copyWith(floatingLyricsFontScale: iOf(v)),
  ),
  ExtraField(
    'floatingLyricsSecondaryScale',
    (s) => s.floatingLyricsSecondaryScale,
    (s, v) => s.copyWith(floatingLyricsSecondaryScale: iOf(v)),
  ),
  ExtraField(
    'floatingLyricsShowTranslation',
    (s) => s.floatingLyricsShowTranslation,
    (s, v) => s.copyWith(floatingLyricsShowTranslation: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsShowNextLine',
    (s) => s.floatingLyricsShowNextLine,
    (s, v) => s.copyWith(floatingLyricsShowNextLine: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsShowRomanization',
    (s) => s.floatingLyricsShowRomanization,
    (s, v) => s.copyWith(floatingLyricsShowRomanization: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsShowBackground',
    (s) => s.floatingLyricsShowBackground,
    (s, v) => s.copyWith(floatingLyricsShowBackground: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsHideWhenPaused',
    (s) => s.floatingLyricsHideWhenPaused,
    (s, v) => s.copyWith(floatingLyricsHideWhenPaused: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsHideInLandscape',
    (s) => s.floatingLyricsHideInLandscape,
    (s, v) => s.copyWith(floatingLyricsHideInLandscape: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsWidthPercent',
    (s) => s.floatingLyricsWidthPercent,
    (s, v) => s.copyWith(floatingLyricsWidthPercent: iOf(v)),
  ),
  ExtraField(
    'floatingLyricsUseLyricFont',
    (s) => s.floatingLyricsUseLyricFont,
    (s, v) => s.copyWith(floatingLyricsUseLyricFont: bOf(v)),
  ),
  ExtraField(
    'statusBarLyricsEnabled',
    (s) => s.statusBarLyricsEnabled,
    (s, v) => s.copyWith(statusBarLyricsEnabled: bOf(v)),
  ),
  // --- 蓝牙 / 播放行为 ---
  ExtraField(
    'bluetoothLyricsEnabled',
    (s) => s.bluetoothLyricsEnabled,
    (s, v) => s.copyWith(bluetoothLyricsEnabled: bOf(v)),
  ),
  ExtraField(
    'bluetoothLyricsAutoEnabled',
    (s) => s.bluetoothLyricsAutoEnabled,
    (s, v) => s.copyWith(bluetoothLyricsAutoEnabled: bOf(v)),
  ),
  ExtraField(
    'bluetoothAutoResumeEnabled',
    (s) => s.bluetoothAutoResumeEnabled,
    (s, v) => s.copyWith(bluetoothAutoResumeEnabled: bOf(v)),
  ),
  ExtraField(
    'autoPlayOnLaunch',
    (s) => s.autoPlayOnLaunch,
    (s, v) => s.copyWith(autoPlayOnLaunch: bOf(v)),
  ),
  ExtraField(
    'simultaneousPlaybackEnabled',
    (s) => s.simultaneousPlaybackEnabled,
    (s, v) => s.copyWith(simultaneousPlaybackEnabled: bOf(v)),
  ),
  // --- 播放引擎（除 audio 分节已含字段外） ---
  ExtraField(
    'usbExclusiveOutput',
    (s) => s.usbExclusiveOutput,
    (s, v) => s.copyWith(usbExclusiveOutput: bOf(v)),
  ),
  ExtraField(
    'dspEngineEnabled',
    (s) => s.dspEngineEnabled,
    (s, v) => s.copyWith(dspEngineEnabled: bOf(v)),
  ),
  ExtraField(
    'bitPerfectOutput',
    (s) => s.bitPerfectOutput,
    (s, v) => s.copyWith(bitPerfectOutput: bOf(v)),
  ),
  ExtraField(
    'dsdNativePassthrough',
    (s) => s.dsdNativePassthrough,
    (s, v) => s.copyWith(dsdNativePassthrough: bOf(v)),
  ),
  ExtraField(
    'honorHiResEnabled',
    (s) => s.honorHiResEnabled,
    (s, v) => s.copyWith(honorHiResEnabled: bOf(v)),
  ),
  ExtraField(
    'volumeBalanceEnabled',
    (s) => s.volumeBalanceEnabled,
    (s, v) => s.copyWith(volumeBalanceEnabled: bOf(v)),
  ),
  ExtraField(
    'volumeBalanceGainOffsetDb',
    (s) => s.volumeBalanceGainOffsetDb,
    (s, v) => s.copyWith(volumeBalanceGainOffsetDb: dOf(v)),
  ),
  ExtraField(
    'volumeBalancePreventClipping',
    (s) => s.volumeBalancePreventClipping,
    (s, v) => s.copyWith(volumeBalancePreventClipping: bOf(v)),
  ),
  // --- 在线播放 ---
  ExtraField(
    'onlineFailureBehavior',
    (s) => s.onlineFailureBehavior,
    (s, v) => s.copyWith(onlineFailureBehavior: sOf(v)),
  ),
  ExtraField(
    'onlineQualityFallbackBehavior',
    (s) => s.onlineQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineQualityFallbackBehavior: sOf(v)),
  ),
  ExtraField(
    'preferredOnlineSource',
    (s) => s.preferredOnlineSource,
    (s, v) => s.copyWith(preferredOnlineSource: sOf(v)),
  ),
  ExtraField(
    'showRealSourceName',
    (s) => s.showRealSourceName,
    (s, v) => s.copyWith(showRealSourceName: bOf(v)),
  ),
  // --- 下载 ---
  ExtraField(
    'downloadConcurrency',
    (s) => s.downloadConcurrency,
    (s, v) => s.copyWith(downloadConcurrency: iOf(v)),
  ),
  ExtraField(
    'overwriteExisting',
    (s) => s.overwriteExisting,
    (s, v) => s.copyWith(overwriteExisting: bOf(v)),
  ),
  ExtraField(
    'downloadFileNameStyle',
    (s) => s.downloadFileNameStyle,
    (s, v) => s.copyWith(downloadFileNameStyle: sOf(v)),
  ),
  ExtraField(
    'embedDownloadMetadata',
    (s) => s.embedDownloadMetadata,
    (s, v) => s.copyWith(embedDownloadMetadata: bOf(v)),
  ),
  ExtraField(
    'embedDownloadLyrics',
    (s) => s.embedDownloadLyrics,
    (s, v) => s.copyWith(embedDownloadLyrics: bOf(v)),
  ),
  ExtraField(
    'embedDownloadCover',
    (s) => s.embedDownloadCover,
    (s, v) => s.copyWith(embedDownloadCover: bOf(v)),
  ),
  ExtraField(
    'downloadBehavior',
    (s) => s.downloadBehavior,
    (s, v) => s.copyWith(downloadBehavior: sOf(v)),
  ),
  ExtraField(
    'downloadQualityFallbackBehavior',
    (s) => s.downloadQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadQualityFallbackBehavior: sOf(v)),
  ),
  ExtraField(
    'onlineDefaultMvQuality',
    (s) => s.onlineDefaultMvQuality,
    (s, v) => s.copyWith(onlineDefaultMvQuality: sOf(v)),
  ),
  ExtraField(
    'onlineMvQualityFallbackBehavior',
    (s) => s.onlineMvQualityFallbackBehavior,
    (s, v) => s.copyWith(onlineMvQualityFallbackBehavior: sOf(v)),
  ),
  ExtraField(
    'downloadMvQuality',
    (s) => s.downloadMvQuality,
    (s, v) => s.copyWith(downloadMvQuality: sOf(v)),
  ),
  ExtraField(
    'downloadMvQualityFallbackBehavior',
    (s) => s.downloadMvQualityFallbackBehavior,
    (s, v) => s.copyWith(downloadMvQualityFallbackBehavior: sOf(v)),
  ),
  ExtraField(
    'keepSourceFilename',
    (s) => s.keepSourceFilename,
    (s, v) => s.copyWith(keepSourceFilename: bOf(v)),
  ),
  ExtraField(
    'downloadLyricsFormat',
    (s) => s.downloadLyricsFormat,
    (s, v) => s.copyWith(downloadLyricsFormat: sOf(v)),
  ),
  ExtraField(
    'downloadLyricsStyle',
    (s) => s.downloadLyricsStyle,
    (s, v) => s.copyWith(downloadLyricsStyle: sOf(v)),
  ),
  // --- 缓存 / 分享 / 投放 ---
  ExtraField(
    'shareLinkValidityMinutes',
    (s) => s.shareLinkValidityMinutes,
    (s, v) => s.copyWith(shareLinkValidityMinutes: iOf(v)),
  ),
  ExtraField(
    'dlnaRendererEnabled',
    (s) => s.dlnaRendererEnabled,
    (s, v) => s.copyWith(dlnaRendererEnabled: bOf(v)),
  ),
  ExtraField(
    'dlnaRendererName',
    (s) => s.dlnaRendererName,
    (s, v) => s.copyWith(dlnaRendererName: sOf(v)),
  ),
  // --- 手表联动 ---
  ExtraField(
    'watchLinkageEnabled',
    (s) => s.watchLinkageEnabled,
    (s, v) => s.copyWith(watchLinkageEnabled: bOf(v)),
  ),
  ExtraField(
    'watchLinkTransferMode',
    (s) => s.watchLinkTransferMode,
    (s, v) => s.copyWith(watchLinkTransferMode: sOf(v)),
  ),
  ExtraField(
    'watchLinkAutoTransfer',
    (s) => s.watchLinkAutoTransfer,
    (s, v) => s.copyWith(watchLinkAutoTransfer: bOf(v)),
  ),
  ExtraField(
    'watchLinkAskDate',
    (s) => s.watchLinkAskDate,
    (s, v) => s.copyWith(watchLinkAskDate: sOf(v)),
  ),
];

final List<ExtraField> mobileExtrasCodecPart3 = <ExtraField>[
  ExtraField(
    'watchLinkCloudEnabled',
    (s) => s.watchLinkCloudEnabled,
    (s, v) => s.copyWith(watchLinkCloudEnabled: bOf(v)),
  ),
];
