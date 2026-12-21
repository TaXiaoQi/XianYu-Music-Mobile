import 'dart:async' show Timer, unawaited;
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/settings.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/core/developer_mode.dart';
import '../../src/core/platform_caps.dart';
import '../../src/navigation/shell.dart'
    show HideMiniBar, landscapeSettingsCategoryProvider;
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/landscape_page_fade.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_types.dart';
import '../../src/responsive/landscape.dart';
import '../about/about_page.dart';
import '../account/account_page.dart';
import '../cloud/cloud_bind_page.dart';
import '../cloud/cloud_folder_picker_page.dart';
import '../cloud/cloud_password_login_page.dart';
import '../cloud/cloud_webview_fields_login_page.dart';
import '../feedback/feedback_page.dart';
import '../tools/audio_convert_page.dart';
import 'batch_rename_page.dart';
import '../tools/audio_trim_page.dart';
import '../tools/qmc_decrypt_page.dart';
import '../plugin/plugin_page.dart';
import '../theme/theme_center_page.dart';
import '../wallpaper/wallpaper_center_page.dart';
import 'account_settings_page.dart';
import 'nav_manage_page.dart';
import 'settings_category_page.dart';
import '../../src/core/async_guard.dart';

part 'settings_page.widgets.dart';
part 'settings_page.ext1.dart';
part 'settings_page.ext2.dart';
part 'settings_page.ext3.dart';

part 'settings_page.widgets.settingsSearchItems1.dart';
part 'settings_page.widgets.settingsSearchItems2.dart';
part 'settings_page.widgets.settingsSearchItems3.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> with HideMiniBar {
  void _setState(VoidCallback fn) => setState(fn);

  String _query = '';

  final _searchCtrl = TextEditingController();

  final Map<String, GlobalKey> _tileKeys = {};

  String? _lastCenteredSel;

  /// 横屏左列宽：默认/下限与主 rail 一致（210），拖拽宽度防抖持久化
  static const _navWidthKey = 'landscape.settingsNavWidth';

  double _navWidth = 210;

  Timer? _navWidthPersistTimer;

  @override
  void initState() {
    super.initState();
    unawaited(
      guardFuture(
        _restoreNavWidth(),
        tag: 'lib/pages/settings/settings_page.dart:81',
      ),
    );
  }

  /// 横屏子页面板 → 父分类：面板标题可点返回上一级（左列高亮随 sel 恢复）
  static const Map<String, String> _panelParent = {
    '/nav-manage': '/settings/appearance',
    '/theme': '/settings/appearance',
    '/wallpaper': '/settings/appearance',
    '/cloud': '/settings/account',
    '/account': '/settings/account',
    '/audio-convert': '/settings/tools',
    '/audio-trim': '/settings/tools',
    '/qmc-decrypt': '/settings/tools',
    '/batch-rename': '/settings/tools',
  };

  @override
  void dispose() {
    _searchCtrl.dispose();
    // 拖完立刻退出的场景：取消防抖并直接落盘
    _navWidthPersistTimer?.cancel();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setDouble(_navWidthKey, _navWidth),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDeveloperMode = ref.watch(developerModeProvider);
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    final groups = _buildGroups(isDeveloperMode, hasPlugin);

    return LandscapeGate(
      portrait: _buildPortrait(context, groups),
      landscape: _buildLandscape(context, groups),
    );
  }

  static List<(String, List<_CategoryEntry>)> get _groups => [
    (
      tr('账号'),
      [
        _CategoryEntry(
          tr('账号'),
          Icons.account_circle_outlined,
          tr('服务端设置、手动同步、自动同步'),
          '/settings/account',
        ),
      ],
    ),
    (
      tr('偏好'),
      [
        _CategoryEntry(
          tr('常规'),
          Icons.tune,
          tr('语言、反馈、常亮、存储'),
          '/settings/general',
        ),
        _CategoryEntry(
          tr('外观'),
          Icons.palette_outlined,
          tr('主题、主题色、壁纸、液态玻璃、导航栏'),
          '/settings/appearance',
        ),
        _CategoryEntry(
          tr('歌词'),
          Icons.lyrics_outlined,
          tr('歌词显示、桌面歌词窗'),
          '/settings/lyrics',
        ),
      ],
    ),
    (
      tr('联动'),
      [
        _CategoryEntry(
          tr('腕上联动'),
          Icons.watch_outlined,
          tr('手表遥控、云端兜底、传递策略'),
          '/settings/watch',
        ),
        _CategoryEntry(
          tr('桌面联动'),
          Icons.computer_outlined,
          tr('扫描并遥控同一局域网的电脑端播放'),
          '/settings/desktop',
        ),
        _CategoryEntry(
          tr('DLNA 投放'),
          Icons.cast_outlined,
          tr('投放歌曲到电视、音箱等 DLNA 设备'),
          '/settings/dlna',
        ),
      ],
    ),
    (
      tr('播放'),
      [
        _CategoryEntry(
          tr('工具'),
          Icons.build_outlined,
          tr('音频转换、剪辑、解密、重命名'),
          '/settings/tools',
        ),
        _CategoryEntry(
          tr('播放'),
          Icons.play_circle_outline,
          tr('音量、双击播放、播放行为、输出'),
          '/settings/playback',
        ),
        _CategoryEntry(
          tr('插件'),
          Icons.library_music_outlined,
          tr('插件：导入、启用、更新、卸载'),
          // 插件管理 cover 页：/plugin 已是 shell 第三分支页签，
          // push 分支路径会与分支页 pageKey 撞车（Navigator
          // keyReservation 断言），管理页一律走 /plugin-manage
          '/plugin-manage',
        ),
        _CategoryEntry(
          tr('下载'),
          Icons.download_outlined,
          tr('音质、路径、并发、嵌入'),
          '/settings/download',
        ),
      ],
    ),
    (
      tr('系统'),
      [
        _CategoryEntry(
          tr('高级设置'),
          Icons.settings_suggest_outlined,
          // iOS 无预测返回手势（系统接管侧滑返回），副标题不提
          tr(PlatformCaps.isAndroid ? '应用备份、日志、预测返回' : '应用备份、日志'),
          '/settings/advanced',
        ),
        _CategoryEntry(
          tr('意见反馈'),
          Icons.feedback_outlined,
          tr('向我们反馈问题与建议'),
          '/feedback',
        ),
        _CategoryEntry(tr('关于'), Icons.info_outline, tr('版本信息、项目主页'), '/about'),
      ],
    ),
  ];
}
