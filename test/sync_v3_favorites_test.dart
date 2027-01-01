import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/sync/sync_v3_favorites.dart';

void main() {
  test('favoriteV3RecordId: 跨设备本地路径不同仍得到同一记录键，在线路径按 URL 稳定', () {
    final a = favoriteV3RecordId('C:/Music/song.flac', '晴天', '周杰伦');
    final b = favoriteV3RecordId(
      '/storage/emulated/0/Music/song.flac',
      '晴天',
      '周杰伦',
    );
    expect(a, b);
    expect(a, startsWith('fav_'));
    final online1 = favoriteV3RecordId('lx://wy/123', '晴天', '周杰伦');
    final online2 = favoriteV3RecordId('lx://wy/123', '任意', '其他');
    expect(online1, online2);
    expect(online1, isNot(a));
  });
}
