import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lyrics/lyric_font.dart';
import '../rust/api.dart' as frb;
import 'application_logger.dart';
// 与 account_api 存在库级循环引用（account_api 使用 AppSettings），
// Dart 支持该形态；仅用其顶层函数做设置分节变更打点
import '../auth/account_api.dart'
    show
        changedCommonSettingKeys,
        changedSyncableSettingKeys,
        markSettingsSectionsChanged;
part 'settings.methods.dart';
part 'settings.backend.dart';

part 'settings.types.dart';
part 'settings.ext1.dart';

class AppSettings {
  const AppSettings({
    this.volume = 1.0,
    this.playMode = 0,
    this.lastTab = 0,
    this.keepScreenOn = true,
    this.lyricsKeepScreenOn = true,
    this.themeMode = ThemeModePreference.system,
    this.accentColor = 0xFFEC4141,
    this.customBackground = CustomBackground.none,
    this.showQualityBadges = true,
    this.enableScrollToTopButton = true,
    this.onlineDefaultQuality = '320k',
    this.libraryMinDurationSeconds = 0,
    this.libraryMinFileSizeMb = 0,
    this.showLyricsTranslation = true,
    this.enableWordEffect = true,
    this.downloadPath = '',
    this.downloadQuality = '320k',
    this.downloadLyrics = false,
    this.downloadConcurrency = 3,
    this.overwriteExisting = false,
    this.downloadFileNameStyle = 'artist-title',
    this.embedDownloadMetadata = true,
    this.embedDownloadLyrics = true,
    this.embedDownloadCover = true,
    this.downloadBehavior = 'default',
    this.downloadQualityFallbackBehavior = 'lower',
    this.onlineDefaultMvQuality = '720p',
    this.onlineMvQualityFallbackBehavior = 'lower',
    this.downloadMvQuality = '720p',
    this.downloadMvQualityFallbackBehavior = 'lower',
    this.keepSourceFilename = false,
    this.downloadLyricsFormat = 'lrc',
    this.downloadLyricsStyle = 'word-by-word',
    this.organizeRule = '{Artist}/{Album}/{Title}',
    this.lyricFontSize = 1,
    this.lyricOffsetMs = 0,
    this.showLyricsRomaji = false,
    this.lyricBlur = true,
    this.lyricAlignment = 'center',
    this.lyricFontName = '',
    this.lyricFontPath = '',
    this.liquidGlass = false,
    this.playerLiquidGlass = false,
    this.playerFlowingBackground = true,
    this.frostedGlass = false,
    this.frostedGlassLevel = FrostedGlassLevel.medium,
    this.liquidGlassQuality = LiquidGlassQuality.medium,
    this.performanceMode = PerformanceMode.auto,
    this.hapticStrength = 1,
    this.updateCheckMode = 'startup',
    this.streamCacheSizeMB = 500,
    this.scanFormats = kSupportedScanFormats,
    this.floatingNavBar = false,
    this.floatingSearchBar = false,
    this.navShowPlugins = false,
    this.navOrderPortrait = kDefaultNavOrder,
    this.navOrderLandscape = kDefaultNavOrderLandscape,
    this.navBarPosition = NavBarPosition.bottom,
    this.pageTransitionStyle = PageTransitionStyle.cover,
    this.landscapeTransitionEnabled = true,
    this.sideBarExpandDirection = SideBarExpandDirection.down,
    this.usbExclusiveOutput = false,
    this.dspEngineEnabled = true,
    this.bitPerfectOutput = false,
    this.dsdNativePassthrough = false,
    this.honorHiResEnabled = false,
    this.skipSilenceEnabled = false,
    this.skipSilenceThresholdDb = -45.0,
    this.skipSilenceKeepMs = 500,
    this.gaplessEnabled = true,
    this.crossfadeEnabled = false,
    this.crossfadeSeconds = 5,
    this.volumeBalanceEnabled = false,
    this.volumeBalanceGainOffsetDb = 0,
    this.volumeBalancePreventClipping = true,
    this.autoResumeAfterInterruption = true,
    this.showRealQualitySizes = false,
    this.onlineFailureBehavior = 'stop',
    this.onlineQualityFallbackBehavior = 'lower',
    this.preferredOnlineSource = '',
    this.usbExclusiveDeviceId = -1,
    this.songClickAction = 'single',
    this.enablePredictiveBack = false,
    this.language = AppLanguage.system,
    this.listSize = ListSize.medium,
    this.fontSize = AppFontSize.system,
    this.uiScaleIndex = 1,
    this.uiScaleUnified = true,
    this.uiScaleIndexLandscape = 1,
    this.shareLinkValidityMinutes = 120,
    this.sharePlaybackFailureBehavior = 'pause',
    this.playerStyle = PlayerStyle.traditional,
    this.immersiveCover = false,
    this.landscapeAutoHideChrome = true,
    this.landscapeTapToHideChrome = true,
    this.floatingLyricsEnabled = false,
    this.floatingLyricsLocked = false,
    this.floatingLyricsTextColor = 0xFFFFFFFF,
    // 0 = 跟随主色（未播放部分按主色降低透明度渲染，即历史行为）
    this.floatingLyricsUnplayedColor = 0,
    // 播放页歌词自定义颜色；0 = 默认（白系）
    this.lyricsPlayedColor = 0,
    this.lyricsUnplayedColor = 0,
    this.floatingLyricsOpacity = 100,
    this.floatingLyricsFontScale = 100,
    this.floatingLyricsSecondaryScale = 88,
    this.floatingLyricsShowTranslation = true,
    this.floatingLyricsShowNextLine = false,
    this.floatingLyricsShowRomanization = false,
    this.floatingLyricsShowBackground = true,
    this.floatingLyricsHideWhenPaused = false,
    this.floatingLyricsHideInLandscape = false,
    this.landscapeBarSize = 1,
    this.miniBarLockPortrait = false,
    this.miniBarLockLandscape = false,
    this.floatingLyricsWidthPercent = 92,
    this.floatingLyricsUseLyricFont = false,
    this.statusBarLyricsEnabled = false,
    this.bluetoothLyricsEnabled = false,
    this.bluetoothLyricsAutoEnabled = false,
    this.bluetoothAutoResumeEnabled = false,
    this.autoPlayOnLaunch = false,
    this.appLockEnabled = false,
    this.simultaneousPlaybackEnabled = false,
    this.floatingLyricsX = 0,
    this.floatingLyricsY = 96,
    this.watchLinkageEnabled = true,
    this.watchLinkTransferMode = 'ask',

    this.watchLinkAutoTransfer = false,
    this.watchLinkAskDate = '',
    this.watchLinkAskGranted = false,
    this.watchLinkCloudEnabled = true,
    this.watchLinkCloudKey = '',
    this.dlnaRendererEnabled = false,
    this.dlnaRendererName = '',
    this.showRealSourceName = false,
    this.removeFileOnDelete = false,
  });

  final double volume;

  final int playMode;

  final int lastTab;

  final bool keepScreenOn;

  /// 歌词界面常亮：歌词页（歌词模式）显示期间保持屏幕常亮，默认开。
  /// 仅影响歌词页，普通播放页/封面页不强制（wakelock_plus，
  /// ohos 无实现按 PlatformCaps 跳过）。
  final bool lyricsKeepScreenOn;

  final ThemeModePreference themeMode;

  final int accentColor;

  final CustomBackground customBackground;

  final bool showQualityBadges;

  final bool enableScrollToTopButton;

  final String onlineDefaultQuality;

  final int libraryMinDurationSeconds;

  /// 曲库最小文件大小（MB），0 表示不按体积过滤。
  final double libraryMinFileSizeMb;

  final bool showLyricsTranslation;

  final bool showLyricsRomaji;

  /// 非当前行歌词模糊（桌面端同款，默认开）
  final bool lyricBlur;

  final String lyricFontName;

  final String lyricFontPath;

  final bool enableWordEffect;

  final String downloadPath;

  final String downloadQuality;

  final bool downloadLyrics;

  final int downloadConcurrency;

  final bool overwriteExisting;

  final String downloadFileNameStyle;

  final bool embedDownloadMetadata;

  final bool embedDownloadLyrics;

  final bool embedDownloadCover;

  final String downloadBehavior;

  final String downloadQualityFallbackBehavior;

  final String onlineDefaultMvQuality;

  final String onlineMvQualityFallbackBehavior;

  final String downloadMvQuality;

  final String downloadMvQualityFallbackBehavior;

  final bool keepSourceFilename;

  final String downloadLyricsFormat;

  final String downloadLyricsStyle;

  final String organizeRule;

  final int lyricFontSize;

  final int lyricOffsetMs;

  final String lyricAlignment;

  final bool liquidGlass;

  final bool playerLiquidGlass;

  final bool playerFlowingBackground;

  final bool frostedGlass;

  final FrostedGlassLevel frostedGlassLevel;

  final LiquidGlassQuality liquidGlassQuality;

  final PerformanceMode performanceMode;

  final int hapticStrength;

  final String updateCheckMode;

  final int streamCacheSizeMB;

  final List<String> scanFormats;

  final bool floatingNavBar;

  final bool floatingSearchBar;

  /// 插件页签是否出现在底栏/侧边导航（默认关，导航栏管理页里开启）
  final bool navShowPlugins;

  /// 竖屏导航（底栏/悬浮导航/竖屏侧栏）页签 id 顺序：home/mine/plugin
  final List<String> navOrderPortrait;

  /// 横屏导航（横屏 rail）页签 id 顺序
  final List<String> navOrderLandscape;

  final NavBarPosition navBarPosition;

  final PageTransitionStyle pageTransitionStyle;

  final bool landscapeTransitionEnabled;

  final SideBarExpandDirection sideBarExpandDirection;

  final bool usbExclusiveOutput;

  /// 音效引擎总开关（Rust DSP 管线）：false 时播放走系统播放器（ExoPlayer），
  /// 响度归一/EQ/音效/变速变调/混响全部旁通。默认开。
  final bool dspEngineEnabled;

  final bool bitPerfectOutput;

  final bool dsdNativePassthrough;

  /// 荣耀高清音频播放（AudioKit，96~192kHz 无损）：仅荣耀设备生效，
  /// 非荣耀设备该设置项不展示（见 honorHiResProvider.available）。
  final bool honorHiResEnabled;

  /// 跳过静音：静音段只保留 [skipSilenceKeepMs]，多出来的丢掉。
  final bool skipSilenceEnabled;

  /// 静音判定阈值（dBFS，负值）。
  final double skipSilenceThresholdDb;

  /// 静音段保留时长（毫秒）。
  final int skipSilenceKeepMs;

  /// 无缝播放：本地曲目之间不留缝（采样率/声道不一致时自动退回普通切歌）。
  final bool gaplessEnabled;

  /// 曲间交叉淡入淡出：本地曲目之间按等功率曲线交叠换曲。
  final bool crossfadeEnabled;

  /// 交叉时长（秒，1–12）。
  final int crossfadeSeconds;

  final bool volumeBalanceEnabled;

  final double volumeBalanceGainOffsetDb;

  final bool volumeBalancePreventClipping;

  final bool autoResumeAfterInterruption;

  /// 音质菜单真实体积探测+全档位预解析开关（默认关：仅按需解析，
  /// 避免每首歌对音源多发 5~8 次请求）
  final bool showRealQualitySizes;

  final String onlineFailureBehavior;

  final String onlineQualityFallbackBehavior;

  /// 首选换源音源（落雪平台键：kw/wy/kg/tx/mg/qs；空 = 自动按默认顺序）
  final String preferredOnlineSource;

  final int usbExclusiveDeviceId;

  final String songClickAction;

  final bool enablePredictiveBack;

  final AppLanguage language;

  final ListSize listSize;

  final AppFontSize fontSize;

  /// 整套 UI 缩放档位索引（-1 跟随系统 / 0 小 / 1 标准 / 2 大 / 3 特大）
  final int uiScaleIndex;

  /// 横竖屏统一调整：开启时横竖屏共用 uiScaleIndex，关闭后横屏走 uiScaleIndexLandscape
  final bool uiScaleUnified;

  /// 拆分模式下的横屏样式大小档位（语义同 uiScaleIndex）
  final int uiScaleIndexLandscape;

  final int shareLinkValidityMinutes;

  final String sharePlaybackFailureBehavior;

  final PlayerStyle playerStyle;

  final bool immersiveCover;

  final bool landscapeAutoHideChrome;

  final bool landscapeTapToHideChrome;

  final bool floatingLyricsEnabled;

  final bool floatingLyricsLocked;

  final int floatingLyricsTextColor;

  /// 桌面歌词未播放文字颜色；0 表示跟随主色（按主色降透明度渲染）
  final int floatingLyricsUnplayedColor;

  /// 播放页主歌词已播放颜色；0 表示默认白
  final int lyricsPlayedColor;

  /// 播放页主歌词未播放颜色；0 表示默认白（历史行为：按透明度衰减）
  final int lyricsUnplayedColor;

  final int floatingLyricsOpacity;

  final int floatingLyricsFontScale;

  final int floatingLyricsSecondaryScale;

  final bool floatingLyricsShowTranslation;

  final bool floatingLyricsShowNextLine;

  final bool floatingLyricsShowRomanization;

  final bool floatingLyricsShowBackground;

  final bool floatingLyricsHideWhenPaused;

  final bool floatingLyricsHideInLandscape;

  /// 横屏迷你播放条尺寸档位：0 小 / 1 标准 / 2 大 / 3 更大（竖屏恒为标准）
  final int landscapeBarSize;

  /// 竖屏 mini 播放条位置固定：开启后不可拖拽，恒在默认位置
  final bool miniBarLockPortrait;

  /// 横屏 mini 播放条位置固定：开启后不可拖拽，恒在默认位置
  final bool miniBarLockLandscape;

  final int floatingLyricsWidthPercent;

  final bool floatingLyricsUseLyricFont;

  final bool statusBarLyricsEnabled;

  final bool bluetoothLyricsEnabled;

  final bool bluetoothLyricsAutoEnabled;

  final bool bluetoothAutoResumeEnabled;

  /// 自动播放：打开软件后自动继续上次的播放
  final bool autoPlayOnLaunch;

  /// 应用锁（iOS）：打开或切回软件时需 Face ID / 触控 ID 验证
  final bool appLockEnabled;

  /// 同时播放：不申请音频焦点，可与其他应用同时出声
  final bool simultaneousPlaybackEnabled;

  final int floatingLyricsX;

  final int floatingLyricsY;

  final bool watchLinkageEnabled;

  final String watchLinkTransferMode;

  final bool watchLinkAutoTransfer;

  final String watchLinkAskDate;

  final bool watchLinkAskGranted;

  final bool watchLinkCloudEnabled;

  final String watchLinkCloudKey;

  final bool dlnaRendererEnabled;

  final String dlnaRendererName;

  final bool showRealSourceName;

  /// 曲库删除时是否允许「彻底删除文件」这一档（默认关闭）。
  /// 关闭时只提供「从曲库移除」「移入回收站」两种非破坏动作——误删本地
  /// 音乐是不可逆的，破坏性动作必须由用户显式打开开关后才出现。
  final bool removeFileOnDelete;
}

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  // ---- 设置存储服务装配 ----
  /// AsyncNotifier.state 带 @protected，扩展/服务不能直接触碰。
  /// 状态提交与落盘经此处注入的闭包收口，替代 ignore_for_file 压制。
  late final SettingsStore _settingsStore = SettingsStore(
    current: () => state.valueOrNull ?? const AppSettings(),
    commit: (next) async {
      state = AsyncData(next);
      await _settingsStore.persist(next);
    },
  );

  @override
  Future<AppSettings> build() async {
    // 统一后端优先：core settings_kv 有数据（本端曾写入或已完成迁移）时，
    // 用 _KvPrefsReader 跑同一套 getX 链；否则走本端 prefs 并后台迁移进后端
    final kvDoc = await _loadKvBackend();
    final SettingsPrefsReader r;
    SharedPreferences? legacy;
    if (kvDoc != null) {
      r = KvPrefsReader(kvDoc);
    } else {
      legacy = await _prefs();
      r = PrefsReader(legacy);
      unawaited(
        guardFuture(
          _migratePrefsIntoKvBackend(legacy),
          tag: 'lib/src/core/settings.dart:500',
        ),
      );
    }
    final savedName = r.getString('lyricFontName') ?? '';
    final savedPath = r.getString('lyricFontPath') ?? '';
    unawaited(
      guardFuture(
        LyricFontManager.loadSavedFont(savedName, savedPath),
        tag: 'lib/src/core/settings.dart:504',
      ),
    );
    final liquidGlass = r.getBool('liquidGlass') ?? false;
    final frostedGlass = r.getBool('frostedGlass') ?? false;

    return AppSettings(
      volume: r.getDouble('volume') ?? 1.0,
      playMode: r.getInt('playMode') ?? 0,
      lastTab: r.getInt('lastTab') ?? 0,
      keepScreenOn: r.getBool('keepScreenOn') ?? true,
      lyricsKeepScreenOn: r.getBool('lyricsKeepScreenOn') ?? true,
      themeMode: _themeFromInt(r.getInt('themeMode') ?? 0),
      accentColor: r.getInt('accentColor') ?? 0xFFEC4141,
      showQualityBadges: r.getBool('showQualityBadges') ?? true,
      enableScrollToTopButton: r.getBool('enableScrollToTopButton') ?? true,
      onlineDefaultQuality: r.getString('onlineDefaultQuality') ?? '320k',
      libraryMinDurationSeconds: r.getInt('libraryMinDurationSeconds') ?? 0,
      libraryMinFileSizeMb: r.getDouble('libraryMinFileSizeMb') ?? 0,
      showLyricsTranslation: r.getBool('showLyricsTranslation') ?? true,
      showLyricsRomaji: r.getBool('showLyricsRomaji') ?? false,
      lyricBlur: r.getBool('lyricBlur') ?? true,
      lyricFontName: r.getString('lyricFontName') ?? '',
      lyricFontPath: r.getString('lyricFontPath') ?? '',
      enableWordEffect: r.getBool('enableWordEffect') ?? true,
      downloadPath: r.getString('downloadPath') ?? '',
      downloadQuality: r.getString('downloadQuality') ?? '320k',
      downloadLyrics: r.getBool('downloadLyrics') ?? false,
      downloadConcurrency: r.getInt('downloadConcurrency') ?? 3,
      overwriteExisting: r.getBool('overwriteExisting') ?? false,
      downloadFileNameStyle:
          r.getString('downloadFileNameStyle') ?? 'artist-title',
      embedDownloadMetadata: r.getBool('embedDownloadMetadata') ?? true,
      embedDownloadLyrics: r.getBool('embedDownloadLyrics') ?? true,
      embedDownloadCover: r.getBool('embedDownloadCover') ?? true,
      downloadBehavior: r.getString('downloadBehavior') ?? 'default',
      downloadQualityFallbackBehavior:
          r.getString('downloadQualityFallbackBehavior') ?? 'lower',
      onlineDefaultMvQuality: r.getString('onlineDefaultMvQuality') ?? '720p',
      onlineMvQualityFallbackBehavior:
          r.getString('onlineMvQualityFallbackBehavior') ?? 'lower',
      downloadMvQuality: r.getString('downloadMvQuality') ?? '720p',
      downloadMvQualityFallbackBehavior:
          r.getString('downloadMvQualityFallbackBehavior') ?? 'lower',
      keepSourceFilename: r.getBool('keepSourceFilename') ?? false,
      downloadLyricsFormat: r.getString('downloadLyricsFormat') ?? 'lrc',
      downloadLyricsStyle: r.getString('downloadLyricsStyle') ?? 'word-by-word',
      organizeRule: r.getString('organizeRule') ?? '{Artist}/{Album}/{Title}',
      lyricFontSize: r.getInt('lyricFontSize') ?? 1,
      lyricOffsetMs: r.getInt('lyricOffsetMs') ?? 0,
      lyricAlignment: r.getString('lyricAlignment') ?? 'center',
      liquidGlass: liquidGlass,
      frostedGlass: frostedGlass,
      frostedGlassLevel: _fglFromString(
        r.getString('frostedGlassLevel') ?? 'medium',
      ),
      playerLiquidGlass: r.getBool('playerLiquidGlass') ?? false,
      playerFlowingBackground: r.getBool('playerFlowingBackground') ?? true,
      liquidGlassQuality: _lgqFromString(
        r.getString('liquidGlassQuality') ?? 'medium',
      ),
      performanceMode: _perfFromString(
        r.getString('performanceMode') ?? 'auto',
      ),
      hapticStrength: r.getInt('hapticStrength') ?? 1,
      updateCheckMode: r.getString('updateCheckMode') ?? 'startup',
      streamCacheSizeMB: r.getInt('streamCacheSizeMB') ?? 500,
      scanFormats: _mergeScanFormats(r.getStringList('scanFormats')),
      floatingNavBar: r.getBool('floatingNavBar') ?? false,
      floatingSearchBar: r.getBool('floatingSearchBar') ?? false,
      navShowPlugins: r.getBool('navShowPlugins') ?? false,
      navOrderPortrait: normalizeNavOrder(r.getStringList('navOrderPortrait')),
      navOrderLandscape: normalizeNavOrderLandscape(
        r.getStringList('navOrderLandscape'),
      ),
      navBarPosition:
          NavBarPosition.values.asNameMap()[r.getString('navBarPosition')] ??
          NavBarPosition.bottom,
      pageTransitionStyle: switch (r.getString('pageTransitionStyle') ??
          'cover') {
        'smooth' => PageTransitionStyle.smooth,
        'zoom' => PageTransitionStyle.zoom,
        _ => PageTransitionStyle.cover,
      },
      landscapeTransitionEnabled:
          r.getBool('landscapeTransitionEnabled') ?? true,
      sideBarExpandDirection:
          (r.getString('sideBarExpandDirection') ?? 'down') == 'up'
          ? SideBarExpandDirection.up
          : SideBarExpandDirection.down,
      usbExclusiveOutput: r.getBool('usbExclusiveOutput') ?? false,
      dspEngineEnabled: r.getBool('dspEngineEnabled') ?? true,
      honorHiResEnabled: r.getBool('honorHiResEnabled') ?? false,
      bitPerfectOutput: r.getBool('bitPerfectOutput') ?? false,
      dsdNativePassthrough: r.getBool('dsdNativePassthrough') ?? false,
      skipSilenceEnabled: r.getBool('skipSilenceEnabled') ?? false,
      skipSilenceThresholdDb: r.getDouble('skipSilenceThresholdDb') ?? -45.0,
      skipSilenceKeepMs: r.getInt('skipSilenceKeepMs') ?? 500,
      gaplessEnabled: r.getBool('gaplessEnabled') ?? true,
      crossfadeEnabled: r.getBool('crossfadeEnabled') ?? false,
      crossfadeSeconds: r.getInt('crossfadeSeconds') ?? 5,
      volumeBalanceEnabled: r.getBool('volumeBalanceEnabled') ?? false,
      volumeBalanceGainOffsetDb: r.getDouble('volumeBalanceGainOffsetDb') ?? 0,
      volumeBalancePreventClipping:
          r.getBool('volumeBalancePreventClipping') ?? true,
      autoResumeAfterInterruption:
          r.getBool('autoResumeAfterInterruption') ?? true,
      showRealQualitySizes: r.getBool('showRealQualitySizes') ?? false,
      onlineFailureBehavior:
          r.getString('onlineFailureBehavior') == 'autoswitch'
          ? 'autoswitch'
          : r.getString('onlineFailureBehavior') == 'skip'
          ? 'skip'
          : 'stop',
      onlineQualityFallbackBehavior:
          r.getString('onlineQualityFallbackBehavior') ?? 'lower',
      preferredOnlineSource: _preferredSourceValid(
        r.getString('preferredOnlineSource') ?? '',
      ),
      usbExclusiveDeviceId: r.getInt('usbExclusiveDeviceId') ?? -1,
      songClickAction: r.getString('songClickAction') ?? 'single',
      enablePredictiveBack: r.getBool('enablePredictiveBack') ?? false,
      language: _langFromString(r.getString('language') ?? 'system'),
      listSize: _listSizeFromString(r.getString('listSize') ?? 'medium'),
      fontSize: _fontSizeFromString(r.getString('fontSize') ?? 'standard'),
      uiScaleIndex: r.getInt('uiScaleIndex') ?? 1,
      uiScaleUnified: r.getBool('uiScaleUnified') ?? true,
      uiScaleIndexLandscape: r.getInt('uiScaleIndexLandscape') ?? 1,
      shareLinkValidityMinutes: r.getInt('shareLinkValidityMinutes') ?? 120,
      sharePlaybackFailureBehavior:
          r.getString('sharePlaybackFailureBehavior') ?? 'pause',
      playerStyle: _playerStyleFromString(
        r.getString('playerStyle') ?? 'traditional',
      ),
      immersiveCover: r.getBool('immersiveCover') ?? false,
      landscapeAutoHideChrome: r.getBool('landscapeAutoHideChrome') ?? true,
      landscapeTapToHideChrome: r.getBool('landscapeTapToHideChrome') ?? true,
      floatingLyricsEnabled: r.getBool('floatingLyricsEnabled') ?? false,
      floatingLyricsLocked: r.getBool('floatingLyricsLocked') ?? false,
      floatingLyricsTextColor:
          r.getInt('floatingLyricsTextColor') ?? 0xFFFFFFFF,
      floatingLyricsUnplayedColor: r.getInt('floatingLyricsUnplayedColor') ?? 0,
      lyricsPlayedColor: r.getInt('lyricsPlayedColor') ?? 0,
      lyricsUnplayedColor: r.getInt('lyricsUnplayedColor') ?? 0,
      floatingLyricsOpacity: r.getInt('floatingLyricsOpacity') ?? 100,
      floatingLyricsFontScale: r.getInt('floatingLyricsFontScale') ?? 100,
      floatingLyricsSecondaryScale:
          r.getInt('floatingLyricsSecondaryScale') ?? 88,
      floatingLyricsShowTranslation:
          r.getBool('floatingLyricsShowTranslation') ?? true,
      floatingLyricsShowNextLine:
          r.getBool('floatingLyricsShowNextLine') ?? false,
      floatingLyricsShowRomanization:
          r.getBool('floatingLyricsShowRomanization') ?? false,
      floatingLyricsShowBackground:
          r.getBool('floatingLyricsShowBackground') ?? true,
      floatingLyricsHideWhenPaused:
          r.getBool('floatingLyricsHideWhenPaused') ?? false,
      floatingLyricsHideInLandscape:
          r.getBool('floatingLyricsHideInLandscape') ?? false,
      landscapeBarSize: r.getInt('landscapeBarSize') ?? 1,
      miniBarLockPortrait: r.getBool('miniBarLockPortrait') ?? false,
      miniBarLockLandscape: r.getBool('miniBarLockLandscape') ?? false,
      floatingLyricsWidthPercent: r.getInt('floatingLyricsWidthPercent') ?? 92,
      floatingLyricsUseLyricFont:
          r.getBool('floatingLyricsUseLyricFont') ?? false,
      statusBarLyricsEnabled: r.getBool('statusBarLyricsEnabled') ?? false,
      bluetoothLyricsEnabled: r.getBool('bluetoothLyricsEnabled') ?? false,
      bluetoothLyricsAutoEnabled:
          r.getBool('bluetoothLyricsAutoEnabled') ?? false,
      bluetoothAutoResumeEnabled:
          r.getBool('bluetoothAutoResumeEnabled') ?? false,
      autoPlayOnLaunch: r.getBool('autoPlayOnLaunch') ?? false,
      appLockEnabled: r.getBool('appLockEnabled') ?? false,
      simultaneousPlaybackEnabled:
          r.getBool('simultaneousPlaybackEnabled') ?? false,
      floatingLyricsX: r.getInt('floatingLyricsX') ?? 0,
      floatingLyricsY: r.getInt('floatingLyricsY') ?? 96,
      watchLinkageEnabled: r.getBool('watchLinkageEnabled') ?? true,
      watchLinkTransferMode: r.getString('watchLinkTransferMode') ?? 'ask',
      watchLinkAutoTransfer: r.getBool('watchLinkAutoTransfer') ?? false,
      watchLinkAskDate: r.getString('watchLinkAskDate') ?? '',
      watchLinkAskGranted: r.getBool('watchLinkAskGranted') ?? false,
      watchLinkCloudEnabled: r.getBool('watchLinkCloudEnabled') ?? true,
      watchLinkCloudKey: r.getString('watchLinkCloudKey') ?? '',
      dlnaRendererEnabled: r.getBool('dlnaRendererEnabled') ?? false,
      dlnaRendererName: r.getString('dlnaRendererName') ?? '',
      showRealSourceName: r.getBool('showRealSourceName') ?? false,
      removeFileOnDelete: r.getBool('removeFileOnDelete') ?? false,
      customBackground: CustomBackground(
        enabled: r.getBool('customBackgroundEnabled') ?? false,
        imagePath: r.getString('customBackgroundImagePath') ?? '',
        mediaType: WallpaperMediaType
            .values[r.getInt('customBackgroundMediaType') ?? 0],
        motionVideoPath: r.getString('customBackgroundMotionVideoPath') ?? '',
        blur: r.getInt('customBackgroundBlur') ?? 20,
        opacity: r.getInt('customBackgroundOpacity') ?? 100,
        maskAlpha: r.getInt('customBackgroundMaskAlpha') ?? 40,
        scale: r.getInt('customBackgroundScale') ?? 100,
        translateX: r.getInt('customBackgroundTranslateX') ?? 0,
        translateY: r.getInt('customBackgroundTranslateY') ?? 0,
        landscapeScale: r.getInt('customBackgroundLandscapeScale') ?? 100,
        landscapeTranslateX:
            r.getInt('customBackgroundLandscapeTranslateX') ?? 0,
        landscapeTranslateY:
            r.getInt('customBackgroundLandscapeTranslateY') ?? 0,
        textMode: WallpaperTextColor
            .values[r.getInt('customBackgroundTextMode') ?? 0],
        widgetAlpha: r.getInt('customBackgroundWidgetAlpha') ?? 30,
      ),
    );
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
