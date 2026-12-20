part of 'app.dart';

extension _XianYuAppStatePart2 on _XianYuAppState {
  void _ensureThemes(
    int accent,
    bool predictiveBack,
    WallpaperTextColor textMode,
  ) {
    if (_cachedAccent == accent &&
        _cachedPredictiveBack == predictiveBack &&
        _cachedTextMode == textMode &&
        _lightTheme != null) {
      return;
    }
    _cachedAccent = accent;
    _cachedPredictiveBack = predictiveBack;
    _cachedTextMode = textMode;
    final seed = Color(accent);
    PageTransitionsTheme transitions() => PageTransitionsTheme(
      builders: {
        TargetPlatform.android: predictiveBack
            ? const PredictiveBackPageTransitionsBuilder(
                fallbackColor: Colors.transparent,
              )
            : const FadeForwardsPageTransitionsBuilder(
                backgroundColor: Colors.transparent,
              ),
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
      },
    );
    final lightTransitions = transitions();
    final darkTransitions = transitions();
    final lightScheme = _schemeWithExactAccent(
      accent: seed,
      brightness: Brightness.light,
    );
    final lightBase = ThemeData(
      colorScheme: lightScheme,
      scaffoldBackgroundColor: Colors.transparent,
      // 按压反馈统一交给 PressableScale 弹簧，去掉 Material 灰色 ink 框
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFF4F4F6),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: _toastTheme,
      pageTransitionsTheme: lightTransitions,
      useMaterial3: true,
    );
    _lightTheme = _applyWallpaperTextMode(
      lightBase,
      textMode,
      darkTheme: false,
    );
    final darkScheme = _schemeWithExactAccent(
      accent: seed,
      brightness: Brightness.dark,
    );
    _darkTheme = ThemeData(
      colorScheme: darkScheme.copyWith(
        surface: const Color(0xFF262626),
        surfaceContainerLowest: const Color(0xFF1f1f1f),
        surfaceContainerLow: const Color(0xFF262626),
        surfaceContainer: const Color(0xFF2c2c2c),
        surfaceContainerHigh: const Color(0xFF333333),
        surfaceContainerHighest: const Color(0xFF3a3a3a),
      ),
      scaffoldBackgroundColor: Colors.transparent,
      // 按压反馈统一交给 PressableScale 弹簧，去掉 Material 灰色 ink 框
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF222222),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFF303030),
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF333333),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      snackBarTheme: _toastTheme,
      pageTransitionsTheme: darkTransitions,
      useMaterial3: true,
    );
    _darkTheme = _applyWallpaperTextMode(
      _darkTheme!,
      textMode,
      darkTheme: true,
    );
  }

  ThemeData _applyWallpaperTextMode(
    ThemeData base,
    WallpaperTextColor mode, {
    required bool darkTheme,
  }) {
    if (mode == WallpaperTextColor.follow) return base;
    // 暗色字体只在浅色主题翻转容器：深色主题保持原生深容器浅字，与
    // wallpaperBlockFill 的深色主题恒深色块判定配套（壁纸模式深色适配）
    if (mode == WallpaperTextColor.dark && darkTheme) return base;
    final Color onSurface;
    final Color onSurfaceVariant;
    if (mode == WallpaperTextColor.light) {
      onSurface = const Color(0xFFFFFFFF);
      onSurfaceVariant = const Color(0xB3FFFFFF);
    } else {
      onSurface = const Color(0xE6000000);
      onSurfaceVariant = const Color(0x8A000000);
    }
    final ColorScheme containers;
    if (mode == WallpaperTextColor.light) {
      containers = base.colorScheme.copyWith(
        // surface 一并翻转：底部弹层 Material(color: surface) 等直接画
        // surface 的容器要与深容器/白字配套，否则白底白字
        surface: const Color(0xFF262626),
        surfaceContainerLowest: const Color(0xFF1f1f1f),
        surfaceContainerLow: const Color(0xFF262626),
        surfaceContainer: const Color(0xFF2c2c2c),
        surfaceContainerHigh: const Color(0xFF333333),
        surfaceContainerHighest: const Color(0xFF3a3a3a),
        // outline 一并翻转：歌曲行序号/拖拽把手等弱化文字跟字体颜色设置
        outline: const Color(0x99FFFFFF),
        // 分隔线/边框同步翻转，避免浅壁纸上残留深色线框
        outlineVariant: const Color(0x33FFFFFF),
      );
    } else {
      containers = base.colorScheme.copyWith(
        surfaceContainerLowest: const Color(0xFFFFFFFF),
        surfaceContainerLow: const Color(0xFFF7F7F8),
        surfaceContainer: const Color(0xFFEFEFF1),
        surfaceContainerHigh: const Color(0xFFE7E7EA),
        surfaceContainerHighest: const Color(0xFFDFDFE4),
        outline: const Color(0x73000000),
        outlineVariant: const Color(0x24000000),
      );
    }
    return base.copyWith(
      colorScheme: containers.copyWith(
        onSurface: onSurface,
        onSurfaceVariant: onSurfaceVariant,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: onSurface,
        displayColor: onSurface,
      ),
      iconTheme: IconThemeData(color: onSurface),
      // 亮色字体模式：文字全局染白，dialogTheme 仍是固定白底会白底白字
      // （更新弹窗等 AlertDialog 内容不可见），容器随 surfaceContainer 一起翻转
      dialogTheme: mode == WallpaperTextColor.light
          ? base.dialogTheme.copyWith(backgroundColor: const Color(0xFF333333))
          : base.dialogTheme,
    );
  }

  Locale? _localeFor(AppLanguage lang) => switch (lang) {
    AppLanguage.system => null,
    AppLanguage.zhCN => const Locale('zh'),
    AppLanguage.zhTW => const Locale('zh', 'TW'),
    AppLanguage.en => const Locale('en'),
  };

  I18nMode _i18nModeFor(AppLanguage lang) => switch (lang) {
    AppLanguage.zhCN => I18nMode.zhCn,
    AppLanguage.zhTW => I18nMode.zhTw,
    AppLanguage.en => I18nMode.en,
    AppLanguage.system => _modeForSystemLocale(),
  };
}
