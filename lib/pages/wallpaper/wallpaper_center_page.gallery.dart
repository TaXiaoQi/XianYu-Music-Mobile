part of 'wallpaper_center_page.dart';

class _WallpaperBrowseTab extends ConsumerStatefulWidget {
  const _WallpaperBrowseTab({this.topInset = 0});

  final double topInset;

  @override
  ConsumerState<_WallpaperBrowseTab> createState() =>
      _WallpaperBrowseTabState();
}

class _WallpaperBrowseTabState extends ConsumerState<_WallpaperBrowseTab>
    with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _wallpapers = [];
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref.read(accountApiProvider).fetchWallpapers();
      if (!mounted) return;
      setState(() {
        _wallpapers = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^AuthException: '), '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: scheme.error)),
            const SizedBox(height: 12),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton.tonal(
                onPressed: _load,
                child: Text(tr('重试')),
              ),
            ),
          ],
        ),
      );
    }
    if (_wallpapers.isEmpty) {
      return Center(
        child: Text(
          tr('暂无壁纸'),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: GridView.builder(
        padding: EdgeInsets.fromLTRB(12, 12 + widget.topInset, 12, 12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.62,
        ),
        itemCount: _wallpapers.length,
        itemBuilder: (context, i) {
          final w = _wallpapers[i];
          return _WallpaperCard(wallpaper: w);
        },
      ),
    );
  }
}

class _WallpaperCard extends ConsumerWidget {
  const _WallpaperCard({required this.wallpaper, this.statusBadge});

  final Map<String, dynamic> wallpaper;
  final String? statusBadge;

  bool get _isVideo {
    final mt = (jsonString(wallpaper['mediaType']));
    return mt == 'video';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final thumb = (jsonString(wallpaper['thumbnailUrl']));
    final title = (jsonString(wallpaper['title']));
    final uploader = (jsonString(wallpaper['uploaderNickname']));
    return PressableScale(
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: appCardFill(context, ref),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: InkWell(
          onTap: () => _openPreview(context),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumb.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: thumb,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  errorWidget: (_, _, _) => Icon(
                    Icons.image_not_supported_outlined,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                Center(
                  child: Icon(
                    Icons.image_outlined,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (statusBadge != null)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      statusBadge!,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              if (_isVideo)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_circle_outline,
                          size: 13,
                          color: Colors.white,
                        ),
                        SizedBox(width: 2),
                        Text(
                          '视频',
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 28, 10, 10),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.6),
                      ],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      if (uploader.isNotEmpty)
                        Text(
                          uploader,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white70,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openPreview(BuildContext context) {
    Navigator.of(context).push(
      coverPageRoute<void>(
        context,
        (_) => _WallpaperPreviewPage(wallpaper: wallpaper),
      ),
    );
  }
}

class _WallpaperPreviewPage extends ConsumerStatefulWidget {
  const _WallpaperPreviewPage({required this.wallpaper});

  final Map<String, dynamic> wallpaper;

  @override
  ConsumerState<_WallpaperPreviewPage> createState() =>
      _WallpaperPreviewPageState();
}

class _WallpaperPreviewPageState extends ConsumerState<_WallpaperPreviewPage> {
  void _setState(VoidCallback fn) => setState(fn);

  String? _localPath;

  bool _busy = false;

  String? _result;

  VideoPlayerController? _previewVideo;

  bool _previewVideoReady = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      guardFuture(
        _resolveInitialLocalPath(),
        tag: 'lib/pages/wallpaper/wallpaper_center_page.gallery.dart:291',
      ),
    );
  }

  @override
  void dispose() {
    final v = _previewVideo;
    _previewVideo = null;
    _previewVideoReady = false;
    v?.dispose().catchError((Object e) {
      AppLog.debug('async', '忽略异步异常: $e');
    });
    super.dispose();
  }

  static const _cacheLimitBytes = 300 * 1024 * 1024;

  static Future<int> _fileSize(File f) async {
    try {
      return await f.length();
    } catch (_) {
      return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = (jsonString(widget.wallpaper['imageUrl']));
    final hasLocal = _hasLocal;
    final title = (jsonString(widget.wallpaper['title']));
    final video = _previewVideoReady ? _previewVideo : null;
    Widget previewContent;
    if (video != null && video.value.isInitialized) {
      final raw = video.value.size;
      final rot = video.value.rotationCorrection;
      final display = (rot == 90 || rot == 270)
          ? Size(raw.height, raw.width)
          : raw;
      previewContent = AspectRatio(
        aspectRatio: display.width / display.height,
        child: VideoPlayer(video),
      );
    } else if (_isVideo && url.isNotEmpty) {
      previewContent = CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.contain,
        errorWidget: (_, _, _) => const Icon(
          Icons.broken_image_outlined,
          color: Colors.white54,
          size: 64,
        ),
      );
    } else if (hasLocal) {
      previewContent = Image.file(File(_localPath!), fit: BoxFit.contain);
    } else if (url.isNotEmpty) {
      previewContent = CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.contain,
        errorWidget: (_, _, _) => const Icon(
          Icons.broken_image_outlined,
          color: Colors.white54,
          size: 64,
        ),
      );
    } else {
      previewContent = const Icon(
        Icons.image_not_supported_outlined,
        color: Colors.white54,
        size: 64,
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        backgroundColor: Colors.black.withValues(alpha: 0.4),
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              maxScale: 4,
              child: Center(child: previewContent),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_result != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        _result!,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (!hasLocal) ...[
                    SizedBox(
                      width: double.infinity,
                      child: PressableScale(
                        pressScale: 0.92,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _saveAndApply,
                          icon: _busy ? _spinner() : const Icon(Icons.check),
                          label: Text(_busy ? tr('保存并应用中…') : tr('保存并应用')),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: PressableScale(
                        pressScale: 0.92,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _saveOnly,
                          icon: const Icon(Icons.download_outlined),
                          label: Text(tr('仅保存到本地')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    SizedBox(
                      width: double.infinity,
                      child: PressableScale(
                        pressScale: 0.92,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _apply,
                          icon: const Icon(Icons.tune),
                          label: Text(tr('应用壁纸')),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: null,
                        icon: const Icon(Icons.cloud_done_outlined),
                        label: Text(tr('已保存到本地')),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
