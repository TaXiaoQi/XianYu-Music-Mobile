import 'package:xianyu_music_mobile/src/ui/predictive_dialog_route.dart';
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
import '../../src/theme/app_colors.dart';
import '../../src/core/safe_image_cache.dart';
import '../../src/core/settings.dart';
import '../../src/core/application_logger.dart';
import '../../src/share/log_export.dart';
import '../../src/navigation/shell.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/flat_top_bar.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/ui/press_scale.dart';
import '../../src/i18n/i18n.dart';
part 'feedback_page.ext1.dart';
part 'feedback_page.ext2.dart';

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
  void _setState(VoidCallback fn) => setState(fn);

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
  String _betaAccessState = 'unknown';

  // unknown | checking | allowed | pending | denied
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

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final portraitFloating =
        !widget.embedded &&
        MediaQuery.orientationOf(context) != Orientation.landscape &&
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
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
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
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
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
