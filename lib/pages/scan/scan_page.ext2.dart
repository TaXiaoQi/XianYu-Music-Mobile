part of 'scan_page.dart';

extension _ScanPageStatePart2 on _ScanPageState {
  Future<void> _handleCode(String code) async {
    _handling = true;
    final c = _controller;
    if (c != null) {
      try {
        if (c.value.isStreamingImages) await c.stopImageStream();
      } catch (e) {
        AppLog.debug('scan', '停止相机预览流失败: $e');
      }
    }
    if (!mounted) {
      _handling = false;
      return;
    }
    final notifier = ref.read(authProvider.notifier);
    final user = ref.read(authProvider).user;

    if (user == null) {
      final go = await showPredictiveDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) => AlertDialog(
          title: Text(tr('请先登录')),
          content: Text(tr('扫码确认登录其他设备，需要先登录你的弦予音乐账号。')),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.of(dctx).pop(false),
                child: Text(tr('取消')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.of(dctx).pop(true),
                child: Text(tr('去登录')),
              ),
            ),
          ],
        ),
      );
      _handling = false;
      if (!mounted) return;
      if (go == true) {
        context.pop();
        context.push('/account');
        return;
      }
      await _resume();
      return;
    }

    TvLoginScanInfo? info;
    String? scanError;
    try {
      info = await notifier.scanTvLogin(code);
    } catch (e) {
      scanError = e.toString();
    }
    if (!mounted) {
      _handling = false;
      return;
    }
    if (scanError != null || info == null) {
      await showPredictiveDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) => AlertDialog(
          title: Text(tr('扫码失败')),
          content: Text(scanError ?? tr('二维码无效或已过期')),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () => Navigator.of(dctx).pop(),
                child: Text(tr('知道了')),
              ),
            ),
          ],
        ),
      );
      _handling = false;
      if (mounted) await _resume();
      return;
    }

    final confirmed = await context.push<bool>(
      '/tv-login-confirm',
      extra: {'code': code, 'info': info},
    );
    if (!mounted) {
      _handling = false;
      return;
    }
    if (confirmed != true) {
      _handling = false;
      await _resume();
      return;
    }

    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dctx) => AlertDialog(
        title: Text(tr('登录成功')),
        content: Text(tr('该设备已登录你的弦予音乐账号。')),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () {
                Navigator.of(dctx).pop();
                if (mounted) context.pop();
              },
              child: Text(tr('完成')),
            ),
          ),
        ],
      ),
    );
  }

  void _toggleTorch() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    try {
      final next = !_torchOn;
      await c.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) _setState(() => _torchOn = next);
    } catch (e) {
      AppLog.debug('scan', '切换闪光灯失败: $e');
    }
  }

  Widget _cameraPreview(BuildContext context) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const ColoredBox(color: Colors.black);
    }
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final ar = c.value.aspectRatio;
    final boxAspect = portrait ? (ar == 0 ? 1 : 1 / ar) : ar;
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: 1000,
          height: boxAspect == 0 ? 1000 : 1000 / boxAspect,
          child: CameraPreview(c),
        ),
      ),
    );
  }

  Widget _loginRequiredView(BuildContext context) {
    return Container(
      color: Colors.black,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.lock_outline, color: Colors.white60, size: 52),
          const SizedBox(height: 16),
          Text(
            tr('请先登录'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr('请登录你的弦予音乐账号后，再扫描待登录设备的二维码确认登录。'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 24),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 40,
                  vertical: 12,
                ),
              ),
              onPressed: () {
                context.pop();
                context.push('/account');
              },
              child: Text(tr('去登录')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissionView(BuildContext context) {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.no_photography_outlined,
            color: Colors.white54,
            size: 48,
          ),
          const SizedBox(height: 16),
          Text(
            tr('需要相机权限才能扫码'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr('请在系统设置中允许弦予音乐访问相机。'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 20),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () async {
                final ok = await _confirm(
                  tr('重新授权'),
                  tr('前往系统设置开启相机权限？'),
                  ok: tr('去设置'),
                );
                if (!mounted) return;
                if (ok) {
                  await openAppSettings();
                  if (mounted) await _resume();
                }
              },
              child: Text(tr('授权相机')),
            ),
          ),
        ],
      ),
    );
  }
}
