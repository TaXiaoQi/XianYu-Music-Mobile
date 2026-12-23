import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_client_shared/cloud_bridge.dart';

import '../rust/api.dart' as frb;
import '../rust/frb_generated.dart' as frbgen;
import 'application_logger.dart';
import 'db_path.dart';
import 'settings.dart';

final rustInitProvider = FutureProvider<void>((ref) async {
  final sw = Stopwatch()..start();
  AppLog.info('startup', 'Rust 初始化开始');
  try {
    final knownPlatform =
        !kIsWeb &&
        (Platform.isAndroid ||
            Platform.isWindows ||
            Platform.isIOS ||
            Platform.isMacOS ||
            Platform.isLinux);
    await frbgen.RustLib.init(
      forceSameCodegenVersion: false,
      externalLibrary: knownPlatform
          ? null
          : ExternalLibrary.open('libxianyu_core.so'),
    );
  } catch (e, st) {
    AppLog.error('startup', 'Rust 初始化失败: $e\n$st');
    rethrow;
  }
  AppLog.info('startup', 'Rust 初始化完成 ${sw.elapsedMilliseconds}ms');
  bindCloudRustBridge(
    cloudProxy: ({required String reqJson}) =>
        frb.cloudProxy(reqJson: reqJson),
    rsaPkcs1Hex:
        ({
          required String plain,
          required String modulusHex,
          required String exponentHex,
        }) => frb.rsaPkcs1EncryptHex(
          plain: plain,
          modulusHex: modulusHex,
          exponentHex: exponentHex,
        ),
    rsaPkcs1B64:
        ({
          required String plain,
          required String modulusHex,
          required String exponentHex,
        }) => frb.rsaPkcs1EncryptB64(
          plain: plain,
          modulusHex: modulusHex,
          exponentHex: exponentHex,
        ),
    aesEcbPkcs7B64: ({required String plain, required String key}) =>
        frb.aesEcbPkcs7EncryptB64(plain: plain, key: key),
    getLibraryFolders: frb.getLibraryFolders,
    addLibraryFolder: frb.addLibraryFolder,
    removeLibraryFolder: frb.removeLibraryFolder,
    resolveQsPlay: frb.resolveQsPlay,
    sanitizeMediaUrl: frb.sanitizeMediaUrl,
    normalizeMediaRequestHeaders: frb.normalizeMediaRequestHeaders,
    pluginCookieHeader: frb.pluginEngineCookieHeaderForDomain,
    lxSearch: frb.lxSearch,
    txSearchAlbums: frb.txSearchAlbums,
    txAlbumSongs: frb.txAlbumSongs,
    txBatchTrackInterval: frb.txBatchTrackInterval,
    lxSearchPlaylists: frb.lxSearchPlaylists,
    lxPlaylistTracks: frb.lxPlaylistTracks,
    lxToplistBoards: frb.lxToplistBoards,
    lxToplistBoardSongs: frb.lxToplistBoardSongs,
    lxRecommendSheetTags: frb.lxRecommendSheetTags,
    lxRecommendSheetsByTag: frb.lxRecommendSheetsByTag,
    fetchPlaylist: ({required String source, required String rawId}) =>
        frb.fetchPlaylistFromSource(source: source, rawId: rawId),
    verifyFallbackConfig:
        ({
          required String configJson,
          required String signature,
          String? keyId,
        }) => frb.verifyFallbackConfigSignature(
          configJson: configJson,
          signature: signature,
          keyId: keyId,
        ),
    parseSpki: ({required String b64Key}) {
      final p = frb.parseSpkiPublicKey(b64Key: b64Key);
      return p == null ? null : (p.modulusHex, p.exponentHex);
    },
  );

  try {
    final dataDir = await ref.read(appDataDirProvider.future);
    await frb.setStreamCacheDir(path: p.join(dataDir, 'stream_cache'));
    final settings = await ref.read(settingsProvider.future);
    await frb.setStreamCacheMaxSizeBytes(
      bytes: BigInt.from(settings.streamCacheSizeMB * 1024 * 1024),
    );
    AppLog.info(
      'startup',
      '流缓存初始化: dir=${p.join(dataDir, 'stream_cache')} '
          'max=${settings.streamCacheSizeMB}MB',
    );
  } catch (e) {
    AppLog.warn('startup', '流缓存初始化失败: $e');
  }
});
