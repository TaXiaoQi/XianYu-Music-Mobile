part of 'scan_page.dart';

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
