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

part 'scan_page.widgets.dart';
part 'scan_page.ext1.dart';
part 'scan_page.ext2.dart';
part 'scan_page.ext3.dart';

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
