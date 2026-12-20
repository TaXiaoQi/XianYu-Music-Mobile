import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import '../core/json_safe.dart';

const eqFreqLabels = [
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

class EqPreset {
  final String name;
  final List<double> gains;
  const EqPreset(this.name, this.gains);
}

List<EqPreset> get eqPresets => <EqPreset>[
  EqPreset(tr('默认'), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPreset(tr('流行'), [-1, 0, 1, 2, 2, 1, 0, -1, -1, -1]),
  EqPreset(tr('摇滚'), [3, 2, 1, 0, -1, -1, 0, 1, 2, 3]),
  EqPreset(tr('爵士'), [2, 1, 0, 1, 1, 0, -1, 0, 1, 2]),
  EqPreset(tr('古典'), [2, 1, 0, -1, -1, -1, 0, 1, 2, 3]),
  EqPreset(tr('电子'), [3, 2, 1, 0, -1, 0, 1, 2, 3, 4]),
  EqPreset(tr('低音增强'), [4, 3, 2, 1, 0, 0, 0, 0, 0, 0]),
  EqPreset(tr('人声'), [-1, -1, -1, 1, 2, 3, 2, 1, 0, -1]),
  EqPreset(tr('高音增强'), [0, 0, 0, 0, 0, 1, 2, 3, 4, 4]),
];

class ReverbPreset {
  final String label;
  final int dry;
  final int wet;
  const ReverbPreset(this.label, this.dry, this.wet);
}

List<ReverbPreset> get reverbPresets => <ReverbPreset>[
  ReverbPreset(tr('大厅'), 80, 40),
  ReverbPreset(tr('房间'), 85, 30),
  ReverbPreset(tr('浴室'), 75, 50),
  ReverbPreset(tr('隧道'), 70, 60),
  ReverbPreset(tr('峡谷'), 65, 55),
  ReverbPreset(tr('教堂'), 60, 45),
];

List<ReverbPreset> get algoReverbPresets => <ReverbPreset>[
  ReverbPreset(tr('算法大厅'), 85, 40),
  ReverbPreset(tr('算法房间'), 90, 30),
  ReverbPreset(tr('算法板式'), 80, 50),
  ReverbPreset(tr('算法弹簧'), 88, 35),
];

class SoundEffectSettings {
  final double pitchShift;
  final double playbackRate;
  final bool preservesPitch;
  final String reverbKind;
  final String reverbPreset;
  final double reverbDry;
  final double reverbWet;
  final String spatialMode;
  final double spatialSpeed;
  final double spatialRadius;
  final double spatialIntensity;
  final String virtualSurroundMode;
  final double virtualSurroundSpread;
  final bool vocalRemoval;
  final bool vibratoEnabled;
  final double vibratoRate;
  final double vibratoDepth;
  final bool tremoloEnabled;
  final double tremoloRate;
  final double tremoloDepth;
  final bool bassBoostEnabled;
  final double bassBoostGain;
  final bool bassBoostDynamic;
  final bool trebleEnabled;
  final double trebleGain;
  final bool distortionEnabled;
  final double distortionAmount;
  final String distortionType;
  final bool delayEnabled;
  final double delayTime;
  final double delayFeedback;
  final double delayMix;
  final String delayType;
  final bool flangerEnabled;
  final double flangerRate;
  final double flangerDepth;
  final double flangerFeedback;
  final double flangerMix;
  final bool phaserEnabled;
  final double phaserRate;
  final double phaserDepth;
  final double phaserFeedback;
  final double phaserMix;
  final bool compressorEnabled;
  final double compressorThreshold;
  final double compressorRatio;
  final double compressorAttack;
  final double compressorRelease;
  final bool noiseGateEnabled;
  final double noiseGateThreshold;
  final bool limiterEnabled;
  final double limiterThreshold;
  final bool exciterEnabled;
  final double exciterAmount;
  final double exciterFrequency;
  final bool subBassEnabled;
  final double subBassAmount;
  final double subBassFrequency;
  final bool loFiEnabled;
  final double loFiSampleRate;
  final double loFiBitDepth;
  final bool stereoWidenEnabled;
  final double stereoWidenAmount;
  final bool monoMerge;
  final bool channelSwap;
  final bool v4aEnabled;
  final bool bypass;
  final double audioBoost;
  final bool eqEnabled;
  final List<double> eqGains;

  const SoundEffectSettings({
    this.pitchShift = 100,
    this.playbackRate = 100,
    this.preservesPitch = true,
    this.reverbKind = 'none',
    this.reverbPreset = '',
    this.reverbDry = 0,
    this.reverbWet = 0,
    this.spatialMode = 'none',
    this.spatialSpeed = 10,
    this.spatialRadius = 5,
    this.spatialIntensity = 9,
    this.virtualSurroundMode = '7.1',
    this.virtualSurroundSpread = 10,
    this.vocalRemoval = false,
    this.vibratoEnabled = false,
    this.vibratoRate = 5,
    this.vibratoDepth = 3,
    this.tremoloEnabled = false,
    this.tremoloRate = 6,
    this.tremoloDepth = 30,
    this.bassBoostEnabled = false,
    this.bassBoostGain = 6,
    this.bassBoostDynamic = true,
    this.trebleEnabled = false,
    this.trebleGain = 6,
    this.distortionEnabled = false,
    this.distortionAmount = 10,
    this.distortionType = 'soft',
    this.delayEnabled = false,
    this.delayTime = 300,
    this.delayFeedback = 40,
    this.delayMix = 30,
    this.delayType = 'single',
    this.flangerEnabled = false,
    this.flangerRate = 0.5,
    this.flangerDepth = 2,
    this.flangerFeedback = 30,
    this.flangerMix = 35,
    this.phaserEnabled = false,
    this.phaserRate = 0.5,
    this.phaserDepth = 1,
    this.phaserFeedback = 30,
    this.phaserMix = 50,
    this.compressorEnabled = false,
    this.compressorThreshold = -18,
    this.compressorRatio = 4,
    this.compressorAttack = 8,
    this.compressorRelease = 400,
    this.noiseGateEnabled = false,
    this.noiseGateThreshold = -60,
    this.limiterEnabled = false,
    this.limiterThreshold = -1,
    this.exciterEnabled = false,
    this.exciterAmount = 20,
    this.exciterFrequency = 3000,
    this.subBassEnabled = false,
    this.subBassAmount = 30,
    this.subBassFrequency = 120,
    this.loFiEnabled = false,
    this.loFiSampleRate = 8000,
    this.loFiBitDepth = 8,
    this.stereoWidenEnabled = false,
    this.stereoWidenAmount = 1.5,
    this.monoMerge = false,
    this.channelSwap = false,
    this.v4aEnabled = false,
    this.bypass = false,
    this.audioBoost = 0,
    this.eqEnabled = true,
    this.eqGains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  });

  SoundEffectSettings copyWith({
    double? pitchShift,
    double? playbackRate,
    bool? preservesPitch,
    String? reverbKind,
    String? reverbPreset,
    double? reverbDry,
    double? reverbWet,
    String? spatialMode,
    double? spatialSpeed,
    double? spatialRadius,
    double? spatialIntensity,
    String? virtualSurroundMode,
    double? virtualSurroundSpread,
    bool? vocalRemoval,
    bool? vibratoEnabled,
    double? vibratoRate,
    double? vibratoDepth,
    bool? tremoloEnabled,
    double? tremoloRate,
    double? tremoloDepth,
    bool? bassBoostEnabled,
    double? bassBoostGain,
    bool? bassBoostDynamic,
    bool? trebleEnabled,
    double? trebleGain,
    bool? distortionEnabled,
    double? distortionAmount,
    String? distortionType,
    bool? delayEnabled,
    double? delayTime,
    double? delayFeedback,
    double? delayMix,
    String? delayType,
    bool? flangerEnabled,
    double? flangerRate,
    double? flangerDepth,
    double? flangerFeedback,
    double? flangerMix,
    bool? phaserEnabled,
    double? phaserRate,
    double? phaserDepth,
    double? phaserFeedback,
    double? phaserMix,
    bool? compressorEnabled,
    double? compressorThreshold,
    double? compressorRatio,
    double? compressorAttack,
    double? compressorRelease,
    bool? noiseGateEnabled,
    double? noiseGateThreshold,
    bool? limiterEnabled,
    double? limiterThreshold,
    bool? exciterEnabled,
    double? exciterAmount,
    double? exciterFrequency,
    bool? subBassEnabled,
    double? subBassAmount,
    double? subBassFrequency,
    bool? loFiEnabled,
    double? loFiSampleRate,
    double? loFiBitDepth,
    bool? stereoWidenEnabled,
    double? stereoWidenAmount,
    bool? monoMerge,
    bool? channelSwap,
    bool? v4aEnabled,
    bool? bypass,
    double? audioBoost,
    bool? eqEnabled,
    List<double>? eqGains,
  }) {
    return SoundEffectSettings(
      pitchShift: pitchShift ?? this.pitchShift,
      playbackRate: playbackRate ?? this.playbackRate,
      preservesPitch: preservesPitch ?? this.preservesPitch,
      reverbKind: reverbKind ?? this.reverbKind,
      reverbPreset: reverbPreset ?? this.reverbPreset,
      reverbDry: reverbDry ?? this.reverbDry,
      reverbWet: reverbWet ?? this.reverbWet,
      spatialMode: spatialMode ?? this.spatialMode,
      spatialSpeed: spatialSpeed ?? this.spatialSpeed,
      spatialRadius: spatialRadius ?? this.spatialRadius,
      spatialIntensity: spatialIntensity ?? this.spatialIntensity,
      virtualSurroundMode: virtualSurroundMode ?? this.virtualSurroundMode,
      virtualSurroundSpread:
          virtualSurroundSpread ?? this.virtualSurroundSpread,
      vocalRemoval: vocalRemoval ?? this.vocalRemoval,
      vibratoEnabled: vibratoEnabled ?? this.vibratoEnabled,
      vibratoRate: vibratoRate ?? this.vibratoRate,
      vibratoDepth: vibratoDepth ?? this.vibratoDepth,
      tremoloEnabled: tremoloEnabled ?? this.tremoloEnabled,
      tremoloRate: tremoloRate ?? this.tremoloRate,
      tremoloDepth: tremoloDepth ?? this.tremoloDepth,
      bassBoostEnabled: bassBoostEnabled ?? this.bassBoostEnabled,
      bassBoostGain: bassBoostGain ?? this.bassBoostGain,
      bassBoostDynamic: bassBoostDynamic ?? this.bassBoostDynamic,
      trebleEnabled: trebleEnabled ?? this.trebleEnabled,
      trebleGain: trebleGain ?? this.trebleGain,
      distortionEnabled: distortionEnabled ?? this.distortionEnabled,
      distortionAmount: distortionAmount ?? this.distortionAmount,
      distortionType: distortionType ?? this.distortionType,
      delayEnabled: delayEnabled ?? this.delayEnabled,
      delayTime: delayTime ?? this.delayTime,
      delayFeedback: delayFeedback ?? this.delayFeedback,
      delayMix: delayMix ?? this.delayMix,
      delayType: delayType ?? this.delayType,
      flangerEnabled: flangerEnabled ?? this.flangerEnabled,
      flangerRate: flangerRate ?? this.flangerRate,
      flangerDepth: flangerDepth ?? this.flangerDepth,
      flangerFeedback: flangerFeedback ?? this.flangerFeedback,
      flangerMix: flangerMix ?? this.flangerMix,
      phaserEnabled: phaserEnabled ?? this.phaserEnabled,
      phaserRate: phaserRate ?? this.phaserRate,
      phaserDepth: phaserDepth ?? this.phaserDepth,
      phaserFeedback: phaserFeedback ?? this.phaserFeedback,
      phaserMix: phaserMix ?? this.phaserMix,
      compressorEnabled: compressorEnabled ?? this.compressorEnabled,
      compressorThreshold: compressorThreshold ?? this.compressorThreshold,
      compressorRatio: compressorRatio ?? this.compressorRatio,
      compressorAttack: compressorAttack ?? this.compressorAttack,
      compressorRelease: compressorRelease ?? this.compressorRelease,
      noiseGateEnabled: noiseGateEnabled ?? this.noiseGateEnabled,
      noiseGateThreshold: noiseGateThreshold ?? this.noiseGateThreshold,
      limiterEnabled: limiterEnabled ?? this.limiterEnabled,
      limiterThreshold: limiterThreshold ?? this.limiterThreshold,
      exciterEnabled: exciterEnabled ?? this.exciterEnabled,
      exciterAmount: exciterAmount ?? this.exciterAmount,
      exciterFrequency: exciterFrequency ?? this.exciterFrequency,
      subBassEnabled: subBassEnabled ?? this.subBassEnabled,
      subBassAmount: subBassAmount ?? this.subBassAmount,
      subBassFrequency: subBassFrequency ?? this.subBassFrequency,
      loFiEnabled: loFiEnabled ?? this.loFiEnabled,
      loFiSampleRate: loFiSampleRate ?? this.loFiSampleRate,
      loFiBitDepth: loFiBitDepth ?? this.loFiBitDepth,
      stereoWidenEnabled: stereoWidenEnabled ?? this.stereoWidenEnabled,
      stereoWidenAmount: stereoWidenAmount ?? this.stereoWidenAmount,
      monoMerge: monoMerge ?? this.monoMerge,
      channelSwap: channelSwap ?? this.channelSwap,
      v4aEnabled: v4aEnabled ?? this.v4aEnabled,
      bypass: bypass ?? this.bypass,
      audioBoost: audioBoost ?? this.audioBoost,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqGains: eqGains ?? this.eqGains,
    );
  }

  Map<String, dynamic> toRustJson() => {
    'pitchShift': pitchShift,
    'playbackRate': playbackRate,
    'preservesPitch': preservesPitch,
    'reverbKind': reverbKind,
    'reverbPreset': reverbPreset,
    'reverbDry': _clamp01(reverbDry),
    'reverbWet': _clamp01(reverbWet),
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

  static double _clamp01(double v) => v.clamp(0.0, 1.0).toDouble();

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

  Map<String, dynamic> toJson() => {
    'pitchShift': pitchShift,
    'playbackRate': playbackRate,
    'preservesPitch': preservesPitch,
    'reverbKind': reverbKind,
    'reverbPreset': reverbPreset,
    'reverbDry': reverbDry,
    'reverbWet': reverbWet,
    'spatialMode': spatialMode,
    'spatialSpeed': spatialSpeed,
    'spatialRadius': spatialRadius,
    'spatialIntensity': spatialIntensity,
    'virtualSurroundMode': virtualSurroundMode,
    'virtualSurroundSpread': virtualSurroundSpread,
    'vocalRemoval': vocalRemoval,
    'vibratoEnabled': vibratoEnabled,
    'vibratoRate': vibratoRate,
    'vibratoDepth': vibratoDepth,
    'tremoloEnabled': tremoloEnabled,
    'tremoloRate': tremoloRate,
    'tremoloDepth': tremoloDepth,
    'bassBoostEnabled': bassBoostEnabled,
    'bassBoostGain': bassBoostGain,
    'bassBoostDynamic': bassBoostDynamic,
    'trebleEnabled': trebleEnabled,
    'trebleGain': trebleGain,
    'distortionEnabled': distortionEnabled,
    'distortionAmount': distortionAmount,
    'distortionType': distortionType,
    'delayEnabled': delayEnabled,
    'delayTime': delayTime,
    'delayFeedback': delayFeedback,
    'delayMix': delayMix,
    'delayType': delayType,
    'flangerEnabled': flangerEnabled,
    'flangerRate': flangerRate,
    'flangerDepth': flangerDepth,
    'flangerFeedback': flangerFeedback,
    'flangerMix': flangerMix,
    'phaserEnabled': phaserEnabled,
    'phaserRate': phaserRate,
    'phaserDepth': phaserDepth,
    'phaserFeedback': phaserFeedback,
    'phaserMix': phaserMix,
    'compressorEnabled': compressorEnabled,
    'compressorThreshold': compressorThreshold,
    'compressorRatio': compressorRatio,
    'compressorAttack': compressorAttack,
    'compressorRelease': compressorRelease,
    'noiseGateEnabled': noiseGateEnabled,
    'noiseGateThreshold': noiseGateThreshold,
    'limiterEnabled': limiterEnabled,
    'limiterThreshold': limiterThreshold,
    'exciterEnabled': exciterEnabled,
    'exciterAmount': exciterAmount,
    'exciterFrequency': exciterFrequency,
    'subBassEnabled': subBassEnabled,
    'subBassAmount': subBassAmount,
    'subBassFrequency': subBassFrequency,
    'loFiEnabled': loFiEnabled,
    'loFiSampleRate': loFiSampleRate,
    'loFiBitDepth': loFiBitDepth,
    'stereoWidenEnabled': stereoWidenEnabled,
    'stereoWidenAmount': stereoWidenAmount,
    'monoMerge': monoMerge,
    'channelSwap': channelSwap,
    'v4aEnabled': v4aEnabled,
    'bypass': bypass,
    'audioBoost': audioBoost,
    'eqEnabled': eqEnabled,
    'eqGains': eqGains,
  };

  Map<String, dynamic> toEqualizerRustJson() => {
    'enabled': eqEnabled && eqGains.any((g) => g != 0),
    'preamp': 0.0,
    'gains': eqGains,
  };

  factory SoundEffectSettings.fromJson(Map<String, dynamic> j) {
    final s = SoundEffectSettings(
      pitchShift: jsonDouble(j['pitchShift'], 100),
      playbackRate: jsonDouble(j['playbackRate'], 100),
      preservesPitch: jsonBool(j['preservesPitch'], true),
      reverbKind: jsonString(j['reverbKind'], 'none'),
      reverbPreset: jsonString(j['reverbPreset'], ''),
      reverbDry: jsonDouble(j['reverbDry'], 0),
      reverbWet: jsonDouble(j['reverbWet'], 0),
      spatialMode: jsonString(j['spatialMode'], 'none'),
      spatialSpeed: jsonDouble(j['spatialSpeed'], 10),
      spatialRadius: jsonDouble(j['spatialRadius'], 5),
      spatialIntensity: jsonDouble(j['spatialIntensity'], 9),
      virtualSurroundMode: jsonString(j['virtualSurroundMode'], '7.1'),
      virtualSurroundSpread: jsonDouble(j['virtualSurroundSpread'], 10),
      vocalRemoval: jsonBool(j['vocalRemoval'], false),
      vibratoEnabled: jsonBool(j['vibratoEnabled'], false),
      vibratoRate: jsonDouble(j['vibratoRate'], 5),
      vibratoDepth: jsonDouble(j['vibratoDepth'], 3),
      tremoloEnabled: jsonBool(j['tremoloEnabled'], false),
      tremoloRate: jsonDouble(j['tremoloRate'], 6),
      tremoloDepth: jsonDouble(j['tremoloDepth'], 30),
      bassBoostEnabled: jsonBool(j['bassBoostEnabled'], false),
      bassBoostGain: jsonDouble(j['bassBoostGain'], 6),
      bassBoostDynamic: jsonBool(j['bassBoostDynamic'], true),
      trebleEnabled: jsonBool(j['trebleEnabled'], false),
      trebleGain: jsonDouble(j['trebleGain'], 6),
      distortionEnabled: jsonBool(j['distortionEnabled'], false),
      distortionAmount: jsonDouble(j['distortionAmount'], 10),
      distortionType: jsonString(j['distortionType'], 'soft'),
      delayEnabled: jsonBool(j['delayEnabled'], false),
      delayTime: jsonDouble(j['delayTime'], 300),
      delayFeedback: jsonDouble(j['delayFeedback'], 40),
      delayMix: jsonDouble(j['delayMix'], 30),
      delayType: jsonString(j['delayType'], 'single'),
      flangerEnabled: jsonBool(j['flangerEnabled'], false),
      flangerRate: jsonDouble(j['flangerRate'], 0.5),
      flangerDepth: jsonDouble(j['flangerDepth'], 2),
      flangerFeedback: jsonDouble(j['flangerFeedback'], 30),
      flangerMix: jsonDouble(j['flangerMix'], 35),
      phaserEnabled: jsonBool(j['phaserEnabled'], false),
      phaserRate: jsonDouble(j['phaserRate'], 0.5),
      phaserDepth: jsonDouble(j['phaserDepth'], 1),
      phaserFeedback: jsonDouble(j['phaserFeedback'], 30),
      phaserMix: jsonDouble(j['phaserMix'], 50),
      compressorEnabled: jsonBool(j['compressorEnabled'], false),
      compressorThreshold: jsonDouble(j['compressorThreshold'], -18),
      compressorRatio: jsonDouble(j['compressorRatio'], 4),
      compressorAttack: jsonDouble(j['compressorAttack'], 8),
      compressorRelease: jsonDouble(j['compressorRelease'], 400),
      noiseGateEnabled: jsonBool(j['noiseGateEnabled'], false),
      noiseGateThreshold: jsonDouble(j['noiseGateThreshold'], -60),
      limiterEnabled: jsonBool(j['limiterEnabled'], false),
      limiterThreshold: jsonDouble(j['limiterThreshold'], -1),
      exciterEnabled: jsonBool(j['exciterEnabled'], false),
      exciterAmount: jsonDouble(j['exciterAmount'], 20),
      exciterFrequency: jsonDouble(j['exciterFrequency'], 3000),
      subBassEnabled: jsonBool(j['subBassEnabled'], false),
      subBassAmount: jsonDouble(j['subBassAmount'], 30),
      subBassFrequency: jsonDouble(j['subBassFrequency'], 120),
      loFiEnabled: jsonBool(j['loFiEnabled'], false),
      loFiSampleRate: jsonDouble(j['loFiSampleRate'], 8000),
      loFiBitDepth: jsonDouble(j['loFiBitDepth'], 8),
      stereoWidenEnabled: jsonBool(j['stereoWidenEnabled'], false),
      stereoWidenAmount: jsonDouble(j['stereoWidenAmount'], 1.5),
      monoMerge: jsonBool(j['monoMerge'], false),
      channelSwap: jsonBool(j['channelSwap'], false),
      v4aEnabled: jsonBool(j['v4aEnabled'], false),
      bypass: jsonBool(j['bypass'], false),
      audioBoost: jsonDouble(j['audioBoost'], 0),
      eqEnabled: jsonBool(j['eqEnabled'], true),
      eqGains: jsonList(j['eqGains']).map(jsonDouble).toList(),
    );
    if (s.eqGains.length != 10) {
      return s.copyWith(eqGains: const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    }
    return s;
  }
}

class CustomEqPreset {
  final String name;
  final List<double> gains;
  const CustomEqPreset(this.name, this.gains);

  Map<String, dynamic> toJson() => {'name': name, 'gains': gains};

  factory CustomEqPreset.fromJson(Map<String, dynamic> j) => CustomEqPreset(
    jsonString(j['name'], tr('未命名')),
    jsonList(j['gains']).map(jsonDouble).toList(),
  );
}

class SoundEffectState {
  final SoundEffectSettings settings;
  final List<CustomEqPreset> customEqPresets;
  const SoundEffectState({
    required this.settings,
    this.customEqPresets = const [],
  });
}

class SoundEffectManager extends StateNotifier<SoundEffectState> {
  SoundEffectManager()
    : super(SoundEffectState(settings: const SoundEffectSettings())) {
    _load();
  }

  static const _key = 'xianyu_sound_effect_v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonMap(jsonDecode(raw)) ?? const <String, dynamic>{};
        final settingsRaw =
            (decoded.containsKey('settings')
                ? jsonMap(decoded['settings'])
                : null) ??
            decoded;
        final s = SoundEffectSettings.fromJson(settingsRaw);
        final customs = jsonMapList(
          decoded['customEqPresets'],
        ).map(CustomEqPreset.fromJson).toList();
        state = SoundEffectState(settings: s, customEqPresets: customs);
      }
    } catch (e) {
      AppLog.warn('effect', '加载音效设置失败: $e');
    }
  }

  Future<void> _update(
    SoundEffectSettings next, {
    List<CustomEqPreset>? customEqPresets,
  }) async {
    state = SoundEffectState(
      settings: next,
      customEqPresets: customEqPresets ?? state.customEqPresets,
    );
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'settings': state.settings.toJson(),
          'customEqPresets': state.customEqPresets
              .map((p) => p.toJson())
              .toList(),
        }),
      );
    } catch (e) {
      AppLog.debug('effect', '保存音效设置失败: $e');
    }
  }

  Future<void> _mutateCustom(List<CustomEqPreset> list) async {
    state = SoundEffectState(settings: state.settings, customEqPresets: list);
    await _persist();
  }

  Future<void> set(SoundEffectSettings s) => _update(s);

  Future<void> setEqGain(int index, double value) async {
    final gains = [...state.settings.eqGains];
    gains[index] = value;
    await _update(state.settings.copyWith(eqGains: gains));
  }

  Future<void> setEqEnabled(bool v) async {
    await _update(state.settings.copyWith(eqEnabled: v));
  }

  Future<void> applyEqPreset(String name) async {
    final preset = eqPresets.where((p) => p.name == name).toList();
    if (preset.isEmpty) return;
    await _update(state.settings.copyWith(eqGains: [...preset.first.gains]));
  }

  Future<void> saveCustomEqPreset(String name) async {
    final g = name.trim();
    if (g.isEmpty) return;
    final preset = CustomEqPreset(g, [...state.settings.eqGains]);
    final list = [...state.customEqPresets];
    final idx = list.indexWhere((p) => p.name == g);
    if (idx >= 0) {
      list[idx] = preset;
    } else {
      list.add(preset);
    }
    await _mutateCustom(list);
  }

  Future<void> renameCustomEqPreset(String oldName, String newName) async {
    final g = newName.trim();
    if (g.isEmpty || g == oldName) return;
    final list = [...state.customEqPresets];
    final idx = list.indexWhere((p) => p.name == oldName);
    if (idx < 0) return;
    list[idx] = CustomEqPreset(g, list[idx].gains);
    await _mutateCustom(list);
  }

  Future<void> deleteCustomEqPreset(String name) async {
    await _mutateCustom(
      state.customEqPresets.where((p) => p.name != name).toList(),
    );
  }

  Future<void> applyCustomEqPreset(String name) async {
    final preset = state.customEqPresets.where((p) => p.name == name).toList();
    if (preset.isEmpty) return;
    await _update(state.settings.copyWith(eqGains: [...preset.first.gains]));
  }

  Future<void> resetEq() async {
    await _update(
      state.settings.copyWith(eqGains: const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    );
  }

  Future<void> setPitchShift(double v) async {
    await _update(state.settings.copyWith(pitchShift: v));
  }

  Future<void> setPlaybackRate(double v) async {
    await _update(state.settings.copyWith(playbackRate: v));
  }

  Future<void> setPreservesPitch(bool v) async {
    await _update(state.settings.copyWith(preservesPitch: v));
  }

  Future<void> setReverb(
    String kind,
    String preset,
    double dry,
    double wet,
  ) async {
    await _update(
      state.settings.copyWith(
        reverbKind: kind,
        reverbPreset: preset,
        reverbDry: dry,
        reverbWet: wet,
      ),
    );
  }

  Future<void> clearReverb() async {
    await _update(
      state.settings.copyWith(
        reverbKind: 'none',
        reverbPreset: '',
        reverbDry: 0,
        reverbWet: 0,
      ),
    );
  }

  Future<void> setSpatial(String mode, {double? speed, double? radius}) async {
    await _update(
      state.settings.copyWith(
        spatialMode: mode,
        spatialSpeed: speed ?? state.settings.spatialSpeed,
        spatialRadius: radius ?? state.settings.spatialRadius,
      ),
    );
  }

  Future<void> setBypass(bool v) async {
    await _update(state.settings.copyWith(bypass: v));
  }

  Future<void> resetAll() async {
    await _update(const SoundEffectSettings());
  }
}

final soundEffectProvider =
    StateNotifierProvider<SoundEffectManager, SoundEffectState>((ref) {
      return SoundEffectManager();
    });
