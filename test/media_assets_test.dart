import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/media_assets.dart';

/// 媒体资产层纯逻辑单测：目录判定（防止把库内文件重复复制、防止把外部
/// 路径误判为受管）与格式嗅探（决定入库扩展名，GIF 必须保留）。
void main() {
  group('MediaAssets.safeSegment', () {
    test('斜杠、空白、Windows 非法字符统一压成下划线', () {
      expect(
        MediaAssets.safeSegment('a/b\\c:d*e?f"g<h>i|j'),
        'a_b_c_d_e_f_g_h_i_j',
      );
      expect(MediaAssets.safeSegment('我的 主题'), '我的_主题');
    });

    test('空串/纯非法字符回落 asset，不产生空目录名', () {
      expect(MediaAssets.safeSegment(''), 'asset');
      expect(MediaAssets.safeSegment('   '), 'asset');
      expect(MediaAssets.safeSegment('///'), 'asset');
    });
  });

  group('MediaAssets.isInDir / isManaged', () {
    final androidWallpaper =
        '/data/user/0/com.xianyumusic.app/app_flutter/XianYuWallpapers/wallpaper_5_壁纸.jpg';
    final androidCustom =
        '/data/user/0/com.xianyumusic.app/app_flutter/custom_background/wallpaper_1.jpg';
    final androidTheme =
        '/data/user/0/com.xianyumusic.app/app_flutter/themes/pkg_1/wall_home.jpg';

    test('库内路径判定（含中文文件名）', () {
      expect(MediaAssets.isInDir(androidWallpaper, 'XianYuWallpapers'), isTrue);
      expect(MediaAssets.isInDir(androidCustom, 'custom_background'), isTrue);
      expect(MediaAssets.isInDir(androidTheme, 'themes'), isTrue);
      expect(MediaAssets.isManaged(androidWallpaper), isTrue);
      expect(MediaAssets.isManaged(androidCustom), isTrue);
      expect(MediaAssets.isManaged(androidTheme), isTrue);
    });

    test('外部路径不判为受管（相册缓存/下载目录/聊天临时目录）', () {
      expect(
        MediaAssets.isManaged('/storage/emulated/0/DCIM/Camera/IMG_0001.jpg'),
        isFalse,
      );
      expect(
        MediaAssets.isManaged('/storage/emulated/0/Download/wallpaper.jpg'),
        isFalse,
      );
      expect(MediaAssets.isManaged(''), isFalse);
    });

    test('Windows 反斜杠路径同样能识别库内', () {
      final win =
          'C:\\Users\\u\\AppData\\Roaming\\XianYuWallpapers\\wallpaper_1.jpg';
      expect(MediaAssets.isInDir(win, 'XianYuWallpapers'), isTrue);
      expect(MediaAssets.isManaged(win), isTrue);
    });

    test('仅文件名含目录名不算库内（避免误判）', () {
      expect(
        MediaAssets.isInDir('/tmp/XianYuWallpapers.jpg', 'XianYuWallpapers'),
        isFalse,
      );
    });
  });

  group('MediaAssets.sniffImageExt', () {
    test('JPEG / PNG / WebP / GIF 魔数', () {
      expect(
        MediaAssets.sniffImageExt(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
        'jpg',
      );
      expect(
        MediaAssets.sniffImageExt(
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        ),
        'png',
      );
      expect(
        MediaAssets.sniffImageExt(
          Uint8List.fromList([
            0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, //
            0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
          ]),
        ),
        'webp',
      );
      expect(
        MediaAssets.sniffImageExt(
          Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        ),
        'gif',
      );
    });

    test('未知/过短数据返回 null（走转码分支）', () {
      expect(MediaAssets.sniffImageExt(Uint8List.fromList([])), isNull);
      expect(
        MediaAssets.sniffImageExt(Uint8List.fromList([0x00, 0x01, 0x02])),
        isNull,
      );
      // HEIC 头部 ftyp 不是图片魔数
      expect(
        MediaAssets.sniffImageExt(
          Uint8List.fromList([
            0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, //
            0x68, 0x65, 0x69, 0x63, 0x00, 0x00, 0x00, 0x00,
          ]),
        ),
        isNull,
      );
    });
  });
}
