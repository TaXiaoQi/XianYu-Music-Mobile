import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/library/saf_channel.dart';

/// SAF 路径反解单测：曲库删除要靠它把 `content://…/document/<docId>`
/// 还原成 (treeUri, docId) 才能调 DocumentsContract.deleteDocument。
void main() {
  group('SafChannel.splitSafPath', () {
    test('标准 SAF 歌曲路径正确反解', () {
      const path =
          'content://com.android.externalstorage.documents/tree/primary%3AMusic'
          '/document/primary%3AMusic%2Fsong.flac';
      final split = SafChannel.splitSafPath(path);
      expect(split, isNotNull);
      expect(
        split!.$1,
        'content://com.android.externalstorage.documents/tree/primary%3AMusic',
      );
      expect(split.$2, 'primary%3AMusic%2Fsong.flac');
    });

    test('普通文件路径不误判为 SAF', () {
      expect(
        SafChannel.splitSafPath('/storage/emulated/0/Music/a.flac'),
        isNull,
      );
      expect(SafChannel.splitSafPath(''), isNull);
      expect(SafChannel.isSafPath('/storage/emulated/0/Music/a.flac'), isFalse);
    });

    test('tree URI 但不含 document 段时返回 null（不瞎猜）', () {
      expect(
        SafChannel.splitSafPath(
          'content://com.android.externalstorage.documents/tree/primary%3AMusic',
        ),
        isNull,
      );
    });

    test('docId 内含斜杠（编码后的子路径）完整保留', () {
      const path = 'content://p/tree/root/document/root%2Fa%2Fb%2Fc.mp3';
      final split = SafChannel.splitSafPath(path)!;
      expect(split.$1, 'content://p/tree/root');
      expect(split.$2, 'root%2Fa%2Fb%2Fc.mp3');
    });
  });
}
