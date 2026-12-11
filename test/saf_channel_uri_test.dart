// SAF 目录 URI 解析防御回归：存储的 tree URI 带非法百分号编码时
// （Dart Uri 严格校验会抛 Invalid argument），解析辅助方法必须不抛，
// 扫描链路据此走「删除后重新添加」提示而不是中途崩溃。
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/library/saf_channel.dart';

void main() {
  // 合法 URI（系统选择器标准形态）
  const goodUri =
      'content://com.android.externalstorage.documents/tree/primary%3AMusic';
  // 非法 URI：裸 % 序列（ROM 撤权/异常存储后的损坏形态）
  const badUri =
      'content://com.android.externalstorage.documents/tree/primary%3A%E5%8D%A1%zz';
  // 非法 URI：% 后截断
  const truncatedUri =
      'content://com.android.externalstorage.documents/tree/primary%3';

  test('canParseUri：合法 URI 通过，非法编码拒绝', () {
    expect(SafChannel.canParseUri(goodUri), isTrue);
    expect(SafChannel.canParseUri(badUri), isFalse);
    expect(SafChannel.canParseUri(truncatedUri), isFalse);
    expect(SafChannel.canParseUri('/storage/emulated/0/Music'), isTrue);
  });

  test('treeRootDocId：非法编码不抛，返回原文兜底', () {
    expect(SafChannel.treeRootDocId(goodUri), 'primary:Music');
    expect(
      () => SafChannel.treeRootDocId(badUri),
      returnsNormally,
    );
    expect(SafChannel.treeRootDocId(badUri), isNotEmpty);
  });

  test('friendlyFolderName：非法编码不抛，保留可读性', () {
    expect(SafChannel.friendlyFolderName(goodUri), '内部存储/Music');
    expect(
      () => SafChannel.friendlyFolderName(badUri),
      returnsNormally,
    );
    expect(SafChannel.friendlyFolderName('/storage/emulated/0/Music'),
        '/storage/emulated/0/Music');
  });
}
