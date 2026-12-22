import 'dart:convert';
import '../core/json_safe.dart';
import '../i18n/i18n.dart';

/// 插件协议歌曲条目归一化：rawData 展开，platform / title / artist /
/// id / songmid 补齐。
///
/// mf / baka / 评论等宿主路径共用这一份实现，避免多份拷贝行为漂移。
/// 边界取值统一走 `json_safe`，不做 `as dynamic` 强转。
Map<String, dynamic> normalizePluginMusicItem(
  String platformName,
  Map<String, dynamic> songInfo,
) {
  final raw = songInfo['rawData'];
  final musicItem = raw is Map<String, dynamic>
      ? Map<String, dynamic>.from(raw)
      : Map<String, dynamic>.from(songInfo);
  if (musicItem['platform'] == null) {
    musicItem['platform'] = platformName;
  }
  if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
    musicItem['title'] = songInfo['name'];
  }
  if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
    musicItem['artist'] = songInfo['singer'];
  }
  final songmid = jsonString(songInfo['songmid']).trim();
  if (songmid.isNotEmpty) {
    // 按“值是否为空”判断：id 键存在但值为空串/空白时同样回填，
    // 不能写成 `!containsKey('id') && value.isEmpty`（前者成立时后者恒真）。
    final hasId = jsonString(musicItem['id']).trim().isNotEmpty;
    if (!hasId) musicItem['id'] = songInfo['songmid'];
    if (!musicItem.containsKey('songmid')) {
      musicItem['songmid'] = songInfo['songmid'];
    }
  }
  return musicItem;
}

enum PluginFormat {
  lx('lx'),
  musicfree('musicfree'),
  baka('baka'),
  anime('anime');

  final String value;
  const PluginFormat(this.value);

  static PluginFormat fromValue(String? v) {
    switch (v) {
      case 'musicfree':
        return PluginFormat.musicfree;
      case 'baka':
        return PluginFormat.baka;
      case 'anime':
        return PluginFormat.anime;
      default:
        return PluginFormat.lx;
    }
  }
}

extension PluginFormatX on PluginFormat {
  /// MF 兼容格式：走 MusicFree 沙箱加载/搜索/导入等通用能力的格式集合
  bool get usesMfSandbox =>
      this == PluginFormat.musicfree ||
      this == PluginFormat.baka ||
      this == PluginFormat.anime;
}

bool usesMfSandboxValue(String? v) =>
    v == 'musicfree' || v == 'baka' || v == 'anime';

class PluginSource {
  final String id;
  final String name;
  final PluginFormat format;
  final String version;
  final String author;
  final String description;
  final String filePath;
  final String sourceUrl;
  final int importedAt;
  bool enabled;

  /// 最近一次 enabled 切换时间戳（毫秒）：跨端同步 enabled LWW 依据，
  /// 0 表示从未切换（旧端快照按缺省 0 处理，不会覆盖本端未同步的开关）
  int enabledUpdatedAt;
  bool updateAvailable;
  final List<String> sources;
  final bool isBuiltin;
  final int? sortOrder;

  PluginSource({
    required this.id,
    required this.name,
    required this.format,
    this.version = '',
    this.author = '',
    this.description = '',
    this.filePath = '',
    this.sourceUrl = '',
    required this.importedAt,
    this.enabled = true,
    this.enabledUpdatedAt = 0,
    this.updateAvailable = false,
    this.sources = const [],
    this.isBuiltin = false,
    this.sortOrder,
  });

  PluginSource copyWith({
    bool? enabled,
    int? enabledUpdatedAt,
    bool? updateAvailable,
    String? version,
    List<String>? sources,
    int? sortOrder,
    bool clearSortOrder = false,
  }) {
    return PluginSource(
      id: id,
      name: name,
      format: format,
      version: version ?? this.version,
      author: author,
      description: description,
      filePath: filePath,
      sourceUrl: sourceUrl,
      importedAt: importedAt,
      enabled: enabled ?? this.enabled,
      enabledUpdatedAt: enabledUpdatedAt ?? this.enabledUpdatedAt,
      updateAvailable: updateAvailable ?? this.updateAvailable,
      sources: sources ?? this.sources,
      isBuiltin: isBuiltin,
      sortOrder: clearSortOrder ? null : (sortOrder ?? this.sortOrder),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'format': format.value,
    'version': version,
    'author': author,
    'description': description,
    'filePath': filePath,
    'sourceUrl': sourceUrl,
    'importedAt': importedAt,
    'enabled': enabled,
    'enabledUpdatedAt': enabledUpdatedAt,
    'updateAvailable': updateAvailable,
    'sources': sources,
    'isBuiltin': isBuiltin,
    'sortOrder': sortOrder,
  };

  factory PluginSource.fromJson(Map<String, dynamic> json) => PluginSource(
    id: jsonString(json['id']),
    name: jsonString(json['name'], ''),
    format: PluginFormat.fromValue(jsonNullableString(json['format'])),
    version: jsonString(json['version'], ''),
    author: jsonString(json['author'], ''),
    description: jsonString(json['description'], ''),
    filePath: jsonString(json['filePath'], ''),
    sourceUrl: jsonString(json['sourceUrl'], ''),
    importedAt: jsonInt(json['importedAt']),
    enabled: jsonBool(json['enabled'], true),
    enabledUpdatedAt: jsonInt(json['enabledUpdatedAt']),
    updateAvailable: jsonBool(json['updateAvailable'], false),
    sources: jsonList(json['sources']).whereType<String>().toList(),
    isBuiltin: jsonBool(json['isBuiltin'], false),
    sortOrder: jsonNullableInt(json['sortOrder']),
  );
}

List<PluginSource> sortPluginSources(List<PluginSource> sources) {
  final indexed = <(PluginSource, int)>[];
  for (var i = 0; i < sources.length; i++) {
    indexed.add((sources[i], i));
  }
  indexed.sort((x, y) {
    final cmp = (x.$1.sortOrder ?? 0).compareTo(y.$1.sortOrder ?? 0);
    if (cmp != 0) return cmp;
    return x.$2.compareTo(y.$2);
  });
  return indexed.map((e) => e.$1).toList();
}

class EngineLog {
  final String level;
  final String message;
  final int callId;

  EngineLog({required this.level, required this.message, required this.callId});

  factory EngineLog.fromJson(Map<String, dynamic> json) => EngineLog(
    level: jsonString(json['level'], 'log'),
    message: jsonString(json['message'], ''),
    callId: jsonInt(json['callId']),
  );
}

/// LX 插件自报更新（updateAlert）载荷（Rust 沙箱桥校验后随 load/call 结果送达）。
class LxUpdateAlertPayload {
  final String pluginId;
  final String log;
  final String? updateUrl;

  const LxUpdateAlertPayload({
    required this.pluginId,
    required this.log,
    this.updateUrl,
  });

  /// 会话内去重指纹。
  String get fingerprint => '$pluginId|$log|$updateUrl';

  factory LxUpdateAlertPayload.fromMap(Map<String, dynamic> json) =>
      LxUpdateAlertPayload(
        pluginId: (json['pluginId'] ?? '').toString(),
        log: (json['log'] ?? '').toString(),
        updateUrl: json['updateUrl']?.toString(),
      );
}

List<LxUpdateAlertPayload> _parseLxUpdateAlerts(dynamic raw) {
  if (raw is! List) return const [];
  return [
    for (final e in raw)
      if (e is Map) LxUpdateAlertPayload.fromMap(Map<String, dynamic>.from(e)),
  ];
}

class EngineLoadResult {
  final bool ok;
  final String? error;
  final Map<String, dynamic>? metadata;
  final List<EngineLog> logs;
  final List<LxUpdateAlertPayload> lxUpdateAlerts;

  EngineLoadResult({
    required this.ok,
    this.error,
    this.metadata,
    this.logs = const [],
    this.lxUpdateAlerts = const [],
  });

  factory EngineLoadResult.fromJson(Map<String, dynamic> json) =>
      EngineLoadResult(
        ok: jsonBool(json['ok'], false),
        error: jsonNullableString(json['error']),
        metadata: jsonMap(json['metadata']),
        logs: jsonMapList(json['logs']).map(EngineLog.fromJson).toList(),
        lxUpdateAlerts: _parseLxUpdateAlerts(json['lxUpdateAlerts']),
      );

  static EngineLoadResult fromJsonString(String json) {
    try {
      final map = jsonMap(jsonDecode(json));
      if (map == null) {
        return EngineLoadResult(ok: false, error: tr('引擎返回解析失败'));
      }
      return EngineLoadResult.fromJson(map);
    } catch (_) {
      return EngineLoadResult(ok: false, error: tr('引擎返回解析失败'));
    }
  }
}

class EngineCallResult {
  final bool ok;
  final String? error;
  final dynamic data;
  final List<EngineLog> logs;
  final List<LxUpdateAlertPayload> lxUpdateAlerts;

  EngineCallResult({
    required this.ok,
    this.error,
    this.data,
    this.logs = const [],
    this.lxUpdateAlerts = const [],
  });

  factory EngineCallResult.fromJson(Map<String, dynamic> json) =>
      EngineCallResult(
        ok: jsonBool(json['ok'], false),
        error: jsonNullableString(json['error']),
        data: json['data'],
        logs: jsonMapList(json['logs']).map(EngineLog.fromJson).toList(),
        lxUpdateAlerts: _parseLxUpdateAlerts(json['lxUpdateAlerts']),
      );

  static EngineCallResult fromJsonString(String json) {
    try {
      final map = jsonMap(jsonDecode(json));
      if (map == null) {
        return EngineCallResult(ok: false, error: tr('引擎返回解析失败'));
      }
      return EngineCallResult.fromJson(map);
    } catch (_) {
      return EngineCallResult(ok: false, error: tr('引擎返回解析失败'));
    }
  }
}

class LxSourceInfo {
  final String type;
  final String? name;
  final List<String> actions;
  final List<String> qualitys;

  LxSourceInfo({
    required this.type,
    this.name,
    this.actions = const [],
    this.qualitys = const [],
  });

  factory LxSourceInfo.fromJson(Map<String, dynamic> json) => LxSourceInfo(
    type: jsonString(json['type'], 'music'),
    name: jsonNullableString(json['name']),
    actions: jsonList(json['actions']).whereType<String>().toList(),
    qualitys: jsonList(json['qualitys']).whereType<String>().toList(),
  );
}

class LxInitInfo {
  final Map<String, LxSourceInfo> sources;

  LxInitInfo({this.sources = const {}});

  factory LxInitInfo.fromJson(Map<String, dynamic> json) {
    final raw = json['sources'];
    final map = <String, LxSourceInfo>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          map[key.toString()] = LxSourceInfo.fromJson(value);
        }
      });
    }
    return LxInitInfo(sources: map);
  }
}

class PluginSearchResult {
  final String name;
  final String singer;
  final String albumName;
  final String? albumId;
  final String songmid;
  final String source;
  final String interval;
  final String? img;
  final String? hash;
  final String? strMediaMid;
  final dynamic songId;
  final String? albumMid;
  final String? copyrightId;
  final List<Map<String, dynamic>> types;
  final Map<String, dynamic>? lxTypes;
  final Map<String, dynamic>? rawData;

  PluginSearchResult({
    required this.name,
    required this.singer,
    required this.albumName,
    this.albumId,
    required this.songmid,
    required this.source,
    this.interval = '',
    this.img,
    this.hash,
    this.strMediaMid,
    this.songId,
    this.albumMid,
    this.copyrightId,
    this.types = const [],
    this.lxTypes,
    this.rawData,
  });

  PluginSearchResult copyWith({String? interval, String? img}) =>
      PluginSearchResult(
        name: name,
        singer: singer,
        albumName: albumName,
        albumId: albumId,
        songmid: songmid,
        source: source,
        interval: interval ?? this.interval,
        img: img ?? this.img,
        hash: hash,
        strMediaMid: strMediaMid,
        songId: songId,
        albumMid: albumMid,
        copyrightId: copyrightId,
        types: types,
        lxTypes: lxTypes,
        rawData: rawData,
      );

  Map<String, dynamic> toJson() => {
    'name': name,
    'singer': singer,
    'albumName': albumName,
    'albumId': albumId,
    'songmid': songmid,
    'source': source,
    'interval': interval,
    'img': img,
    'hash': hash,
    'strMediaMid': strMediaMid,
    'songId': songId,
    'albumMid': albumMid,
    'copyrightId': copyrightId,
    'types': types,
    '_types': lxTypes,
    'rawData': rawData,
  };

  factory PluginSearchResult.fromJson(Map<String, dynamic> json) =>
      PluginSearchResult(
        name: jsonString(json['name'], ''),
        singer: jsonString(json['singer'], ''),
        albumName: jsonString(json['albumName'], ''),
        albumId: jsonNullableString(json['albumId']),
        songmid: jsonString(json['songmid'], ''),
        source: jsonString(json['source'], ''),
        interval: jsonString(json['interval'], ''),
        img: jsonNullableString(json['img']),
        hash: jsonNullableString(json['hash']),
        strMediaMid: jsonNullableString(json['strMediaMid']),
        songId: json['songId'],
        albumMid: jsonNullableString(json['albumMid']),
        copyrightId: jsonNullableString(json['copyrightId']),
        types: jsonMapList(json['types']),
        lxTypes: jsonMap(json['_types']),
        rawData: jsonMap(json['rawData']),
      );
}
