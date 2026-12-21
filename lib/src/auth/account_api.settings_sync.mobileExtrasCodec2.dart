part of 'account_api.dart';

final List<_ExtraField> _mobileExtrasCodecPart2 = <_ExtraField>[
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
];

final List<_ExtraField> _mobileExtrasCodecPart3 = <_ExtraField>[
  _ExtraField(
    'watchLinkCloudEnabled',
    (s) => s.watchLinkCloudEnabled,
    (s, v) => s.copyWith(watchLinkCloudEnabled: _bOf(v)),
  ),
];
