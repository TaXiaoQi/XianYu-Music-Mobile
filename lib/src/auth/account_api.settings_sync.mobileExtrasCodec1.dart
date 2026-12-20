part of 'account_api.dart';

final List<_ExtraField> _mobileExtrasCodecPart1 = <_ExtraField>[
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
];
