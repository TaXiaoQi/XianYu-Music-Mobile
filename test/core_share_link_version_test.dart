import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_music_mobile/src/plugin/plugin_catalog.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_updates.dart';
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;

// Core 接入抽查：酷狗 gcid / global_collection_id 整串透传（歌单链接
// 规范化）与版本比较（Core compare_versions 语义，prerelease < stable）。
void main() {
  final dllPath =
      Platform.environment['XIANYU_DLL'] ??
      p.join('rust', 'target', 'debug', 'xianyu_core.dll');
  final hasDll = File(dllPath).existsSync();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  test('酷狗 gcid 整串透传（保留 gcid_ 前缀）', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'gcid_SfS8f9asdfewr123',
      ),
      'gcid_SfS8f9asdfewr123',
    );
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://www.kugou.com/song/gcid_abcDEF123/index',
      ),
      'https://www.kugou.com/song/gcid_abcDEF123/index',
    );
  });

  test('酷狗 global_collection_id 整串透传', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://www.kugou.com/global_collection_id/3_5_1_4450257',
      ),
      'https://www.kugou.com/global_collection_id/3_5_1_4450257',
    );
  });

  test('looksLikeSheetLinkOrId：gcid / global_collection_id 关键词', () async {
    expect(
      await PluginCatalogService.looksLikeSheetLinkOrId('gcid_abc123'),
      isTrue,
    );
    expect(
      await PluginCatalogService.looksLikeSheetLinkOrId(
        'https://www.kugou.com/global_collection_id/3_5_1',
      ),
      isTrue,
    );
    expect(await PluginCatalogService.looksLikeSheetLinkOrId('周杰伦精选'), isFalse);
  });

  test('版本比较：prerelease < stable', () async {
    expect(await compareVersionsWithCore('1.0.0-beta', '1.0.0'), lessThan(0));
    expect(
      await compareVersionsWithCore('1.0.0', '1.0.0-beta'),
      greaterThan(0),
    );
    expect(await compareVersionsWithCore('2.0.1-beta.6', '2.0.1'), lessThan(0));
    expect(
      await compareVersionsWithCore('1.0.0-alpha', '1.0.0-beta'),
      lessThan(0),
    );
    expect(
      await compareVersionsWithCore('1.0.0-rc', '1.0.0-beta'),
      greaterThan(0),
    );
  });

  test('版本比较：任意段数 / v 前缀 / 分隔符 / 边界拆分', () async {
    expect(await compareVersionsWithCore('1.2.3.4', '1.2.3'), greaterThan(0));
    expect(await compareVersionsWithCore('1.0', '1.0.0.0.0'), 0);
    expect(await compareVersionsWithCore('v1.2.3', '1.2.3'), 0);
    expect(await compareVersionsWithCore('V 1.2.3', '1.2.3'), 0);
    expect(await compareVersionsWithCore('1-2-3', '1.2.3'), 0);
    expect(await compareVersionsWithCore('1.2.3b', '1.2.3'), lessThan(0));
    expect(await compareVersionsWithCore('1.2.3b', '1.2.3a'), greaterThan(0));
    expect(await compareVersionsWithCore('1.10', '1.9'), greaterThan(0));
    expect(await compareVersionsWithCore('10.0.0', '9.99.99'), greaterThan(0));
    expect(await compareVersionsWithCore('2.0', '2.0.x'), greaterThan(0));
  });
}
