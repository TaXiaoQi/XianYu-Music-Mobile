import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/settings.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/system_ui.dart';
import '../../src/player/mv_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/responsive/landscape.dart';
import '../../src/navigation/shell.dart' show isLandscapeProvider;
import '../../src/widgets/predictive_cover_return.dart';
import '../../src/ui/press_scale.dart';
import '../../src/ui/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import '../../src/navigation/routes.dart'
    show playerNavigatorKey, coverPageRoute;
import '../../src/theme/theme_icon.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/cover_hero.dart';
import '../../src/widgets/auto_hide_chrome.dart';
import 'dart:async';
import '../../src/core/application_logger.dart';
import 'player_page.dart';
import '../../src/ui/blur_budget.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/analytics/recommend_events.dart';
import '../../src/player/spatial_audio.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/effects/sound_effect_provider.dart';
import '../../src/download/download_provider.dart';
import '../effects/effects_page.dart';
import 'comment_sheet.dart';
import '../../src/player/sleep_timer.dart';
import '../../src/player/sleep_timer_sheet.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';

part 'player_page.traditional.ext1.dart';
part 'player_page.traditional.ext2.dart';
part 'player_page.traditional.ext3.dart';

class PlayerShell extends StatelessWidget {
  const PlayerShell({
    super.key,
    this.current,
    this.isLandscape = false,
    this.top = _noSlots,
    required this.flexible,
    this.bottom = _noSlots,
    this.overlay,
  });

  static const List<Widget> _noSlots = [];

  final QueueItem? current;

  final bool isLandscape;

  final List<Widget> top;

  final Widget flexible;

  final List<Widget> bottom;

  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        top: true,
        // 底部不再吃满安全区：与主页底栏同款下沉（8px + 安全区折扣，
        // 三键导航不打折整条让出），控制区贴向屏幕底，Home 横条区仍留间隙
        bottom: false,
        left: !isLandscape,
        right: !isLandscape,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: 8 + chromeBottomSink(MediaQuery.paddingOf(context).bottom),
          ),
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    return Stack(
      children: [
        Column(
          children: [
            ...top,
            Expanded(child: flexible),
            ...bottom,
          ],
        ),
        ?overlay,
      ],
    );
  }
}

class TraditionalPlayerLayout extends ConsumerStatefulWidget {
  const TraditionalPlayerLayout({
    super.key,
    required this.notifier,
    required this.current,
    this.chromeVisible = true,
    this.mvEnabled = false,
    this.mvLoading = false,
    this.mvReady = false,
    this.mvPhase = '',
    this.mvBufferedSec = 0,
    this.mvSupported = false,
    this.onToggleMv,
    this.onHideMvChanged,
    this.onContentAreaTap,
  });
  final PlayerNotifier notifier;
  final QueueItem? current;

  final bool chromeVisible;

  final bool mvEnabled;

  final bool mvLoading;

  final bool mvReady;

  final String mvPhase;

  final int mvBufferedSec;

  final bool mvSupported;
  final VoidCallback? onToggleMv;

  final ValueChanged<bool>? onHideMvChanged;

  /// 横屏点击收起顶栏/底栏：内容区空白处点击回调（null=关闭）
  final VoidCallback? onContentAreaTap;

  @override
  ConsumerState<TraditionalPlayerLayout> createState() =>
      TraditionalPlayerLayoutState();
}

class TraditionalPlayerLayoutState
    extends ConsumerState<TraditionalPlayerLayout>
    with SingleTickerProviderStateMixin {
  void setPageState(VoidCallback fn) => setState(fn);

  bool showLyrics = false;

  bool _wasLandscape = false;

  bool _wasMvReady = false;

  bool? _reportedHideMv;

  bool lyricsViewHasRomaji = false;

  final GlobalKey lyricsKey = GlobalKey();

  String _coverLyricAlign = 'left';

  String _coverSizeTier = 'large';

  late final PageController _pageController;

  final bool _flashOn = false;

  late final AnimationController _eq;

  @override
  void initState() {
    super.initState();
    _loadCoverAppearancePrefs();
    _eq = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _pageController = PageController(initialPage: 0);
  }

  @override
  void dispose() {
    _eq.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    _syncEq(isPlaying);
    final isLandscape = ref.watch(isLandscapeProvider);
    final mvReady = ref.watch(mvProvider.select((s) => s.ready));
    if (!isLandscape && _wasLandscape) {
      _wasLandscape = false;
      if (showLyrics) {
        showLyrics = false;
        ref.read(predictiveCoverReturnProvider).lyricsActive.value = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pageController.jumpToPage(0);
        });
      }
    } else {
      _wasLandscape = isLandscape;
    }
    if (!mvReady && _wasMvReady && !isLandscape && showLyrics) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _pageController.hasClients &&
            _pageController.page != 1) {
          _pageController.jumpToPage(1);
        }
      });
    }
    if (mvReady && !_wasMvReady && showLyrics) {
      showLyrics = false;
      ref.read(predictiveCoverReturnProvider).lyricsActive.value = false;
    }
    _wasMvReady = mvReady;
    final hideMv = mvReady && showLyrics && !isLandscape;
    if (_reportedHideMv != hideMv) {
      _reportedHideMv = hideMv;
      final onHideMvChanged = widget.onHideMvChanged;
      if (onHideMvChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) onHideMvChanged(hideMv);
        });
      }
    }
    return LandscapeGate.sequential(
      portrait: _buildTraditionalPortrait(context, current),
      landscape: _buildTraditionalLandscape(context, current),
    );
  }

  static void showLyricAdjustMenu(
    BuildContext context,
    WidgetRef ref, {
    required bool hasRomaji,
    bool showAlign = true,
  }) {
    showSheetDialog<void>(
      context,
      (_) => LyricsAdjustDialog(hasRomaji: hasRomaji, showAlign: showAlign),
    );
  }

  static Widget buildAlignSegmented(
    BuildContext ctx,
    String align,
    SettingsNotifier notifier,
  ) {
    final scheme = Theme.of(ctx).colorScheme;
    const labels = [('left', '左'), ('center', '中'), ('right', '右')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('歌词对齐'),
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final (value, label) in labels)
              Expanded(
                child: PressableScale(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      notifier.setLyricAlignment(value);
                    },
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: align == value
                            ? const Color(0xFFEC4141).withValues(alpha: 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: align == value
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: align == value
                              ? const Color(0xFFEC4141)
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  static Widget buildLyricMenuAction(
    BuildContext ctx, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return PressableScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              const Spacer(),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget buildLyricMenuSwitch(
    BuildContext ctx, {
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return PressableScale(
      child: InkWell(
        onTap: enabled ? () => onChanged(!value) : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: enabled ? scheme.onSurfaceVariant : scheme.outline,
              ),
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: enabled ? scheme.onSurface : scheme.outline,
                ),
              ),
              const Spacer(),
              // Material Switch（安卓/iOS 一致）：淡色轨道 + 圆形品牌色圆头，
              // 不用 CupertinoSwitch（iOS 上会变成整条饱和色胶囊）
              Switch(
                value: value,
                onChanged: enabled ? onChanged : null,
                activeThumbColor: const Color(0xFFEC4141),
                activeTrackColor: const Color(0xFFEC4141).withAlpha(70),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
