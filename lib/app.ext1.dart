part of 'app.dart';

extension _XianYuAppStatePart1 on _XianYuAppState {
  /// 壁纸预缓存：只在路径变化时执行一次。
  /// 原实现每次 build 都往 post-frame 挂一次 precacheImage，而音效页
  /// 拖动滑杆会连续提交设置、根 widget 随之反复重建；壁纸文件一旦缺失
  /// （壁纸缓存淘汰/手动删除），每帧都会重试解码同一个不存在的文件，
  /// PathNotFoundException 经 FlutterError.onError 记成 FATAL，形成
  /// 「297 条致命崩溃」日志风暴。这里改为：路径未变不重试、文件不存在
  /// 不发起解码、解码失败由 onError 静默吞掉（不落到 FlutterError）。
  void _precacheWallpaper(String path) {
    if (path.isEmpty || _precachedBgPath == path) return;
    _precachedBgPath = path;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        if (!await File(path).exists()) return;
      } catch (e) {
        AppLog.debug('ui', '检查壁纸文件失败: $e');
        return;
      }
      if (!mounted) return;
      precacheImage(
        FileImage(File(path)),
        context,
        onError: (_, _) {},
      ).catchError((Object e) {
        AppLog.debug('ui', '壁纸预缓存失败: $e');
      });
    });
  }

  /// 开启应用锁时置锁定态并自动弹验证。
  void _maybeRequireAppLock() {
    final enabled =
        ref.read(settingsProvider).valueOrNull?.appLockEnabled ?? false;
    if (!enabled) return;
    if (!_appLocked && mounted) {
      _setState(() {
        _appLocked = true;
        _appLockAuthFailed = false;
      });
    }
    unawaited(guardFuture(_authenticateAppLock(), tag: 'lib/app.ext1.dart:44'));
  }

  Future<void> _authenticateAppLock() async {
    if (_appLockAuthInFlight) return;
    _appLockAuthInFlight = true;
    if (_appLockAuthFailed && mounted) {
      _setState(() => _appLockAuthFailed = false);
    }
    final ok = await AppLock.authenticate();
    _appLockAuthInFlight = false;
    if (!mounted) return;
    if (ok && _appLocked) {
      _setState(() {
        _appLocked = false;
        _appLockAuthFailed = false;
      });
    } else if (_appLocked) {
      _setState(() => _appLockAuthFailed = true);
    }
  }

  Future<void> _runStartupAfterConsent(WidgetRef ref) async {
    var navContext = appNavigatorKey.currentContext;
    if (navContext == null) {
      // 导航器尚未挂载：有界等待（最多约 10 秒），避免 post-frame 递归无限重试
      for (var i = 0; i < 100 && mounted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        navContext = appNavigatorKey.currentContext;
        if (navContext != null) break;
      }
    }
    if (navContext == null || !mounted) {
      AppLog.warn('startup', '等待导航上下文超时，跳过启动后置流程');
      return;
    }
    if (!navContext.mounted) return;
    final agreed = await ensurePrivacyConsent(navContext);
    if (!agreed || !mounted) return;
    ref.read(accountApiProvider).reportAppOpen();
    unawaited(
      guardFuture(runStartupVersionChecks(ref), tag: 'lib/app.ext1.dart:84'),
    );
  }

  ColorScheme _schemeWithExactAccent({
    required Color accent,
    required Brightness brightness,
  }) {
    final dark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    );
    final hsl = HSLColor.fromColor(accent);
    var primary = accent;
    if (dark && hsl.lightness < 0.4) {
      primary = hsl.withLightness(0.5).toColor();
    }
    Color onOf(Color c) =>
        c.computeLuminance() > 0.55 ? const Color(0xFF1F1F1F) : Colors.white;
    final primaryContainer = dark
        ? Color.lerp(primary, Colors.black, 0.55)!
        : Color.lerp(primary, Colors.white, 0.85)!;
    final onPrimaryContainer = dark
        ? Color.lerp(primary, Colors.white, 0.8)!
        : Color.lerp(primary, Colors.black, 0.45)!;
    final secondary = hsl
        .withSaturation((hsl.saturation * 0.45).clamp(0.0, 1.0))
        .toColor();
    final secondaryContainer = dark
        ? Color.lerp(secondary, Colors.black, 0.5)!
        : Color.lerp(secondary, Colors.white, 0.85)!;
    final onSecondaryContainer = dark
        ? Color.lerp(secondary, Colors.white, 0.75)!
        : Color.lerp(secondary, Colors.black, 0.4)!;
    return base.copyWith(
      primary: primary,
      onPrimary: onOf(primary),
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      inversePrimary: dark ? onPrimaryContainer : primary,
      secondary: secondary,
      onSecondary: onOf(secondary),
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: onSecondaryContainer,
      tertiary: primary,
      onTertiary: onOf(primary),
      tertiaryContainer: primaryContainer,
      onTertiaryContainer: onPrimaryContainer,
    );
  }
}
