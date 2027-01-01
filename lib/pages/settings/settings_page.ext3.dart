import 'package:flutter/material.dart';
import '../../src/navigation/shell.dart' show landscapeSettingsCategoryProvider;
import '../../src/widgets/floating_search_bar.dart';
import '../../src/ui/press_scale.dart';
import '../../src/i18n/i18n.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_types.dart';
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
import 'storage_management_page.dart';
import 'settings_category_page.dart';
import 'settings_page.dart';

extension SettingsPageStatePart3 on SettingsPageState {
  /// 右面板标题：pill=true 悬浮态玻璃胶囊（与竖屏子页同形态），
  /// 子页面板（_panelParent）标题保留「‹」点击返回上级
  Widget panelTitle(
    BuildContext context,
    String sel,
    String title, {
    bool pill = false,
  }) {
    final isSub = _parentOf(sel) != null;
    final inner = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isSub) ...[
          Icon(
            Icons.arrow_back_ios_new,
            size: 14,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.72),
          ),
          const SizedBox(width: 7),
        ],
        Text(
          title,
          style: TextStyle(
            fontSize: pill ? 16 : 16,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
    final tappable = InkWell(
      onTap: isSub
          ? () => ref.read(landscapeSettingsCategoryProvider.notifier).state =
                _parentOf(sel)
          : null,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: pill ? 14 : 6, vertical: 4),
        child: inner,
      ),
    );
    if (!pill) return tappable;
    // 返回键与标题拆成两个独立气泡（左列头部行同款）：‹ 独立圆钮 +
    // 标题独立胶囊，不再挤在同一胶囊里；返回动作收进圆钮，标题
    // 胶囊与左列「设置」胶囊一致不可点
    final back = isSub
        ? PressableScale(
            pressScale: 0.88,
            child: XianyuIconButton(
              icon: Icons.arrow_back,
              onTap: () =>
                  ref.read(landscapeSettingsCategoryProvider.notifier).state =
                      _parentOf(sel),
            ),
          )
        : null;
    final titlePill = XianyuPill(
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          height: 40,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
    // 统一套 Row(min)：Row 主轴无界，胶囊内部 Align 在无界宽度下收
    // 内容宽；无上级面板的 titlePill 若直接落在 Align(topLeft) 的有界
    // 约束下，Align 会撑满整幅又变长条
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (back != null) ...[back, const SizedBox(width: 8)],
        titlePill,
      ],
    );
  }

  /// 参数化子面板的前缀标题：sel 带参数（/cloud-login/xxx），switch 精确
  /// 匹配不到，按前缀兜底
  String? prefixTitle(String sel) {
    if (sel.startsWith('/cloud-login/')) return tr('添加账号');
    if (sel.startsWith('/cloud-folders/')) return tr('选择文件夹');
    return null;
  }

  /// 上级面板：先精确表，再参数化前缀（登录/选文件夹都归属网盘面板）
  String? _parentOf(String sel) {
    final exact = SettingsPageState.panelParent[sel];
    if (exact != null) return exact;
    if (sel.startsWith('/cloud-login/') || sel.startsWith('/cloud-folders/')) {
      return '/cloud';
    }
    return null;
  }

  Widget? detailFor(String path) {
    // 参数化子面板：网盘登录 / 选择文件夹（provider、账号编码在 sel 里，
    // 由网盘面板内入口写入）
    if (path.startsWith('/cloud-login/')) {
      final providerId = path.split('/')[2];
      final p = cloudProviderById(ref, providerId);
      // 自绘账密 + WebView 页内提交范式（迅雷）用专用登录页。
      if (p?.loginKind == CloudLoginKind.webviewFields) {
        return CloudWebviewFieldsLoginPage(
          providerId: providerId,
          embedded: true,
        );
      }
      return CloudPasswordLoginPage(providerId: providerId, embedded: true);
    }
    if (path.startsWith('/cloud-folders/')) {
      final uri = Uri.parse(path);
      return CloudFolderPickerPage(
        providerId: uri.pathSegments[1],
        accountId: uri.queryParameters['account'] ?? '',
        embedded: true,
      );
    }
    return switch (path) {
      '/settings/account' => const AccountSettingsPage(embedded: true),
      '/settings/general' => const SettingsCategoryPage(
        category: SettingsCategory.general,
        embedded: true,
      ),
      '/settings/appearance' => const SettingsCategoryPage(
        category: SettingsCategory.appearance,
        embedded: true,
      ),
      '/settings/lyrics' => const SettingsCategoryPage(
        category: SettingsCategory.lyrics,
        embedded: true,
      ),
      '/settings/playback' => const SettingsCategoryPage(
        category: SettingsCategory.playback,
        embedded: true,
      ),
      '/settings/download' => const SettingsCategoryPage(
        category: SettingsCategory.download,
        embedded: true,
      ),
      '/settings/watch' => const SettingsCategoryPage(
        category: SettingsCategory.watch,
        embedded: true,
      ),
      '/settings/dlna' => const SettingsCategoryPage(
        category: SettingsCategory.dlna,
        embedded: true,
      ),
      '/settings/desktop' => const SettingsCategoryPage(
        category: SettingsCategory.desktop,
        embedded: true,
      ),
      '/settings/tools' => const SettingsCategoryPage(
        category: SettingsCategory.tools,
        embedded: true,
      ),
      '/settings/advanced' => const SettingsCategoryPage(
        category: SettingsCategory.advanced,
        embedded: true,
      ),
      '/plugin-manage' => const PluginPage(embedded: true),
      '/nav-manage' => const NavManagePage(embedded: true),
      '/storage-management' => const StorageManagementPage(embedded: true),
      '/theme' => const ThemeCenterPage(embedded: true),
      '/wallpaper' => const WallpaperCenterPage(embedded: true),
      '/feedback' => const FeedbackPage(embedded: true),
      '/about' => const AboutPage(embedded: true),
      // 网盘绑定 / 账号与安全：横屏改挂右面板容器（导航栏管理同款），
      // 不再推全屏路由
      '/cloud' => const CloudBindPage(embedded: true),
      '/account' => const AccountPage(panelEmbedded: true),
      // 工具子页：同上，横屏改挂右面板容器
      '/audio-convert' => const AudioConvertPage(embedded: true),
      '/audio-trim' => const AudioTrimPage(embedded: true),
      '/qmc-decrypt' => const QmcDecryptPage(embedded: true),
      '/batch-rename' => const BatchRenamePage(embedded: true),
      _ => null,
    };
  }

  bool isEmbeddable(String path) => detailFor(path) != null;

  String? titleOf(List<(String, List<CategoryEntry>)> groups, String path) {
    for (final (_, entries) in groups) {
      for (final e in entries) {
        if (e.path == path) return e.title;
      }
    }
    return null;
  }

  List<(String, List<CategoryEntry>)> buildGroups(
    bool isDeveloperMode,
    bool hasPlugin,
  ) {
    var groups = <(String, List<CategoryEntry>)>[
      ...SettingsPageState.settingsGroups,
    ];
    if (!hasPlugin) {
      groups = [
        for (final (header, entries) in groups)
          (
            header,
            [
              for (final e in entries)
                if (e.path != '/settings/download') e,
            ],
          ),
      ];
    }
    if (isDeveloperMode) {
      final systemIndex = groups.indexWhere((g) => g.$1 == '系统');
      if (systemIndex >= 0) {
        final (header, entries) = groups[systemIndex];
        groups[systemIndex] = (
          header,
          [
            ...entries,
            CategoryEntry(
              tr('调试'),
              Icons.bug_report_outlined,
              tr('调试模式：弹窗测试、退出调试'),
              '/debug',
            ),
          ],
        );
      }
    }
    return groups;
  }

  Widget sectionHeader(
    BuildContext context,
    String title, {
    bool compact = false,
  }) => Padding(
    padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 20, compact ? 12 : 16, 8),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
