import '../../src/core/json_safe.dart';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../src/core/app_colors.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import '../../src/tools/toolbox_service.dart';

class QmcDecryptPage extends ConsumerStatefulWidget {
  const QmcDecryptPage({super.key, this.embedded = false});

  /// 横屏设置面板嵌入模式（导航栏管理同款）：透明底、顶距自垫面板带高、
  /// 不画自身顶栏（标题由面板宿主统一带 head 位承载）
  final bool embedded;

  @override
  ConsumerState<QmcDecryptPage> createState() => _QmcDecryptPageState();
}

enum _DecryptStatus { pending, running, decrypted, notEncrypted, failed }

class _DecryptResult {
  final String fileName;
  final String inputPath;
  String? outputPath;
  _DecryptStatus status = _DecryptStatus.pending;
  String? error;
  String? crypto;
  bool renamed = false;

  _DecryptResult({required this.fileName, required this.inputPath});
}

class _QmcDecryptPageState extends ConsumerState<QmcDecryptPage> {
  final TextEditingController _ekeyCtrl = TextEditingController();
  final List<_DecryptResult> _results = [];
  bool _showEkey = false;
  bool _busy = false;

  @override
  void dispose() {
    _ekeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndDecrypt() async {
    if (_busy) return;
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty || !mounted) return;

    final dir = await getTemporaryDirectory();
    if (!mounted) return;
    final items = <_DecryptResult>[];
    for (final f in files) {
      String? path = f.path;
      if (path == null || path.isEmpty || !await File(path).exists()) {
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) continue;
        // 文件名清洗 Core 优先（toolbox/rename::sanitize_filename，7202283）；
        // 桥异常回退原正则替换。
        String safeName;
        try {
          safeName = ref.read(toolboxServiceProvider).sanitizeFilename(f.name);
        } catch (_) {
          safeName = f.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        }
        final tmp = File('${dir.path}/$safeName');
        await tmp.writeAsBytes(bytes);
        path = tmp.path;
      }
      items.add(
        _DecryptResult(
          fileName: f.name.isNotEmpty
              ? f.name
              : path.split(RegExp(r'[\\/]')).last,
          inputPath: path,
        ),
      );
    }
    if (items.isEmpty || !mounted) return;

    setState(() {
      _results
        ..clear()
        ..addAll(items);
      _busy = true;
    });

    final ekey = _ekeyCtrl.text.trim();
    for (final item in items) {
      if (!mounted) break;
      setState(() => item.status = _DecryptStatus.running);
      try {
        final json = await ref
            .read(toolboxServiceProvider)
            .decryptQmcFileStandalone(
              filePath: item.inputPath,
              ekey: ekey.isEmpty ? null : ekey,
            );
        final map = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
        item.outputPath = jsonNullableString(map['outputPath']);
        final status = jsonString(map['status'], '');
        if (status == 'decrypted') {
          item.status = _DecryptStatus.decrypted;
          item.crypto = jsonNullableString(map['crypto']);
          item.renamed =
              (jsonNullableString(map['renamedTo']))?.isNotEmpty ?? false;
        } else {
          item.status = _DecryptStatus.notEncrypted;
        }
      } catch (e) {
        item.status = _DecryptStatus.failed;
        item.error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      }
      if (mounted) setState(() {});
    }

    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _share(_DecryptResult item) async {
    final path = item.outputPath;
    if (path == null || path.isEmpty || !await File(path).exists()) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path)],
        text: tr('已解密：{name}', {'name': item.fileName}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: widget.embedded
          ? Colors.transparent
          : appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: !widget.embedded,
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: widget.embedded
                  ? landscapePanelBand(context, ref) + 8
                  : GlassTopBar.height(context),
            ),
            child: RepaintBoundary(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lock_open_outlined,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr(
                                  '解密 QQ 音乐加密文件（.qmcflac / .qmcmp3 / .mflac / .mmp3 等）。\n',
                                ) +
                                tr(
                                  '优先使用文件内置 ekey（QMC2），老格式 .qmc 系列自动用固定密钥（QMC1）；',
                                ) +
                                tr('解密后自动修正扩展名，可分享保存到任意位置。'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_showEkey) ...[
                    TextField(
                      controller: _ekeyCtrl,
                      decoration: InputDecoration(
                        labelText: tr('ekey（可选，QMC2 加密密钥）'),
                        hintText: tr('留空则自动从文件尾部提取'),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: PressableScale(
                          pressScale: 0.92,
                          child: FilledButton.icon(
                            onPressed: _busy ? null : _pickAndDecrypt,
                            icon: _busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.folder_open, size: 18),
                            label: Text(_busy ? tr('解密中…') : tr('选择文件并解密')),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      PressableScale(
                        pressScale: 0.88,
                        child: IconButton(
                          tooltip: _showEkey
                              ? tr('隐藏 ekey 输入')
                              : tr('手动输入 ekey'),
                          isSelected: _showEkey,
                          onPressed: () =>
                              setState(() => _showEkey = !_showEkey),
                          icon: const Icon(Icons.vpn_key_outlined, size: 20),
                        ),
                      ),
                    ],
                  ),
                  if (_results.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildSummary(scheme),
                    const SizedBox(height: 10),
                    for (final item in _results) _buildResultCard(scheme, item),
                  ],
                ],
              ),
            ),
          ),
          // 面板嵌入模式不画自身顶栏（标题由宿主统一带承载）
          if (!widget.embedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('QMC 文件解密')),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSummary(ColorScheme scheme) {
    final ok = _results
        .where((r) => r.status == _DecryptStatus.decrypted)
        .length;
    final skip = _results
        .where((r) => r.status == _DecryptStatus.notEncrypted)
        .length;
    final fail = _results
        .where((r) => r.status == _DecryptStatus.failed)
        .length;
    return Text(
      tr('共 {total} 个文件：成功 {ok}', {'total': _results.length, 'ok': ok}) +
          (skip > 0 ? tr('，无需解密 {skip}', {'skip': skip}) : '') +
          (fail > 0 ? tr('，失败 {fail}', {'fail': fail}) : ''),
      style: TextStyle(
        fontSize: 12.5,
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildResultCard(ColorScheme scheme, _DecryptResult item) {
    final (icon, color, text) = switch (item.status) {
      _DecryptStatus.pending => (Icons.schedule, scheme.outline, tr('等待解密')),
      _DecryptStatus.running => (Icons.sync, scheme.primary, tr('解密中…')),
      _DecryptStatus.decrypted => (
        Icons.check_circle,
        Colors.green.shade600,
        tr('解密成功（{crypto}{renamed}）', {
          'crypto': item.crypto ?? 'QMC',
          'renamed': item.renamed ? tr('，已修正扩展名') : '',
        }),
      ),
      _DecryptStatus.notEncrypted => (
        Icons.info_outline,
        scheme.outline,
        tr('未检测到加密信息（已是普通音频或缺密钥）'),
      ),
      _DecryptStatus.failed => (
        Icons.error_outline,
        scheme.error,
        tr('失败：{error}', {'error': item.error ?? tr('未知错误')}),
      ),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (item.status == _DecryptStatus.decrypted)
                PressableScale(
                  pressScale: 0.92,
                  child: TextButton.icon(
                    onPressed: () => _share(item),
                    icon: const Icon(Icons.share_outlined, size: 17),
                    label: Text(tr('分享')),
                  ),
                ),
            ],
          ),
          if (item.renamed &&
              item.status == _DecryptStatus.decrypted &&
              item.outputPath != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 29, right: 8),
              child: Text(
                item.outputPath!.split(RegExp(r'[\\/]')).last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: scheme.outline),
              ),
            )
          else if (item.status != _DecryptStatus.decrypted)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 29, right: 8),
              child: Text(text, style: TextStyle(fontSize: 11.5, color: color)),
            ),
        ],
      ),
    );
  }
}
