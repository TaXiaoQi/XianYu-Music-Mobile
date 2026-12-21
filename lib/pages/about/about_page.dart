import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/auth/account_api.dart';
import '../../src/auth/server_models.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/developer_mode.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/settings.dart';
import '../../src/update/app_update.dart';
import '../../src/widgets/app_logo.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';

class AboutPage extends ConsumerStatefulWidget {
  const AboutPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  AboutConfig _config = const AboutConfig();
  bool _checkingUpdate = false;

  static const _debugTapTarget = 10;
  static const _debugTapHintStart = 7;
  static const _debugTapInterval = Duration(milliseconds: 1500);
  int _debugTapCount = 0;
  DateTime? _lastDebugTap;

  static List<(String, String)> get _developers => <(String, String)>[
    ('@ShenYichenCN', 'https://github.com/ShenYichenCN'),
    ('@TaXiaoQi', 'https://github.com/TaXiaoQi'),
  ];

  static List<AcknowledgementItem>
  get _defaultAcknowledgements => const <AcknowledgementItem>[
    AcknowledgementItem(name: '@Zencok', url: 'https://github.com/Zencok'),
    AcknowledgementItem(name: '@jay3-yy', url: 'https://github.com/jay3-yy'),
    AcknowledgementItem(name: '@QFDY-GZC', url: 'https://github.com/QFDY-GZC'),
  ];

  List<AcknowledgementItem> get _allAcknowledgements {
    final base = _config.acknowledgements.isNotEmpty
        ? _config.acknowledgements
        : _defaultAcknowledgements;
    final seen = <String>{};
    return base.where((it) => seen.add(it.name)).toList(growable: false);
  }

  static List<AcknowledgementItem> get _defaultReferenceProjects =>
      const <AcknowledgementItem>[
        AcknowledgementItem(
          name: '弦予音乐桌面端',
          url: 'https://github.com/TaXiaoQi/XianYu-Music-Desktop',
        ),
        AcknowledgementItem(
          name: 'BakaMusic',
          url: 'https://github.com/Zencok/BakaMusic',
        ),
        AcknowledgementItem(
          name: 'Xianyu',
          url: 'https://github.com/jay3-yy/Xianyu/releases',
        ),
        AcknowledgementItem(
          name: 'RawS',
          url: 'https://github.com/QFDY-GZC/RawS-Music',
        ),
      ];

  List<AcknowledgementItem> get _allReferenceProjects =>
      _config.referenceProjects.isNotEmpty
      ? _config.referenceProjects
      : _defaultReferenceProjects;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  void _handleVersionTap() {
    final now = DateTime.now();
    if (_lastDebugTap == null ||
        now.difference(_lastDebugTap!) > _debugTapInterval) {
      _debugTapCount = 0;
    }
    _lastDebugTap = now;
    _debugTapCount++;
    if (_debugTapCount >= _debugTapTarget) {
      _debugTapCount = 0;
      ref.read(developerModeProvider.notifier).enable();
      showXianYuToast(context, tr('已进入调试模式'));
      return;
    }
    if (_debugTapCount >= _debugTapHintStart) {
      showXianYuToast(
        context,
        tr('再点击 {n} 次即可进入调试模式', {'n': _debugTapTarget - _debugTapCount}),
      );
    }
  }

  Future<void> _loadConfig() async {
    final config = await ref.read(accountApiProvider).fetchAboutConfig();
    if (!mounted) return;
    setState(() => _config = config);
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      await checkAppUpdate(context, ref);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openUrl(String url) async => openExternalUrl(context, url);

  Future<void> _showItemsSheet(
    List<AcknowledgementItem> items, {
    required String title,
    required String subtitle,
    required String emptyText,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final chipItems = List<AcknowledgementItem>.from(items);
    return showSheetDialog<void>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            if (chipItems.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  emptyText,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final it in chipItems)
                    _DeveloperChip(
                      name: it.name,
                      url: it.url,
                      onOpen: _openUrl,
                    ),
                ],
              ),
            const SizedBox(height: 18),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(tr('知道了')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAcknowledgements(List<AcknowledgementItem> items) =>
      _showItemsSheet(
        items,
        title: tr('致谢名单'),
        subtitle: tr('感谢以下项目创意或功能的贡献者，排名不分先后'),
        emptyText: tr('暂无致谢名单'),
      );

  Future<void> _showReferenceProjects(List<AcknowledgementItem> items) =>
      _showItemsSheet(
        items,
        title: tr('参考项目'),
        subtitle: tr('本项目的开发借鉴了以下优秀开源项目，排名不分先后'),
        emptyText: tr('暂无参考项目'),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final links = <({IconData icon, String label, String url})>[
      if (_config.officialSiteUrl.isNotEmpty)
        (icon: Icons.language, label: tr('前往官网'), url: _config.officialSiteUrl),
      if (_config.joinGroupUrl.isNotEmpty)
        (icon: Icons.group, label: tr('加入群组'), url: _config.joinGroupUrl),
      if (_config.projectUrl.isNotEmpty)
        (icon: Icons.code, label: tr('开源地址'), url: _config.projectUrl),
    ];
    final portraitFloating =
        !widget.embedded &&
        MediaQuery.orientationOf(context) != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          _floatHost(
            portraitFloating || widget.embedded,
            ListView(
              padding: EdgeInsets.fromLTRB(
                24,
                widget.embedded
                    // 横屏面板宿主顶栏覆盖式（悬浮/固定同构）：顶距自垫栏高，
                    // 内容从宿主顶栏下穿过被实时模糊
                    ? landscapePanelBand(context, ref) + 24
                    : portraitFloating
                    ? GlassTopBar.height(context) + 6
                    : 24,
                24,
                24,
              ),
              children: [
                const Center(child: AppLogo(size: 96, radius: 24)),
                const SizedBox(height: 14),
                Center(
                  child: Text(
                    tr('弦予音乐'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Center(
                  // 连点彩蛋入口：走全局弹簧按压缩放（渲染层动画，连点不卡）
                  child: PressableScale(
                    pressScale: 0.92,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _handleVersionTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        child: Text(
                          tr('版本 {v}', {'v': appVersion}),
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    tr('将音乐给予你'),
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                // 横屏面板按桌面端排布：一排实心钮 + 一排浅色钮，居中自适应；
                // 竖屏保持全宽检查更新 + 「更多信息」列表卡片
                if (widget.embedded)
                  ..._landscapeActionButtons()
                else ...[
                  if (_config.updateEnabled && PlatformCaps.supportsInAppUpdate)
                    PressableScale(
                      pressScale: 0.92,
                      child: FilledButton.icon(
                        onPressed: _checkingUpdate ? null : _checkUpdate,
                        icon: _checkingUpdate
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.system_update_alt, size: 18),
                        label: Text(_checkingUpdate ? tr('检查中…') : tr('检查更新')),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  if (links.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Text(
                      tr('更多信息'),
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: appCardFill(context, ref),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          for (final item in links) ...[
                            PressableScale(
                              child: ListTile(
                                leading: Icon(item.icon, color: scheme.primary),
                                title: Text(item.label),
                                trailing: Icon(
                                  Icons.open_in_new,
                                  size: 16,
                                  color: scheme.outline,
                                ),
                                onTap: () => _openUrl(item.url),
                              ),
                            ),
                            Divider(
                              height: 1,
                              indent: 52,
                              color: scheme.outlineVariant,
                            ),
                          ],
                          PressableScale(
                            child: ListTile(
                              leading: Icon(
                                Icons.book_outlined,
                                color: scheme.primary,
                              ),
                              title: Text(tr('参考项目')),
                              trailing: Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: scheme.outline,
                              ),
                              onTap: () =>
                                  _showReferenceProjects(_allReferenceProjects),
                            ),
                          ),
                          if (_allAcknowledgements.isNotEmpty)
                            PressableScale(
                              child: ListTile(
                                leading: Icon(
                                  Icons.favorite_outline,
                                  color: scheme.primary,
                                ),
                                title: Text(tr('致谢名单')),
                                trailing: Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: scheme.outline,
                                ),
                                onTap: () =>
                                    _showAcknowledgements(_allAcknowledgements),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 28),
                Center(
                  child: Text(
                    tr('开发者名单（排名不分先后）'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final d in _developers)
                      _DeveloperChip(name: d.$1, url: d.$2, onOpen: _openUrl),
                  ],
                ),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    tr('© 2026 弦予音乐 · 源码可见协议 XSAL-1.2'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openUrl('https://beian.miit.gov.cn/'),
                    child: Text(
                      tr('粤ICP备2026149270号-2A'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: scheme.outline),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!widget.embedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('关于')),
              ),
            ),
        ],
      ),
    );
  }

  Widget _floatHost(bool floating, Widget child) {
    if (floating) return Positioned.fill(child: RepaintBoundary(child: child));
    return Padding(
      padding: EdgeInsets.only(
        top: widget.embedded ? 0 : GlassTopBar.height(context),
      ),
      child: child,
    );
  }

  /// 横屏面板动作区（桌面端同款排布）：一排实心钮 + 一排浅色钮，居中
  /// 自适应宽度；竖屏不走此分支
  List<Widget> _landscapeActionButtons() {
    return [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.center,
        children: [
          if (_config.updateEnabled && PlatformCaps.supportsInAppUpdate)
            _filledAction(
              label: _checkingUpdate ? tr('检查中…') : tr('检查更新'),
              icon: Icons.system_update_alt,
              busy: _checkingUpdate,
              onTap: _checkingUpdate ? null : _checkUpdate,
            ),
          if (_config.officialSiteUrl.isNotEmpty)
            _filledAction(
              label: tr('前往官网'),
              icon: Icons.language,
              onTap: () => _openUrl(_config.officialSiteUrl),
            ),
          if (_config.joinGroupUrl.isNotEmpty)
            _filledAction(
              label: tr('加入群组'),
              icon: Icons.group,
              onTap: () => _openUrl(_config.joinGroupUrl),
            ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        alignment: WrapAlignment.center,
        children: [
          if (_config.projectUrl.isNotEmpty)
            _tonalAction(
              label: tr('开源地址'),
              icon: Icons.code,
              onTap: () => _openUrl(_config.projectUrl),
            ),
          _tonalAction(
            label: tr('参考项目'),
            icon: Icons.book_outlined,
            onTap: () => _showReferenceProjects(_allReferenceProjects),
          ),
          if (_allAcknowledgements.isNotEmpty)
            _tonalAction(
              label: tr('致谢名单'),
              icon: Icons.favorite_outline,
              onTap: () => _showAcknowledgements(_allAcknowledgements),
            ),
        ],
      ),
    ];
  }

  Widget _filledAction({
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
    bool busy = false,
  }) {
    return PressableScale(
      pressScale: 0.92,
      child: FilledButton.icon(
        onPressed: onTap,
        icon: busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  Widget _tonalAction({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return PressableScale(
      pressScale: 0.92,
      child: FilledButton.tonalIcon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: appCardFill(context, ref),
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

class _DeveloperChip extends ConsumerStatefulWidget {
  const _DeveloperChip({
    required this.name,
    required this.url,
    required this.onOpen,
  });

  final String name;
  final String url;
  final void Function(String url) onOpen;

  @override
  ConsumerState<_DeveloperChip> createState() => _DeveloperChipState();
}

class _DeveloperChipState extends ConsumerState<_DeveloperChip> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: () => widget.onOpen(widget.url),
      child: AnimatedScale(
        scale: _pressed ? 0.9 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: _pressed
                ? scheme.primary.withValues(alpha: 0.14)
                : appCardFill(context, ref),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _pressed
                  ? scheme.primary.withValues(alpha: 0.5)
                  : scheme.outlineVariant,
            ),
          ),
          child: Text(
            widget.name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: _pressed ? scheme.primary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
