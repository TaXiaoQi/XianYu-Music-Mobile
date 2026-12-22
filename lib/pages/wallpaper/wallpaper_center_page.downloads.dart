import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/application_logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../src/core/json_safe.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/routes.dart' show coverPageRoute;
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/widgets/press_scale.dart';
import 'wallpaper_center_page.dart';

class MyDownloadsTab extends ConsumerStatefulWidget {
  const MyDownloadsTab({super.key, this.topInset = 0});

  final double topInset;

  @override
  ConsumerState<MyDownloadsTab> createState() => _MyDownloadsTabState();
}

class _MyDownloadsTabState extends ConsumerState<MyDownloadsTab>
    with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _downloads = [];
  final Map<String, bool> _localExists = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    load();
    downloadsRevision.addListener(load);
  }

  @override
  void dispose() {
    downloadsRevision.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('xianyu_downloaded_wallpapers_v1');
      final list = raw == null
          ? <Map<String, dynamic>>[]
          : jsonMapList(jsonDecode(raw));
      if (mounted) {
        setState(() => _downloads = list);
        await _refreshLocalExists(list);
      }
    } catch (e) {
      AppLog.warn('wallpaper', '读取下载列表失败: $e');
    }
  }

  Future<void> _refreshLocalExists(List<Map<String, dynamic>> list) async {
    final paths = <String>{
      for (final w in list)
        if (((jsonString(w['localPath']))).isNotEmpty)
          jsonString(w['localPath']),
    };
    final results = <String, bool>{};
    for (final path in paths) {
      try {
        results[path] = await File(path).exists();
      } catch (e) {
        AppLog.debug('wallpaper', '检查已下载壁纸失败: $e');
        results[path] = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _localExists
        ..clear()
        ..addAll(results);
    });
  }

  /// 删除下载记录：同时删掉数据目录里的副本。
  /// 若这份副本正被用作背景，必须顺手清掉设置里的引用——否则背景层会
  /// 一直指向已删除的文件（观感回落空背景 + PathNotFound 日志）。
  /// 用对象身份而非索引：列表可能被后台 reload 重排，索引删除会错删
  Future<void> _remove(Map<String, dynamic> item) async {
    final list = [..._downloads];
    final idx = list.indexWhere((e) => identical(e, item));
    if (idx < 0) return;
    final removed = list.removeAt(idx);
    setState(() => _downloads = list);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'xianyu_downloaded_wallpapers_v1',
        jsonEncode(list),
      );
      final localPath = jsonNullableString(removed['localPath']);
      if (localPath != null && localPath.isNotEmpty) {
        final applied = ref
            .read(settingsProvider)
            .valueOrNull
            ?.customBackground;
        final inUse =
            applied != null &&
            (applied.imagePath == localPath ||
                applied.motionVideoPath == localPath);
        final f = File(localPath);
        if (await f.exists()) await f.delete();
        if (inUse) {
          await ref
              .read(settingsProvider.notifier)
              .setCustomBackground(CustomBackground.none);
          if (mounted) {
            showXianYuToast(context, tr('该壁纸正在使用，已恢复默认背景'));
          }
        }
      }
    } catch (e) {
      AppLog.warn('wallpaper', '删除下载记录失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    if (_downloads.isEmpty) {
      return Center(
        child: Text(
          tr('还没有下载过壁纸'),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 16 + widget.topInset, 16, 16),
      itemCount: _downloads.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final w = _downloads[i];
        final thumb = (jsonString(w['thumbnailUrl']));
        final title = (jsonString(w['title']));
        final path = (jsonString(w['localPath']));
        final exists = path.isNotEmpty && (_localExists[path] ?? true);
        return PressableScale(
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: thumb.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: thumb,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(Icons.image_outlined),
                      ),
                    )
                  : const SizedBox(
                      width: 48,
                      height: 48,
                      child: Icon(Icons.image_outlined),
                    ),
            ),
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              exists ? path : tr('本地文件已不存在'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            trailing: PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: Icon(Icons.delete_outline, color: scheme.error),
                onPressed: () => _remove(w),
              ),
            ),
            onTap: () {
              if (exists) {
                Navigator.of(context).push(
                  coverPageRoute<void>(
                    context,
                    (_) => WallpaperPreviewPage(wallpaper: w),
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }
}
