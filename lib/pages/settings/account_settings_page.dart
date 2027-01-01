import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/auth/account_api.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/theme/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/json_safe.dart';
import '../../src/responsive/landscape.dart';
import '../../src/core/db_path.dart';
import '../../src/sync/sync_provider.dart';
import '../../src/sync/sync_v3_coordinator.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/playlist/playlist_store.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/plugin/plugin_subscriptions.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/ui/glass_settings.dart';
import '../../src/ui/predictive_dialog_route.dart';
import '../../src/widgets/user_avatar.dart';
import '../../src/i18n/i18n.dart';
import '../../src/navigation/shell.dart' show landscapeSettingsCategoryProvider;
import '../../src/settings/settings_native_service.dart';
import '../../src/trial/trial_card.dart';
part 'account_settings_page.sync.dart';

/// 子页入口：横屏改挂设置右面板容器（/cloud、/account 已注册为嵌入
/// 面板，导航栏管理同款），竖屏维持全屏路由推送
part 'account_settings_page.cards.status.dart';
part 'account_settings_page.cards.sync.dart';

class AccountSettingsPage extends ConsumerStatefulWidget {
  const AccountSettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AccountSettingsPage> createState() =>
      _AccountSettingsPageState();
}

class _AccountSettingsPageState extends ConsumerState<AccountSettingsPage> {
  Future<void> _confirmLogout() async {
    final ok = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('退出登录')),
        content: Text(tr('确定要退出当前账号吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('退出')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(authProvider.notifier).logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider.select((s) => s.user));

    final items = <Widget>[
      _sectionTitle(context, tr('账号状态')),
      _AccountStatusCard(
        user: user,
        onManage: () => _openSubPanel(context, ref, '/account'),
        onLogout: user != null ? _confirmLogout : null,
      ),
      const SizedBox(height: 24),
      _sectionTitle(context, tr('网盘')),
      const _CloudEntryCard(),
      const SizedBox(height: 24),
      if (user != null) ...[
        _sectionTitle(context, tr('手动同步')),
        const _ManualSyncCard(),
        const SizedBox(height: 24),
      ],
      if (user != null) ...[
        _sectionTitle(context, tr('自动同步')),
        const _AutoSyncCard(),
        const SizedBox(height: 24),
      ],
      _sectionTitle(context, tr('完整版')),
      const TrialCard(),
      const SizedBox(height: 24),
      _sectionTitle(context, tr('服务端设置')),
      const _ServerConfigCard(),
    ];

    if (widget.embedded) {
      // 横屏面板宿主顶栏覆盖式（悬浮/固定同构）：顶距自垫栏高，滚动
      // 内容从宿主顶栏下穿过被实时模糊
      final panelBand = landscapePanelBand(context, ref);
      return ListView(
        padding: EdgeInsets.fromLTRB(16, panelBand + 8, 16, 40),
        children: items,
      );
    }

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: RepaintBoundary(
        child: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                GlassTopBar.height(context),
                16,
                40 + MediaQuery.paddingOf(context).bottom,
              ),
              children: items,
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('账号')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          color: scheme.primary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
