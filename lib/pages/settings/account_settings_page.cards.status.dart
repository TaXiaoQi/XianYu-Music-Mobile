part of 'account_settings_page.dart';

class _AccountStatusCard extends ConsumerWidget {
  const _AccountStatusCard({
    required this.user,
    required this.onManage,
    required this.onLogout,
  });

  final AuthUser? user;
  final VoidCallback onManage;
  final VoidCallback? onLogout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isLoggedIn = user != null;
    final fallbackChar = isLoggedIn && user!.nickname.isNotEmpty
        ? String.fromCharCode(user!.nickname.runes.first)
        : '?';

    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    scheme.primary,
                    scheme.primary.withValues(alpha: 0.6),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              padding: const EdgeInsets.all(2),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.surface,
                ),
                clipBehavior: Clip.antiAlias,
                child: isLoggedIn && user!.avatar != null
                    ? UserAvatarImage(
                        avatar: user!.avatar,
                        fallback: _fallback(fallbackChar, scheme),
                        size: 42,
                      )
                    : _fallback(fallbackChar, scheme),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isLoggedIn
                        ? (user!.nickname.isEmpty ? tr('弦予用户') : user!.nickname)
                        : tr('未登录'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isLoggedIn
                        ? (user!.ciyuanxiId != null &&
                                  user!.ciyuanxiId!.isNotEmpty
                              ? tr('弦予号：{id}', {'id': user!.ciyuanxiId ?? ''})
                              : (user!.email.isNotEmpty
                                    ? user!.email
                                    : tr('已登录')))
                        : tr('登录后可同步个人资料到云端服务器'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isLoggedIn && onLogout != null)
              IconButton(
                onPressed: onLogout,
                icon: Icon(Icons.logout_rounded, size: 20, color: scheme.error),
                tooltip: tr('退出登录'),
              ),
            IconButton(
              onPressed: onManage,
              icon: Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: scheme.onSurfaceVariant,
              ),
              tooltip: tr('账号与安全'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fallback(String char, ColorScheme scheme) {
    return Container(
      color: scheme.primary,
      child: Center(
        child: Text(
          char.toUpperCase(),
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: scheme.onPrimary,
          ),
        ),
      ),
    );
  }
}

class _CloudEntryCard extends ConsumerWidget {
  const _CloudEntryCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openSubPanel(context, ref, '/cloud'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.cloud_rounded, size: 22, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('网盘账号绑定'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('绑定百度、阿里、夸克等网盘，播放网盘内的音乐'),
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

class _ServerConfigCard extends ConsumerStatefulWidget {
  const _ServerConfigCard();

  @override
  ConsumerState<_ServerConfigCard> createState() => _ServerConfigCardState();
}

class _ServerConfigCardState extends ConsumerState<_ServerConfigCard> {
  final _baseUrlCtrl = TextEditingController();
  final _secretCtrl = TextEditingController();
  String _initialBaseUrl = defaultAuthBaseUrl;
  String _initialSecret = '';
  bool _secretVisible = false;
  bool _secretFocused = false;

  bool get _dirty =>
      _baseUrlCtrl.text.trim() != _initialBaseUrl ||
      _secretCtrl.text.trim() != _initialSecret;

  @override
  void initState() {
    super.initState();
    _loadServerConfig();
    _baseUrlCtrl.addListener(_onConfigChanged);
    _secretCtrl.addListener(_onConfigChanged);
  }

  @override
  void dispose() {
    _baseUrlCtrl.removeListener(_onConfigChanged);
    _secretCtrl.removeListener(_onConfigChanged);
    _baseUrlCtrl.dispose();
    _secretCtrl.dispose();
    super.dispose();
  }

  void _onConfigChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadServerConfig() async {
    final dir = await ref.read(appDataDirProvider.future);
    String baseUrl = defaultAuthBaseUrl;
    String secret = '';
    try {
      final baseUrlFile = File('$dir/auth/base_url.txt');
      if (await baseUrlFile.exists()) {
        final c = (await baseUrlFile.readAsString()).trim();
        if (c.isNotEmpty) baseUrl = c;
      }
      final secretFile = File('$dir/auth/api_secret.txt');
      if (await secretFile.exists()) {
        // 文件只会在用户保存过自定义密钥时存在（历史版本写入的默认值
        // 由 Rust 侧读取时自动迁移删除），内容即自定义密钥
        final c = (await secretFile.readAsString()).trim();
        if (c.isNotEmpty) secret = c;
      }
    } catch (e) {
      AppLog.debug('settings', '读取后端连接配置失败: $e');
    }
    if (!mounted) return;
    setState(() {
      _initialBaseUrl = baseUrl;
      _initialSecret = secret;
      _baseUrlCtrl.text = baseUrl;
      _secretCtrl.text = secret;
    });
  }

  Future<void> _saveServerConfig() async {
    final dir = await ref.read(appDataDirProvider.future);
    final baseUrl = _baseUrlCtrl.text.trim();
    final secret = _secretCtrl.text.trim();
    try {
      await ref
          .read(settingsNativeServiceProvider)
          .authSetBaseUrl(
            dataDir: dir,
            baseUrl: baseUrl.isEmpty ? defaultAuthBaseUrl : baseUrl,
          );
      await ref
          .read(settingsNativeServiceProvider)
          .authSetApiSecret(dataDir: dir, apiSecret: secret);
      if (!mounted) return;
      setState(() {
        _initialBaseUrl = baseUrl.isEmpty ? defaultAuthBaseUrl : baseUrl;
        _initialSecret = secret;
      });
      showXianYuToast(context, tr('后端连接配置已更新'));
    } catch (_) {
      if (!mounted) return;
      showXianYuToast(context, tr('后端连接配置保存失败，请重试'));
    }
  }

  Future<void> _resetServerConfig() async {
    final dir = await ref.read(appDataDirProvider.future);
    if (!mounted) return;
    setState(() {
      _baseUrlCtrl.text = defaultAuthBaseUrl;
      _secretCtrl.text = '';
    });
    try {
      await ref
          .read(settingsNativeServiceProvider)
          .authSetBaseUrl(dataDir: dir, baseUrl: defaultAuthBaseUrl);
      await ref
          .read(settingsNativeServiceProvider)
          .authSetApiSecret(dataDir: dir, apiSecret: '');
      if (!mounted) return;
      setState(() {
        _initialBaseUrl = defaultAuthBaseUrl;
        _initialSecret = '';
      });
      showXianYuToast(context, tr('已恢复默认后端连接配置'));
    } catch (_) {
      if (!mounted) return;
      showXianYuToast(context, tr('默认后端连接配置保存失败，请重试'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(context, tr('服务器 API')),
            const SizedBox(height: 6),
            TextField(
              controller: _baseUrlCtrl,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: _inputDecoration(
                context,
                hint: 'https://example.com/api',
              ),
            ),
            const SizedBox(height: 14),
            _label(context, tr('服务器密钥')),
            const SizedBox(height: 6),
            Focus(
              onFocusChange: (v) => setState(() => _secretFocused = v),
              child: TextField(
                controller: _secretCtrl,
                obscureText: !_secretVisible,
                autocorrect: false,
                enableSuggestions: false,
                decoration: _inputDecoration(
                  context,
                  hint: tr('API 签名密钥'),
                  suffixIcon: (_secretFocused && _secretCtrl.text.isNotEmpty)
                      ? IconButton(
                          icon: Icon(
                            _secretVisible
                                ? Icons.visibility_off
                                : Icons.visibility,
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: () =>
                              setState(() => _secretVisible = !_secretVisible),
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                FilledButton(
                  onPressed: _dirty ? _saveServerConfig : null,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                  ),
                  child: Text(tr('保存'), style: const TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: _resetServerConfig,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                  ),
                  child: Text(tr('恢复默认'), style: const TextStyle(fontSize: 13)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                '登录、注册、找回密码等接口的根地址和签名密钥。自建后端时，请在服务端后台仪表盘复制服务器 API 与 API 签名密钥后填入。默认地址：{url}',
                {'url': defaultAuthBaseUrl},
              ),
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
      ),
    );
  }

  InputDecoration _inputDecoration(
    BuildContext context, {
    required String hint,
    Widget? suffixIcon,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return InputDecoration(
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: scheme.onSurface.withValues(alpha: 0.05),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      suffixIcon: suffixIcon,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.primary, width: 1.2),
      ),
    );
  }
}

/// 弹窗正文：无取数 Future 时显示静态文案；有取数时先显示加载中，
/// 成功后将文案替换为「将用云端 N …覆盖本地 M …」带数量的对比描述，
/// 失败则保留静态文案并附错误提示（不阻断覆盖）。
/// [compareFuture] 必须由调用方构造一次传入——在 build 内调用 compare
/// 会让每次重建生成新 Future，FutureBuilder 清零回加载态（窗口抽搐）。
class _OverwriteConfirmBody extends StatelessWidget {
  const _OverwriteConfirmBody({
    required this.message,
    required this.compareFuture,
    required this.sourceIsCloud,
  });

  final String message;
  final Future<List<OverwriteStatRow>>? compareFuture;
  final bool sourceIsCloud;

  static String _detail(List<OverwriteStatRow> rows, bool cloudSide) => rows
      .map((r) => '${cloudSide ? r.cloud : r.local} ${r.unit}${r.label}')
      .join('、');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final future = compareFuture;
    if (future == null) return Text(tr(message));
    return FutureBuilder<List<OverwriteStatRow>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Text(
            tr('正在获取云端与本地数据…'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          );
        }
        final rows = snap.data;
        final failed = rows == null || rows.isEmpty;
        final pattern = sourceIsCloud
            ? '将用云端 {a}覆盖本地 {b}，操作不可逆，确定继续吗？'
            : '将用本地 {a}覆盖云端 {b}，操作不可逆，确定继续吗？';
        final text = failed
            ? tr(message)
            : tr(pattern)
                  .replaceAll('{a}', _detail(rows, true))
                  .replaceAll('{b}', _detail(rows, false));
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            if (failed)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('云端与本地数据获取失败'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ),
          ],
        );
      },
    );
  }
}
