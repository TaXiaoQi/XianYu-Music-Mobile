part of 'audio_trim_page.dart';

extension _AudioTrimPageStatePart3 on _AudioTrimPageState {
  Future<void> _showSuccessDialog(BuildContext ctx, String outPath) async {
    await showDialog<void>(
      context: ctx,
      builder: (dctx) {
        return AlertDialog(
          icon: Icon(
            Icons.check_circle,
            color: Colors.green.shade700,
            size: 32,
          ),
          title: Text(tr('导出成功')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('文件已保存到：'),
                style: TextStyle(color: Theme.of(dctx).colorScheme.outline),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(dctx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  outPath,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () async {
                  Navigator.pop(dctx);
                  await _share();
                },
                child: Text(tr('分享')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.pop(dctx),
                child: Text(tr('完成')),
              ),
            ),
          ],
        );
      },
    );
  }
}
