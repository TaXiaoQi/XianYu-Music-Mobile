import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart' show ImageProvider;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'app_http.dart';

/// 图片缓存专用下载服务：所有远程图片（CachedNetworkImage / 图片预热）
/// 都走 [appRequest]，逐跳校验 SSRF、限制重定向并剥离跨源凭据头。
class _SafeImageFileService extends FileService {
  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final resp = await appRequest(
      'GET',
      Uri.parse(url),
      headers: headers,
      maxRedirects: 5,
    );
    return _SafeImageResponse(resp);
  }
}

class _SafeImageResponse implements FileServiceResponse {
  _SafeImageResponse(this._response);

  final HttpClientResponse _response;
  final DateTime _receivedTime = DateTime.now();

  @override
  Stream<List<int>> get content => _response;

  @override
  int get statusCode => _response.statusCode;

  @override
  int? get contentLength => _response.contentLength;

  @override
  String? get eTag => _response.headers.value(HttpHeaders.etagHeader);

  @override
  DateTime get validTill {
    var ageDuration = const Duration(days: 7);
    final controlHeader = _response.headers.value(
      HttpHeaders.cacheControlHeader,
    );
    if (controlHeader != null) {
      for (final setting in controlHeader.split(',')) {
        final sanitized = setting.trim().toLowerCase();
        if (sanitized == 'no-cache') {
          ageDuration = Duration.zero;
        } else if (sanitized.startsWith('max-age=')) {
          final validSeconds = int.tryParse(sanitized.split('=')[1]) ?? 0;
          if (validSeconds > 0) {
            ageDuration = Duration(seconds: validSeconds);
          }
        }
      }
    }
    return _receivedTime.add(ageDuration);
  }

  @override
  String get fileExtension {
    final contentTypeHeader = _response.headers.value(
      HttpHeaders.contentTypeHeader,
    );
    if (contentTypeHeader == null) return '';
    try {
      final mime = ContentType.parse(contentTypeHeader).mimeType.toLowerCase();
      final sub = mime.split('/').last;
      return sub == 'jpeg' ? '.jpg' : '.$sub';
    } catch (_) {
      return '';
    }
  }
}

/// 全应用统一的图片 CacheManager；在 main() 里挂到
/// `CachedNetworkImageProvider.defaultCacheManager`，并供 `Image` 组件复用。
final CacheManager safeImageCacheManager = CacheManager(
  Config(
    'xianyu_safe_image_cache_v1',
    stalePeriod: const Duration(days: 30),
    maxNrOfCacheObjects: 500,
    fileService: _SafeImageFileService(),
  ),
);

/// 给 `Image(image: ...)` 使用的安全网络图片 Provider。
ImageProvider safeImageProvider(String url) =>
    CachedNetworkImageProvider(url, cacheManager: safeImageCacheManager);
