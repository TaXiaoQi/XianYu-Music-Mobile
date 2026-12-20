part of 'sound_effect_provider.dart';

extension SoundEffectSettingsPart2 on SoundEffectSettings {
  Map<String, dynamic> toRustJson() => {
    'pitchShift': pitchShift,
    'playbackRate': playbackRate,
    'preservesPitch': preservesPitch,
    'reverbKind': reverbKind,
    'reverbPreset': reverbPreset,
    'reverbDry': SoundEffectSettings._clamp01(reverbDry),
    'reverbWet': SoundEffectSettings._clamp01(reverbWet),
    'spatialMode': spatialMode,
    'spatialSpeed': spatialSpeed,
    'spatialRadius': spatialRadius,
    'spatialIntensity': spatialIntensity,
    'virtualSurroundMode': virtualSurroundMode,
    'virtualSurroundSpread': virtualSurroundSpread,
    'vocalRemoval': vocalRemoval,
    'vibrato': {
      'enabled': vibratoEnabled,
      'rate': vibratoRate,
      'depth': vibratoDepth,
    },
    'tremolo': {
      'enabled': tremoloEnabled,
      'rate': tremoloRate,
      'depth': tremoloDepth,
    },
    'bassBoost': {
      'enabled': bassBoostEnabled,
      'gain': bassBoostGain,
      'dynamic': bassBoostDynamic,
    },
    'treble': {'enabled': trebleEnabled, 'gain': trebleGain},
    'distortion': {
      'enabled': distortionEnabled,
      'amount': distortionAmount,
      'distortionType': distortionType,
    },
    'delay': {
      'enabled': delayEnabled,
      'timeMs': delayTime,
      'feedback': delayFeedback,
      'mix': delayMix,
      'delayType': delayType,
    },
    'flanger': {
      'enabled': flangerEnabled,
      'rate': flangerRate,
      'depth': flangerDepth,
      'feedback': flangerFeedback,
      'mix': flangerMix,
    },
    'phaser': {
      'enabled': phaserEnabled,
      'rate': phaserRate,
      'depth': phaserDepth,
      'feedback': phaserFeedback,
      'mix': phaserMix,
    },
    'compressor': {
      'enabled': compressorEnabled,
      'threshold': compressorThreshold,
      'ratio': compressorRatio,
      'attack': compressorAttack,
      'release': compressorRelease,
    },
    'noiseGate': {'enabled': noiseGateEnabled, 'threshold': noiseGateThreshold},
    'limiter': {'enabled': limiterEnabled, 'threshold': limiterThreshold},
    'exciter': {
      'enabled': exciterEnabled,
      'amount': exciterAmount,
      'frequency': exciterFrequency,
    },
    'subBass': {
      'enabled': subBassEnabled,
      'amount': subBassAmount,
      'frequency': subBassFrequency,
    },
    'loFi': {
      'enabled': loFiEnabled,
      'sampleRate': loFiSampleRate,
      'bitDepth': loFiBitDepth,
    },
    'stereoWiden': {'enabled': stereoWidenEnabled, 'amount': stereoWidenAmount},
    'monoMerge': monoMerge,
    'channelSwap': channelSwap,
    'v4aEnabled': v4aEnabled,
    'bypass': bypass,
    'audioBoost': audioBoost,
  };

  bool get hasAudibleProcessing =>
      (pitchShift - 100).abs() > 0.1 ||
      (playbackRate - 100).abs() > 0.1 ||
      reverbKind != 'none' ||
      spatialMode != 'none' ||
      vocalRemoval ||
      vibratoEnabled ||
      tremoloEnabled ||
      bassBoostEnabled ||
      trebleEnabled ||
      distortionEnabled ||
      delayEnabled ||
      flangerEnabled ||
      phaserEnabled ||
      compressorEnabled ||
      noiseGateEnabled ||
      limiterEnabled ||
      exciterEnabled ||
      subBassEnabled ||
      loFiEnabled ||
      stereoWidenEnabled ||
      monoMerge ||
      channelSwap ||
      v4aEnabled;
}
