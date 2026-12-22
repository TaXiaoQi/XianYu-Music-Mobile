import 'dart:async';
import '../core/json_safe.dart';
import '../core/settings.dart';
import 'auth_provider.dart';
import 'server_models.dart';
import '../i18n/i18n.dart';
import 'account_api.dart';

extension AccountApiSync on AccountApi {
  Future<void> uploadSettings(
    AppSettings settings, {
    Map<String, int>? sectionTs,
    String platform = 'mobile',
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    // 分节时间戳账本随载荷上云（服务端按不透明 JSON 存取），供其他端按分节 LWW
    await actionRequest('settings_sync_upload', {
      'user_id': ciyuanxiId,
      'platform': platform,
      'settings': {
        ...settingsToSyncMap(settings),
        if (sectionTs != null && sectionTs.isNotEmpty)
          '__sectionTs__': sectionTs,
      },
    }, fetchTimeoutMs: 20000);
  }

  /// 上传公共层载荷（canonical 键 + 逐字段账本）
  Future<void> uploadCommonSettings(
    Map<String, dynamic> payload, {
    required Map<String, int> sectionTs,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    await actionRequest('settings_sync_upload', {
      'user_id': ciyuanxiId,
      'platform': 'common',
      'settings': {...payload, '__sectionTs__': sectionTs},
    }, fetchTimeoutMs: 20000);
  }

  Future<Map<String, dynamic>?> downloadSettings() async =>
      (await downloadSettingsCrossPlatform()).$1;

  /// 下载移动端快照（同端闭环：移动端只读写 settings_mobile.json，
  /// 桌面/腕上端各自维护自己的快照文件，跨端设置不互通）
  Future<
    (
      Map<String, dynamic>? settings,
      DateTime? uploadedAt,
      Map<String, int>? sectionTs,
    )
  >
  downloadSettingsCrossPlatform() => _downloadSettingsSnapshot('mobile');

  Future<
    (
      Map<String, dynamic>? settings,
      DateTime? uploadedAt,
      Map<String, int>? sectionTs,
    )
  >
  _downloadSettingsSnapshot(String platform) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步设置'));
    }
    final data = await actionRequest('settings_sync_download', {
      'user_id': ciyuanxiId,
      'platform': platform,
    }, fetchTimeoutMs: 15000);
    final settings = data['settings'];
    DateTime? uploadedAt;
    final ts = data['timestamp'];
    if (ts is num && ts > 0) {
      uploadedAt = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
    } else {
      final uploadedAtStr = data['uploaded_at'];
      if (uploadedAtStr is String && uploadedAtStr.isNotEmpty) {
        uploadedAt = DateTime.tryParse(uploadedAtStr);
      }
    }
    if (settings is! Map<String, dynamic>) {
      return (null, uploadedAt, null);
    }
    // 云端快照可能携带其他端写入的分节时间戳账本（__sectionTs__），
    // 读取后剥离再交给合并/比较逻辑
    final sectionTs = sanitizeSectionTs(settings['__sectionTs__']);
    final filtered = Map<String, dynamic>.of(settings)..remove('__sectionTs__');
    return (filtered, uploadedAt, sectionTs);
  }

  Future<ServerLoadStatus?> getServerLoad() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) return null;
    try {
      final data = await actionRequest('get_server_load', {
        'user_id': ciyuanxiId,
      }, fetchTimeoutMs: 8000);
      return ServerLoadStatus.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<int> uploadFavorites(
    List<Map<String, dynamic>> favorites, {
    List<String> deletePaths = const [],
    // merge=false 为手动覆盖上传：服务端用本次上传全量替换（默认合并，自动同步不受影响）
    bool merge = true,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步收藏'));
    }
    final data = await actionRequest('favorites_sync_upload', {
      'user_id': ciyuanxiId,
      'favorites': favorites,
      if (deletePaths.isNotEmpty) 'delete_paths': deletePaths,
      'merge': merge,
    }, fetchTimeoutMs: 15000);
    return jsonInt(data['song_count']);
  }

  /// 下载云端收藏 + 删除广播账本：deletedPaths 为其他端「删除全部/删除云端」
  /// 的 path 列表，拉取端据此裁剪本地副本（向后兼容：旧服务端缺省为空）。
  Future<({List<Map<String, dynamic>> favorites, List<String> deletedPaths})>
  downloadFavorites() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步收藏'));
    }
    final data = await actionRequest('favorites_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    return (
      favorites: jsonMapList(data['favorites']),
      deletedPaths: jsonList(
        data['deleted_paths'],
      ).whereType<String>().toList(),
    );
  }

  /// 上传本地密封的网盘凭据串（`xy1:<iv>:<密文>`，服务端只见密文）。
  Future<void> uploadCloudCreds(String sealed) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步网盘账号'));
    }
    await actionRequest('cloud_creds_upload', {
      'user_id': ciyuanxiId,
      'sealed': sealed,
    }, fetchTimeoutMs: 20000);
  }

  /// 拉取云端网盘凭据串；云端无数据返回 null。
  Future<String?> downloadCloudCreds() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步网盘账号'));
    }
    final data = await actionRequest('cloud_creds_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    final sealed = data['sealed'];
    if (sealed is String && sealed.isNotEmpty) return sealed;
    return null;
  }

  Future<int> uploadHistory(List<Map<String, dynamic>> history) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步播放历史'));
    }
    final data = await actionRequest('history_sync_upload', {
      'user_id': ciyuanxiId,
      'history': history,
    }, fetchTimeoutMs: 30000);
    return jsonInt(data['history_count']);
  }

  Future<List<Map<String, dynamic>>> downloadHistory() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步播放历史'));
    }
    final data = await actionRequest('history_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
    return jsonMapList(data['history']);
  }

  Future<void> deleteCloudPlaylist(String playlistId) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    await actionRequest('file_sync_delete_playlist', {
      'user_id': ciyuanxiId,
      'cloud_ids': [playlistId],
    }, fetchTimeoutMs: 15000);
  }

  Future<({int playlistCount, int songTotal, List<Map<String, dynamic>> idMap})>
  fileSyncUpload(
    List<Map<String, dynamic>> playlists, {
    /* merge=false 为手动覆盖上传：服务端用本次上传全量替换快照 */ bool merge = true,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    await actionRequest('file_sync_upload_start', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 50000);
    const maxSongsPerChunk = 1500;
    final chunks = <List<Map<String, dynamic>>>[];
    var current = <Map<String, dynamic>>[];
    var currentSongs = 0;
    for (final p in playlists) {
      final songs = jsonList(p['songs']);
      if (current.isNotEmpty &&
          currentSongs + songs.length > maxSongsPerChunk) {
        chunks.add(current);
        current = [];
        currentSongs = 0;
      }
      current.add(p);
      currentSongs += songs.length;
    }
    if (current.isNotEmpty) chunks.add(current);
    for (var i = 0; i < chunks.length; i++) {
      await actionRequest('file_sync_upload_chunk', {
        'user_id': ciyuanxiId,
        'chunk_index': i,
        'total_chunks': chunks.length,
        'chunk_data': chunks[i],
      }, fetchTimeoutMs: 65000);
    }
    final finish = await actionRequest('file_sync_upload_finish', {
      'user_id': ciyuanxiId,
      'merge': merge,
    }, fetchTimeoutMs: 50000);
    final idMap = jsonMapList(finish['id_map']);
    return (
      playlistCount: (jsonInt(finish['playlist_count'])),
      songTotal: (jsonInt(finish['song_total'])),
      idMap: idMap,
    );
  }

  Future<Map<String, dynamic>?> fileSyncDownload() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    final data = await actionRequest('file_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 30000);
    return data.isEmpty ? null : data;
  }

  /// v2 下载协议：上报本地歌单概要（song_hashes），服务端算 diff 返回最小 ops。
  Future<Map<String, dynamic>> fileSyncV2DownloadOps(
    List<Map<String, dynamic>> localPlaylists,
  ) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步歌单'));
    }
    return actionRequest('file_sync_v2_download_ops', {
      'user_id': ciyuanxiId,
      'local_playlists': localPlaylists,
    }, fetchTimeoutMs: 30000);
  }

  Future<void> uploadPlugin(
    Map<String, dynamic> plugin, {
    bool isFirst = false,
    List<Map<String, dynamic>>? subscriptions,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await actionRequest('plugin_sync_upload_one', {
      'user_id': ciyuanxiId,
      'plugin': plugin,
      'is_first': isFirst,
      'subscriptions': ?subscriptions,
    }, fetchTimeoutMs: 60000);
  }

  /// 批量覆盖上传：一次请求把云端插件/订阅替换为所传全集
  ///（手动「同步至服务器」专用，替代「批量清理 + N 次 upload_one」）
  Future<void> uploadPluginsBatch(
    List<Map<String, dynamic>> plugins, {
    required List<Map<String, dynamic>> subscriptions,
  }) async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await actionRequest('plugin_sync_upload_batch', {
      'user_id': ciyuanxiId,
      'plugins': plugins,
      'subscriptions': subscriptions,
    }, fetchTimeoutMs: 115000);
  }

  Future<Map<String, dynamic>> downloadPluginSnapshot() async {
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    return actionRequest('plugin_sync_download', {
      'user_id': ciyuanxiId,
    }, fetchTimeoutMs: 15000);
  }

  // ==================== 插件服务（server commit 0787315） ====================
  // 统一外层 {code,msg,data} 已由 requestAction 解包，这里直接拿到 data。

  /// 脚本格式判定：data {format, name, version, author}。
  Future<Map<String, dynamic>> pluginFormatDetect(
    String script, {
    int? fetchTimeoutMs,
  }) async {
    return actionRequest('plugin_format_detect', {
      'script': script,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 15000);
  }

  /// 订阅解析：data {isBakav2, items:[{name,version,url,platform,format,apiVersion}]}。
  Future<Map<String, dynamic>> pluginSubscriptionResolve(
    String url, {
    int? fetchTimeoutMs,
  }) async {
    return actionRequest('plugin_subscription_resolve', {
      'url': url,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 20000);
  }

  /// 批量更新检查（1-50）：
  /// data {results:[{id,hasUpdate,newVersion,updateUrl,formatChanged,newFormat}]}。
  Future<Map<String, dynamic>> pluginUpdateCheck(
    List<Map<String, dynamic>> plugins, {
    int? fetchTimeoutMs,
  }) async {
    return actionRequest('plugin_update_check', {
      'plugins': plugins,
    }, fetchTimeoutMs: fetchTimeoutMs ?? 60000);
  }

  /// 格式判定规则下发：data {rulesVersion, lxPatterns, bakaV2Marker,
  /// songLevelErrorPatterns}。
  Future<Map<String, dynamic>> pluginFormatRules({int? fetchTimeoutMs}) async {
    return actionRequest(
      'plugin_format_rules',
      {},
      fetchTimeoutMs: fetchTimeoutMs ?? 15000,
    );
  }

  Future<void> deleteCloudPlugins(List<String> pluginIds) async {
    if (pluginIds.isEmpty) return;
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await actionRequest('plugin_sync_delete', {
      'user_id': ciyuanxiId,
      'plugin_ids': pluginIds,
    }, fetchTimeoutMs: 15000);
  }

  /// 云端订阅链接显式删除（url 维度）。云端订阅为各端并集，
  /// 本地移除时须调用否则会被其他端重新合并回来。
  Future<void> deleteCloudSubscriptions(List<String> urls) async {
    if (urls.isEmpty) return;
    final ciyuanxiId = currentCiyuanxiId;
    if (ciyuanxiId == null || ciyuanxiId.isEmpty) {
      throw AuthException(tr('请先登录后再同步插件'));
    }
    await actionRequest('plugin_sync_delete', {
      'user_id': ciyuanxiId,
      'subscription_urls': urls,
    }, fetchTimeoutMs: 15000);
  }
}
