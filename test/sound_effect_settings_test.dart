import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/effects/sound_effect_provider.dart';

void main() {
  group('SoundEffectSettings 模型与序列化', () {
    test('默认设置无听感处理且 eq 频段/预设可用', () {
      const s = SoundEffectSettings();
      expect(s.hasAudibleProcessing, isFalse);
      expect(s.eqGains.length, 10);
      expect(eqFreqLabels.length, 10);
      expect(eqPresets, isNotEmpty);
      expect(eqPresets.first.gains.length, 10);
      expect(reverbPresets, isNotEmpty);
      expect(algoReverbPresets, isNotEmpty);
    });

    test('fromJson 容错类型，非法 eqGains 长度回退默认十段', () {
      final s = SoundEffectSettings.fromJson(const {
        'pitchShift': '120',
        'playbackRate': null,
        'preservesPitch': 'no',
        'bypass': 1,
        'eqEnabled': 0,
        'eqGains': [1, '2'],
        'reverbKind': null,
        'compressorRatio': '3.5',
      });
      expect(s.pitchShift, 120);
      expect(s.playbackRate, 100);
      expect(s.preservesPitch, isTrue);
      expect(s.bypass, isFalse);
      expect(s.eqEnabled, isTrue);
      expect(s.eqGains, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
      expect(s.reverbKind, 'none');
      expect(s.compressorRatio, 3.5);
      expect(s.hasAudibleProcessing, isTrue);
    });

    test('toJson/fromJson 往返保持设置值', () {
      final s = SoundEffectSettings.fromJson(const {
        'pitchShift': 115.5,
        'reverbKind': 'algorithm',
        'reverbPreset': 'hall',
        'reverbDry': 85,
        'reverbWet': 40,
        'bassBoostEnabled': true,
        'bassBoostGain': 8.5,
        'eqGains': [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      });
      final back = SoundEffectSettings.fromJson(s.toJson());
      expect(back.pitchShift, 115.5);
      expect(back.reverbKind, 'algorithm');
      expect(back.reverbPreset, 'hall');
      expect(back.reverbDry, 85);
      expect(back.reverbWet, 40);
      expect(back.bassBoostEnabled, isTrue);
      expect(back.bassBoostGain, 8.5);
      expect(back.eqGains, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    });

    test('Rust 载荷包含预期顶层键', () {
      final s = SoundEffectSettings.fromJson(const {
        'pitchShift': 110,
        'vocalRemoval': true,
        'eqGains': [1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
      });
      final rust = s.toRustJson();
      expect(rust.keys, containsAll(['pitchShift', 'reverbKind', 'vibrato']));
      expect(rust['pitchShift'], 110);
      final eq = s.toEqualizerRustJson();
      expect(eq, isA<Map<String, dynamic>>());
      expect(eq, isNotEmpty);
    });

    test('copyWith 覆盖关键字段并保留其余字段', () {
      const base = SoundEffectSettings();
      final next = base.copyWith(
        pitchShift: 105,
        playbackRate: 90,
        preservesPitch: false,
        reverbKind: 'preset',
        reverbPreset: 'hall',
        reverbDry: 70,
        reverbWet: 30,
        spatialMode: '8d',
        spatialSpeed: 12,
        spatialRadius: 6,
        spatialIntensity: 8,
        virtualSurroundMode: '5.1',
        virtualSurroundSpread: 9,
        vocalRemoval: true,
        vibratoEnabled: true,
        vibratoRate: 4,
        vibratoDepth: 2,
        tremoloEnabled: true,
        tremoloRate: 5,
        tremoloDepth: 20,
        bassBoostEnabled: true,
        bassBoostGain: 7,
        bassBoostDynamic: false,
        trebleEnabled: true,
        trebleGain: 4,
        distortionEnabled: true,
        distortionAmount: 12,
        distortionType: 'hard',
        delayEnabled: true,
        delayTime: 250,
        delayFeedback: 35,
        delayMix: 25,
        delayType: 'pingpong',
        flangerEnabled: true,
        flangerRate: 0.8,
        flangerDepth: 3,
        flangerFeedback: 25,
        flangerMix: 30,
        phaserEnabled: true,
        phaserRate: 0.7,
        phaserDepth: 2,
        phaserFeedback: 20,
        phaserMix: 45,
        compressorEnabled: true,
        compressorThreshold: -12,
        compressorRatio: 5,
        compressorAttack: 6,
        compressorRelease: 300,
        noiseGateEnabled: true,
        noiseGateThreshold: -50,
        limiterEnabled: true,
        limiterThreshold: -2,
        exciterEnabled: true,
        exciterAmount: 15,
        exciterFrequency: 2500,
        subBassEnabled: true,
        subBassAmount: 25,
        subBassFrequency: 100,
        loFiEnabled: true,
        loFiSampleRate: 11025,
        loFiBitDepth: 12,
        stereoWidenEnabled: true,
        stereoWidenAmount: 1.2,
        monoMerge: true,
        channelSwap: true,
        v4aEnabled: true,
        bypass: true,
        audioBoost: 3,
        eqEnabled: false,
        eqGains: [1, 2, 3, 4, 5, 6, 7, 8, 9, 0],
      );
      expect(next.pitchShift, 105);
      expect(next.playbackRate, 90);
      expect(next.preservesPitch, isFalse);
      expect(next.reverbKind, 'preset');
      expect(next.reverbPreset, 'hall');
      expect(next.reverbDry, 70);
      expect(next.reverbWet, 30);
      expect(next.spatialMode, '8d');
      expect(next.spatialSpeed, 12);
      expect(next.spatialRadius, 6);
      expect(next.spatialIntensity, 8);
      expect(next.virtualSurroundMode, '5.1');
      expect(next.virtualSurroundSpread, 9);
      expect(next.vocalRemoval, isTrue);
      expect(next.vibratoEnabled, isTrue);
      expect(next.vibratoRate, 4);
      expect(next.vibratoDepth, 2);
      expect(next.tremoloEnabled, isTrue);
      expect(next.tremoloRate, 5);
      expect(next.tremoloDepth, 20);
      expect(next.bassBoostEnabled, isTrue);
      expect(next.bassBoostGain, 7);
      expect(next.bassBoostDynamic, isFalse);
      expect(next.trebleEnabled, isTrue);
      expect(next.trebleGain, 4);
      expect(next.distortionEnabled, isTrue);
      expect(next.distortionAmount, 12);
      expect(next.distortionType, 'hard');
      expect(next.delayEnabled, isTrue);
      expect(next.delayTime, 250);
      expect(next.delayFeedback, 35);
      expect(next.delayMix, 25);
      expect(next.delayType, 'pingpong');
      expect(next.flangerEnabled, isTrue);
      expect(next.flangerRate, 0.8);
      expect(next.flangerDepth, 3);
      expect(next.flangerFeedback, 25);
      expect(next.flangerMix, 30);
      expect(next.phaserEnabled, isTrue);
      expect(next.phaserRate, 0.7);
      expect(next.phaserDepth, 2);
      expect(next.phaserFeedback, 20);
      expect(next.phaserMix, 45);
      expect(next.compressorEnabled, isTrue);
      expect(next.compressorThreshold, -12);
      expect(next.compressorRatio, 5);
      expect(next.compressorAttack, 6);
      expect(next.compressorRelease, 300);
      expect(next.noiseGateEnabled, isTrue);
      expect(next.noiseGateThreshold, -50);
      expect(next.limiterEnabled, isTrue);
      expect(next.limiterThreshold, -2);
      expect(next.exciterEnabled, isTrue);
      expect(next.exciterAmount, 15);
      expect(next.exciterFrequency, 2500);
      expect(next.subBassEnabled, isTrue);
      expect(next.subBassAmount, 25);
      expect(next.subBassFrequency, 100);
      expect(next.loFiEnabled, isTrue);
      expect(next.loFiSampleRate, 11025);
      expect(next.loFiBitDepth, 12);
      expect(next.stereoWidenEnabled, isTrue);
      expect(next.stereoWidenAmount, 1.2);
      expect(next.monoMerge, isTrue);
      expect(next.channelSwap, isTrue);
      expect(next.v4aEnabled, isTrue);
      expect(next.bypass, isTrue);
      expect(next.audioBoost, 3);
      expect(next.eqEnabled, isFalse);
      expect(next.eqGains, [1, 2, 3, 4, 5, 6, 7, 8, 9, 0]);

      final unchanged = base.copyWith();
      expect(unchanged.pitchShift, base.pitchShift);
      expect(unchanged.eqGains, base.eqGains);
    });

    test('CustomEqPreset 与 SoundEffectState JSON 往返', () {
      final preset = CustomEqPreset.fromJson(const {
        'name': 'My EQ',
        'gains': [1, '2', 3],
      });
      expect(preset.name, 'My EQ');
      expect(preset.gains, [1, 2, 3]);
      final back = CustomEqPreset.fromJson(preset.toJson());
      expect(back.name, 'My EQ');
      expect(back.gains, [1, 2, 3]);

      final state = SoundEffectState(
        settings: const SoundEffectSettings(pitchShift: 102),
        customEqPresets: [preset],
      );
      expect(state.settings.pitchShift, 102);
      expect(state.customEqPresets.single.name, 'My EQ');
      expect(state.customEqPresets.single.gains, [1, 2, 3]);
    });

    test('hasAudibleProcessing 感知任一效果开关', () {
      expect(
        const SoundEffectSettings(pitchShift: 100.05).hasAudibleProcessing,
        isFalse,
      );
      expect(
        const SoundEffectSettings(reverbKind: 'algorithm').hasAudibleProcessing,
        isTrue,
      );
      expect(
        const SoundEffectSettings(spatialMode: '8d').hasAudibleProcessing,
        isTrue,
      );
      expect(
        const SoundEffectSettings(vocalRemoval: true).hasAudibleProcessing,
        isTrue,
      );
      expect(
        const SoundEffectSettings(monoMerge: true).hasAudibleProcessing,
        isTrue,
      );
      expect(
        const SoundEffectSettings(bypass: true).hasAudibleProcessing,
        isFalse,
      );
    });
  });
}
