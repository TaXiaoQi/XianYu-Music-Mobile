import '../core/json_safe.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../core/app_http.dart';
import 'plugin_comments.dart';

const _pageSize = 20;

String? detectCommentPlatform({
  String? pluginName,
  Map<String, dynamic>? musicInfo,
}) {
  if (musicInfo == null && (pluginName == null || pluginName.isEmpty)) {
    return null;
  }

  const lxCodes = {'wy': 'wy', 'tx': 'tx', 'kg': 'kg', 'kw': 'kw', 'mg': 'mg'};
  final sourceKey = musicInfo?['source'];
  if (sourceKey is String && lxCodes.containsKey(sourceKey)) {
    return lxCodes[sourceKey];
  }

  String haystack = pluginName ?? '';
  void append(Object? v) {
    if (v is String && v.isNotEmpty) haystack = '$haystack|$v';
  }

  append(musicInfo?['platform']);
  final raw = musicInfo?['rawData'];
  if (raw is Map) {
    append(raw['platform']);
    append(raw['source']);
  }
  append(musicInfo?['source']);

  final patterns = <(String, RegExp)>[
    ('wy', RegExp(r'网易|netease|\bwy\b', caseSensitive: false)),
    ('tx', RegExp(r'qq', caseSensitive: false)),
    ('kg', RegExp(r'酷狗|kugou|\bkg\b', caseSensitive: false)),
    ('kw', RegExp(r'酷我|kuwo|\bkw\b', caseSensitive: false)),
    ('mg', RegExp(r'咪咕|migu|\bmg\b', caseSensitive: false)),
    ('qishui', RegExp(r'汽水|qishui', caseSensitive: false)),
  ];
  for (final (platform, pattern) in patterns) {
    if (pattern.hasMatch(haystack)) return platform;
  }
  return null;
}

Future<CommentPage?> fetchPlatformComments({
  required String platform,
  required Map<String, dynamic> musicInfo,
  int page = 1,
}) async {
  try {
    return switch (platform) {
      'wy' => await _fetchWy(musicInfo, page),
      'tx' => await _fetchTx(musicInfo, page),
      'kg' => await _fetchKg(musicInfo, page),
      'kw' => await _fetchKw(musicInfo, page),
      'mg' => await _fetchMg(musicInfo, page),
      'qishui' => await _fetchQishui(musicInfo, page),
      _ => null,
    };
  } catch (_) {
    return const CommentPage(items: [], isEnd: true);
  }
}

// ==================== 网络 ====================

Future<Object?> _httpJson(
  String method,
  String url, {
  Map<String, String>? headers,
  String? body,
}) async {
  try {
    final resp = await appRequest(
      method,
      Uri.parse(url),
      headers: headers,
      body: method == 'POST' ? body : null,
    ).timeout(const Duration(seconds: 18));
    if (resp.statusCode < 200 || resp.statusCode >= 400) return null;
    final text = await resp.transform(utf8.decoder).join();
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

const _uaChrome =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

// ==================== 网易云 ====================

CommentItem _mapWy(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  String? id;
  final cid = m['commentId'];
  if (cid != null) id = cid.toString();
  String? avatar;
  final au = m['user'];
  if (au is Map) {
    avatar =
        (jsonNullableString(au['avatarUrl'])) ??
        (jsonNullableString(au['avatarImgUrlStr']));
  }
  final user = au is Map
      ? jsonNullableString(
              (jsonMap(au) ?? const <String, dynamic>{})['nickname'],
            ) ??
            ''
      : '';
  final ip = m['ipLocation'];
  String? location;
  if (ip is Map) location = jsonNullableString(ip['location']);
  return CommentItem(
    id: id ?? '',
    nickName: user,
    avatar: avatar,
    comment: (jsonString(m['content'])),
    like: (jsonInt(m['likedCount'])),
    createAt: (jsonNullableInt(m['time'])),
    location: location,
    replies: [for (final r in (jsonList(m['beReplied']))) _mapWyReply(r)],
  );
}

CommentItem _mapWyReply(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  final u = m['user'];
  final user = u is Map
      ? (jsonString((jsonMap(u) ?? const <String, dynamic>{})['nickname']))
      : '';
  final ip = m['ipLocation'];
  String? location;
  if (ip is Map) location = jsonNullableString(ip['location']);
  return CommentItem(
    id: (jsonString(m['beRepliedCommentId'])),
    nickName: user,
    comment: (jsonString(m['content'])),
    createAt: (jsonNullableInt(m['time'])),
    location: location,
  );
}

Future<CommentPage?> _fetchWy(Map<String, dynamic> musicInfo, int page) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final id = _id(musicInfo, ['id']);
  if (id == null) return null;
  final offset = (page - 1) * _pageSize;
  final data = await _httpJson(
    'GET',
    'https://music.163.com/api/v1/resource/comments/R_SO_4_$id'
        '?rid=R_SO_4_$id&limit=$_pageSize&offset=$offset',
    headers: {'Referer': 'https://music.163.com/', 'User-Agent': _uaChrome},
  );
  final m = data is Map ? (jsonMap(data) ?? const <String, dynamic>{}) : null;
  if (m == null || m['code'] != 200) return empty;

  final list = <CommentItem>[];
  final hot = m['hotComments'];
  if (page == 1 && hot is List) {
    for (final c in hot) {
      list.add(_mapWy(c));
    }
  }
  if (m['comments'] is List) {
    final seen = <String>{};
    for (final c in (jsonList(m['comments']))) {
      final item = _mapWy(c);
      if (item.id.isNotEmpty && seen.contains(item.id)) continue;
      if (item.id.isNotEmpty) seen.add(item.id);
      list.add(item);
    }
  }
  return CommentPage(items: list, isEnd: m['more'] != true);
}

// ==================== QQ 音乐 ====================

CommentItem _mapTx(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  String? id;
  final cid = m['CmId'];
  if (cid != null) id = cid.toString();
  int? createAt;
  final pt = m['PubTime'];
  if (pt is int) createAt = int.parse('${pt}000');
  return CommentItem(
    id: id ?? '',
    nickName: (jsonString(m['Nick'])),
    avatar: jsonNullableString(m['Avatar']),
    comment: (jsonString(m['Content'])),
    like: (jsonInt(m['PraiseNum'])),
    createAt: createAt,
    replies: [for (final r in (jsonList(m['SubComments']))) _mapTxReply(r)],
  );
}

CommentItem _mapTxReply(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  int? createAt;
  final pt = m['PubTime'];
  if (pt is int) createAt = int.parse('${pt}000');
  return CommentItem(
    id: (m['CmId'])?.toString() ?? '',
    nickName: (jsonString(m['Nick'])),
    avatar: jsonNullableString(m['Avatar']),
    comment: (jsonString(m['Content'])),
    like: (jsonInt(m['PraiseNum'])),
    createAt: createAt,
  );
}

Future<String?> _resolveTxSongId(Map<String, dynamic> musicInfo) async {
  final rid = _id(musicInfo, ['songId', 'id']);
  if (rid != null && RegExp(r'^\d+$').hasMatch(rid) && int.tryParse(rid) != 0) {
    return rid;
  }
  final songmid = musicInfo['songmid'] ?? musicInfo['mid'];
  if (songmid == null || songmid.toString().isEmpty) return null;
  final body = jsonEncode({
    'comm': {'ct': '19', 'cv': '1859', 'uin': '0'},
    'req': {
      'module': 'music.trackInfo.UniformRuleCtrl',
      'method': 'CgiGetTrackInfo',
      'param': {
        'types': [1],
        'ids': [0],
        'mids': [songmid],
        'ctx': 0,
      },
    },
  });
  final data = await _httpJson(
    'POST',
    'https://u.y.qq.com/cgi-bin/musicu.fcg',
    headers: {
      'Referer': 'https://y.qq.com',
      'User-Agent': _uaChrome,
      'Content-Type': 'application/json; charset=utf-8',
    },
    body: body,
  );
  final req = data is Map ? data['req'] : null;
  final reqMap = req is Map
      ? (jsonMap(req) ?? const <String, dynamic>{})
      : null;
  final dd = reqMap?['data'];
  final tracks = dd is Map ? dd['tracks'] : null;
  final first = tracks is List && tracks.isNotEmpty ? tracks.first : null;
  final trackId = first is Map ? first['id'] : null;
  return trackId?.toString();
}

Future<CommentPage?> _fetchTx(Map<String, dynamic> musicInfo, int page) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final songId = await _resolveTxSongId(musicInfo);
  if (songId == null) return empty;
  final body = jsonEncode({
    'comm': {
      'cv': 4747474,
      'ct': 24,
      'format': 'json',
      'inCharset': 'utf-8',
      'outCharset': 'utf-8',
      'notice': 0,
      'platform': 'yqq.json',
      'needNewCode': 1,
      'uin': 0,
    },
    'req': {
      'module': 'music.globalComment.CommentRead',
      'method': 'GetHotCommentList',
      'param': {
        'BizType': 1,
        'BizId': songId,
        'LastCommentSeqNo': '',
        'PageSize': _pageSize,
        'PageNum': page - 1,
        'HotType': 1,
        'WithAirborne': 0,
        'PicEnable': 1,
      },
    },
  });
  final data = await _httpJson(
    'POST',
    'https://u.y.qq.com/cgi-bin/musicu.fcg',
    headers: {
      'accept': 'application/json',
      'user-agent': _uaChrome,
      'referer': 'https://y.qq.com/',
      'origin': 'https://y.qq.com',
      'content-type': 'application/json; charset=utf-8',
    },
    body: body,
  );
  final req0 = data is Map ? data['req'] : null;
  final req = req0 is Map ? (jsonMap(req0) ?? const <String, dynamic>{}) : null;
  if (req == null || req['code'] != 0) return empty;
  final commentsList = req['data'];
  final comments = commentsList is Map ? commentsList['Comments'] : null;
  if (comments is! List) return empty;
  final items = comments.map(_mapTx).toList();
  return CommentPage(items: items, isEnd: comments.length < _pageSize);
}

// ==================== 酷狗 ====================

const _kgSaltAndroid = 'OIlwieks28dk2k092lksi2UIkp';

String _md5Hex(String input) => md5.convert(utf8.encode(input)).toString();

String _kugouSign(String params, {String body = ''}) {
  final list = params.split('&')..sort();
  final input = '$_kgSaltAndroid${list.join()}$body$_kgSaltAndroid';
  return _md5Hex(input);
}

Future<String?> _resolveKgMixsongId(String hash) async {
  final body = jsonEncode({
    'area_code': '1',
    'show_privilege': 1,
    'show_album_info': '1',
    'is_publish': '',
    'appid': 1005,
    'clientver': 11451,
    'mid': '1',
    'dfid': '-',
    'clienttime': DateTime.now().millisecondsSinceEpoch,
    'key': _kgSaltAndroid,
    'fields':
        'album_info,author_name,audio_info,ori_audio_name,base,'
        'songname,classification',
    'data': [
      {'hash': hash},
    ],
  });
  final data = await _httpJson(
    'POST',
    'https://gateway.kugou.com/v3/album_audio/audio',
    headers: {
      'KG-THash': '13a3164',
      'KG-RC': '1',
      'KG-Fake': '0',
      'KG-RF': '00869891',
      'User-Agent': 'Android712-AndroidPhone-11451-376-0-FeeCacheUpdate-wifi',
      'x-router': 'kmr.service.kugou.com',
      'Content-Type': 'application/json',
    },
    body: body,
  );
  final list = data is Map && data['data'] is List
      ? jsonList(data['data'])
      : null;
  final audio = list == null || list.isEmpty ? null : list.first;
  final cls = audio is Map && audio['classification'] is List
      ? jsonList(audio['classification'])
      : null;
  final resId = cls == null || cls.isEmpty ? null : cls.first;
  if (resId == null) return null;
  return resId is Map ? resId['res_id']?.toString() : resId.toString();
}

Future<CommentPage?> _fetchKg(Map<String, dynamic> musicInfo, int page) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final hash = musicInfo['hash'] ?? musicInfo['id'];
  if (hash == null || hash.toString().isEmpty) return empty;
  final mixsongId = await _resolveKgMixsongId(hash.toString());
  if (mixsongId == null) return empty;

  final params = [
    'appid=1005',
    'clienttime=${DateTime.now().millisecondsSinceEpoch}',
    'clienttoken=0',
    'clientver=11409',
    'code=fc4be23b4e972707f36b8a828a93ba8a',
    'dfid=0',
    'extdata=$hash',
    'kugouid=0',
    'mid=16249512204336365674023395779019',
    'mixsongid=$mixsongId',
    'p=$page',
    'pagesize=$_pageSize',
    'uuid=0',
    'ver=10',
  ].join('&');
  final signature = _kugouSign(params);

  final data = await _httpJson(
    'GET',
    'https://m.comment.service.kugou.com/r/v1/rank/newest'
        '?$params&signature=$signature',
    headers: {
      'accept': 'application/json',
      'user-agent':
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/107.0.0.0 Safari/537.36 '
          'Edg/107.0.1418.24',
    },
  );
  final m = data is Map ? (jsonMap(data) ?? const <String, dynamic>{}) : null;
  if (m == null || (m['list'] is! List)) return empty;
  final items = <CommentItem>[];
  for (final item in (jsonList(m['list']))) {
    final raw = item is Map
        ? (jsonMap(item) ?? const <String, dynamic>{})
        : const <String, dynamic>{};
    final like = raw['like'] is Map
        ? jsonNullableInt(jsonMap(raw['like'])?['likenum'])
        : null;
    int? createAt;
    final addtime = raw['addtime'];
    if (addtime is num) createAt = addtime.toInt() * 1000;
    items.add(
      CommentItem(
        id: raw['id']?.toString() ?? '',
        nickName: (jsonString(raw['user_name'])),
        avatar: jsonNullableString(raw['user_pic']),
        comment: (jsonString(raw['content'])),
        like: like ?? 0,
        createAt: createAt,
        location: jsonNullableString(raw['location']),
      ),
    );
  }
  return CommentPage(items: items, isEnd: items.length < _pageSize);
}

// ==================== 酷我 ====================

CommentItem _mapKw(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  int? createAt;
  final t = m['time'];
  if (t is num) createAt = t.toInt() * 1000;
  return CommentItem(
    id: m['id']?.toString() ?? '',
    nickName: (jsonString(m['u_name'])),
    avatar: jsonNullableString(m['u_pic']),
    comment: (jsonString(m['msg'])),
    like: (jsonNullableInt(m['like_num'])),
    createAt: createAt,
    replies: [for (final c in (jsonList(m['child_comments']))) _mapKw(c)],
  );
}

Future<CommentPage?> _fetchKw(Map<String, dynamic> musicInfo, int page) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final id = _id(musicInfo, ['id', 'rid']);
  if (id == null) return null;
  final start = (page - 1) * _pageSize;
  final data = await _httpJson(
    'GET',
    'https://ncomment.kuwo.cn/com.s?f=web&type=get_comment&aapiver=1'
        '&prod=kwplayer_ar_10.5.2.0&digest=15&sid=${Uri.encodeComponent(id)}'
        '&start=$start&msgflag=1&count=$_pageSize&newver=3&uid=0',
    headers: {'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 9;)'},
  );
  final m = data is Map ? (jsonMap(data) ?? const <String, dynamic>{}) : null;
  if (m == null || m['code'] != '200') return empty;
  final total =
      num.tryParse((m['comments_counts'] ?? '').toString())?.toInt() ?? 0;
  final comments = (jsonList(m['comments']));
  return CommentPage(
    items: comments.map(_mapKw).toList(),
    isEnd: page * _pageSize >= total || comments.isEmpty,
  );
}

// ==================== 咪咕 ====================

CommentItem _mapMg(Object? raw) {
  final m = raw is Map
      ? (jsonMap(raw) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  String? avatar;
  final au = m['author'];
  if (au is Map) {
    final av = (jsonMap(au) ?? const <String, dynamic>{})['avatar'];
    if (av is String && av.startsWith('//')) avatar = 'http:$av';
  }
  int? createAt;
  final ct = m['createTime'];
  if (ct is String) {
    createAt = DateTime.tryParse(ct)?.millisecondsSinceEpoch;
  }
  return CommentItem(
    id: m['commentId']?.toString() ?? '',
    nickName: au is Map
        ? (jsonString((jsonMap(au) ?? const <String, dynamic>{})['name']))
        : '',
    avatar: avatar,
    comment: (jsonString(m['body'])),
    like: (jsonNullableInt(m['praiseCount'])),
    createAt: createAt,
    replies: [for (final r in (jsonList(m['replyCommentList']))) _mapMg(r)],
  );
}

Future<CommentPage?> _fetchMg(Map<String, dynamic> musicInfo, int page) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final id = _id(musicInfo, ['id', 'copyrightId', 'copyright_id']);
  if (id == null) return null;
  final data = await _httpJson(
    'GET',
    'https://music.migu.cn/v3/api/comment/listComments'
        '?targetId=${Uri.encodeComponent(id)}&pageSize=$_pageSize&pageNo=$page',
    headers: {'User-Agent': _uaChrome, 'Referer': 'https://music.migu.cn'},
  );
  final m = data is Map ? (jsonMap(data) ?? const <String, dynamic>{}) : null;
  if (m == null || m['returnCode'] != '000000') return empty;
  final inner = m['data'] is Map
      ? (jsonMap(m['data']) ?? const <String, dynamic>{})
      : const <String, dynamic>{};
  final items = (jsonList(inner['items']));
  final total = (jsonInt(inner['itemTotal']));
  return CommentPage(
    items: items.map(_mapMg).toList(),
    isEnd: page * _pageSize >= total || items.isEmpty,
  );
}

// ==================== 汽水 ====================

Future<CommentPage?> _fetchQishui(
  Map<String, dynamic> musicInfo,
  int page,
) async {
  final empty = const CommentPage(items: [], isEnd: true);
  final id = _id(musicInfo, ['id', 'item_id', 'track_id']);
  if (id == null) return null;
  final params = {
    'aid': '386088',
    'app_name': 'luna_pc',
    'region': 'cn',
    'geo_region': 'cn',
    'os_region': 'cn',
    'sim_region': '',
    'device_id': '100000305367703244',
    'cdid': '',
    'iid': '',
    'version_name': '3.2.1',
    'version_code': '30020100',
    'channel': 'official',
    'build_mode': 'master',
    'network_carrier': '',
    'ac': 'wifi',
    'tz_name': 'Asia/Shanghai',
    'resolution': '',
    'device_platform': 'windows',
    'device_type': 'Windows',
    'os_version': 'Windows 11 Home China',
    'fp': '100000305367703244',
    'group_id': id,
    'cursor': '${(page - 1) * _pageSize}',
    'count': '$_pageSize',
    'group_type': '1',
    'image_strategy': '2',
  };
  final query = Uri(queryParameters: params).query;
  final data = await _httpJson(
    'GET',
    'https://api.qishui.com/luna/pc/comments?$query',
    headers: {
      'Accept': '*/*',
      'Content-Type': 'application/json; charset=utf-8',
      'User-Agent': 'LunaPC/3.2.1(343009595)',
      'x-luna-background-type': 'foreground',
      'x-luna-is-background-req': '0',
      'x-luna-is-local-user': '0',
    },
  );
  final m = data is Map ? (jsonMap(data) ?? const <String, dynamic>{}) : null;
  if (m == null || (jsonNullableInt(m['status_code'])) != 0) return empty;
  final comments = (jsonList(m['comments']));
  final items = <CommentItem>[];
  for (final raw in comments) {
    final c = raw is Map
        ? (jsonMap(raw) ?? const <String, dynamic>{})
        : const <String, dynamic>{};
    final user = c['user'] is Map
        ? (jsonMap(c['user']) ?? const <String, dynamic>{})
        : null;
    final av = user?['medium_avatar_url'];
    final rawTime = c['time_created'];
    final t = rawTime is num ? rawTime.toInt() : 0;
    final createAt = t > 0 && t < 1000000000000 ? t * 1000 : t;
    items.add(
      CommentItem(
        id: c['id']?.toString() ?? '',
        nickName: (jsonString(user?['nickname'])),
        avatar: av is String ? av : null,
        comment: (jsonString(c['content'])),
        like: (jsonNullableInt(c['count_digged'])),
        createAt: createAt > 0 ? createAt : null,
      ),
    );
  }
  return CommentPage(
    items: items,
    isEnd: m['has_more'] == false || items.length < _pageSize,
  );
}

// ==================== 工具 ====================

String? _id(Map<String, dynamic> musicInfo, List<String> keys) {
  String? pick(Map<String, dynamic> m, String key) {
    final v = m[key];
    if (v == null) return null;
    final s = v.toString();
    return s.isEmpty ? null : s;
  }

  for (final k in keys) {
    final v = pick(musicInfo, k);
    if (v != null) return v;
  }
  final raw = musicInfo['rawData'];
  if (raw is Map) {
    final rm = (jsonMap(raw) ?? const <String, dynamic>{});
    for (final k in keys) {
      final v = pick(rm, k);
      if (v != null) return v;
    }
  }
  return null;
}
