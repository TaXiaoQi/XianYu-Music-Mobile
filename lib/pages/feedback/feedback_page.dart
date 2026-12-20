import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../src/auth/account_api.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/auth/server_models.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/safe_image_cache.dart';
import '../../src/core/settings.dart';
import '../../src/core/application_logger.dart';
import '../../src/navigation/shell.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/flat_top_bar.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';

/// 反馈附件：只保留原始字节与 mime，data URL 在提交时到后台 isolate
/// 按需编码（避免大附件 base64 字符串长期驻留 State/内存）。
class _FeedbackAttachment {
  const _FeedbackAttachment({required this.mime, required this.bytes});

  final String mime;
  final Uint8List bytes;
}

/// 在后台 isolate 编码 data URL 列表（单次调用，避免逐附件反复启停 isolate）
List<String> _encodeFeedbackAttachments(List<_FeedbackAttachment> items) => [
  for (final a in items) 'data:${a.mime};base64,${base64Encode(a.bytes)}',
];

/// 在后台 isolate 完成图片解码/缩放/重编码；无法解析返回 null
Uint8List? _compressFeedbackImage(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final longest = decoded.width > decoded.height
        ? decoded.width
        : decoded.height;
    var out = decoded;
    if (longest > 1600) {
      final scale = 1600 / longest;
      out = img.copyResize(
        decoded,
        width: (decoded.width * scale).round(),
        height: (decoded.height * scale).round(),
      );
    }
    return img.encodeJpg(out, quality: 85);
  } catch (_) {
    return null;
  }
}

/// 与服务端 `wallpaper::is_mp4` 同口径：`ftyp` 盒 + 品牌白名单
bool _isMp4Bytes(Uint8List b) {
  if (b.length < 16 ||
      b[4] != 0x66 ||
      b[5] != 0x74 ||
      b[6] != 0x79 ||
      b[7] != 0x70) {
    return false;
  }
  final brand = String.fromCharCodes(b, 8, 12);
  return brand == 'isom' ||
      brand == 'mp42' ||
      brand == 'avc1' ||
      brand == 'mp41' ||
      brand == 'dash';
}

/// GIF87a/GIF89a 文件头（对齐服务端 `image::guess_format` 的 GIF 识别）
bool _isGifBytes(Uint8List b) =>
    b.length >= 6 &&
    b[0] == 0x47 &&
    b[1] == 0x49 &&
    b[2] == 0x46 &&
    b[3] == 0x38 &&
    (b[4] == 0x37 || b[4] == 0x39) &&
    b[5] == 0x61;

class FeedbackPage extends ConsumerStatefulWidget {
  const FeedbackPage({super.key, this.embedded = false, this.initialTab = 0});

  final bool embedded;

  final int initialTab;

  @override
  ConsumerState<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends ConsumerState<FeedbackPage>
    with SingleTickerProviderStateMixin, HidesShellChrome {
  late final TabController _tab;
  final _contentCtrl = TextEditingController();
  final _betaCtrl = TextEditingController();

  String _feedbackType = 'problem';
  final List<_FeedbackAttachment> _images = [];
  final List<_FeedbackAttachment> _betaImages = [];
  bool _submitting = false;
  bool _pickingAttachment = false;
  bool _attachAllLogs = true;

  // 内测资格检测（与启动检测同源，避免重复申请）
  String _betaAccessState =
      'unknown'; // unknown | checking | allowed | pending | denied
  bool _betaAccessChecked = false;

  List<FeedbackItem> _myFeedback = const [];
  bool _loadingFeedback = false;

  static const _maxImages = 6;
  // GIF 原样上传（服务端不再重编码），视频仅 MP4 且与服务端 16MB 上限同口径
  static const _maxGifBytes = 8 * 1024 * 1024;
  static const _maxVideoBytes = 16 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _tab.addListener(() {
      if (_tab.index == 1) {
        _checkBetaAccess();
      }
      if (_tab.index == 2 && _myFeedback.isEmpty && !_loadingFeedback) {
        _loadMyFeedback();
      }
    });
    if (widget.initialTab == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkBetaAccess();
      });
    }
    if (widget.initialTab == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _myFeedback.isEmpty && !_loadingFeedback) {
          _loadMyFeedback();
        }
      });
    }
  }

  @override
  void dispose() {
    _tab.dispose();
    _contentCtrl.dispose();
    _betaCtrl.dispose();
    super.dispose();
  }

  Future<void> _addAttachment(List<_FeedbackAttachment> target) async {
    if (_pickingAttachment || _submitting) return;
    final remaining = _maxImages - target.length;
    if (remaining <= 0) {
      _toast(tr('最多上传 {n} 个附件', {'n': _maxImages}));
      return;
    }
    setState(() => _pickingAttachment = true);
    try {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: Text(tr('图片'), style: const TextStyle(fontSize: 15)),
                onTap: () => Navigator.pop(ctx, 'image'),
              ),
              ListTile(
                leading: const Icon(Icons.gif_outlined),
                title: Text(tr('GIF 动图'), style: const TextStyle(fontSize: 15)),
                onTap: () => Navigator.pop(ctx, 'gif'),
              ),
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: Text(
                  tr('视频（MP4）'),
                  style: const TextStyle(fontSize: 15),
                ),
                onTap: () => Navigator.pop(ctx, 'video'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || choice == null) return;
      switch (choice) {
        case 'gif':
          await _pickGif(target);
        case 'video':
          await _pickVideo(target);
        default:
          await _pickImages(target);
      }
    } catch (_) {
      if (mounted) _toast(tr('图片处理失败'));
    } finally {
      if (mounted) setState(() => _pickingAttachment = false);
    }
  }

  Future<void> _pickImages(List<_FeedbackAttachment> target) async {
    final files = await ImagePicker().pickMultiImage(
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (files.isEmpty || !mounted) return;
    for (final file in files) {
      if (!mounted) return;
      if (target.length >= _maxImages) break;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 8 * 1024 * 1024) {
        _toast(tr('图片超过 8MB，已跳过'));
        continue;
      }
      final jpeg = await compute(_compressFeedbackImage, bytes);
      if (!mounted) return;
      if (jpeg == null) {
        _toast(tr('图片处理失败'));
        continue;
      }
      if (target.length >= _maxImages) break;
      setState(
        () => target.add(_FeedbackAttachment(mime: 'image/jpeg', bytes: jpeg)),
      );
    }
  }

  /// GIF 不压缩直接上传：选图时不可带 maxWidth/imageQuality，否则会被重编码杀掉动画
  Future<void> _pickGif(List<_FeedbackAttachment> target) async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (!_isGifBytes(bytes)) {
      _toast(tr('请选择 GIF 动图'));
      return;
    }
    if (bytes.length > _maxGifBytes) {
      _toast(tr('GIF 超过 8MB，请换一张'));
      return;
    }
    if (target.length >= _maxImages) {
      _toast(tr('最多上传 {n} 个附件', {'n': _maxImages}));
      return;
    }
    setState(
      () => target.add(_FeedbackAttachment(mime: 'image/gif', bytes: bytes)),
    );
  }

  /// 视频原样上传：仅 MP4（服务端按 ftyp magic 校验），客户端按字节预检
  Future<void> _pickVideo(List<_FeedbackAttachment> target) async {
    final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (!_isMp4Bytes(bytes)) {
      _toast(tr('仅支持 MP4 视频'));
      return;
    }
    if (bytes.length > _maxVideoBytes) {
      _toast(tr('视频超过 16MB，请压缩后再试'));
      return;
    }
    if (target.length >= _maxImages) {
      _toast(tr('最多上传 {n} 个附件', {'n': _maxImages}));
      return;
    }
    setState(
      () => target.add(_FeedbackAttachment(mime: 'video/mp4', bytes: bytes)),
    );
  }

  Future<void> _submit() async {
    if (_submitting || _pickingAttachment) return;
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      _toast(tr('请填写反馈内容'));
      return;
    }
    if (content.length > 1000) {
      _toast(tr('内容不能超过 1000 字'));
      return;
    }
    final api = ref.read(accountApiProvider);
    final title = _feedbackType == 'suggestion' ? tr('功能建议') : tr('问题反馈');
    final isProblem = _feedbackType == 'problem';
    final allLogs = isProblem && _attachAllLogs
        ? ApplicationLogManager.instance.formatExport(onlyErrors: false)
        : null;
    final attachments = [..._images];
    setState(() => _submitting = true);
    try {
      final urls = attachments.isEmpty
          ? const <String>[]
          : await compute(_encodeFeedbackAttachments, attachments);
      if (!mounted) return;
      await api.submitFeedback(
        title: title,
        content: content,
        feedbackType: _feedbackType,
        allLogs: allLogs,
        images: urls,
      );
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      await _showDoneDialog(tr('反馈已提交，感谢您的支持'));
      if (!mounted) return;
      setState(() {
        _contentCtrl.clear();
        _images.removeWhere(attachments.contains);
      });
    } catch (e) {
      if (!mounted) return;
      _toast(e is AuthException ? e.message : tr('提交失败'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitBeta() async {
    if (_submitting || _pickingAttachment) return;
    final reason = _betaCtrl.text.trim();
    if (reason.isEmpty) {
      _toast(tr('请填写内测申请理由'));
      return;
    }
    if (reason.length > 1000) {
      _toast(tr('内容不能超过 1000 字'));
      return;
    }
    final api = ref.read(accountApiProvider);
    final attachments = [..._betaImages];
    setState(() => _submitting = true);
    try {
      final urls = attachments.isEmpty
          ? const <String>[]
          : await compute(_encodeFeedbackAttachments, attachments);
      if (!mounted) return;
      await api.submitFeedback(
        title: tr('内测申请'),
        content: reason,
        feedbackType: 'beta',
        images: urls,
      );
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      await _showDoneDialog(tr('申请已提交，请留意审核结果'));
      if (!mounted) return;
      setState(() {
        _betaCtrl.clear();
        _betaImages.removeWhere(attachments.contains);
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e is AuthException ? e.message : tr('提交失败');
      if (msg.contains('正在审核')) {
        await _showDoneDialog(msg);
      } else {
        _toast(msg);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _checkBetaAccess() async {
    if (_betaAccessChecked) return;
    if (!ref.read(authProvider).isLoggedIn) return; // 未登录由登录提示兜底
    _betaAccessChecked = true;
    setState(() => _betaAccessState = 'checking');
    try {
      final (allowed, pending) = await ref
          .read(accountApiProvider)
          .checkBetaAccess();
      if (!mounted) return;
      setState(
        () => _betaAccessState = allowed
            ? 'allowed'
            : (pending ? 'pending' : 'denied'),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _betaAccessState = 'denied'); // 检测失败按无资格处理，正常展示申请表单
    }
  }

  Future<void> _showDoneDialog(String msg) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('提示')),
        content: Text(msg, style: const TextStyle(fontSize: 14, height: 1.5)),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('确定')),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadMyFeedback() async {
    final auth = ref.read(authProvider);
    if (!auth.isLoggedIn) {
      _toast(tr('请先登录后再查看反馈'));
      return;
    }
    setState(() => _loadingFeedback = true);
    try {
      final list = await ref.read(accountApiProvider).getMyFeedback();
      if (!mounted) return;
      setState(() => _myFeedback = list);
    } catch (e) {
      if (!mounted) return;
      _toast(e is AuthException ? e.message : tr('获取反馈失败'));
    } finally {
      if (mounted) setState(() => _loadingFeedback = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    showXianYuToast(context, msg, duration: const Duration(seconds: 2));
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final portraitFloating =
        !widget.embedded &&
        MediaQuery.of(context).orientation != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    final tabBar = TabBar(
      controller: _tab,
      // 嵌入面板时 TabBar 装进圆角玻璃胶囊，M3 默认底部分隔线会与
      // 胶囊下缘叠成两根线，关掉（与主题/壁纸中心同口径）
      dividerColor: Colors.transparent,
      tabs: [
        Tab(text: tr('提交反馈')),
        Tab(text: tr('申请内测')),
        Tab(text: tr('我的反馈')),
      ],
    );
    // 横屏面板宿主顶栏覆盖式（悬浮/固定同构）：顶距自垫栏高（宿主标题
    // 带 + 自带 TabBar 行玻璃带），页签内容从带下穿过被实时模糊
    final panelBand = landscapePanelBand(context, ref);
    final topInset = widget.embedded
        // +14：Tab 胶囊带下移 6 + 上下内距 8，内容初屏不被胶囊压住
        ? panelBand + tabBar.preferredSize.height + 14
        : portraitFloating
        ? MediaQuery.paddingOf(context).top +
              66 +
              tabBar.preferredSize.height +
              6
        : 0.0;
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          _tabHost(
            portraitFloating || widget.embedded,
            GlassTopBar.height(context, bottom: tabBar),
            RepaintBoundary(
              child: TabBarView(
                controller: _tab,
                children: [
                  _buildSubmitTab(context, topInset: topInset),
                  _buildBetaTab(context, topInset: topInset),
                  _buildMyFeedbackTab(context, auth, topInset: topInset),
                ],
              ),
            ),
          ),
          if (widget.embedded)
            Positioned(
              // TabBar 搜索胶囊同款圆角玻璃胶囊，挂在宿主标题带下沿；
              // 内容从胶囊下穿过被实时模糊
              top: panelBand + 6,
              left: 12,
              right: 12,
              child: FloatingTabPill(
                height: tabBar.preferredSize.height + 8,
                controller: _tab,
                // 面板态 pill 即玻璃胶囊（原 GlassBand + 下划线 TabBar
                // 升级为液态玻璃水滴指示器，与各悬浮顶栏同口径）
                child: Material(color: Colors.transparent, child: tabBar),
              ),
            )
          else
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FlatTopBar(
                leading: const BackButton(),
                title: tr('意见反馈'),
                bottom: tabBar,
                bottomTabController: _tab,
                backgroundColor: appScaffoldBackground(context, ref),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tabHost(bool floating, double dockedTop, Widget child) {
    if (floating) return Positioned.fill(child: RepaintBoundary(child: child));
    return Padding(
      padding: EdgeInsets.only(top: dockedTop),
      child: child,
    );
  }

  Widget _buildSubmitTab(BuildContext context, {double topInset = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(authProvider);
    final logs = ref.watch(applicationLogsProvider);
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可提交反馈'),
        action: () => _toast(tr('请先登录')),
      );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                _typeButton('problem', tr('问题反馈')),
                _typeButton('suggestion', tr('功能建议')),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _contentCtrl,
            maxLines: 6,
            maxLength: 1000,
            decoration: InputDecoration(
              hintText: _feedbackType == 'suggestion'
                  ? tr('请描述你的功能建议…')
                  : tr('请描述你遇到的问题…'),
              filled: true,
              // 壁纸模式下用卡片感知填充，避免主题默认色变成不透明色块
              fillColor: appCardFill(context, ref),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          if (_feedbackType != 'beta') ...[
            const SizedBox(height: 8),
            Text(
              tr('可上传截图 / GIF / 视频（最多 {n} 个）', {'n': _maxImages}),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            _buildImageGrid(_images),
          ],
          if (_feedbackType == 'problem') ...[
            const SizedBox(height: 16),
            _buildLogOptions(context, scheme, logs),
          ],
          const SizedBox(height: 20),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: _submitting || _pickingAttachment ? null : _submit,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      tr('提交反馈'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBetaTab(BuildContext context, {double topInset = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(authProvider);
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可申请内测'),
        action: () => context.push('/account'),
        actionLabel: tr('去登录'),
      );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.science_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      '内测版本包含尚未正式发布的新功能，可能存在不稳定情况。提交申请后请留意审核结果，同意后你的设备将自动加入内测名单。',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_betaAccessState == 'checking')
            _betaBanner(
              tr('正在检测内测资格…'),
              const Color(0xFF6B7280),
              const Color(0x1A6B7280),
              leading: const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (_betaAccessState == 'allowed')
            _betaBanner(
              tr('当前设备已加入内测渠道，无需重复申请。'),
              const Color(0xFF16A34A),
              const Color(0x1A16A34A),
            )
          else if (_betaAccessState == 'pending')
            _betaBanner(
              tr('该设备的内测申请正在审核中，请耐心等待管理员审核，审核结果将以反馈回复通知。'),
              const Color(0xFFB45309),
              const Color(0x1AB45309),
            ),
          if (_betaAccessState == 'unknown' ||
              _betaAccessState == 'denied') ...[
            TextField(
              controller: _betaCtrl,
              maxLines: 6,
              maxLength: 1000,
              decoration: InputDecoration(
                hintText: tr('请填写内测申请理由…'),
                filled: true,
                fillColor: appCardFill(context, ref),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('可上传截图 / GIF / 视频（最多 {n} 个）', {'n': _maxImages}),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            _buildImageGrid(_betaImages),
            const SizedBox(height: 20),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: _submitting || _pickingAttachment
                    ? null
                    : _submitBeta,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        tr('提交申请'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _betaBanner(String text, Color color, Color bg, {Widget? leading}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 8)],
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, height: 1.5, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogOptions(
    BuildContext context,
    ColorScheme scheme,
    List<AppLogEntry> logs,
  ) {
    if (logs.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Row(
              children: [
                Icon(Icons.troubleshoot, size: 16, color: scheme.primary),
                const SizedBox(width: 6),
                Text(
                  tr('附带诊断日志，便于定位问题'),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // 透明 Material 直接作 ListTile 祖先：背景色 Container 包裹下
          // ListTile 断言「背景/水波纹不可见」并随重建刷屏
          Material(
            color: Colors.transparent,
            child: CheckboxListTile(
              dense: true,
              value: _attachAllLogs,
              title: Text(
                tr('全部日志（{n} 条）', {'n': logs.length}),
                style: const TextStyle(fontSize: 14),
              ),
              secondary: Icon(
                Icons.description_outlined,
                size: 20,
                color: scheme.primary,
              ),
              onChanged: (v) => setState(() => _attachAllLogs = v ?? false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeButton(String type, String label) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _feedbackType == type;
    // 选中态与顶部 TabBar 同款：红字 + 底部红色下划线，不再用红色填充
    return Expanded(
      child: PressableScale(
        pressScale: 0.92,
        child: GestureDetector(
          onTap: () => setState(() => _feedbackType = type),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    width: 2.5,
                    color: selected ? scheme.primary : Colors.transparent,
                  ),
                ),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImageGrid(List<_FeedbackAttachment> images) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < images.length; i++)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _attachmentThumb(images[i], scheme),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: PressableScale(
                  pressScale: 0.88,
                  child: GestureDetector(
                    onTap: (_submitting || _pickingAttachment)
                        ? null
                        : () => setState(() => images.removeAt(i)),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        if (images.length < _maxImages)
          PressableScale(
            pressScale: 0.92,
            child: GestureDetector(
              onTap: (_pickingAttachment || _submitting)
                  ? null
                  : () => _addAttachment(images),
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: appCardFill(context, ref),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: _pickingAttachment
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : Icon(
                        Icons.add_a_photo_outlined,
                        color: scheme.onSurfaceVariant,
                      ),
              ),
            ),
          ),
      ],
    );
  }

  /// 附件缩略图：视频无静帧可解，用图标占位；图片（含 GIF 动画）直接解码展示
  Widget _attachmentThumb(_FeedbackAttachment attachment, ColorScheme scheme) {
    if (attachment.mime.startsWith('video/')) {
      return Container(
        width: 80,
        height: 80,
        color: appCardFill(context, ref),
        child: Icon(Icons.videocam_outlined, color: scheme.onSurfaceVariant),
      );
    }
    return Image.memory(
      attachment.bytes,
      key: ValueKey(attachment),
      width: 80,
      height: 80,
      fit: BoxFit.cover,
      cacheWidth: 240,
      cacheHeight: 240,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Container(
        width: 80,
        height: 80,
        color: appCardFill(context, ref),
        child: Icon(Icons.broken_image, color: scheme.outline),
      ),
    );
  }

  Widget _buildMyFeedbackTab(
    BuildContext context,
    AuthState auth, {
    double topInset = 0,
  }) {
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可查看反馈'),
        action: () => _toast(tr('请先登录')),
      );
    }
    if (_loadingFeedback) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_myFeedback.isEmpty) {
      return _emptyHint(
        icon: Icons.inbox_outlined,
        text: tr('暂无反馈记录'),
        action: _loadMyFeedback,
      );
    }
    return RefreshIndicator(
      onRefresh: _loadMyFeedback,
      child: ListView.separated(
        padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
        itemCount: _myFeedback.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final item = _myFeedback[index];
          return _FeedbackCard(
            item: item,
            onTap: () => _showFeedbackDetail(item),
          );
        },
      ),
    );
  }

  Widget _emptyHint({
    required IconData icon,
    required String text,
    required VoidCallback action,
    String? actionLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            text,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          PressableScale(
            pressScale: 0.92,
            child: OutlinedButton(
              onPressed: action,
              child: Text(actionLabel ?? tr('刷新')),
            ),
          ),
        ],
      ),
    );
  }

  void _showFeedbackDetail(FeedbackItem item) {
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => _FeedbackDetailDialog(item: item),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  const _TypeBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0x1A7C3AED),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, color: Color(0xFF7C3AED)),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color, bg) = switch (status) {
      'pending' => (
        tr('待处理'),
        const Color(0xFFB45309),
        const Color(0x1AB45309),
      ),
      'processing' => (
        tr('处理中'),
        const Color(0xFF2563EB),
        const Color(0x1A2563EB),
      ),
      'resolved' => (
        tr('已完成'),
        const Color(0xFF16A34A),
        const Color(0x1A16A34A),
      ),
      'rejected' => (
        tr('已拒绝'),
        const Color(0xFFE11D48),
        const Color(0x1AE11D48),
      ),
      _ => (status, const Color(0xFF6B7280), const Color(0x1A6B7280)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

class _FeedbackCard extends ConsumerWidget {
  const _FeedbackCard({required this.item, required this.onTap});
  final FeedbackItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // 完成回执附件按扩展名分流：.mp4 无缩略图渲染能力，列表条内跳过展示
    final resolveImgs = item.resolveImages
        .where((u) => !u.toLowerCase().endsWith('.mp4'))
        .toList();
    return PressableScale(
      child: Material(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title.isEmpty ? tr('未命名反馈') : item.title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (item.category != 'appeal' &&
                        item.feedbackType == 'beta') ...[
                      const SizedBox(width: 6),
                      _TypeBadge(label: tr('内测申请')),
                    ],
                    const SizedBox(width: 6),
                    _StatusBadge(status: item.status),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  item.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (resolveImgs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 56,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: resolveImgs.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) => ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image(
                          image: safeImageProvider(resolveImgs[i]),
                          width: 56,
                          height: 56,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            width: 56,
                            height: 56,
                            color: appCardFill(context, ref),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  _formatDate(item.createdAt),
                  style: TextStyle(fontSize: 11, color: scheme.outline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(String value) {
    if (value.isEmpty) return '';
    return value.replaceFirst('T', ' ').split('.').first;
  }
}

class _FeedbackDetailDialog extends ConsumerWidget {
  const _FeedbackDetailDialog({required this.item});
  final FeedbackItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // 详情弹窗附件分流：.mp4 跳过（无内嵌播放能力），.gif 由 Image.network 自动播放动画
    final resolveImgs = item.resolveImages
        .where((u) => !u.toLowerCase().endsWith('.mp4'))
        .toList();
    return AlertDialog(
      title: Text(item.title.isEmpty ? tr('反馈详情') : item.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _StatusBadge(status: item.status),
                const SizedBox(width: 8),
                Text(
                  _formatDate(item.createdAt),
                  style: TextStyle(fontSize: 12, color: scheme.outline),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              item.content,
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
            if (item.rejectReason.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                tr('拒绝理由'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.error,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.rejectReason,
                style: TextStyle(fontSize: 13, color: scheme.error),
              ),
            ],
            if (item.resolveNote.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                tr('完成说明'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                item.resolveNote,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ],
            if (resolveImgs.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                tr('处理图片'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final url in resolveImgs)
                    PressableScale(
                      pressScale: 0.92,
                      child: GestureDetector(
                        onTap: () => _showImageViewer(context, url),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image(
                            image: safeImageProvider(url),
                            width: 90,
                            height: 90,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 90,
                              height: 90,
                              color: appCardFill(context, ref),
                              child: Icon(
                                Icons.broken_image,
                                color: scheme.outline,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        PressableScale(
          pressScale: 0.92,
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ),
      ],
    );
  }

  void _showImageViewer(BuildContext context, String url) {
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image(
                image: safeImageProvider(url),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(String value) {
    if (value.isEmpty) return '';
    return value.replaceFirst('T', ' ').split('.').first;
  }
}
