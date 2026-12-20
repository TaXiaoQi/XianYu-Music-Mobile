part of 'remote_library_page.dart';

class _SourceEditorSheet extends ConsumerStatefulWidget {
  const _SourceEditorSheet({this.editing});
  final RemoteSourceInfo? editing;

  @override
  ConsumerState<_SourceEditorSheet> createState() => _SourceEditorSheetState();
}

class _SourceEditorSheetState extends ConsumerState<_SourceEditorSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.editing?.name ?? '',
  );
  late final TextEditingController _baseUrl = TextEditingController(
    text: widget.editing?.baseUrl ?? '',
  );
  late final TextEditingController _username = TextEditingController(
    text: widget.editing?.username ?? '',
  );
  final TextEditingController _password = TextEditingController();
  late final TextEditingController _rootPath = TextEditingController(
    text: widget.editing?.rootPath ?? '/',
  );
  bool _obscurePassword = true;
  bool _testing = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _username.dispose();
    _password.dispose();
    _rootPath.dispose();
    super.dispose();
  }

  bool get _isEditing => widget.editing != null;

  String? get _passwordForSave =>
      _isEditing && _password.text.isEmpty ? null : _password.text;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _error = null;
    });
    try {
      final service = ref.read(remoteLibraryServiceProvider);
      final rootPath = _rootPath.text.trim().isEmpty
          ? '/'
          : _rootPath.text.trim();
      if (_isEditing && _password.text.isEmpty) {
        await service.testSavedSource(
          widget.editing!.id,
          baseUrl: _baseUrl.text,
          username: _username.text,
          rootPath: rootPath,
        );
      } else {
        await service.testConnection(
          name: _name.text.trim().isEmpty ? tr('测试') : _name.text.trim(),
          baseUrl: _baseUrl.text.trim(),
          username: _username.text.trim(),
          password: _password.text,
          rootPath: rootPath,
        );
      }
      if (!mounted) return;
      showXianYuToast(context, tr('连接成功'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = tr('连接失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _browseRoot() async {
    final url = _baseUrl.text.trim();
    if (!RegExp(r'^https?://').hasMatch(url)) {
      setState(() => _error = tr('请先填写以 http:// 或 https:// 开头的服务器地址'));
      return;
    }
    final service = ref.read(remoteLibraryServiceProvider);
    Future<List<RemoteDirEntryInfo>> fetcher(String path) async {
      if (_isEditing && _password.text.isEmpty) {
        return service.listDirectory(widget.editing!.id, path);
      }
      return service.browseDirectory(
        baseUrl: url,
        username: _username.text.trim(),
        password: _password.text,
        path: path,
      );
    }

    final picked = await showSheetDialog<String>(
      context,
      (_) => _RemoteDirBrowserSheet(
        fetcher: fetcher,
        initialPath: _rootPath.text.trim().isEmpty
            ? '/'
            : _rootPath.text.trim(),
      ),
      barrierDismissible: false,
    );
    if (picked == null || picked.isEmpty) return;
    if (mounted) setState(() => _rootPath.text = picked);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = tr('请填写名称'));
      return;
    }
    final url = _baseUrl.text.trim();
    if (!RegExp(r'^https?://').hasMatch(url)) {
      setState(() => _error = tr('服务器地址需以 http:// 或 https:// 开头'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final service = ref.read(remoteLibraryServiceProvider);
      await service.saveSource(
        id: widget.editing?.id,
        name: _name.text.trim(),
        baseUrl: url,
        username: _username.text.trim(),
        password: _passwordForSave,
        rootPath: _rootPath.text.trim().isEmpty ? '/' : _rootPath.text.trim(),
      );
      await ref.read(remoteLibraryProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = tr('保存失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.zero,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.outline.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _isEditing ? tr('编辑远程音乐库') : tr('添加 WebDAV 音乐库'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            _field(controller: _name, label: tr('名称'), hint: tr('如：我的 NAS 音乐')),
            const SizedBox(height: 12),
            _field(
              controller: _baseUrl,
              label: tr('服务器地址'),
              hint: 'https://dav.example.com/dav',
              keyboard: TextInputType.url,
            ),
            const SizedBox(height: 12),
            _field(
              controller: _username,
              label: tr('用户名（可选）'),
              hint: 'username',
            ),
            const SizedBox(height: 12),
            _field(
              controller: _password,
              label: _isEditing ? tr('密码（留空保持不变）') : tr('密码（可选）'),
              hint: 'password',
              obscure: _obscurePassword,
              onToggleObscure: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
            const SizedBox(height: 12),
            _field(
              controller: _rootPath,
              label: tr('根目录'),
              hint: '/',
              keyboard: TextInputType.text,
              suffix: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: const Icon(Icons.folder_open_outlined, size: 20),
                  tooltip: tr('浏览目录'),
                  onPressed: _browseRoot,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tr('从根目录开始递归扫描音频文件（含 ape/wv/dsf/dff，远程 DSD 需 USB 独占直通）'),
              style: TextStyle(fontSize: 11, color: scheme.outline),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(fontSize: 12.5, color: scheme.error),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: PressableScale(
                    pressScale: 0.92,
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering, size: 18),
                      label: Text(_testing ? tr('测试中…') : tr('测试连接')),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: PressableScale(
                    pressScale: 0.92,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check, size: 18),
                      label: Text(_saving ? tr('保存中…') : tr('保存')),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    TextInputType? keyboard,
    bool obscure = false,
    VoidCallback? onToggleObscure,
    Widget? suffix,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.3)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.3)),
        ),
        suffixIcon: onToggleObscure != null
            ? PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(
                    obscure ? Icons.visibility_off : Icons.visibility,
                    size: 19,
                  ),
                  onPressed: onToggleObscure,
                ),
              )
            : suffix,
      ),
    );
  }
}
