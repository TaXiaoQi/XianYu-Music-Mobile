import 'dart:async' show Timer, unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../src/core/developer_mode.dart';
import '../../src/core/platform_caps.dart';
import '../../src/navigation/shell.dart' show HideMiniBar;
import '../../src/plugin/plugin_provider.dart';
import '../../src/i18n/i18n.dart';
import '../../src/responsive/landscape.dart';
import '../../src/core/async_guard.dart';
import 'settings_page.ext1.dart';
import 'settings_page.ext2.dart';
import 'settings_page.ext3.dart';
import 'settings_page.widgets.dart';
export 'settings_page.ext1.dart';
export 'settings_page.ext2.dart';
export 'settings_page.ext3.dart';
export 'settings_page.widgets.dart';
export 'settings_page.widgets.settingsSearchItems1.dart';
export 'settings_page.widgets.settingsSearchItems2.dart';
export 'settings_page.widgets.settingsSearchItems3.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends ConsumerState<SettingsPage> with HideMiniBar {
  void setPageState(VoidCallback fn) => setState(fn);

  String query = '';

  final searchCtrl = TextEditingController();

  final Map<String, GlobalKey> tileKeys = {};

  String? lastCenteredSel;

  /// 横屏左列宽：默认/下限与主 rail 一致（210），拖拽宽度防抖持久化
  static const navWidthKey = 'landscape.settingsNavWidth';

  double navWidth = 210;

  Timer? navWidthPersistTimer;

  @override
  void initState() {
    super.initState();
    unawaited(
      guardFuture(
        restoreNavWidth(),
        tag: 'lib/pages/settings/settings_page.dart:55',
      ),
    );
  }

  /// 横屏子页面板 → 父分类：面板标题可点返回上一级（左列高亮随 sel 恢复）
  static const Map<String, String> panelParent = {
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
    searchCtrl.dispose();
    // 拖完立刻退出的场景：取消防抖并直接落盘
    navWidthPersistTimer?.cancel();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setDouble(navWidthKey, navWidth),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDeveloperMode = ref.watch(developerModeProvider);
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    final groups = buildGroups(isDeveloperMode, hasPlugin);

    return LandscapeGate(
      portrait: buildPortrait(context, groups),
      landscape: buildLandscape(context, groups),
    );
  }

  static List<(String, List<CategoryEntry>)> get settingsGroups => [
    (
      tr('账号'),
      [
        CategoryEntry(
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
        CategoryEntry(
          tr('常规'),
          Icons.tune,
          tr('语言、反馈、常亮、存储'),
          '/settings/general',
        ),
        CategoryEntry(
          tr('外观'),
          Icons.palette_outlined,
          tr('主题、主题色、壁纸、液态玻璃、导航栏'),
          '/settings/appearance',
        ),
        CategoryEntry(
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
        CategoryEntry(
          tr('腕上联动'),
          Icons.watch_outlined,
          tr('手表遥控、云端兜底、传递策略'),
          '/settings/watch',
        ),
        CategoryEntry(
          tr('桌面联动'),
          Icons.computer_outlined,
          tr('扫描并遥控同一局域网的电脑端播放'),
          '/settings/desktop',
        ),
        CategoryEntry(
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
        CategoryEntry(
          tr('工具'),
          Icons.build_outlined,
          tr('音频转换、剪辑、解密、重命名'),
          '/settings/tools',
        ),
        CategoryEntry(
          tr('播放'),
          Icons.play_circle_outline,
          tr('音量、双击播放、播放行为、输出'),
          '/settings/playback',
        ),
        CategoryEntry(
          tr('插件'),
          Icons.library_music_outlined,
          tr('插件：导入、启用、更新、卸载'),
          // 插件管理 cover 页：/plugin 已是 shell 第三分支页签，
          // push 分支路径会与分支页 pageKey 撞车（Navigator
          // keyReservation 断言），管理页一律走 /plugin-manage
          '/plugin-manage',
        ),
        CategoryEntry(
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
        CategoryEntry(
          tr('高级设置'),
          Icons.settings_suggest_outlined,
          // iOS 无预测返回手势（系统接管侧滑返回），副标题不提
          tr(PlatformCaps.isAndroid ? '应用备份、日志、预测返回' : '应用备份、日志'),
          '/settings/advanced',
        ),
        CategoryEntry(
          tr('意见反馈'),
          Icons.feedback_outlined,
          tr('向我们反馈问题与建议'),
          '/feedback',
        ),
        CategoryEntry(tr('关于'), Icons.info_outline, tr('版本信息、项目主页'), '/about'),
      ],
    ),
  ];
}
