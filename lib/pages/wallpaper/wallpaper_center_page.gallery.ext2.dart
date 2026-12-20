part of 'wallpaper_center_page.dart';

extension _WallpaperPreviewPageStatePart2 on _WallpaperPreviewPageState {
  Future<void> _openCustomEditor(String path) async {
    if (!mounted) return;
    // 动态壁纸：静帧封面与视频双保留，编辑器内可像本地动态图一样切换展示形态
    var imagePath = path;
    String? videoPath;
    if (_hasVideo) {
      _setState(() => _busy = true);
      try {
        final poster = await _ensurePosterLocal();
        if (_isVideo) {
          if (poster != null) {
            imagePath = poster;
            videoPath = path;
          }
          // 封面拉取失败：退回纯视频模式（与旧行为一致）
        } else {
          // 默认展示图片：主文件是静帧，进入编辑器前补拉视频
          videoPath = await _ensureLocal(preferVideo: true, silent: true);
        }
      } catch (_) {
        videoPath = null;
      } finally {
        if (mounted) _setState(() => _busy = false);
      }
    }
    if (!mounted) return;
    final applied = await Navigator.of(context).push<bool?>(
      coverPageRoute<bool>(
        context,
        (_) => WallpaperCustomApplyPage(
          imagePath: imagePath,
          mediaType: _isVideo,
          videoPath: videoPath,
        ),
      ),
    );
    if (!mounted) return;
    if (applied == true) {
      Navigator.of(context).pop(true);
      return;
    }
    showXianYuToast(context, tr('请在自定义界面点击「保存并使用」完成应用'));
  }

  Future<Uint8List> consolidateBytes(HttpClientResponse res) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> _recordDownload(
    Map<String, dynamic> wallpaper,
    String localPath,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('xianyu_downloaded_wallpapers_v1');
      final list = raw == null
          ? <Map<String, dynamic>>[]
          : jsonMapList(jsonDecode(raw));
      list.removeWhere((m) => m['id'] == wallpaper['id']);
      list.insert(0, {
        ...wallpaper,
        'localPath': localPath,
        'downloadedAt': DateTime.now().toIso8601String(),
      });
      await prefs.setString(
        'xianyu_downloaded_wallpapers_v1',
        jsonEncode(list),
      );
    } catch (e) {
      AppLog.warn('wallpaper', '记录下载壁纸失败: $e');
    }
  }

  Widget _spinner({double size = 16}) => SizedBox(
    width: size,
    height: size,
    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
  );
}
