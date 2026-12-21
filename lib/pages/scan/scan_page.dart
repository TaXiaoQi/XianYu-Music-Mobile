import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:zxing2/qrcode.dart';

import '../../src/auth/auth_provider.dart';
import '../../src/core/application_logger.dart';
import '../../src/i18n/i18n.dart';
import '../../src/navigation/shell.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/predictive_dialog_route.dart';
import '../../src/widgets/press_scale.dart';
part 'scan_page.ext1.dart';
part 'scan_page.ext2.dart';

class ScanPage extends ConsumerStatefulWidget {
  const ScanPage({super.key});

  @override
  ConsumerState<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends ConsumerState<ScanPage>
    with HidesShellChrome, HideMiniBar {
  void _setState(VoidCallback fn) => setState(fn);

  CameraController? _controller;

  bool _permissionDenied = false;

  bool _initFailed = false;

  bool _initializing = false;

  bool _handling = false;

  bool _torchOn = false;

  bool _picking = false;

  String? _lastCode;

  DateTime? _lastDecodeAt;

  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(authProvider).user != null) _initCamera();
    });
    ref.listenManual(authProvider, (prev, next) {
      final wasIn = prev?.user != null;
      final nowIn = next.user != null;
      if (nowIn && !wasIn) _initCamera();
      if (!nowIn && wasIn) _disposeCamera();
    });
    // 从系统设置返回后重新申请权限 / 重新初始化相机
    _lifecycle = AppLifecycleListener(onResume: _resume);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _lifecycle = null;
    _disposeCamera();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final loggedIn = user != null;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: !loggedIn
                ? _loginRequiredView(context)
                : _permissionDenied
                ? _permissionView(context)
                : _initFailed
                ? _genericErrorView(context)
                : _cameraPreview(context),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Row(
                children: [
                  PressableScale(
                    pressScale: 0.88,
                    child: IconButton(
                      onPressed: () => context.pop(),
                      icon: const Icon(
                        Icons.arrow_back_ios_new,
                        color: Colors.white,
                      ),
                      tooltip: tr('返回'),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      tr('扫码登录'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (loggedIn)
                    PressableScale(
                      pressScale: 0.88,
                      child: IconButton(
                        onPressed: _toggleTorch,
                        icon: Icon(
                          _torchOn ? Icons.flash_on : Icons.flash_off,
                          color: Colors.white,
                        ),
                        tooltip: tr('闪光灯'),
                      ),
                    )
                  else
                    const SizedBox(width: 48),
                ],
              ),
            ),
          ),
          if (loggedIn)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _ScanMaskPainter()),
              ),
            ),
          if (loggedIn)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 40),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.qr_code_2,
                        color: Colors.white70,
                        size: 28,
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 48),
                        child: Text(
                          tr('将待登录设备的二维码对准取景框'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      PressableScale(
                        pressScale: 0.92,
                        child: TextButton.icon(
                          onPressed: _pickFromGallery,
                          icon: const Icon(Icons.photo_outlined, size: 18),
                          label: Text(tr('相册识码')),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white70,
                            textStyle: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

extension _ScanPageStatePart3 on _ScanPageState {
  Widget _genericErrorView(BuildContext context) {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.videocam_off_outlined,
            color: Colors.white54,
            size: 48,
          ),
          const SizedBox(height: 16),
          Text(
            tr('无法启动相机'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr('请稍后重试，或返回后重新进入扫码。'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 20),
          PressableScale(
            pressScale: 0.92,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () async {
                if (mounted) {
                  _setState(() {
                    _permissionDenied = false;
                    _initFailed = false;
                  });
                  await _resume();
                }
              },
              child: Text(tr('重试')),
            ),
          ),
        ],
      ),
    );
  }
}

class _YPlaneLuminanceSource extends LuminanceSource {
  final Int8List _data;
  final int _rowStride;

  _YPlaneLuminanceSource(
    Uint8List data,
    super.width,
    super.height,
    this._rowStride,
  ) : _data = Int8List.fromList(data);

  @override
  Int8List getRow(int y, Int8List? row) {
    final w = width;
    final result = (row != null && row.length >= w) ? row : Int8List(w);
    final start = y * _rowStride;
    for (var x = 0; x < w; x++) {
      result[x] = _data[start + x];
    }
    return result;
  }

  @override
  Int8List getMatrix() {
    final w = width;
    final h = height;
    final result = Int8List(w * h);
    for (var y = 0; y < h; y++) {
      final src = y * _rowStride;
      final dst = y * w;
      for (var x = 0; x < w; x++) {
        result[dst + x] = _data[src + x];
      }
    }
    return result;
  }
}

class _ScanMaskPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const box = 258.0;
    final centerX = size.width / 2;
    final centerY = size.height / 2 - 40;
    final rect = Rect.fromCenter(
      center: Offset(centerX, centerY),
      width: box,
      height: box,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(22));

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(rrect),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );

    final paint = Paint()
      ..color = const Color(0xFFEC4141)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square;
    const cornerLen = 28.0;
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ];
    for (final c in corners) {
      final right = c.dx >= centerX;
      final bottom = c.dy >= centerY;
      final p = Path();
      p
        ..moveTo(right ? c.dx - cornerLen : c.dx, c.dy)
        ..lineTo(right ? c.dx : c.dx + cornerLen, c.dy);
      p
        ..moveTo(c.dx, bottom ? c.dy - cornerLen : c.dy)
        ..lineTo(c.dx, bottom ? c.dy : c.dy + cornerLen);
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
