import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../lyrics/lyric_font.dart';
// 与 account_api 存在库级循环引用（account_api 使用 AppSettings），
// Dart 支持该形态；仅用其顶层函数做设置分节变更打点
import '../auth/account_api.dart'
    show
        changedCommonSettingKeys,
        changedSyncableSettingKeys,
        markSettingsSectionsChanged;
part 'settings.methods.dart';

enum ThemeModePreference { system, light, dark }

enum NavBarPosition { bottom, side, top }

enum SideBarExpandDirection { down, up }

enum PageTransitionStyle { cover, smooth }

enum PerformanceMode { auto, full, performance }

enum PlayerStyle { advanced, traditional }

enum LiquidGlassQuality { low, medium, high }

enum FrostedGlassLevel { strongest, medium, light }

bool performancePriority(AppSettings s) => switch (s.performanceMode) {
  PerformanceMode.full => false,
  PerformanceMode.performance => true,
  PerformanceMode.auto => (Platform.numberOfProcessors <= 4),
};

enum AppLanguage { system, zhCN, zhTW, en }

/// 列表档位：compact/medium/large 为应用固定尺寸（不随系统缩放），
/// followSystem 以「标准」档为基准乘系统字体缩放
enum ListSize { compact, medium, large, followSystem }

enum AppFontSize {
  system(1.0, followsSystem: true),
  small(0.9),
  standard(1.0),
  large(1.1),
  larger(1.25);

  const AppFontSize(this.scale, {this.followsSystem = false});

  final double scale;

  final bool followsSystem;
}

/// 整套 UI 缩放档位值（与 uiScaleIndex 对应：小/标准/大/特大）。
/// 已并入系统「显示大小」静态校正：设备默认档 density 高于设计观感
/// 基准（实机对比默认档 vs 小档 ≈0.9），原表 ×0.9 写死；小与标准
/// 同映射 0.9（用户指定，锁同一目标观感）。大/特大保持原档距
/// （+15%/+30%）。系统调档时 app 仍跟随变化，仅整体偏小一档
const kUiScaleValues = [0.9, 0.9, 1.035, 1.17];

/// 整套 UI 缩放系数：越界档位回退标准
double uiScaleOf(int index) =>
    (index >= 0 && index < kUiScaleValues.length) ? kUiScaleValues[index] : 1.0;

/// 样式大小档位取值：拆分模式下横屏走独立档；-1 表示跟随系统
///（由调用方用系统缩放因子换算，这里原样返回 -1）
int uiScaleIndexFor(AppSettings? s, bool landscape) {
  if (s == null) return 1;
  return (landscape && !s.uiScaleUnified)
      ? s.uiScaleIndexLandscape
      : s.uiScaleIndex;
}

const kSupportedScanFormats = [
  'flac',
  'mp3',
  'wav',
  'aac',
  'm4a',
  'ogg',
  'opus',
  'aiff',
  'dsf',
  'dff',
  'ape',
  'wv',
  'qmc',
];

List<String> _mergeScanFormats(List<String>? saved) {
  if (saved == null) return kSupportedScanFormats;
  return {...saved, ...kSupportedScanFormats}.toList(growable: false);
}

/// 导航页签 id：底栏/悬浮导航/侧栏/横屏 rail 共用。
/// 新增页签三步：routes.dart 登记 BottomNavItem（navId/branchIndex/optIn）、
/// id 加入此表（normalizeNavOrder 会为老用户自动补尾）、注册 shell 分支；
/// 指示器/排序/预测返回/管理页均自动跟随
const kDefaultNavOrder = ['home', 'mine', 'plugin'];

/// 横屏 rail 导航项 id：导航页签与音乐库项合并为一组（参考桌面端侧栏），
/// 顺序可拖动；竖屏底栏仍用 [kDefaultNavOrder]，两套配置互相独立
const kDefaultNavOrderLandscape = [
  'home',
  'mine',
  'plugin',
  'lib-local',
  'lib-cloud',
  'lib-favorites',
  'lib-recent',
  'lib-playlists',
];

/// 恢复持久化的页签顺序：过滤未知 id，缺失 id 按默认序补尾
List<String> normalizeNavOrder(List<String>? saved) {
  if (saved == null) return kDefaultNavOrder;
  final known = kDefaultNavOrder.toSet();
  final out = saved.where(known.contains).toSet().toList();
  for (final id in kDefaultNavOrder) {
    if (!out.contains(id)) out.add(id);
  }
  return out;
}

/// 横屏 rail 顺序恢复：音乐库项与导航页签同属一张表（老用户旧序只含
/// home/mine/plugin，缺失的音乐库项按默认序自动补尾）
List<String> normalizeNavOrderLandscape(List<String>? saved) {
  if (saved == null) return kDefaultNavOrderLandscape;
  final known = kDefaultNavOrderLandscape.toSet();
  final out = saved.where(known.contains).toSet().toList();
  for (final id in kDefaultNavOrderLandscape) {
    if (!out.contains(id)) out.add(id);
  }
  return out;
}

enum WallpaperTextColor { follow, light, dark }

enum WallpaperMediaType { image, video }

class CustomBackground {
  final bool enabled;
  final String imagePath;
  final WallpaperMediaType mediaType;

  /// 动态图片（实况照）内嵌提取出的视频：非空时 imagePath 为静帧、
  /// mediaType 在 image/video 间切换展示形态（编辑器提供切换 UI）
  final String motionVideoPath;
  final int blur;
  final int opacity;
  final int maskAlpha;
  final int scale;
  final int translateX;
  final int translateY;
  final int landscapeScale;
  final int landscapeTranslateX;
  final int landscapeTranslateY;
  final WallpaperTextColor textMode;
  final int widgetAlpha;

  const CustomBackground({
    this.enabled = false,
    this.imagePath = '',
    this.mediaType = WallpaperMediaType.image,
    this.motionVideoPath = '',
    this.blur = 20,
    this.opacity = 100,
    this.maskAlpha = 40,
    this.scale = 100,
    this.translateX = 0,
    this.translateY = 0,
    this.landscapeScale = 100,
    this.landscapeTranslateX = 0,
    this.landscapeTranslateY = 0,
    this.textMode = WallpaperTextColor.follow,
    this.widgetAlpha = 30,
  });

  static const none = CustomBackground();

  bool get active => enabled && imagePath.isNotEmpty;

  CustomBackground copyWith({
    bool? enabled,
    String? imagePath,
    WallpaperMediaType? mediaType,
    String? motionVideoPath,
    int? blur,
    int? opacity,
    int? maskAlpha,
    int? scale,
    int? translateX,
    int? translateY,
    int? landscapeScale,
    int? landscapeTranslateX,
    int? landscapeTranslateY,
    WallpaperTextColor? textMode,
    int? widgetAlpha,
  }) {
    return CustomBackground(
      enabled: enabled ?? this.enabled,
      imagePath: imagePath ?? this.imagePath,
      mediaType: mediaType ?? this.mediaType,
      motionVideoPath: motionVideoPath ?? this.motionVideoPath,
      blur: blur ?? this.blur,
      opacity: opacity ?? this.opacity,
      maskAlpha: maskAlpha ?? this.maskAlpha,
      scale: scale ?? this.scale,
      translateX: translateX ?? this.translateX,
      translateY: translateY ?? this.translateY,
      landscapeScale: landscapeScale ?? this.landscapeScale,
      landscapeTranslateX: landscapeTranslateX ?? this.landscapeTranslateX,
      landscapeTranslateY: landscapeTranslateY ?? this.landscapeTranslateY,
      textMode: textMode ?? this.textMode,
      widgetAlpha: widgetAlpha ?? this.widgetAlpha,
    );
  }
}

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

  AppSettings copyWith({
    double? volume,
    int? playMode,
    int? lastTab,
    bool? keepScreenOn,
    bool? lyricsKeepScreenOn,
    ThemeModePreference? themeMode,
    int? accentColor,
    CustomBackground? customBackground,
    bool? showQualityBadges,
    bool? enableScrollToTopButton,
    String? onlineDefaultQuality,
    int? libraryMinDurationSeconds,
    double? libraryMinFileSizeMb,
    bool? showLyricsTranslation,
    bool? showLyricsRomaji,
    bool? lyricBlur,
    String? lyricFontName,
    String? lyricFontPath,
    bool? enableWordEffect,
    String? downloadPath,
    String? downloadQuality,
    bool? downloadLyrics,
    int? downloadConcurrency,
    bool? overwriteExisting,
    String? downloadFileNameStyle,
    bool? embedDownloadMetadata,
    bool? embedDownloadLyrics,
    bool? embedDownloadCover,
    String? downloadBehavior,
    String? downloadQualityFallbackBehavior,
    String? onlineDefaultMvQuality,
    String? onlineMvQualityFallbackBehavior,
    String? downloadMvQuality,
    String? downloadMvQualityFallbackBehavior,
    bool? keepSourceFilename,
    String? downloadLyricsFormat,
    String? downloadLyricsStyle,
    String? organizeRule,
    int? lyricFontSize,
    int? lyricOffsetMs,
    String? lyricAlignment,
    bool? liquidGlass,
    bool? playerLiquidGlass,
    bool? playerFlowingBackground,
    bool? frostedGlass,
    FrostedGlassLevel? frostedGlassLevel,
    LiquidGlassQuality? liquidGlassQuality,
    PerformanceMode? performanceMode,
    int? hapticStrength,
    String? updateCheckMode,
    int? streamCacheSizeMB,
    List<String>? scanFormats,
    bool? floatingNavBar,
    bool? floatingSearchBar,
    bool? navShowPlugins,
    List<String>? navOrderPortrait,
    List<String>? navOrderLandscape,
    NavBarPosition? navBarPosition,
    PageTransitionStyle? pageTransitionStyle,
    bool? landscapeTransitionEnabled,
    SideBarExpandDirection? sideBarExpandDirection,
    bool? usbExclusiveOutput,
    bool? dspEngineEnabled,
    bool? bitPerfectOutput,
    bool? dsdNativePassthrough,
    bool? honorHiResEnabled,
    bool? skipSilenceEnabled,
    double? skipSilenceThresholdDb,
    int? skipSilenceKeepMs,
    bool? gaplessEnabled,
    bool? crossfadeEnabled,
    int? crossfadeSeconds,
    bool? volumeBalanceEnabled,
    double? volumeBalanceGainOffsetDb,
    bool? volumeBalancePreventClipping,
    bool? autoResumeAfterInterruption,
    bool? showRealQualitySizes,
    String? onlineFailureBehavior,
    String? onlineQualityFallbackBehavior,
    String? preferredOnlineSource,
    int? usbExclusiveDeviceId,
    String? songClickAction,
    bool? enablePredictiveBack,
    AppLanguage? language,
    ListSize? listSize,
    AppFontSize? fontSize,
    int? uiScaleIndex,
    bool? uiScaleUnified,
    int? uiScaleIndexLandscape,
    int? shareLinkValidityMinutes,
    String? sharePlaybackFailureBehavior,
    PlayerStyle? playerStyle,
    bool? immersiveCover,
    bool? landscapeAutoHideChrome,
    bool? landscapeTapToHideChrome,
    bool? floatingLyricsEnabled,
    bool? floatingLyricsLocked,
    int? floatingLyricsTextColor,
    int? floatingLyricsUnplayedColor,
    int? floatingLyricsOpacity,
    int? floatingLyricsFontScale,
    int? floatingLyricsSecondaryScale,
    bool? floatingLyricsShowTranslation,
    bool? floatingLyricsShowNextLine,
    bool? floatingLyricsShowRomanization,
    bool? floatingLyricsShowBackground,
    bool? floatingLyricsHideWhenPaused,
    bool? floatingLyricsHideInLandscape,
    int? landscapeBarSize,
    bool? miniBarLockPortrait,
    bool? miniBarLockLandscape,
    int? floatingLyricsWidthPercent,
    bool? floatingLyricsUseLyricFont,
    bool? statusBarLyricsEnabled,
    bool? bluetoothLyricsEnabled,
    bool? bluetoothLyricsAutoEnabled,
    bool? bluetoothAutoResumeEnabled,
    bool? autoPlayOnLaunch,
    bool? appLockEnabled,
    bool? simultaneousPlaybackEnabled,
    int? floatingLyricsX,
    int? floatingLyricsY,
    bool? watchLinkageEnabled,
    String? watchLinkTransferMode,
    bool? watchLinkAutoTransfer,
    String? watchLinkAskDate,
    bool? watchLinkAskGranted,
    bool? watchLinkCloudEnabled,
    String? watchLinkCloudKey,
    bool? dlnaRendererEnabled,
    String? dlnaRendererName,
    bool? showRealSourceName,
    bool? removeFileOnDelete,
  }) {
    return AppSettings(
      volume: volume ?? this.volume,
      playMode: playMode ?? this.playMode,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      lyricsKeepScreenOn: lyricsKeepScreenOn ?? this.lyricsKeepScreenOn,
      themeMode: themeMode ?? this.themeMode,
      accentColor: accentColor ?? this.accentColor,
      customBackground: customBackground ?? this.customBackground,
      showQualityBadges: showQualityBadges ?? this.showQualityBadges,
      enableScrollToTopButton:
          enableScrollToTopButton ?? this.enableScrollToTopButton,
      onlineDefaultQuality: onlineDefaultQuality ?? this.onlineDefaultQuality,
      libraryMinDurationSeconds:
          libraryMinDurationSeconds ?? this.libraryMinDurationSeconds,
      libraryMinFileSizeMb:
          libraryMinFileSizeMb ?? this.libraryMinFileSizeMb,
      showLyricsTranslation:
          showLyricsTranslation ?? this.showLyricsTranslation,
      showLyricsRomaji: showLyricsRomaji ?? this.showLyricsRomaji,
      lyricBlur: lyricBlur ?? this.lyricBlur,
      lyricFontName: lyricFontName ?? this.lyricFontName,
      lyricFontPath: lyricFontPath ?? this.lyricFontPath,
      enableWordEffect: enableWordEffect ?? this.enableWordEffect,
      downloadPath: downloadPath ?? this.downloadPath,
      downloadQuality: downloadQuality ?? this.downloadQuality,
      downloadLyrics: downloadLyrics ?? this.downloadLyrics,
      downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
      overwriteExisting: overwriteExisting ?? this.overwriteExisting,
      downloadFileNameStyle:
          downloadFileNameStyle ?? this.downloadFileNameStyle,
      embedDownloadMetadata:
          embedDownloadMetadata ?? this.embedDownloadMetadata,
      embedDownloadLyrics: embedDownloadLyrics ?? this.embedDownloadLyrics,
      embedDownloadCover: embedDownloadCover ?? this.embedDownloadCover,
      downloadBehavior: downloadBehavior ?? this.downloadBehavior,
      downloadQualityFallbackBehavior:
          downloadQualityFallbackBehavior ??
          this.downloadQualityFallbackBehavior,
      onlineDefaultMvQuality:
          onlineDefaultMvQuality ?? this.onlineDefaultMvQuality,
      onlineMvQualityFallbackBehavior:
          onlineMvQualityFallbackBehavior ??
          this.onlineMvQualityFallbackBehavior,
      downloadMvQuality: downloadMvQuality ?? this.downloadMvQuality,
      downloadMvQualityFallbackBehavior:
          downloadMvQualityFallbackBehavior ??
          this.downloadMvQualityFallbackBehavior,
      keepSourceFilename: keepSourceFilename ?? this.keepSourceFilename,
      downloadLyricsFormat: downloadLyricsFormat ?? this.downloadLyricsFormat,
      downloadLyricsStyle: downloadLyricsStyle ?? this.downloadLyricsStyle,
      organizeRule: organizeRule ?? this.organizeRule,
      lyricFontSize: lyricFontSize ?? this.lyricFontSize,
      lyricOffsetMs: lyricOffsetMs ?? this.lyricOffsetMs,
      lyricAlignment: lyricAlignment ?? this.lyricAlignment,
      liquidGlass: liquidGlass ?? this.liquidGlass,
      playerLiquidGlass: playerLiquidGlass ?? this.playerLiquidGlass,
      playerFlowingBackground:
          playerFlowingBackground ?? this.playerFlowingBackground,
      frostedGlass: frostedGlass ?? this.frostedGlass,
      frostedGlassLevel: frostedGlassLevel ?? this.frostedGlassLevel,
      liquidGlassQuality: liquidGlassQuality ?? this.liquidGlassQuality,
      performanceMode: performanceMode ?? this.performanceMode,
      hapticStrength: hapticStrength ?? this.hapticStrength,
      updateCheckMode: updateCheckMode ?? this.updateCheckMode,
      streamCacheSizeMB: streamCacheSizeMB ?? this.streamCacheSizeMB,
      scanFormats: scanFormats ?? this.scanFormats,
      floatingNavBar: floatingNavBar ?? this.floatingNavBar,
      floatingSearchBar: floatingSearchBar ?? this.floatingSearchBar,
      navShowPlugins: navShowPlugins ?? this.navShowPlugins,
      navOrderPortrait: navOrderPortrait ?? this.navOrderPortrait,
      navOrderLandscape: navOrderLandscape ?? this.navOrderLandscape,
      navBarPosition: navBarPosition ?? this.navBarPosition,
      pageTransitionStyle: pageTransitionStyle ?? this.pageTransitionStyle,
      landscapeTransitionEnabled:
          landscapeTransitionEnabled ?? this.landscapeTransitionEnabled,
      sideBarExpandDirection:
          sideBarExpandDirection ?? this.sideBarExpandDirection,
      usbExclusiveOutput: usbExclusiveOutput ?? this.usbExclusiveOutput,
      dspEngineEnabled: dspEngineEnabled ?? this.dspEngineEnabled,
      bitPerfectOutput: bitPerfectOutput ?? this.bitPerfectOutput,
      dsdNativePassthrough: dsdNativePassthrough ?? this.dsdNativePassthrough,
      honorHiResEnabled: honorHiResEnabled ?? this.honorHiResEnabled,
      skipSilenceEnabled: skipSilenceEnabled ?? this.skipSilenceEnabled,
      skipSilenceThresholdDb:
          skipSilenceThresholdDb ?? this.skipSilenceThresholdDb,
      skipSilenceKeepMs: skipSilenceKeepMs ?? this.skipSilenceKeepMs,
      gaplessEnabled: gaplessEnabled ?? this.gaplessEnabled,
      crossfadeEnabled: crossfadeEnabled ?? this.crossfadeEnabled,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      volumeBalanceEnabled: volumeBalanceEnabled ?? this.volumeBalanceEnabled,
      volumeBalanceGainOffsetDb:
          volumeBalanceGainOffsetDb ?? this.volumeBalanceGainOffsetDb,
      volumeBalancePreventClipping:
          volumeBalancePreventClipping ?? this.volumeBalancePreventClipping,
      autoResumeAfterInterruption:
          autoResumeAfterInterruption ?? this.autoResumeAfterInterruption,
      showRealQualitySizes: showRealQualitySizes ?? this.showRealQualitySizes,
      onlineFailureBehavior:
          onlineFailureBehavior ?? this.onlineFailureBehavior,
      onlineQualityFallbackBehavior:
          onlineQualityFallbackBehavior ?? this.onlineQualityFallbackBehavior,
      preferredOnlineSource:
          preferredOnlineSource ?? this.preferredOnlineSource,
      usbExclusiveDeviceId: usbExclusiveDeviceId ?? this.usbExclusiveDeviceId,
      songClickAction: songClickAction ?? this.songClickAction,
      enablePredictiveBack: enablePredictiveBack ?? this.enablePredictiveBack,
      language: language ?? this.language,
      listSize: listSize ?? this.listSize,
      fontSize: fontSize ?? this.fontSize,
      uiScaleIndex: uiScaleIndex ?? this.uiScaleIndex,
      uiScaleUnified: uiScaleUnified ?? this.uiScaleUnified,
      uiScaleIndexLandscape:
          uiScaleIndexLandscape ?? this.uiScaleIndexLandscape,
      shareLinkValidityMinutes:
          shareLinkValidityMinutes ?? this.shareLinkValidityMinutes,
      sharePlaybackFailureBehavior:
          sharePlaybackFailureBehavior ?? this.sharePlaybackFailureBehavior,
      playerStyle: playerStyle ?? this.playerStyle,
      immersiveCover: immersiveCover ?? this.immersiveCover,
      landscapeAutoHideChrome:
          landscapeAutoHideChrome ?? this.landscapeAutoHideChrome,
      landscapeTapToHideChrome:
          landscapeTapToHideChrome ?? this.landscapeTapToHideChrome,
      floatingLyricsEnabled:
          floatingLyricsEnabled ?? this.floatingLyricsEnabled,
      floatingLyricsLocked: floatingLyricsLocked ?? this.floatingLyricsLocked,
      floatingLyricsTextColor:
          floatingLyricsTextColor ?? this.floatingLyricsTextColor,
      floatingLyricsUnplayedColor:
          floatingLyricsUnplayedColor ?? this.floatingLyricsUnplayedColor,
      floatingLyricsOpacity:
          floatingLyricsOpacity ?? this.floatingLyricsOpacity,
      floatingLyricsFontScale:
          floatingLyricsFontScale ?? this.floatingLyricsFontScale,
      floatingLyricsSecondaryScale:
          floatingLyricsSecondaryScale ?? this.floatingLyricsSecondaryScale,
      floatingLyricsShowTranslation:
          floatingLyricsShowTranslation ?? this.floatingLyricsShowTranslation,
      floatingLyricsShowNextLine:
          floatingLyricsShowNextLine ?? this.floatingLyricsShowNextLine,
      floatingLyricsShowRomanization:
          floatingLyricsShowRomanization ?? this.floatingLyricsShowRomanization,
      floatingLyricsShowBackground:
          floatingLyricsShowBackground ?? this.floatingLyricsShowBackground,
      floatingLyricsHideWhenPaused:
          floatingLyricsHideWhenPaused ?? this.floatingLyricsHideWhenPaused,
      floatingLyricsHideInLandscape:
          floatingLyricsHideInLandscape ?? this.floatingLyricsHideInLandscape,
      landscapeBarSize: landscapeBarSize ?? this.landscapeBarSize,
      miniBarLockPortrait: miniBarLockPortrait ?? this.miniBarLockPortrait,
      miniBarLockLandscape:
          miniBarLockLandscape ?? this.miniBarLockLandscape,
      floatingLyricsWidthPercent:
          floatingLyricsWidthPercent ?? this.floatingLyricsWidthPercent,
      floatingLyricsUseLyricFont:
          floatingLyricsUseLyricFont ?? this.floatingLyricsUseLyricFont,
      statusBarLyricsEnabled:
          statusBarLyricsEnabled ?? this.statusBarLyricsEnabled,
      bluetoothLyricsEnabled:
          bluetoothLyricsEnabled ?? this.bluetoothLyricsEnabled,
      bluetoothLyricsAutoEnabled:
          bluetoothLyricsAutoEnabled ?? this.bluetoothLyricsAutoEnabled,
      bluetoothAutoResumeEnabled:
          bluetoothAutoResumeEnabled ?? this.bluetoothAutoResumeEnabled,
      autoPlayOnLaunch: autoPlayOnLaunch ?? this.autoPlayOnLaunch,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      simultaneousPlaybackEnabled:
          simultaneousPlaybackEnabled ?? this.simultaneousPlaybackEnabled,
      floatingLyricsX: floatingLyricsX ?? this.floatingLyricsX,
      floatingLyricsY: floatingLyricsY ?? this.floatingLyricsY,
      watchLinkageEnabled: watchLinkageEnabled ?? this.watchLinkageEnabled,
      watchLinkTransferMode:
          watchLinkTransferMode ?? this.watchLinkTransferMode,
      watchLinkAutoTransfer:
          watchLinkAutoTransfer ?? this.watchLinkAutoTransfer,
      watchLinkAskDate: watchLinkAskDate ?? this.watchLinkAskDate,
      watchLinkAskGranted: watchLinkAskGranted ?? this.watchLinkAskGranted,
      watchLinkCloudEnabled:
          watchLinkCloudEnabled ?? this.watchLinkCloudEnabled,
      watchLinkCloudKey: watchLinkCloudKey ?? this.watchLinkCloudKey,
      dlnaRendererEnabled: dlnaRendererEnabled ?? this.dlnaRendererEnabled,
      dlnaRendererName: dlnaRendererName ?? this.dlnaRendererName,
      showRealSourceName: showRealSourceName ?? this.showRealSourceName,
      removeFileOnDelete: removeFileOnDelete ?? this.removeFileOnDelete,
    );
  }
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
    final prefs = await _prefs();
    final savedName = prefs.getString('lyricFontName') ?? '';
    final savedPath = prefs.getString('lyricFontPath') ?? '';
    unawaited(LyricFontManager.loadSavedFont(savedName, savedPath));
    final liquidGlass = prefs.getBool('liquidGlass') ?? false;
    final frostedGlass = prefs.getBool('frostedGlass') ?? false;

    return AppSettings(
      volume: prefs.getDouble('volume') ?? 1.0,
      playMode: prefs.getInt('playMode') ?? 0,
      lastTab: prefs.getInt('lastTab') ?? 0,
      keepScreenOn: prefs.getBool('keepScreenOn') ?? true,
      lyricsKeepScreenOn: prefs.getBool('lyricsKeepScreenOn') ?? true,
      themeMode: _themeFromInt(prefs.getInt('themeMode') ?? 0),
      accentColor: prefs.getInt('accentColor') ?? 0xFFEC4141,
      showQualityBadges: prefs.getBool('showQualityBadges') ?? true,
      enableScrollToTopButton: prefs.getBool('enableScrollToTopButton') ?? true,
      onlineDefaultQuality: prefs.getString('onlineDefaultQuality') ?? '320k',
      libraryMinDurationSeconds: prefs.getInt('libraryMinDurationSeconds') ?? 0,
      libraryMinFileSizeMb: prefs.getDouble('libraryMinFileSizeMb') ?? 0,
      showLyricsTranslation: prefs.getBool('showLyricsTranslation') ?? true,
      showLyricsRomaji: prefs.getBool('showLyricsRomaji') ?? false,
      lyricBlur: prefs.getBool('lyricBlur') ?? true,
      lyricFontName: prefs.getString('lyricFontName') ?? '',
      lyricFontPath: prefs.getString('lyricFontPath') ?? '',
      enableWordEffect: prefs.getBool('enableWordEffect') ?? true,
      downloadPath: prefs.getString('downloadPath') ?? '',
      downloadQuality: prefs.getString('downloadQuality') ?? '320k',
      downloadLyrics: prefs.getBool('downloadLyrics') ?? false,
      downloadConcurrency: prefs.getInt('downloadConcurrency') ?? 3,
      overwriteExisting: prefs.getBool('overwriteExisting') ?? false,
      downloadFileNameStyle:
          prefs.getString('downloadFileNameStyle') ?? 'artist-title',
      embedDownloadMetadata: prefs.getBool('embedDownloadMetadata') ?? true,
      embedDownloadLyrics: prefs.getBool('embedDownloadLyrics') ?? true,
      embedDownloadCover: prefs.getBool('embedDownloadCover') ?? true,
      downloadBehavior: prefs.getString('downloadBehavior') ?? 'default',
      downloadQualityFallbackBehavior:
          prefs.getString('downloadQualityFallbackBehavior') ?? 'lower',
      onlineDefaultMvQuality:
          prefs.getString('onlineDefaultMvQuality') ?? '720p',
      onlineMvQualityFallbackBehavior:
          prefs.getString('onlineMvQualityFallbackBehavior') ?? 'lower',
      downloadMvQuality: prefs.getString('downloadMvQuality') ?? '720p',
      downloadMvQualityFallbackBehavior:
          prefs.getString('downloadMvQualityFallbackBehavior') ?? 'lower',
      keepSourceFilename: prefs.getBool('keepSourceFilename') ?? false,
      downloadLyricsFormat: prefs.getString('downloadLyricsFormat') ?? 'lrc',
      downloadLyricsStyle:
          prefs.getString('downloadLyricsStyle') ?? 'word-by-word',
      organizeRule:
          prefs.getString('organizeRule') ?? '{Artist}/{Album}/{Title}',
      lyricFontSize: prefs.getInt('lyricFontSize') ?? 1,
      lyricOffsetMs: prefs.getInt('lyricOffsetMs') ?? 0,
      lyricAlignment: prefs.getString('lyricAlignment') ?? 'center',
      liquidGlass: liquidGlass,
      frostedGlass: frostedGlass,
      frostedGlassLevel: _fglFromString(
        prefs.getString('frostedGlassLevel') ?? 'medium',
      ),
      playerLiquidGlass: prefs.getBool('playerLiquidGlass') ?? false,
      playerFlowingBackground: prefs.getBool('playerFlowingBackground') ?? true,
      liquidGlassQuality: _lgqFromString(
        prefs.getString('liquidGlassQuality') ?? 'medium',
      ),
      performanceMode: _perfFromString(
        prefs.getString('performanceMode') ?? 'auto',
      ),
      hapticStrength: prefs.getInt('hapticStrength') ?? 1,
      updateCheckMode: prefs.getString('updateCheckMode') ?? 'startup',
      streamCacheSizeMB: prefs.getInt('streamCacheSizeMB') ?? 500,
      scanFormats: _mergeScanFormats(prefs.getStringList('scanFormats')),
      floatingNavBar: prefs.getBool('floatingNavBar') ?? false,
      floatingSearchBar: prefs.getBool('floatingSearchBar') ?? false,
      navShowPlugins: prefs.getBool('navShowPlugins') ?? false,
      navOrderPortrait: normalizeNavOrder(
        prefs.getStringList('navOrderPortrait'),
      ),
      navOrderLandscape: normalizeNavOrderLandscape(
        prefs.getStringList('navOrderLandscape'),
      ),
      navBarPosition:
          NavBarPosition.values.asNameMap()[prefs.getString(
            'navBarPosition',
          )] ??
          NavBarPosition.bottom,
      pageTransitionStyle:
          (prefs.getString('pageTransitionStyle') ?? 'cover') == 'smooth'
          ? PageTransitionStyle.smooth
          : PageTransitionStyle.cover,
      landscapeTransitionEnabled:
          prefs.getBool('landscapeTransitionEnabled') ?? true,
      sideBarExpandDirection:
          (prefs.getString('sideBarExpandDirection') ?? 'down') == 'up'
          ? SideBarExpandDirection.up
          : SideBarExpandDirection.down,
      usbExclusiveOutput: prefs.getBool('usbExclusiveOutput') ?? false,
      dspEngineEnabled: prefs.getBool('dspEngineEnabled') ?? true,
      honorHiResEnabled: prefs.getBool('honorHiResEnabled') ?? false,
      bitPerfectOutput: prefs.getBool('bitPerfectOutput') ?? false,
      dsdNativePassthrough: prefs.getBool('dsdNativePassthrough') ?? false,
      skipSilenceEnabled: prefs.getBool('skipSilenceEnabled') ?? false,
      skipSilenceThresholdDb:
          prefs.getDouble('skipSilenceThresholdDb') ?? -45.0,
      skipSilenceKeepMs: prefs.getInt('skipSilenceKeepMs') ?? 500,
      gaplessEnabled: prefs.getBool('gaplessEnabled') ?? true,
      crossfadeEnabled: prefs.getBool('crossfadeEnabled') ?? false,
      crossfadeSeconds: prefs.getInt('crossfadeSeconds') ?? 5,
      volumeBalanceEnabled: prefs.getBool('volumeBalanceEnabled') ?? false,
      volumeBalanceGainOffsetDb:
          prefs.getDouble('volumeBalanceGainOffsetDb') ?? 0,
      volumeBalancePreventClipping:
          prefs.getBool('volumeBalancePreventClipping') ?? true,
      autoResumeAfterInterruption:
          prefs.getBool('autoResumeAfterInterruption') ?? true,
      showRealQualitySizes: prefs.getBool('showRealQualitySizes') ?? false,
      onlineFailureBehavior:
          prefs.getString('onlineFailureBehavior') == 'autoswitch'
          ? 'autoswitch'
          : prefs.getString('onlineFailureBehavior') == 'skip'
          ? 'skip'
          : 'stop',
      onlineQualityFallbackBehavior:
          prefs.getString('onlineQualityFallbackBehavior') ?? 'lower',
      preferredOnlineSource: _preferredSourceValid(
        prefs.getString('preferredOnlineSource') ?? '',
      ),
      usbExclusiveDeviceId: prefs.getInt('usbExclusiveDeviceId') ?? -1,
      songClickAction: prefs.getString('songClickAction') ?? 'single',
      enablePredictiveBack: prefs.getBool('enablePredictiveBack') ?? false,
      language: _langFromString(prefs.getString('language') ?? 'system'),
      listSize: _listSizeFromString(prefs.getString('listSize') ?? 'medium'),
      fontSize: _fontSizeFromString(prefs.getString('fontSize') ?? 'standard'),
      uiScaleIndex: prefs.getInt('uiScaleIndex') ?? 1,
      uiScaleUnified: prefs.getBool('uiScaleUnified') ?? true,
      uiScaleIndexLandscape: prefs.getInt('uiScaleIndexLandscape') ?? 1,
      shareLinkValidityMinutes: prefs.getInt('shareLinkValidityMinutes') ?? 120,
      sharePlaybackFailureBehavior:
          prefs.getString('sharePlaybackFailureBehavior') ?? 'pause',
      playerStyle: _playerStyleFromString(
        prefs.getString('playerStyle') ?? 'traditional',
      ),
      immersiveCover: prefs.getBool('immersiveCover') ?? false,
      landscapeAutoHideChrome: prefs.getBool('landscapeAutoHideChrome') ?? true,
      landscapeTapToHideChrome:
          prefs.getBool('landscapeTapToHideChrome') ?? true,
      floatingLyricsEnabled: prefs.getBool('floatingLyricsEnabled') ?? false,
      floatingLyricsLocked: prefs.getBool('floatingLyricsLocked') ?? false,
      floatingLyricsTextColor:
          prefs.getInt('floatingLyricsTextColor') ?? 0xFFFFFFFF,
      floatingLyricsUnplayedColor:
          prefs.getInt('floatingLyricsUnplayedColor') ?? 0,
      floatingLyricsOpacity: prefs.getInt('floatingLyricsOpacity') ?? 100,
      floatingLyricsFontScale: prefs.getInt('floatingLyricsFontScale') ?? 100,
      floatingLyricsSecondaryScale:
          prefs.getInt('floatingLyricsSecondaryScale') ?? 88,
      floatingLyricsShowTranslation:
          prefs.getBool('floatingLyricsShowTranslation') ?? true,
      floatingLyricsShowNextLine:
          prefs.getBool('floatingLyricsShowNextLine') ?? false,
      floatingLyricsShowRomanization:
          prefs.getBool('floatingLyricsShowRomanization') ?? false,
      floatingLyricsShowBackground:
          prefs.getBool('floatingLyricsShowBackground') ?? true,
      floatingLyricsHideWhenPaused:
          prefs.getBool('floatingLyricsHideWhenPaused') ?? false,
      floatingLyricsHideInLandscape:
          prefs.getBool('floatingLyricsHideInLandscape') ?? false,
      landscapeBarSize: prefs.getInt('landscapeBarSize') ?? 1,
      miniBarLockPortrait:
          prefs.getBool('miniBarLockPortrait') ?? false,
      miniBarLockLandscape:
          prefs.getBool('miniBarLockLandscape') ?? false,
      floatingLyricsWidthPercent:
          prefs.getInt('floatingLyricsWidthPercent') ?? 92,
      floatingLyricsUseLyricFont:
          prefs.getBool('floatingLyricsUseLyricFont') ?? false,
      statusBarLyricsEnabled: prefs.getBool('statusBarLyricsEnabled') ?? false,
      bluetoothLyricsEnabled: prefs.getBool('bluetoothLyricsEnabled') ?? false,
      bluetoothLyricsAutoEnabled:
          prefs.getBool('bluetoothLyricsAutoEnabled') ?? false,
      bluetoothAutoResumeEnabled:
          prefs.getBool('bluetoothAutoResumeEnabled') ?? false,
      autoPlayOnLaunch: prefs.getBool('autoPlayOnLaunch') ?? false,
      appLockEnabled: prefs.getBool('appLockEnabled') ?? false,
      simultaneousPlaybackEnabled:
          prefs.getBool('simultaneousPlaybackEnabled') ?? false,
      floatingLyricsX: prefs.getInt('floatingLyricsX') ?? 0,
      floatingLyricsY: prefs.getInt('floatingLyricsY') ?? 96,
      watchLinkageEnabled: prefs.getBool('watchLinkageEnabled') ?? true,
      watchLinkTransferMode: prefs.getString('watchLinkTransferMode') ?? 'ask',
      watchLinkAutoTransfer: prefs.getBool('watchLinkAutoTransfer') ?? false,
      watchLinkAskDate: prefs.getString('watchLinkAskDate') ?? '',
      watchLinkAskGranted: prefs.getBool('watchLinkAskGranted') ?? false,
      watchLinkCloudEnabled: prefs.getBool('watchLinkCloudEnabled') ?? true,
      watchLinkCloudKey: prefs.getString('watchLinkCloudKey') ?? '',
      dlnaRendererEnabled: prefs.getBool('dlnaRendererEnabled') ?? false,
      dlnaRendererName: prefs.getString('dlnaRendererName') ?? '',
      showRealSourceName: prefs.getBool('showRealSourceName') ?? false,
      removeFileOnDelete: prefs.getBool('removeFileOnDelete') ?? false,
      customBackground: CustomBackground(
        enabled: prefs.getBool('customBackgroundEnabled') ?? false,
        imagePath: prefs.getString('customBackgroundImagePath') ?? '',
        mediaType: WallpaperMediaType
            .values[prefs.getInt('customBackgroundMediaType') ?? 0],
        motionVideoPath:
            prefs.getString('customBackgroundMotionVideoPath') ?? '',
        blur: prefs.getInt('customBackgroundBlur') ?? 20,
        opacity: prefs.getInt('customBackgroundOpacity') ?? 100,
        maskAlpha: prefs.getInt('customBackgroundMaskAlpha') ?? 40,
        scale: prefs.getInt('customBackgroundScale') ?? 100,
        translateX: prefs.getInt('customBackgroundTranslateX') ?? 0,
        translateY: prefs.getInt('customBackgroundTranslateY') ?? 0,
        landscapeScale: prefs.getInt('customBackgroundLandscapeScale') ?? 100,
        landscapeTranslateX:
            prefs.getInt('customBackgroundLandscapeTranslateX') ?? 0,
        landscapeTranslateY:
            prefs.getInt('customBackgroundLandscapeTranslateY') ?? 0,
        textMode: WallpaperTextColor
            .values[prefs.getInt('customBackgroundTextMode') ?? 0],
        widgetAlpha: prefs.getInt('customBackgroundWidgetAlpha') ?? 30,
      ),
    );
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
