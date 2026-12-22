import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/cover_proxy.dart';
import './fade_in.dart';
import './squircle.dart';

class OnlineCover extends ConsumerStatefulWidget {
  const OnlineCover({
    super.key,
    required this.url,
    this.filePath,
    this.size = 44,
    this.radius = 6,
  });

  final String? url;

  /// 本地封面文件（如网盘曲目内嵌封面提取落盘路径），非空时优先于 [url]；
  /// 文件加载失败自动降级网络图/占位图。
  final String? filePath;

  final double size;
  final double radius;

  @override
  ConsumerState<OnlineCover> createState() => _OnlineCoverState();
}

class _OnlineCoverState extends ConsumerState<OnlineCover> {
  Uint8List? _bytes;

  int _attempts = 0;
  Timer? _retryTimer;

  static const _maxAttempts = 4;

  @override
  void initState() {
    super.initState();
    _maybeProxy();
  }

  @override
  void didUpdateWidget(OnlineCover old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.filePath != widget.filePath) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _attempts = 0;
      _bytes = null;
      _maybeProxy();
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _maybeProxy() {
    final url = widget.url;
    if (url == null || url.isEmpty) return;
    final coverProxy = ref.read(coverProxyProvider);
    if (!coverProxy.needsProxy(url)) return;

    final hit = coverProxy.cached(url);
    if (hit != null) {
      // 缓存命中可能发生在重试定时器里，必须 setState 触发重建，
      // 否则封面会一直停在占位图
      if (_bytes != hit) {
        setState(() => _bytes = hit);
      }
      return;
    }
    if (coverProxy.hasFailed(url)) {
      _scheduleRetryIfPossible(url);
      return;
    }

    coverProxy.fetch(url).then((bytes) {
      if (!mounted) return;
      if (widget.url != url) return;
      if (bytes != null) {
        _attempts = 0;
        setState(() => _bytes = bytes);
        return;
      }
      _scheduleRetryIfPossible(url);
    });
  }

  void _scheduleRetryIfPossible(String url) {
    if (_attempts >= _maxAttempts) return;
    _attempts++;
    _retryTimer?.cancel();
    _retryTimer = Timer(CoverProxy.retryAfter, () {
      if (!mounted || widget.url != url) return;
      _maybeProxy();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cw = (widget.size * MediaQuery.devicePixelRatioOf(context)).round();

    // 本地封面优先（网盘内嵌封面提取结果）；文件失效降级网络图/占位图
    final fp = widget.filePath;
    if (fp != null && fp.isNotEmpty) {
      return _clip(
        Image.file(
          File(fp),
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          cacheWidth: cw,
          frameBuilder: CoverFadeIn.frameBuilder(
            placeholder: _placeholder(context),
          ),
          errorBuilder: (_, _, _) => _buildNetwork(context, cw),
        ),
      );
    }
    return _buildNetwork(context, cw);
  }

  Widget _buildNetwork(BuildContext context, int cw) {
    final url = widget.url;

    if (_bytes != null) {
      return _clip(
        Image.memory(
          _bytes!,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          cacheWidth: cw,
          frameBuilder: CoverFadeIn.frameBuilder(
            placeholder: _placeholder(context),
          ),
          errorBuilder: (_, _, _) => _placeholder(context),
        ),
      );
    }

    if (url == null || url.isEmpty) return _placeholder(context);

    if (ref.read(coverProxyProvider).needsProxy(url)) {
      return _placeholder(context);
    }

    return _clip(
      CachedNetworkImage(
        imageUrl: url,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        memCacheWidth: cw,
        fadeInDuration: CoverFadeIn.duration,
        fadeInCurve: Curves.easeOut,
        fadeOutDuration: const Duration(milliseconds: 250),
        placeholder: (_, _) => _placeholder(context),
        errorWidget: (_, _, _) => _placeholder(context),
      ),
    );
  }

  Widget _clip(Widget child) =>
      ClipSquircle(radius: widget.radius, child: child);

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(widget.radius),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note,
        size: widget.size * 0.45,
        color: scheme.onPrimaryContainer,
      ),
    );
  }
}
