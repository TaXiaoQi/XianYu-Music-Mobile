import 'dart:async';
import 'dart:convert';
import '../core/json_safe.dart';
import '../core/library_platform.dart' show hostPlatformId;
import '../rust/api.dart' as frb;
import 'auth_provider.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
import 'account_api.dart';

extension AccountApiStats on AccountApi {
  static String _wallpaperString(dynamic v) => v == null ? '' : v.toString();

  static int _wallpaperInt(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) return num.tryParse(v)?.toInt() ?? 0;
    return 0;
  }

  static Map<String, dynamic> normalizeWallpaper(Map<dynamic, dynamic> w) {
    final status = w['status'];
    return {
      'id': _wallpaperInt(w['id']),
      'title': _wallpaperString(w['title']),
      'description': _wallpaperString(w['description']),
      'imageUrl': _wallpaperString(
        w['imageUrl'] ?? w['image_url'] ?? w['image'],
      ),
      'thumbnailUrl': _wallpaperString(
        w['thumbnailUrl'] ??
            w['thumbnail_url'] ??
            w['imageUrl'] ??
            w['image_url'] ??
            w['image'],
      ),
      'videoUrl': _wallpaperString(w['videoUrl'] ?? w['video_url']),
      'videoPoster': _wallpaperString(w['videoPoster'] ?? w['video_poster']),
      'videoSha256': _wallpaperString(w['videoSha256'] ?? w['video_sha256']),
      'videoDuration': _wallpaperInt(w['videoDuration'] ?? w['video_duration']),
      'videoSize': _wallpaperInt(w['videoSize'] ?? w['video_size']),
      'mediaType': _wallpaperString(w['mediaType'] ?? w['media_type']),
      'category': _wallpaperString(w['category']),
      'status': status == null ? 'pending' : _wallpaperString(status),
      'uploaderId': _wallpaperString(
        w['uploaderId'] ?? w['uploader_id'] ?? w['ciyuanxi_id'],
      ),
      'uploaderNickname': _wallpaperString(
        w['uploaderNickname'] ?? w['uploaded_by_nickname'] ?? w['nickname'],
      ),
      'createdAt': _wallpaperString(w['createdAt'] ?? w['created_at']),
    };
  }

  Future<List<Map<String, dynamic>>> fetchWallpapers() async {
    final data = await auth.requestActionList('list_wallpapers', {
      'platform': 'mobile',
    }, fetchTimeoutMs: 15000);
    final list = data is List ? data : const <dynamic>[];
    return jsonMapList(list).map(normalizeWallpaper).toList();
  }

  Future<List<Map<String, dynamic>>> fetchMyWallpapers() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录账号后再查看我的上传'));
    }
    final data = await auth.requestActionList('my_wallpapers', {
      'ciyuanxi_id': ciyuanxiId,
      'platform': 'mobile',
    }, fetchTimeoutMs: 15000);
    final list = data is List ? data : const <dynamic>[];
    return jsonMapList(list).map(normalizeWallpaper).toList();
  }

  Future<void> uploadWallpaper({
    required String title,
    required String description,
    required String category,
    required String imageData,
    String? videoData,
    int videoDuration = 0,
    String mediaType = 'video',
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录账号后再上传壁纸'));
    }
    final isVideo = videoData != null && videoData.isNotEmpty;
    await actionRequest('upload_wallpaper', {
      'ciyuanxi_id': ciyuanxiId,
      'nickname': auth.currentState.user?.nickname ?? '',
      'title': title,
      'description': description,
      'category': category.trim().isEmpty ? tr('用户上传') : category.trim(),
      'platform': 'mobile',
      'image_data': imageData,
      if (isVideo) 'video_data': videoData,
      if (isVideo) 'video_duration': videoDuration,
      if (isVideo) 'media_type': mediaType,
    }, fetchTimeoutMs: isVideo ? 600000 : 90000);
  }

  Future<LeaderboardData> fetchLeaderboard({
    int limit = 50,
    String period = 'total',
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    final data = await actionRequest('get_leaderboard', {
      if (ciyuanxiId != null && ciyuanxiId.isNotEmpty)
        'ciyuanxi_id': ciyuanxiId,
      'limit': limit,
      'period': period,
    }, fetchTimeoutMs: 12000);
    // 归一化走统一后端（core leaderboard：nickname 回落、is_me 双保险、
    // total_users 回落），与桌面端共用同一语义单点
    final normalized = await frb.normalizeLeaderboard(
      payloadJson: jsonEncode(data),
      viewerCiyuanxiId: (ciyuanxiId != null && ciyuanxiId.isNotEmpty)
          ? ciyuanxiId
          : null,
    );
    return LeaderboardData.fromJson(
      jsonMap(jsonDecode(normalized)) ?? const <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> reportListenStatsDelta({
    required int deltaTotal,
    required int deltaDaily,
    int elapsedSecs = -1,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      return const {};
    }
    try {
      final data = await actionRequest('report_listen_stats', {
        'ciyuanxi_id': ciyuanxiId,
        'stats_mode': 'delta',
        'delta_duration': deltaTotal.clamp(0, 1 << 31),
        'delta_daily_duration': deltaDaily.clamp(0, 1 << 31),
        'elapsed_secs': elapsedSecs,
        // 弱网（蜂窝信号差）下 8s 频繁超时导致回执拿不到、快照进不来，
        // 个人中心会退化为纯本地口径与排行榜脱节；放宽到与排行榜同级
      }, fetchTimeoutMs: 15000);
      final resetAt = data['reset_at'];
      if (resetAt is String && resetAt.isNotEmpty) {
        return {'resetAt': resetAt};
      }
      return {
        'total': (jsonInt(data['server_total_duration'])),
        'daily': (jsonInt(data['server_daily_duration'])),
        'weekly': (jsonInt(data['server_weekly_duration'])),
        'acceptedTotal': (jsonInt(data['accepted_total'])),
        'acceptedDaily': (jsonInt(data['accepted_daily'])),
        'serverElapsedSecs': (jsonInt(data['server_elapsed_secs'], -1)),
      };
    } catch (_) {
      return const {};
    }
  }

  /// 听歌事件流水上报（v2：幂等事件，服务端唯一账本）。
  /// 与 reportListenStatsDelta 不同：失败直接抛异常——调用方必须区分
  /// 成功/失败来决定删不删事件队列（失败保留队列重试，幂等键保证不重报）。
  Future<Map<String, dynamic>> reportListenEvents({
    required String batchId,
    required List<Map<String, dynamic>> events,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw StateError('未登录，听歌事件暂缓上报');
    }
    final data = await actionRequest('report_listen_events', {
      'ciyuanxi_id': ciyuanxiId,
      'batch_id': batchId,
      'events': events,
      // 弱网（蜂窝信号差）下 8s 频繁超时导致回执拿不到、快照进不来，
      // 个人中心会退化为纯本地口径与排行榜脱节；放宽到与排行榜同级
    }, fetchTimeoutMs: 15000);
    return {
      'resetAt': (data['reset_at'] ?? '').toString(),
      'reason': (data['reason'] ?? '').toString(),
      'total': (jsonInt(data['server_total_duration'])),
      'daily': (jsonInt(data['server_daily_duration'])),
      'weekly': (jsonInt(data['server_weekly_duration'])),
      'accepted': (jsonInt(data['accepted'])),
    };
  }

  /// 纯快照拉取：零上报，云端现算值（总/今日/近七日）。失败返回空表。
  Future<Map<String, dynamic>> fetchListenStatsSummary() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      return const {};
    }
    try {
      final data = await actionRequest('get_listen_stats_summary', {
        'ciyuanxi_id': ciyuanxiId,
      }, fetchTimeoutMs: 15000);
      return {
        'resetAt': (data['reset_at'] ?? '').toString(),
        'total': (jsonInt(data['server_total_duration'])),
        'daily': (jsonInt(data['server_daily_duration'])),
        'weekly': (jsonInt(data['server_weekly_duration'])),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> reportAppOpen() async {
    final info = await deviceInfo();
    await fireAndForget('open', {
      ...info,
      'platform': 'mobile',
      'ciyuanxi_id': currentCiyuanxiId ?? '',
    });
  }

  Future<void> reportSearch(
    String keyword,
    String source,
    int resultCount,
  ) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    final info = await deviceInfo();
    await fireAndForget('search', {
      'device_id': info['device_id'],
      'keyword': trimmed,
      'source': source,
      'result_count': resultCount,
    });
  }

  Future<void> reportInputStats(int charCount) async {
    if (charCount <= 0) return;
    final info = await deviceInfo();
    await fireAndForget('input_stats', {
      'device_id': info['device_id'],
      'char_count': charCount,
    });
  }

  Future<void> reportError({
    required String errorType,
    required String errorMessage,
    String errorStack = '',
    String page = '',
  }) async {
    final info = await deviceInfo();
    await fireAndForget('error', {
      ...info,
      'platform': hostPlatformId(),
      'error_type': errorType,
      'error_message': errorMessage,
      'error_stack': errorStack,
      'page': page,
    });
  }

  Future<void> reportUserBehavior({
    required String songId,
    required String songName,
    required String singer,
    required String songHash,
    required String source,
    required String action,
    required int listenDuration,
    required int playCount,
  }) async {
    final info = await deviceInfo();
    await fireAndForget('report_user_behavior', {
      ...info,
      'song_id': songId,
      'song_name': songName,
      'singer': singer,
      'song_hash': songHash,
      'source': source,
      'action': action,
      'listen_duration': listenDuration,
      'play_count': playCount,
    });
  }

  /// 主题广场：服务端只返回已过审（status=normal）的 mobile 主题。
  ///
  /// 必须走 [AuthNotifier.requestActionList]：该 action 的 `data` 是**数组**，
  /// 走 `requestAction` 会在把 `data` 转 `Map` 时抛类型错。
  Future<dynamic> listThemes({String platform = 'mobile'}) {
    return auth.requestActionList('list_themes', {'platform': platform});
  }

  /// 我的上传：返回该弦予号上传的全部主题（服务端不过滤 status，含待审）。
  ///
  /// 同上，`data` 为数组，用 [AuthNotifier.requestActionList]。
  Future<dynamic> myThemes({
    required String ciyuanxiId,
    String platform = 'mobile',
  }) {
    return auth.requestActionList('my_themes', {
      'ciyuanxi_id': ciyuanxiId,
      'platform': platform,
    });
  }
}
