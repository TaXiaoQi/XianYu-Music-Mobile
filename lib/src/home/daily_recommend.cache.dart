part of 'daily_recommend.dart';

class _DailyCache {
  final String ciyuanxiId;
  final String date;
  final int batch;
  final DailyRecommendAlgorithm algorithm;
  final List<DailyRecommendItem> candidates;
  const _DailyCache({
    required this.ciyuanxiId,
    required this.date,
    required this.batch,
    required this.algorithm,
    required this.candidates,
  });

  Map<String, dynamic> toJson() => {
    'ciyuanxiId': ciyuanxiId,
    'date': date,
    'batch': batch,
    'algorithm': algorithm.raw,
    'candidates': [
      for (final c in candidates)
        {
          'song': c.song,
          'reason': c.reason,
          'strategyId': c.strategyId,
          'pluginId': c.pluginId,
          'pluginFormat': c.pluginFormat,
          if (c.cloud != null) 'cloud': c.cloud,
          if (c.local != null) 'local': c.local,
        },
    ],
  };

  static _DailyCache? fromJson(Map<String, dynamic> j) {
    final algoRaw = jsonMap(j['algorithm']);
    if (algoRaw == null) return null;
    final DailyRecommendAlgorithm algorithm;
    try {
      algorithm = DailyRecommendAlgorithm.fromJson(algoRaw);
    } catch (_) {
      return null;
    }
    final candidates = jsonMapList(j['candidates'])
        .map((e) => _itemFromJson(e))
        .where(
          (c) =>
              c.song.isNotEmpty &&
              (c.pluginId.isNotEmpty || c.cloud != null || c.local != null),
        )
        .toList();
    if (candidates.isEmpty) return null;
    return _DailyCache(
      ciyuanxiId: jsonString(j['ciyuanxiId']),
      date: jsonString(j['date']),
      batch: jsonInt(j['batch']),
      algorithm: algorithm,
      candidates: candidates,
    );
  }
}

Future<_DailyCache?> _loadCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonMap(jsonDecode(raw));
    return decoded == null ? null : _DailyCache.fromJson(decoded);
  } catch (_) {
    return null;
  }
}

Future<void> _saveCache(_DailyCache cache) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(cache.toJson()));
  } catch (e) {
    AppLog.debug('home', '写入每日推荐缓存失败: $e');
  }
}

Future<void> clearDailyRecommendCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
  } catch (e) {
    AppLog.debug('home', '清除每日推荐缓存失败: $e');
  }
}

String? _wySongId(Map<String, dynamic> song) {
  final id = (song['songmid'] ?? song['songId'] ?? song['id'] ?? '')
      .toString()
      .trim();
  if (RegExp(r'^\d+$').hasMatch(id) && id != '0') return id;
  return null;
}

typedef _WyTrackPatch = ({String coverUrl, int durationMs});

Future<Map<String, _WyTrackPatch>> _fetchWyTrackMeta(List<String> ids) async {
  final result = <String, _WyTrackPatch>{};
  final all = ids.where((id) => RegExp(r'^\d+$').hasMatch(id)).toList();
  if (all.isEmpty) return result;

  try {
    final payload = jsonEncode({
      'c': '[${all.map((id) => '{"id":$id}').join(',')}]',
      'ids': '[${all.join(',')}]',
    });
    final encRaw = await hostWeapiEncrypt(payload: payload);
    final enc = jsonMap(jsonDecode(encRaw)) ?? const <String, dynamic>{};
    final params = enc['params']?.toString() ?? '';
    final encSecKey = enc['encSecKey']?.toString() ?? '';
    if (params.isEmpty || encSecKey.isEmpty) return result;

    final body =
        'params=${Uri.encodeComponent(params)}&encSecKey=${Uri.encodeComponent(encSecKey)}';

    final resp = await appRequest(
      'POST',
      Uri.parse('https://music.163.com/weapi/v3/song/detail'),
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'User-Agent':
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/60.0.3112.90 Safari/537.36',
        'Origin': 'https://music.163.com',
        'Referer': 'https://music.163.com/',
      },
      body: body,
    ).timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 400) return result;
    final text = await resp.transform(utf8.decoder).join();
    final data = jsonDecode(text);
    if (data is! Map || data['code'] != 200) return result;
    final songs = data['songs'];
    if (songs is! List) return result;
    for (final s in songs) {
      if (s is! Map) continue;
      final id = (s['id'] ?? '').toString();
      if (!RegExp(r'^\d+$').hasMatch(id)) continue;
      final al = jsonMap(s['al']);
      final album = jsonMap(s['album']);
      final img =
          jsonNullableString(al?['picUrl']) ??
          jsonNullableString(album?['picUrl']) ??
          '';
      if (img.isEmpty) continue;
      final dtRaw = s['dt'] ?? s['duration'];
      final dur = dtRaw is num && dtRaw > 0 ? dtRaw.toInt() : 0;
      result[id] = (coverUrl: img, durationMs: dur);
    }
  } catch (e) {
    AppLog.debug('home', '获取网易云歌曲元信息失败: $e');
  }
  return result;
}
