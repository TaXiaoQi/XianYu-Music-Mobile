part of 'player_page.dart';

final Map<String, List<_LyricLineItem>> _lyricsCache = {};

const int _lyricsCacheMax = 24;

const Duration _mvSwitchDuration = Duration(milliseconds: 260);

const Curve _mvSwitchCurve = Curves.easeOutCubic;

void _cacheLyrics(String path, List<_LyricLineItem> lines) {
  if (path.isEmpty || lines.isEmpty) return;
  _lyricsCache[path] = lines;
  if (_lyricsCache.length > _lyricsCacheMax) {
    _lyricsCache.remove(_lyricsCache.keys.first);
  }
}

List<_LyricLineItem> _lyricLinesToViewItems(List<LyricLine> lines) {
  return [
    for (final l in lines)
      _LyricLineItem(
        timeMs: l.timeMs,
        endTimeMs: l.endTimeMs,
        text: l.text,
        translation: l.translation,
        romaji: l.romaji,
        words: [
          for (final w in l.words)
            _LyricWordItem(text: w.text, start: w.start, end: w.end),
        ],
      ),
  ];
}

bool _hasPlayerEffects(SoundEffectSettings sfx) {
  return sfx.bassBoostEnabled ||
      sfx.trebleEnabled ||
      sfx.distortionEnabled ||
      sfx.delayEnabled ||
      sfx.flangerEnabled ||
      sfx.phaserEnabled ||
      sfx.compressorEnabled ||
      sfx.noiseGateEnabled ||
      sfx.limiterEnabled ||
      sfx.exciterEnabled ||
      sfx.subBassEnabled ||
      sfx.loFiEnabled ||
      sfx.stereoWidenEnabled ||
      sfx.vibratoEnabled ||
      sfx.tremoloEnabled ||
      sfx.vocalRemoval ||
      sfx.reverbKind != 'none' ||
      sfx.spatialMode != 'none' ||
      sfx.audioBoost != 0 ||
      sfx.eqGains.any((g) => g != 0);
}
