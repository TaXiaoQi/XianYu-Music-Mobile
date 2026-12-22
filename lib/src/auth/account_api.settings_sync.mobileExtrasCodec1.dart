import '../core/settings.dart';
import 'account_api.settings_sync.extras.dart';

final List<ExtraField> mobileExtrasCodecPart1 = <ExtraField>[
  // --- 通用 / 列表 ---
  ExtraField(
    'enableScrollToTopButton',
    (s) => s.enableScrollToTopButton,
    (s, v) => s.copyWith(enableScrollToTopButton: bOf(v)),
  ),
  ExtraField(
    'showLyricsRomaji',
    (s) => s.showLyricsRomaji,
    (s, v) => s.copyWith(showLyricsRomaji: bOf(v)),
  ),
  ExtraField(
    'lyricBlur',
    (s) => s.lyricBlur,
    (s, v) => s.copyWith(lyricBlur: bOf(v)),
  ),
  ExtraField(
    'songClickAction',
    (s) => s.songClickAction,
    (s, v) => s.copyWith(songClickAction: sOf(v)),
  ),
  ExtraField(
    'enablePredictiveBack',
    (s) => s.enablePredictiveBack,
    (s, v) => s.copyWith(enablePredictiveBack: bOf(v)),
  ),
  ExtraField(
    'language',
    (s) => s.language.name,
    (s, v) =>
        s.copyWith(language: eOf(AppLanguage.values, v, AppLanguage.system)),
  ),
  ExtraField(
    'listSize',
    (s) => s.listSize.name,
    (s, v) => s.copyWith(listSize: eOf(ListSize.values, v, ListSize.medium)),
  ),
  ExtraField(
    'fontSize',
    (s) => s.fontSize.name,
    (s, v) =>
        s.copyWith(fontSize: eOf(AppFontSize.values, v, AppFontSize.system)),
  ),
  ExtraField(
    'uiScaleIndex',
    (s) => s.uiScaleIndex,
    (s, v) => s.copyWith(uiScaleIndex: iOf(v)),
  ),
  ExtraField(
    'uiScaleUnified',
    (s) => s.uiScaleUnified,
    (s, v) => s.copyWith(uiScaleUnified: bOf(v)),
  ),
  ExtraField(
    'uiScaleIndexLandscape',
    (s) => s.uiScaleIndexLandscape,
    (s, v) => s.copyWith(uiScaleIndexLandscape: iOf(v)),
  ),
  ExtraField(
    'hapticStrength',
    (s) => s.hapticStrength,
    (s, v) => s.copyWith(hapticStrength: iOf(v)),
  ),
  ExtraField(
    'performanceMode',
    (s) => s.performanceMode.name,
    (s, v) => s.copyWith(
      performanceMode: eOf(PerformanceMode.values, v, PerformanceMode.auto),
    ),
  ),
  ExtraField(
    'updateCheckMode',
    (s) => s.updateCheckMode,
    (s, v) => s.copyWith(updateCheckMode: sOf(v)),
  ),
  // --- 外观 / 玻璃质感 ---
  ExtraField(
    'liquidGlass',
    (s) => s.liquidGlass,
    (s, v) => s.copyWith(liquidGlass: bOf(v)),
  ),
  ExtraField(
    'playerLiquidGlass',
    (s) => s.playerLiquidGlass,
    (s, v) => s.copyWith(playerLiquidGlass: bOf(v)),
  ),
  ExtraField(
    'playerFlowingBackground',
    (s) => s.playerFlowingBackground,
    (s, v) => s.copyWith(playerFlowingBackground: bOf(v)),
  ),
  ExtraField(
    'frostedGlass',
    (s) => s.frostedGlass,
    (s, v) => s.copyWith(frostedGlass: bOf(v)),
  ),
  ExtraField(
    'frostedGlassLevel',
    (s) => s.frostedGlassLevel.name,
    (s, v) => s.copyWith(
      frostedGlassLevel: eOf(
        FrostedGlassLevel.values,
        v,
        FrostedGlassLevel.medium,
      ),
    ),
  ),
  ExtraField(
    'liquidGlassQuality',
    (s) => s.liquidGlassQuality.name,
    (s, v) => s.copyWith(
      liquidGlassQuality: eOf(
        LiquidGlassQuality.values,
        v,
        LiquidGlassQuality.medium,
      ),
    ),
  ),
  ExtraField(
    'playerStyle',
    (s) => s.playerStyle.name,
    (s, v) => s.copyWith(
      playerStyle: eOf(PlayerStyle.values, v, PlayerStyle.traditional),
    ),
  ),
  ExtraField(
    'immersiveCover',
    (s) => s.immersiveCover,
    (s, v) => s.copyWith(immersiveCover: bOf(v)),
  ),
  // --- 导航 / 布局 ---
  ExtraField(
    'floatingNavBar',
    (s) => s.floatingNavBar,
    (s, v) => s.copyWith(floatingNavBar: bOf(v)),
  ),
  ExtraField(
    'floatingSearchBar',
    (s) => s.floatingSearchBar,
    (s, v) => s.copyWith(floatingSearchBar: bOf(v)),
  ),
  ExtraField(
    'navShowPlugins',
    (s) => s.navShowPlugins,
    (s, v) => s.copyWith(navShowPlugins: bOf(v)),
  ),
  ExtraField(
    'navOrderPortrait',
    (s) => s.navOrderPortrait,
    (s, v) => s.copyWith(navOrderPortrait: lOf(v)),
  ),
  ExtraField(
    'navOrderLandscape',
    (s) => s.navOrderLandscape,
    (s, v) => s.copyWith(navOrderLandscape: lOf(v)),
  ),
  ExtraField(
    'navBarPosition',
    (s) => s.navBarPosition.name,
    (s, v) => s.copyWith(
      navBarPosition: eOf(NavBarPosition.values, v, NavBarPosition.bottom),
    ),
  ),
  ExtraField(
    'pageTransitionStyle',
    (s) => s.pageTransitionStyle.name,
    (s, v) => s.copyWith(
      pageTransitionStyle: eOf(
        PageTransitionStyle.values,
        v,
        PageTransitionStyle.cover,
      ),
    ),
  ),
  ExtraField(
    'landscapeTransitionEnabled',
    (s) => s.landscapeTransitionEnabled,
    (s, v) => s.copyWith(landscapeTransitionEnabled: bOf(v)),
  ),
  ExtraField(
    'sideBarExpandDirection',
    (s) => s.sideBarExpandDirection.name,
    (s, v) => s.copyWith(
      sideBarExpandDirection: eOf(
        SideBarExpandDirection.values,
        v,
        SideBarExpandDirection.down,
      ),
    ),
  ),
  ExtraField(
    'landscapeAutoHideChrome',
    (s) => s.landscapeAutoHideChrome,
    (s, v) => s.copyWith(landscapeAutoHideChrome: bOf(v)),
  ),
  ExtraField(
    'landscapeTapToHideChrome',
    (s) => s.landscapeTapToHideChrome,
    (s, v) => s.copyWith(landscapeTapToHideChrome: bOf(v)),
  ),
  ExtraField(
    'landscapeBarSize',
    (s) => s.landscapeBarSize,
    (s, v) => s.copyWith(landscapeBarSize: iOf(v)),
  ),
  ExtraField(
    'miniBarLockPortrait',
    (s) => s.miniBarLockPortrait,
    (s, v) => s.copyWith(miniBarLockPortrait: bOf(v)),
  ),
  ExtraField(
    'miniBarLockLandscape',
    (s) => s.miniBarLockLandscape,
    (s, v) => s.copyWith(miniBarLockLandscape: bOf(v)),
  ),
  // --- 歌词 ---
  ExtraField(
    'lyricAlignment',
    (s) => s.lyricAlignment,
    (s, v) => s.copyWith(lyricAlignment: sOf(v)),
  ),
  // --- 桌面歌词 ---
  ExtraField(
    'floatingLyricsEnabled',
    (s) => s.floatingLyricsEnabled,
    (s, v) => s.copyWith(floatingLyricsEnabled: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsLocked',
    (s) => s.floatingLyricsLocked,
    (s, v) => s.copyWith(floatingLyricsLocked: bOf(v)),
  ),
  ExtraField(
    'floatingLyricsTextColor',
    (s) => s.floatingLyricsTextColor,
    (s, v) => s.copyWith(floatingLyricsTextColor: iOf(v)),
  ),
  ExtraField(
    'floatingLyricsUnplayedColor',
    (s) => s.floatingLyricsUnplayedColor,
    (s, v) => s.copyWith(floatingLyricsUnplayedColor: iOf(v)),
  ),
  ExtraField(
    'lyricsPlayedColor',
    (s) => s.lyricsPlayedColor,
    (s, v) => s.copyWith(lyricsPlayedColor: iOf(v)),
  ),
  ExtraField(
    'lyricsUnplayedColor',
    (s) => s.lyricsUnplayedColor,
    (s, v) => s.copyWith(lyricsUnplayedColor: iOf(v)),
  ),
  ExtraField(
    'floatingLyricsOpacity',
    (s) => s.floatingLyricsOpacity,
    (s, v) => s.copyWith(floatingLyricsOpacity: iOf(v)),
  ),
];
