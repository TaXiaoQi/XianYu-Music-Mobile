import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../core/bounded_cache.dart';
import '../core/cover_index_service.dart';
import '../core/network_cover_store.dart';
import '../core/safe_image_cache.dart';
import '../core/cover_proxy.dart';
import './squircle.dart';
import '../rust/api.dart';
import './fade_in.dart';

class CoverImage extends ConsumerStatefulWidget {
  const CoverImage({
    super.key,
    required this.songPath,
    this.networkUrl,
    this.thumbPath,
    this.width = 48,
    this.height = 48,
    this.radius = 12,
    this.gradient,
    this.icon = Icons.music_note,
    this.placeholder,
    this.cacheWidth,
    this.highQuality = false,
  });

  final String songPath;

  final String? networkUrl;

  final String? thumbPath;
  final double width;
  final double height;
  final double radius;

  final int? cacheWidth;

  final bool highQuality;

  final List<Color>? gradient;
  final IconData icon;

  final Widget? placeholder;

  static Future<void> prewarm({
    required String songPath,
    String? networkUrl,
    required String dbPath,
    required String cacheRoot,
    required CoverProxy coverProxy,
  }) => _CoverImageState._prewarm(
    songPath: songPath,
    networkUrl: networkUrl,
    dbPath: dbPath,
    cacheRoot: cacheRoot,
    coverProxy: coverProxy,
  );

  /// 大封面统一解码宽度（物理屏宽，封顶 1600）。
  ///
  /// 飞行副本、播放页真封面、返回副本与预取预热全部使用同一宽度，
  /// ImageCache 按 (源, 解码宽) 分键——宽度一致才能命中同一条目：
  /// 预热阶段解码完成后，飞行副本/真封面首帧即高清，
  /// 不再出现「飞行中缩略图占位、落地才变清晰」的二次过渡。
  static int fullCoverDecodePx() {
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      return view.physicalSize.width.round().clamp(480, 1600);
    } catch (_) {
      return 1080;
    }
  }

  @override
  ConsumerState<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends ConsumerState<CoverImage> {
  static final BoundedCache<String, String> _cache = BoundedCache(512);
  static final BoundedSet<String> _prewarmed = BoundedSet(512);
  String? _path;
  bool _pathExists = false;

  Uint8List? _proxied;

  String? _thumbPath;
  bool _thumbExists = false;

  int? _loadedCacheWidth;
  ValueNotifier<String?>? _batchThumbNotifier;
  bool _batchThumbAsThumb = false;
  String? _netLocalPath;
  bool _netWarmRequested = false;
  bool _netRecordAttempted = false;
  bool _retryAfterErrorTried = false;

  @override
  void initState() {
    super.initState();
    _seedSync();
    _seedIndexSync();
    _seedNetSync();
    _startCoverLoad();
    CoverIndexService.instance.readyListenable.addListener(_onIndexReady);
    _maybeProxy();
  }

  @override
  void didUpdateWidget(CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songPath != widget.songPath ||
        oldWidget.networkUrl != widget.networkUrl ||
        oldWidget.highQuality != widget.highQuality) {
      _path = null;
      _pathExists = false;
      _proxied = null;
      _thumbPath = null;
      _thumbExists = false;
      _loadedCacheWidth = null;
      _detachBatchThumb();
      _netLocalPath = null;
      _netWarmRequested = false;
      _netRecordAttempted = false;
      _retryAfterErrorTried = false;
      _seedSync();
      _seedIndexSync();
      _seedNetSync();
      _startCoverLoad();
      _maybeProxy();
    } else if (oldWidget.thumbPath != widget.thumbPath) {
      // thumbPath 晚到（如云盘预探回填 coverPath）不应清空已加载的完整封面，
      // 否则播放页每开一次都会再闪回占位块。
      _seedThumbSync();
      if (!widget.highQuality && !_pathExists) {
        final direct = widget.thumbPath;
        if (direct != null && direct.isNotEmpty) {
          _cache[widget.songPath] = direct;
          _path = direct;
          _pathExists = true;
        }
      }
    }
  }

  @override
  void dispose() {
    CoverIndexService.instance.readyListenable.removeListener(_onIndexReady);
    _detachBatchThumb();
    super.dispose();
  }

  /// 同步从内存缓存/已有 thumb 路径播种首帧封面，避免每次进入页面先画一帧
  /// 占位符，再等多次异步 File.exists 陆续 setState 形成多次闪变。内存缓存
  /// 值本身在写入前已验证存在，直接播种（不做同步 File I/O，遵守架构约束）；
  /// 若文件后来被删，由 Image.file 的 errorBuilder 与 _load 异步兜底更新。
  void _seedSync() {
    if (widget.highQuality) {
      _seedThumbSync();
      final cachedFull = _cache['${widget.songPath}\u0000full'];
      if (cachedFull != null && cachedFull.isNotEmpty) {
        _path = cachedFull;
        _pathExists = true;
      }
    } else {
      final direct = widget.thumbPath;
      if (direct != null && direct.isNotEmpty) {
        _cache[widget.songPath] = direct;
        _path = direct;
        _pathExists = true;
      } else {
        final cached = _cache[widget.songPath];
        if (cached != null && cached.isNotEmpty) {
          _path = cached;
          _pathExists = true;
        }
      }
    }
  }

  void _seedThumbSync() {
    if (_thumbPath != null && _thumbExists) return;
    final cached = _cache[widget.songPath];
    if (cached != null && cached.isNotEmpty) {
      _thumbPath = cached;
      _thumbExists = true;
      return;
    }
    final direct = widget.thumbPath;
    if (direct != null && direct.isNotEmpty) {
      _cache[widget.songPath] = direct;
      _thumbPath = direct;
      _thumbExists = true;
    }
  }

  void _maybeProxy() {
    final url = widget.networkUrl;
    if (url == null || url.isEmpty) return;
    final coverProxy = ref.read(coverProxyProvider);
    if (!coverProxy.needsProxy(url)) return;

    final hit = coverProxy.cached(url);
    if (hit != null) {
      _proxied = hit;
      return;
    }
    if (coverProxy.hasFailed(url)) return;

    coverProxy.fetch(url).then((bytes) {
      if (!mounted || bytes == null) return;
      if (widget.networkUrl != url) return;
      setState(() => _proxied = bytes);
    });
  }

  void _detachBatchThumb() {
    final old = _batchThumbNotifier;
    if (old != null) old.removeListener(_onBatchThumb);
    _batchThumbNotifier = null;
  }

  /// 同步播种：索引已热时首帧直接拿到缓存路径/确认无图，不等任何异步。
  void _seedIndexSync() {
    final url = widget.networkUrl;
    if (url != null && url.isNotEmpty) return;
    final hit = CoverIndexService.instance.lookupSync(
      widget.songPath,
      highQuality: widget.highQuality,
    );
    if (hit == null) return;
    if (hit.isNotEmpty) {
      final key = widget.highQuality
          ? '${widget.songPath}\u0000full'
          : widget.songPath;
      _cache[key] = hit;
      _path = hit;
      _pathExists = true;
    } else if (!_pathExists) {
      _path = null;
    }
  }

  void _seedNetSync() {
    final url = widget.networkUrl;
    if (url == null || url.isEmpty) {
      _netLocalPath = null;
      return;
    }
    final store = NetworkCoverStore.instance;
    _netLocalPath = store.lookupSync(url);
    if (store.isLoaded || _netWarmRequested) return;
    _netWarmRequested = true;
    unawaited(
      guardFuture(
        store.warmUp().then((_) {
          if (!mounted || widget.networkUrl != url) return;
          final p = store.lookupSync(url);
          if (p != null && p.isNotEmpty && p != _netLocalPath) {
            setState(() => _netLocalPath = p);
          }
        }),
        tag: 'cover_image:seedNet',
      ),
    );
  }

  void _startCoverLoad() {
    final url = widget.networkUrl;
    if (url != null && url.isNotEmpty) return;
    final service = CoverIndexService.instance;
    if (service.ready) {
      _load();
      return;
    }
    unawaited(guardFuture(service.warmUp(), tag: 'cover_image:warmUp'));
  }

  void _onIndexReady() {
    if (!mounted) return;
    final url = widget.networkUrl;
    if (url != null && url.isNotEmpty) return;
    if (CoverIndexService.instance.ready) _load();
  }

  Future<void> _load() async {
    if (widget.networkUrl != null && widget.networkUrl!.isNotEmpty) return;
    final service = CoverIndexService.instance;
    if (!service.ready) return;
    try {
      final hit = service.lookupSync(
        widget.songPath,
        highQuality: widget.highQuality,
      );
      if (hit != null) {
        if (hit.isNotEmpty) {
          final key = widget.highQuality
              ? '${widget.songPath}\u0000full'
              : widget.songPath;
          _cache[key] = hit;
          _setPath(hit);
          if (widget.highQuality) _ensureThumbFromService();
        } else if (!_pathExists) {
          _setPath(null);
        }
        return;
      }
      if (!widget.highQuality) {
        final direct = widget.thumbPath;
        if (direct != null && direct.isNotEmpty) {
          _cache[widget.songPath] = direct;
          _setPath(direct);
          return;
        }
        _bindBatchThumb(service.requestThumb(widget.songPath), asThumb: false);
      } else {
        final directThumb = widget.thumbPath;
        if (directThumb != null && directThumb.isNotEmpty && !_thumbExists) {
          _cache[widget.songPath] = directThumb;
          _thumbPath = directThumb;
          _thumbExists = true;
        }
        final full = await service.resolveFull(widget.songPath);
        if (!mounted) return;
        if (full.isNotEmpty) {
          _cache['${widget.songPath}\u0000full'] = full;
          _setPath(full);
        } else {
          _ensureThumbFromService();
        }
      }
    } catch (e) {
      AppLog.debug('ui', '读取封面失败: $e');
    }
  }

  void _ensureThumbFromService() {
    final service = CoverIndexService.instance;
    final hit = service.lookupSync(widget.songPath, highQuality: false);
    if (hit != null) {
      if (hit.isNotEmpty) {
        _cache[widget.songPath] = hit;
        _thumbPath = hit;
        _thumbExists = true;
      }
      return;
    }
    _bindBatchThumb(service.requestThumb(widget.songPath), asThumb: true);
  }

  void _bindBatchThumb(
    ValueNotifier<String?> notifier, {
    required bool asThumb,
  }) {
    if (_batchThumbNotifier == notifier) return;
    _detachBatchThumb();
    _batchThumbNotifier = notifier;
    _batchThumbAsThumb = asThumb;
    notifier.addListener(_onBatchThumb);
    if (notifier.value != null) _onBatchThumb();
  }

  void _onBatchThumb() {
    final notifier = _batchThumbNotifier;
    if (notifier == null) return;
    final value = notifier.value;
    if (value == null) return;
    notifier.removeListener(_onBatchThumb);
    if (!mounted) return;
    if (_batchThumbAsThumb) {
      if (value.isEmpty || (_thumbPath == value && _thumbExists)) return;
      _cache[widget.songPath] = value;
      setState(() {
        _thumbPath = value;
        _thumbExists = true;
      });
      return;
    }
    if (value.isNotEmpty) {
      _cache[widget.songPath] = value;
      _setPath(value);
    } else if (!_pathExists) {
      _setPath(null);
    }
  }

  void _retryAfterLocalError(String songPath, bool highQuality) {
    unawaited(
      guardFuture(() async {
        final service = CoverIndexService.instance;
        if (!service.ready) return;
        try {
          final path = highQuality
              ? await service.resolveFull(songPath)
              : await service.resolveThumbForce(songPath);
          if (!mounted ||
              widget.songPath != songPath ||
              widget.highQuality != highQuality) {
            return;
          }
          if (path.isNotEmpty) {
            _path = null;
            _pathExists = false;
            _setPath(path);
          }
        } catch (e) {
          AppLog.debug('ui', '封面失效重试失败: $e');
        }
      }(), tag: 'cover_image:retry'),
    );
  }

  Widget _localImageError() {
    if (!_retryAfterErrorTried) {
      _retryAfterErrorTried = true;
      final song = widget.songPath;
      _cache.remove(song);
      _cache.remove('$song\u0000full');
      _retryAfterLocalError(song, widget.highQuality);
    }
    return _placeholder();
  }

  void _setPath(String? p) {
    if (!mounted) return;
    final valid = p != null && p.isNotEmpty;
    final target = valid ? p : null;
    if (_path == target && _pathExists == valid) return;
    setState(() {
      _path = target;
      _pathExists = valid;
    });
    if (!valid || widget.highQuality) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _path == null || !_pathExists) return;
      final provider = ResizeImage.resizeIfNeeded(
        _cacheWidth,
        null,
        FileImage(File(_path!)),
      );
      precacheImage(provider, context).catchError((Object e) {
        AppLog.debug('ui', '封面预缓存失败: $e');
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.networkUrl;
    final content = (url != null && url.isNotEmpty)
        ? _networkImage(url)
        : _localImage();
    final finiteW = widget.width.isFinite ? widget.width : null;
    final finiteH = widget.height.isFinite ? widget.height : null;
    final box = (finiteW == null && finiteH == null)
        ? Align(alignment: Alignment.center, child: content)
        : SizedBox(width: finiteW, height: finiteH, child: content);
    if (widget.radius <= 0) return box;
    return ClipSquircle(radius: widget.radius, child: box);
  }

  Widget _networkImage(String url) {
    final local = _netLocalPath;
    if (local != null && local.isNotEmpty) {
      return Image.file(
        File(local),
        fit: BoxFit.cover,
        cacheWidth: _cacheWidth,
        gaplessPlayback: true,
        frameBuilder: CoverFadeIn.frameBuilder(
          placeholder: const SizedBox.expand(),
        ),
        errorBuilder: (_, _, _) => _netLocalError(url),
      );
    }
    return _networkFallback(url);
  }

  Widget _netLocalError(String url) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      NetworkCoverStore.instance.remove(url);
      if (widget.networkUrl == url && _netLocalPath != null) {
        setState(() => _netLocalPath = null);
      }
    });
    return _placeholder();
  }

  Widget _networkFallback(String url) {
    if (_proxied != null) {
      return Image.memory(
        _proxied!,
        fit: BoxFit.cover,
        cacheWidth: _cacheWidth,
        frameBuilder: CoverFadeIn.frameBuilder(placeholder: _placeholder()),
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    if (ref.read(coverProxyProvider).needsProxy(url)) return _placeholder();
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      memCacheWidth: _cacheWidth,
      fadeInDuration: CoverFadeIn.duration,
      fadeInCurve: Curves.easeOut,
      fadeOutDuration: const Duration(milliseconds: 250),
      imageBuilder: (context, imageProvider) {
        _recordNetworkCachePath(url);
        final finiteW = widget.width.isFinite ? widget.width : null;
        final finiteH = widget.height.isFinite ? widget.height : null;
        return Image(
          image: imageProvider,
          fit: BoxFit.cover,
          width: finiteW,
          height: finiteH,
          errorBuilder: (_, _, _) => _placeholder(),
        );
      },
      placeholder: (_, _) => _placeholder(),
      errorWidget: (_, _, _) => _placeholder(),
    );
  }

  void _recordNetworkCachePath(String url) {
    if (_netRecordAttempted) return;
    _netRecordAttempted = true;
    unawaited(
      guardFuture(() async {
        try {
          final info = await safeImageCacheManager.getFileFromCache(url);
          final file = info?.file;
          if (file == null) return;
          NetworkCoverStore.instance.record(url, file.path);
        } catch (e) {
          AppLog.debug('ui', '记录网络封面缓存路径失败: $e');
        }
      }(), tag: 'cover_image:recordNet'),
    );
  }

  Widget _localImage() {
    final path = _path;
    if (path == null || !_pathExists) {
      final thumb = _thumbPath;
      if (thumb != null && _thumbExists) {
        return Image.file(
          File(thumb),
          fit: BoxFit.cover,
          cacheWidth: widget.highQuality ? null : _cacheWidth,
          gaplessPlayback: true,
          // 缩略图解码首帧期间不要回退到渐变图标占位，避免“已有封面还闪
          // 占位符”；底图由容器背景承接。
          frameBuilder: CoverFadeIn.frameBuilder(
            placeholder: const SizedBox.expand(),
          ),
          errorBuilder: (_, _, _) => _localImageError(),
        );
      }
      return _placeholder();
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: _cacheWidth,
      gaplessPlayback: true,
      frameBuilder: CoverFadeIn.frameBuilder(
        placeholder: _thumbOrPlaceholder(),
      ),
      errorBuilder: (_, _, _) => _localImageError(),
    );
  }

  Widget _thumbOrPlaceholder() {
    final thumb = _thumbPath;
    if (thumb != null && _thumbExists) {
      return Image.file(
        File(thumb),
        fit: BoxFit.cover,
        cacheWidth: widget.highQuality ? null : _cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
    }
    // 完整封面已就绪只差解码首帧：不要回退到渐变占位图标（会闪占位符），
    // 用透明占位交给底层容器，等首帧完成淡入。
    if (_path != null && _pathExists) return const SizedBox.expand();
    return _placeholder();
  }

  int? get _cacheWidth {
    if (widget.cacheWidth != null) return widget.cacheWidth;
    return _loadedCacheWidth ??= _computeCacheWidth();
  }

  static const List<int> _sizeSlots = <int>[32, 48, 64, 96, 128, 192, 256];

  int? _computeCacheWidth() {
    final w = widget.width;
    if (!w.isFinite || w <= 0) return null;
    final px = w * MediaQuery.devicePixelRatioOf(context);
    if (!px.isFinite) return null;
    if (widget.highQuality) return px.round();
    int slot = px.round().clamp(1, 256);
    for (final s in _sizeSlots) {
      if (slot <= s) {
        slot = s;
        break;
      }
    }
    return slot.clamp(1, 256);
  }

  static Future<void> _prewarm({
    required String songPath,
    String? networkUrl,
    required String dbPath,
    required String cacheRoot,
    required CoverProxy coverProxy,
  }) async {
    final url = networkUrl;
    if (url != null && url.isNotEmpty) {
      if (url.startsWith('data:')) return;
      if (!_prewarmed.add('url\u0000$url')) return;
      if (coverProxy.needsProxy(url)) {
        if (coverProxy.cached(url) != null || coverProxy.hasFailed(url)) return;
        await coverProxy.fetch(url);
        return;
      }
      // 按统一大图宽度预热解码，与飞行副本/真封面命中同一条目
      await _warmNetworkImage(url, CoverImage.fullCoverDecodePx());
      return;
    }
    final fullKey = '$songPath\u0000full';
    final hadFull = _cache[fullKey] != null;
    if (!hadFull && !_prewarmed.add(fullKey)) return;
    unawaited(
      guardFuture(
        _prewarmThumbPath(songPath, dbPath, cacheRoot),
        tag: 'lib/src/ui/cover_image.dart:645',
      ),
    );
    if (hadFull) return;
    try {
      final p = await getSongCover(
        dbPath: dbPath,
        cacheRoot: cacheRoot,
        path: songPath,
      );
      if (p.isNotEmpty) {
        _cache[fullKey] = p;
        // 文件就绪后立即按大图宽度解码进 ImageCache：
        // 飞行副本/真封面首帧直接命中，飞行全程高清
        unawaited(
          guardFuture(
            _warmLocalImage(p),
            tag: 'lib/src/ui/cover_image.dart:662',
          ),
        );
      }
    } catch (e) {
      AppLog.debug('ui', '预取封面失败: $e');
    }
  }

  static Future<void> _warmLocalImage(String path) async {
    try {
      final provider = ResizeImage.resizeIfNeeded(
        CoverImage.fullCoverDecodePx(),
        null,
        FileImage(File(path)),
      );
      await _warmProvider(provider);
    } catch (e) {
      AppLog.debug('ui', '预解码封面失败: $e');
    }
  }

  static Future<void> _warmNetworkImage(String url, int decodePx) async {
    // 与 CachedNetworkImage(memCacheWidth:) 内部路径一致：
    // OctoImage 用 ResizeImage.resizeIfNeeded 包 provider —— 键完全一致才命中
    await _warmProvider(
      ResizeImage.resizeIfNeeded(
        decodePx,
        null,
        CachedNetworkImageProvider(url),
      ),
      timeout: const Duration(seconds: 15),
    );
  }

  static Future<void> _warmProvider(
    ImageProvider provider, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final c = Completer<void>();
    final stream = provider.resolve(const ImageConfiguration());
    final listener = ImageStreamListener(
      (_, _) {
        if (!c.isCompleted) c.complete();
      },
      onError: (_, _) {
        if (!c.isCompleted) c.complete();
      },
    );
    stream.addListener(listener);
    try {
      await c.future.timeout(timeout);
    } catch (e) {
      AppLog.debug('ui', '封面预热超时或失败: $e');
    } finally {
      stream.removeListener(listener);
    }
  }

  static Future<void> _prewarmThumbPath(
    String songPath,
    String dbPath,
    String cacheRoot,
  ) async {
    if (_cache[songPath] != null) return;
    try {
      final p = await getSongCoverThumbnail(
        dbPath: dbPath,
        cacheRoot: cacheRoot,
        path: songPath,
      );
      if (p.isNotEmpty) _cache[songPath] = p;
    } catch (e) {
      AppLog.debug('ui', '预取缩略图失败: $e');
    }
  }

  Widget _placeholder() {
    if (widget.placeholder != null) return widget.placeholder!;
    final scheme = Theme.of(context).colorScheme;
    final colors =
        widget.gradient ??
        [scheme.primary, Color.lerp(scheme.primary, Colors.black, 0.35)!];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Icon(
          widget.icon,
          color: Colors.white.withValues(alpha: 0.85),
          size: widget.width.clamp(0, 200) * 0.4,
        ),
      ),
    );
  }
}
