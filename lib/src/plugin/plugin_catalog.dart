import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/json_safe.dart';
import '../player/player_provider.dart';
import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import '../rust/api.dart' as rust;
import 'host_sheet_import.dart';
import 'lx_plugin_gate.dart';
import 'plugin_backup_import.dart' show lxSourceKeyForPlatform;
import 'plugin_engine.dart';
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';
part 'plugin_catalog.service.dart';
part 'plugin_catalog.utils.dart';
part 'plugin_catalog.service.part2.dart';

class PluginCatalogService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  PluginCatalogService(this.engine, this.sources);

  /// 判断输入是否像歌单分享链接或纯数字歌单 ID。
  /// 自己的歌单只能靠链接/ID 精确导入，公开搜索搜不到。
  /// 优先调 Rust（Core music/playlist_link 单点实现），失败回退 Dart 实现。
  static Future<bool> looksLikeSheetLinkOrId(String keyword) async {
    try {
      return await rust.looksLikeSheetLinkOrId(keyword: keyword);
    } catch (_) {
      return _looksLikeSheetLinkOrIdSync(keyword);
    }
  }

  /// Dart 同步实现（fallback，与 Core 行为对齐，含酷狗 gcid /
  /// global_collection_id 关键词）。
  static bool _looksLikeSheetLinkOrIdSync(String keyword) {
    final t = keyword.trim().toLowerCase();
    if (t.isEmpty) return false;
    if (RegExp(r'^\d{6,}$').hasMatch(t)) return true;
    return RegExp(
      r'https?://|\.com|\.cn|\.cc|netease|kugou|kuwo|qishui|douyin|qq\.com|gcid_|global_collection_id',
    ).hasMatch(t);
  }

  /// 链接类输入规范化成纯歌单 ID 再传给插件 importMusicSheet。
  /// 部分插件（如 BakaMusic QQ[T]）的 URL 正则有缺陷：
  /// playlist.html?id=... 解析不出 ID（只有 &id= 才命中），直接传 URL
  /// 会导致插件把链接当搜索词、导入到无关歌单（歌单名显示成链接）。
  /// 插件普遍支持纯数字 ID（musicfree 标准协议），与桌面端 parseLink 同规则。
  /// 酷狗 gcid/global_collection_id 歌单无纯数字 ID 可提取，Core/桌面均
  /// 整串透传（保留 gcid_ 前缀 / 原链接），插件 importMusicSheet 的酷狗
  /// 实现本就按整串 gcid/global_collection_id 匹配，与桌面一致。
  /// 优先调 Rust（Core music/playlist_link 单点实现），失败回退 Dart 实现。
  static Future<String> normalizeSheetLinkKeyword(String keyword) async {
    try {
      final n = await rust.normalizeSheetLinkKeyword(input: keyword);
      if (n != null) return n.id;
      return keyword.trim();
    } catch (_) {
      return _normalizeSheetLinkKeywordSync(keyword);
    }
  }

  /// Dart 同步实现（fallback，与 Core 行为对齐：7 条平台正则 + 酷狗
  /// gcid/global_collection_id 整串透传 + 网易短链 /playlist/n/n/ 形态 +
  /// 混合文本抽 URL 两段式）。
  static String _normalizeSheetLinkKeywordSync(String keyword) {
    final t = keyword.trim();
    // 纯数字 ID 透传（Core `^\d+$` 分支，先于 link-like 判定）
    if (RegExp(r'^\d+$').hasMatch(t)) return t;
    if (!_looksLikeSheetLinkOrIdSync(t)) return t;
    // 混合文本两段式（对齐桌面 parseLink）：整串匹配失败再抽第一条 URL 重试
    final candidates = <String>[t];
    final extracted = _extractFirstUrl(t);
    if (extracted != null && extracted != t) candidates.add(extracted);
    for (final cand in candidates) {
      final hit = _matchSheetPatterns(cand);
      if (hit != null) return hit;
    }
    return t;
  }

  /// 混合文本抽取第一条 URL（对齐桌面 URL_EXTRACTOR 字符排除集）。
  static String? _extractFirstUrl(String text) {
    final m = RegExp(r'https?://[^\s<>"{}|\\^`\[\]]+').firstMatch(text);
    return m?.group(0);
  }

  /// 酷狗 gcid / global_collection_id 整串透传 + 7 条平台正则
  /// （对齐 Core match_sheet_patterns 的优先级顺序）。
  static String? _matchSheetPatterns(String text) {
    // 酷狗 gcid：命中 → 整串透传（保留 gcid_ 前缀），位于路径正则之前
    if (RegExp(r'gcid_(\w+)').hasMatch(text)) return text;
    final patterns = <RegExp>[
      RegExp(r'/playlist/(\d+)'),
      // 网易短链形态（桌面 wyRegex2）：上一条已是超集，显式列出仅作对照
      RegExp(r'/playlist/(\d+)/\d+/.+'),
      RegExp(r'[?&]id=(\d+)'),
      RegExp(r'playlistId=(\d+)'),
      RegExp(r'playlists?_detail/(\d+)'),
      RegExp(r'/playsquare/(\d+)'),
      RegExp(r'/(\d+)\.html'),
      RegExp(r'/special/(?:single/)?(\d+)'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(text);
      if (m != null) return m.group(1)!;
    }
    // 酷狗 global_collection_id：整串透传（桌面 matchKg 兜底分支）
    if (text.contains('global_collection_id')) return text;
    return null;
  }

  /// 判断输入是否为「缺歌单 id 的 QQ 分享页链接」（对齐 Core
  /// playlist_link::qq_share_link_missing_id，正则同源）。
  /// 背景（实测）：n3/taoge 分享页无 id 时页面返回「歌单不存在」，
  /// hosteuin 仅是分享者 uin，链接本身换不出 disstid；直传插件会把
  /// URL 当搜索词导入到无关歌单，端上需跳过直传链路。
  static bool qqShareLinkMissingId(String keyword) {
    final t = keyword.trim().toLowerCase();
    if (!t.contains('y.qq.com')) return false;
    if (!t.contains('playlist.html') && !t.contains('taoge.html')) {
      return false;
    }
    return !RegExp(
      r'[?&]id=\d+|/playlist/\d+|/playsquare/\d+|"?(disstid|dissid)"?\s*:',
    ).hasMatch(t);
  }

  Future<List<MfSheetItem>> searchSheets(
    PluginSource source,
    String keyword,
  ) async {
    // 链接/歌单 ID 优先走 importMusicSheet 精确导入：公开搜索会把链接当
    // 关键词，搜出来的全是别人的同名歌单。
    final linkLike = await looksLikeSheetLinkOrId(keyword);
    if (linkLike) {
      final exact = await importSheetExact(source, keyword);
      if (exact != null) return [exact];
    }
    for (final type in ['sheet', 'playlist', 'album']) {
      final list = await _tryCallRawList(source, 'search', [keyword, 1, type]);
      if (list.isEmpty) continue;
      final sheets = list
          .map((m) {
            if (type == 'album') m['_isAlbum'] = true;
            return _toSheet(m, source);
          })
          .where((s) => s.title.isNotEmpty)
          .toList();
      if (sheets.isNotEmpty) return sheets;
    }
    if (!linkLike) {
      final rawTracks = await _tryCallRawList(source, 'importMusicSheet', [
        keyword,
      ]);
      if (rawTracks.isNotEmpty) {
        return _sheetFromImportedTracks(source, keyword, rawTracks);
      }
    }
    return const [];
  }

  /// 酷狗歌单宿主兜底：插件 importMusicSheet 失败后调用。
  /// 链接类输入直接尝试；纯数字 ID 仅在酷狗系插件下尝试。
  Future<MfSheetItem?> _kgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KgSheetImport.isKgKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            KgSheetImport.isKgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kg')) return null;
    final kg = await KgSheetImport.import(keyword);
    if (kg == null || kg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kg);
  }

  /// 汽水歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _qsFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        QishuiSheetImport.isQishuiKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            QishuiSheetImport.isQishuiSource(source.name, source.sources));
    // 内置兜底仅在存在启用的汽水相关插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'qishui')) return null;
    final qs = await QishuiSheetImport.import(keyword);
    if (qs == null || qs.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, qs);
  }

  /// 网易云歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _wyFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        WySheetImport.isWyKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            WySheetImport.isWySource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'wy')) return null;
    final wy = await WySheetImport.import(keyword);
    if (wy == null || wy.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, wy);
  }

  /// QQ 音乐歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _txFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        TxSheetImport.isTxKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            TxSheetImport.isTxSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'tx')) return null;
    final tx = await TxSheetImport.import(keyword);
    if (tx == null || tx.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, tx);
  }

  /// 酷我歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _kwFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KwSheetImport.isKwKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            KwSheetImport.isKwSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kw')) return null;
    final kw = await KwSheetImport.import(keyword);
    if (kw == null || kw.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kw);
  }

  /// 咪咕歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _mgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        MgSheetImport.isMgKeyword(keyword) ||
        (await looksLikeSheetLinkOrId(keyword) &&
            MgSheetImport.isMgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'mg')) return null;
    final mg = await MgSheetImport.import(keyword);
    if (mg == null || mg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, mg);
  }

  // ==================== 队列项转换 ====================

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    // LX 聚合源取链依赖平台键（kg/kw/…），songJson 缺顶层 source 时插件必报
    // 「无支持的音乐平台」。曲目自带 platform/source（宿主导入）优先归一化，
    // 否则回退插件唯一声明平台
    String? sourceKey;
    if (source.format == PluginFormat.lx) {
      sourceKey = lxSourceKeyForPlatform(r.source);
      if (sourceKey.isEmpty && source.sources.length == 1) {
        sourceKey = source.sources.first;
      }
    }
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': source.format.value,
      if (sourceKey != null && sourceKey.isNotEmpty) 'source': sourceKey,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'plugin://${source.id}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: _parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: '320k',
    );
  }
}

class MfSheetItem {
  final String id;
  final String title;
  final String artist;
  final String? coverUrl;
  final int? playCount;
  final int? trackCount;
  final String platform;
  final String pluginId;
  final bool isTopList;
  final bool isAlbum;
  final Map<String, dynamic> raw;

  const MfSheetItem({
    required this.id,
    required this.title,
    this.artist = '',
    this.coverUrl,
    this.playCount,
    this.trackCount,
    this.platform = '',
    required this.pluginId,
    this.isTopList = false,
    this.isAlbum = false,
    required this.raw,
  });

  String get subtitle {
    final parts = <String>[
      if (artist.isNotEmpty) artist,
      if (trackCount != null && trackCount! > 0)
        tr('{n} 首', {'n': trackCount!}),
      if (playCount != null && playCount! > 0) _formatCount(playCount!),
    ];
    return parts.join(' · ');
  }

  static String _formatCount(int n) {
    if (n >= 100000000) {
      return tr('{n}亿', {'n': (n / 100000000).toStringAsFixed(1)});
    }
    if (n >= 10000) return tr('{n}万', {'n': (n / 10000).toStringAsFixed(1)});
    return '$n';
  }
}

class MfArtistItem {
  final String id;
  final String name;
  final String? avatarUrl;
  final String platform;
  final String pluginId;
  final Map<String, dynamic> raw;

  const MfArtistItem({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.platform = '',
    required this.pluginId,
    required this.raw,
  });
}

class MfAlbumItem {
  final String id;
  final String name;
  final String artist;
  final String? coverUrl;
  final String platform;
  final String pluginId;
  final Map<String, dynamic> raw;

  const MfAlbumItem({
    required this.id,
    required this.name,
    this.artist = '',
    this.coverUrl,
    this.platform = '',
    required this.pluginId,
    required this.raw,
  });
}
