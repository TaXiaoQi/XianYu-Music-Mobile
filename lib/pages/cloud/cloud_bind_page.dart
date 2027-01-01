import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/cloud/cloud_credentials_store.dart';
import '../../src/cloud/cloud_folder_selection_store.dart';
import '../../src/cloud/cloud_provider.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_types.dart';
import '../../src/theme/app_colors.dart';
import '../../src/i18n/i18n.dart';
import '../../src/navigation/shell.dart'
    show
        landscapeSettingsCategoryProvider,
        landscapeDetailProvider,
        LandscapeCloudPickerDetail;
import '../../src/ui/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/ui/glass_settings.dart';
import '../../src/ui/predictive_dialog_route.dart';

/// 网盘绑定页：支持网盘列表 + 已绑定账号管理。
///
/// 绑定入口按 [CloudProvider.loginKind] 路由到对应登录页（WebView /
/// 账密 / 扫码），不做盘名硬编码；每盘支持多账号。
/// 横屏设置面板内以 embedded 模式嵌入（裸 ListView，标题由面板宿主
/// 统一带 head 位绘制，导航栏管理同款）
class CloudBindPage extends ConsumerStatefulWidget {
  const CloudBindPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<CloudBindPage> createState() => _CloudBindPageState();
}

class _CloudBindPageState extends ConsumerState<CloudBindPage> {
  Map<String, List<CloudAccount>> _accounts = const {};
  // 每账号已选文件夹数（providerId|accountId → n），行内小字展示。
  Map<String, int> _folderCounts = const {};
  bool _loading = true;
  late final CloudCredentialsStore _credentialsStore;

  @override
  void initState() {
    super.initState();
    _credentialsStore = ref.read(cloudCredentialsStoreProvider);
    // 凭据落盘即自动刷新：登录同步后台导入绑定后，页面无需重启即跟随
    _credentialsStore.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    _credentialsStore.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final map = <String, List<CloudAccount>>{};
    final counts = <String, int>{};
    for (final p in ref.read(cloudProvidersProvider)) {
      if (!p.bindable) continue; // 已下架绑定入口的盘不加载账号
      final list = await ref
          .read(cloudCredentialsStoreProvider)
          .accountsFor(p.id);
      map[p.id] = list;
      for (final a in list) {
        final paths = await ref
            .read(cloudFolderSelectionStoreProvider)
            .pathsFor(p.id, a.accountId);
        if (paths.isNotEmpty) {
          counts['${p.id}|${a.accountId}'] = paths.length;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _accounts = map;
      _folderCounts = counts;
      _loading = false;
    });
  }

  String _kindLabel(CloudLoginKind kind) => switch (kind) {
    CloudLoginKind.webviewCookie || CloudLoginKind.webviewToken => tr('网页登录'),
    CloudLoginKind.httpPassword || CloudLoginKind.webviewFields => tr('账号密码'),
    CloudLoginKind.smsPassword => tr('手机号 + 验证码'),
    CloudLoginKind.qrCode => tr('扫码登录'),
  };

  Future<void> _openLogin(CloudProvider p) async {
    final kind = p.loginKind;
    if (widget.embedded &&
        ref.read(landscapeSettingsCategoryProvider) != null &&
        (kind == CloudLoginKind.httpPassword ||
            kind == CloudLoginKind.smsPassword ||
            kind == CloudLoginKind.webviewFields)) {
      // 设置面板嵌入：账密/短信登录切到右侧容器子面板，成功后由登录页
      // 切回本面板。详情面板嵌入（设置面板未开）无子面板可切，落到底部
      // 全屏推登录页；扫码/网页登录两种语境均全屏推页
      ref.read(landscapeSettingsCategoryProvider.notifier).state =
          '/cloud-login/${p.id}';
      return;
    }
    Future<void> future;
    if (kind == CloudLoginKind.webviewCookie ||
        kind == CloudLoginKind.webviewToken) {
      // 网页登录为主，页内「填 Cookie」按钮兜底（与阿里同形态）。
      future = context.push('/cloud/webview-login/${p.id}');
    } else if (kind == CloudLoginKind.webviewFields) {
      // 自绘账密 + WebView 过盾执行（UC CAS 逆向通道）。
      future = context.push('/cloud/fields-webview-login/${p.id}');
    } else if (kind == CloudLoginKind.qrCode) {
      future = context.push('/cloud/qrcode-login/${p.id}');
    } else {
      // 账密/短信表单（支持 Cookie 模式的盘会在页内自动出切换）。
      future = context.push('/cloud/password-login/${p.id}');
    }
    await future;
    if (!mounted) return;
    _reload();
  }

  Future<void> _unbind(CloudAccount a) async {
    final ok = await showPredictiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('解除绑定')),
        content: Text(tr('确定要解绑 {name} 吗？', {'name': a.nickname})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('解绑')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref
        .read(cloudCredentialsStoreProvider)
        .removeAccount(a.provider, a.accountId);
    if (!mounted) return;
    showXianYuToast(context, tr('已解绑'));
    _reload();
  }

  /// 打开文件夹选择：浏览该账号网盘目录，多选文件夹路径保存。
  /// 选中结果供后续网盘音乐扫描/入库消费。
  Future<void> _openFolderPicker(CloudAccount a) async {
    if (widget.embedded &&
        ref.read(landscapeSettingsCategoryProvider) != null) {
      // 设置面板嵌入：选文件夹切到右侧容器子面板，保存后由选择页切回
      // 本面板（宿主重建即刷新已选数）
      ref.read(landscapeSettingsCategoryProvider.notifier).state =
          '/cloud-folders/${a.provider}?account=${Uri.encodeComponent(a.accountId)}';
      return;
    }
    if (widget.embedded) {
      // 详情面板嵌入：切到网盘选文件夹详情面板，保存后收起回宿主面板
      ref
          .read(landscapeDetailProvider.notifier)
          .state = LandscapeCloudPickerDetail(
        providerId: a.provider,
        accountId: a.accountId,
      );
      return;
    }
    await context.push(
      '/cloud/folder-picker/${a.provider}?account=${a.accountId}',
    );
    if (!mounted) return;
    _reload(); // 返回后刷新行内已选数
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.embedded) {
      // 与 NavManagePage.embedded 同款：裸 ListView，面板宿主统一带出
      // 标题；顶距自垫栏高，滚动内容从宿主顶栏下穿过被实时模糊
      final panelBand = landscapePanelBand(context, ref);
      return RepaintBoundary(
        child: ListView(
          key: const PageStorageKey('cloud-bind-panel'),
          padding: EdgeInsets.fromLTRB(16, panelBand + 8, 16, 40),
          children: [
            _LinkImportCard(),
            const SizedBox(height: 24),
            _sectionTitle(context, tr('支持网盘')),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              for (final p in ref.read(cloudProvidersProvider))
                if (p.bindable) ...[
                  _providerCard(context, p, scheme),
                  const SizedBox(height: 10),
                ],
          ],
        ),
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
              children: [
                _LinkImportCard(),
                const SizedBox(height: 24),
                _sectionTitle(context, tr('支持网盘')),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  for (final p in ref.read(cloudProvidersProvider))
                    if (p.bindable) ...[
                      _providerCard(context, p, scheme),
                      const SizedBox(height: 10),
                    ],
              ],
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('网盘')),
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

  Widget _providerCard(
    BuildContext context,
    CloudProvider p,
    ColorScheme scheme,
  ) {
    final accounts = _accounts[p.id] ?? const [];
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.displayName,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _kindLabel(p.loginKind),
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.75,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _openLogin(p),
                  child: Text(accounts.isEmpty ? tr('绑定') : tr('添加账号')),
                ),
              ],
            ),
          ),
          for (var i = 0; i < accounts.length; i++) ...[
            Divider(
              height: 1,
              indent: 16,
              endIndent: 16,
              thickness: 0.5,
              color: scheme.onSurface.withValues(alpha: 0.08),
            ),
            _accountRow(context, accounts[i], scheme),
          ],
          if (accounts.isNotEmpty) const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _accountRow(BuildContext context, CloudAccount a, ColorScheme scheme) {
    // 账号行只显示云盘昵称（无昵称才退 accountId 那串标识）——
    // accountId 是内部凭据标识，对用户无意义。
    final title = a.nickname.isEmpty ? a.accountId : a.nickname;
    final folderCount = _folderCounts['${a.provider}|${a.accountId}'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
                if (folderCount != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    tr('已选 {n} 个文件夹', {'n': '$folderCount'}),
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: () => _openFolderPicker(a),
            icon: Icon(
              Icons.folder_open_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            tooltip: tr('选择文件夹'),
          ),
          IconButton(
            onPressed: () => _unbind(a),
            icon: Icon(Icons.link_off_rounded, size: 20, color: scheme.error),
            tooltip: tr('解绑'),
          ),
        ],
      ),
    );
  }
}

class _LinkImportCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/cloud/link-import'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 22, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('分享链接导入'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('粘贴网盘分享链接，播放或转存分享内的音乐'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
