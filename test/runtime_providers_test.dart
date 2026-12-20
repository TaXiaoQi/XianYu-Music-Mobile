import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';
import 'package:xianyu_music_mobile/src/widgets/flying_cover.dart';
import 'package:xianyu_music_mobile/src/widgets/predictive_cover_return.dart';

void main() {
  group('覆盖层与播放器运行时 provider', () {
    test('同一容器复用实例、不同容器隔离', () {
      final a = ProviderContainer();
      final b = ProviderContainer();
      addTearDown(a.dispose);
      addTearDown(b.dispose);

      final flyingA = a.read(flyingCoverProvider);
      expect(identical(flyingA, a.read(flyingCoverProvider)), isTrue);
      expect(identical(flyingA, b.read(flyingCoverProvider)), isFalse);
      expect(flyingA.outboundRectMorph, isFalse);
      expect(flyingA.targetRect, isNull);

      final returnA = a.read(predictiveCoverReturnProvider);
      expect(identical(returnA, a.read(predictiveCoverReturnProvider)), isTrue);
      expect(
        identical(returnA, b.read(predictiveCoverReturnProvider)),
        isFalse,
      );
      expect(returnA.returning.value, isFalse);
      expect(returnA.lyricsActive.value, isFalse);

      final runtimeA = a.read(playerRuntimeProvider);
      expect(identical(runtimeA, a.read(playerRuntimeProvider)), isTrue);
      expect(identical(runtimeA, b.read(playerRuntimeProvider)), isFalse);
      expect(runtimeA.audioHandler, isNull);
      expect(runtimeA.activeNotifier, isNull);
      expect(runtimeA.beforePlayGate, isNull);
      runtimeA.beforePlayGate = () async {};
      expect(a.read(playerRuntimeProvider).beforePlayGate, isNotNull);
      expect(b.read(playerRuntimeProvider).beforePlayGate, isNull);
    });
  });
}
