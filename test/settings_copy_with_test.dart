import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/settings.dart';

void main() {
  group('AppSettings.copyWith', () {
    test('拷贝指定字段并保留其余默认值', () {
      const base = AppSettings();
      final next = base.copyWith(
        volume: 0.35,
        playMode: 2,
        keepScreenOn: false,
        lyricsKeepScreenOn: false,
        themeMode: ThemeModePreference.dark,
        downloadQuality: 'flac',
        downloadConcurrency: 3,
        showLyricsTranslation: false,
        showLyricsRomaji: true,
        onlineDefaultQuality: 'flac',
        lyricOffsetMs: 250,
        floatingNavBar: true,
        pageTransitionStyle: PageTransitionStyle.zoom,
        usbExclusiveOutput: true,
        watchLinkageEnabled: false,
      );
      expect(next.volume, 0.35);
      expect(next.playMode, 2);
      expect(next.keepScreenOn, isFalse);
      expect(next.lyricsKeepScreenOn, isFalse);
      expect(next.themeMode, ThemeModePreference.dark);
      expect(next.downloadQuality, 'flac');
      expect(next.downloadConcurrency, 3);
      expect(next.showLyricsTranslation, isFalse);
      expect(next.showLyricsRomaji, isTrue);
      expect(next.onlineDefaultQuality, 'flac');
      expect(next.lyricOffsetMs, 250);
      expect(next.floatingNavBar, isTrue);
      expect(next.pageTransitionStyle, PageTransitionStyle.zoom);
      expect(next.usbExclusiveOutput, isTrue);
      expect(next.watchLinkageEnabled, isFalse);

      // 未指定的字段保持原值
      expect(next.downloadFileNameStyle, base.downloadFileNameStyle);
      expect(next.downloadPath, base.downloadPath);
      expect(next.navBarPosition, base.navBarPosition);
      expect(next.customBackground, base.customBackground);
    });

    test('空 copyWith 返回等值配置且不共享可变列表引用更新', () {
      const base = AppSettings();
      final copy = base.copyWith();
      expect(copy.volume, base.volume);
      expect(copy.scanFormats, base.scanFormats);
      final changed = base.copyWith(scanFormats: const ['mp3']);
      expect(changed.scanFormats, ['mp3']);
      expect(base.scanFormats, isNot(['mp3']));
    });
  });
}
