part of 'scan_page.dart';

extension _ScanPageStatePart1 on _ScanPageState {
  Future<void> _initCamera() async {
    if (_initializing || _controller != null) return;
    _initializing = true;
    if (mounted) _setState(() {});
    try {
      final status = await Permission.camera.request();
      if (status.isDenied || status.isPermanentlyDenied) {
        if (mounted) _setState(() => _permissionDenied = true);
        return;
      }
      if (!mounted) return;
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) _setState(() => _initFailed = true);
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      if (!mounted) {
        // 页面在权限/相机枚举期间被销毁：刚创建的 controller 必须在这里
        // 释放，否则相机资源会一直被占住直到进程退出
        try {
          await controller.dispose();
        } catch (e) {
          AppLog.debug('scan', '释放相机失败: $e');
        }
        return;
      }
      _controller = controller;
      await controller.initialize();
      if (!mounted) {
        try {
          await controller.dispose();
        } catch (e) {
          AppLog.debug('scan', '释放相机失败: $e');
        }
        return;
      }
      await controller.startImageStream(_onImageStream);
      if (mounted) _setState(() {});
    } catch (_) {
      // 初始化失败（相机占用/硬件异常）：立即释放刚创建的 controller，
      // 否则重试会因 _controller != null 永远早退，相机资源也被占住
      await _disposeCamera();
      if (mounted) _setState(() => _initFailed = true);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _disposeCamera() async {
    final c = _controller;
    _controller = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (e) {
      AppLog.debug('scan', '停止相机预览流失败: $e');
    }
    try {
      await c.dispose();
    } catch (e) {
      AppLog.debug('scan', '释放相机失败: $e');
    }
  }

  String? _extractCode(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    const prefix = 'xianyumusic://tvlogin/';
    final source = t.startsWith(prefix) ? t.substring(prefix.length).trim() : t;
    if (!RegExp(r'^[0-9a-fA-F]{16,32}$').hasMatch(source)) return null;
    return source.toLowerCase();
  }

  void _onImageStream(CameraImage image) {
    if (_handling || _picking || image.planes.isEmpty) return;
    final now = DateTime.now();
    final last = _lastDecodeAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastDecodeAt = now;
    try {
      final plane = image.planes.first;
      final source = _YPlaneLuminanceSource(
        plane.bytes,
        image.width,
        image.height,
        plane.bytesPerRow,
      );
      final result = QRCodeReader().decode(
        BinaryBitmap(HybridBinarizer(source)),
      );
      final code = _extractCode(result.text);
      if (code == null || code == _lastCode) return;
      _lastCode = code;
      _handleCode(code);
    } catch (_) {
      /* 当前帧无二维码，解码失败属正常情况 */
    }
  }

  /// 相册识码：从本地图片解码二维码（拍摄/截图均可），无需相机权限。
  /// 原生层先压到 ≤2000px 控制解码耗时；EXIF 方向烘焙后再取 ARGB 像素，
  /// 复用与相机流相同的二维码读取器与提取规则。
  Future<void> _pickFromGallery() async {
    if (_picking || _handling) return;
    _picking = true;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 100,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      var im = img.decodeImage(bytes);
      if (!mounted) return;
      if (im == null) {
        showXianYuToast(context, tr('无法读取所选图片'));
        return;
      }
      im = img.bakeOrientation(im);
      if (im.width > 2000 || im.height > 2000) {
        im = im.width >= im.height
            ? img.copyResize(im, width: 2000)
            : img.copyResize(im, height: 2000);
      }
      final data = im.getBytes(order: img.ChannelOrder.argb);
      final pixels = Int32List(im.width * im.height);
      for (var i = 0, j = 0; i < pixels.length; i++, j += 4) {
        pixels[i] =
            (data[j] << 24) |
            (data[j + 1] << 16) |
            (data[j + 2] << 8) |
            data[j + 3];
      }
      final source = RGBLuminanceSource(im.width, im.height, pixels);
      String? code;
      try {
        code = _extractCode(
          QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text,
        );
      } catch (_) {
        /* 图片中无二维码，解码失败属正常情况 */
      }
      if (!mounted) return;
      if (code == null) {
        showXianYuToast(context, tr('未在图片中识别到二维码'));
        return;
      }
      _lastCode = code;
      await _handleCode(code);
    } catch (e) {
      AppLog.debug('scan', '相册识码失败: $e');
      if (mounted) showXianYuToast(context, tr('相册识码失败'));
    } finally {
      _picking = false;
    }
  }

  Future<void> _resume() async {
    final c = _controller;
    if (c != null && c.value.isInitialized) {
      try {
        if (!c.value.isStreamingImages) {
          await c.startImageStream(_onImageStream);
        }
      } catch (e) {
        AppLog.debug('scan', '恢复相机预览流失败: $e');
      }
    } else {
      await _initCamera();
    }
    if (mounted) {
      // 只有相机确实恢复成功才清错误态，否则保持错误视图供重试
      final ok = _controller?.value.isInitialized ?? false;
      _setState(() {
        if (ok) {
          _permissionDenied = false;
          _initFailed = false;
        }
      });
      _lastCode = null;
    }
  }

  Future<bool> _confirm(
    String title,
    String content, {
    String ok = '确定',
    String cancel = '取消',
    bool danger = false,
  }) async {
    return await showPredictiveDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(content),
            actions: [
              PressableScale(
                pressScale: 0.92,
                child: TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(cancel),
                ),
              ),
              PressableScale(
                pressScale: 0.92,
                child: danger
                    ? TextButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(ok),
                      )
                    : FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(ok),
                      ),
              ),
            ],
          ),
        ) ??
        false;
  }
}
