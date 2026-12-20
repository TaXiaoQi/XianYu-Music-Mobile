import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_music_mobile/src/core/settings.dart';
import 'package:xianyu_music_mobile/src/theme/page_wallpaper.dart';
import 'package:xianyu_music_mobile/src/theme/theme_icon.dart';
import 'package:xianyu_music_mobile/src/theme/theme_package.dart';
import 'package:xianyu_music_mobile/src/theme/theme_store.dart';
import 'package:xianyu_music_mobile/src/theme/theme_tint.dart';

/// 主题包 v2 的解析与导入/激活。
///
/// 契约见《主题中心-移动端客户端对接说明》§2：`platform` 非 mobile 不收、
/// 三类槽位未知 id 忽略不报错、`surfaces` 的 `o` 缺省 0.5 且 `o=0` 视为关闭。
String pkgJson({
  Object? version = 2,
  Object? platform = 'mobile',
  String name = '晚风',
  String author = 'tester',
  String preview = 'https://example.com/p1.jpg',
  Map<String, Object?> payload = const {
    'accentColor': '#FF5722',
    'themeMode': 'dark',
    'icons': {'nav.home': 'https://example.com/a.png'},
    'stickers': {'recognize.deco': 'https://example.com/b.png'},
    'surfaces': {
      'home.stat': {'c': '#7C4DFF', 'o': 0.35},
    },
  },
}) => jsonEncode({
  'version': version,
  'platform': platform,
  'name': name,
  'author': author,
  'preview': preview,
  'payload': payload,
});

void main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 主题导入/就绪链路会触达文档目录（data URL 图标/壁纸落盘物化、资产目录
  // 清理），而 path_provider_windows 走 FFI 不经方法通道，须 mock 平台接口
  // 本身。壁纸组各自装 mock，这里给其余组装全局兜底。
  final docsDir = await Directory.systemTemp.createTemp('xianyu_theme_test');
  final savedProvider = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _DocsDirMock(docsDir.path);
  // 导入会把 http(s) 图标/贴纸下载落盘（62d5a0d0），flutter_test 默认把所有
  // HTTP 拦截为 400 → 导入直接失败。换伪造客户端：任意 URL 返回 200 + 1x1 PNG。
  // 注：本 SDK 的 HttpOverrides 无 public getter，还原时置 null 即可。
  HttpOverrides.global = _FakeHttpOverrides();
  tearDownAll(() async {
    PathProviderPlatform.instance = savedProvider;
    HttpOverrides.global = null;
    // Windows 下 flutter_cache_manager 等单例可能仍持有句柄，删除失败
    // 不视为测试失败（目录在系统 temp，进程退出后由系统回收）
    await _safeDeleteTemp(docsDir);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ThemePackage.parse', () {
    test('完整 v2 包解析出全部字段', () {
      final pkg = ThemePackage.parse(pkgJson())!;

      expect(pkg.name, '晚风');
      expect(pkg.author, 'tester');
      expect(pkg.accentColor, 0xFFFF5722);
      expect(pkg.themeMode, 'dark');
      expect(pkg.icons['nav.home'], 'https://example.com/a.png');
      expect(pkg.stickers['recognize.deco'], 'https://example.com/b.png');
      expect(pkg.surfaces['home.stat']!.color, 0xFF7C4DFF);
      expect(pkg.surfaces['home.stat']!.opacity, 0.35);
      expect(pkg.hasSlots, isTrue);
    });

    test('platform 非 mobile / version 非 2|3 一律不收', () {
      expect(ThemePackage.parse(pkgJson(platform: 'desktop')), isNull);
      expect(ThemePackage.parse(pkgJson(version: 4)), isNull);
      expect(ThemePackage.parse(pkgJson(version: '2')), isNull);
    });

    test('v3 合法：wallpapers 缺省为空、槽位照常生效', () {
      final pkg = ThemePackage.parse(pkgJson(version: 3))!;

      expect(pkg.wallpapers, isEmpty);
      expect(pkg.icons['nav.home'], 'https://example.com/a.png');
      expect(pkg.hasSlots, isTrue);
    });

    test('v3 wallpapers：ref 缺失剔除，数值参数钳制到契约区间', () {
      final pkg = ThemePackage.parse(
        pkgJson(
          version: 3,
          payload: const {
            'wallpapers': {
              'home': {
                'ref': '/data/local/wall_home.png',
                'blur': 30,
                'opacity': 90,
                'maskAlpha': 50,
                'scale': 50,
                'translateX': -120,
                'translateY': 200,
                'landscapeScale': 2000,
                'landscapeTranslateX': 5,
                'landscapeTranslateY': -5,
              },
              'noRef': {'blur': 10},
              'emptyRef': {'ref': '  '},
            },
          },
        ),
      )!;

      final wp = pkg.wallpapers['home']!;
      expect(wp.ref, '/data/local/wall_home.png');
      expect(wp.blur, 30);
      expect(wp.opacity, 90);
      expect(wp.maskAlpha, 50);
      expect(wp.scale, 80, reason: 'scale 下限 80（对齐壁纸中心滑杆）');
      expect(wp.translateX, -100);
      expect(wp.translateY, 100);
      expect(wp.landscapeScale, 240, reason: 'scale 上限 240');
      expect(wp.landscapeTranslateX, 5);
      expect(wp.landscapeTranslateY, -5);
      expect(pkg.wallpapers.containsKey('noRef'), isFalse);
      expect(pkg.wallpapers.containsKey('emptyRef'), isFalse);
      expect(pkg.hasSlots, isTrue);
    });

    test('非法 JSON 与缺 payload 返回 null 而非抛异常', () {
      expect(ThemePackage.parse('not json'), isNull);
      expect(ThemePackage.parse('[]'), isNull);
      expect(
        ThemePackage.parse(jsonEncode({'version': 2, 'platform': 'mobile'})),
        isNull,
      );
    });

    test('accentColor：6 位补不透明 alpha，8 位原样保留，非法为 null', () {
      expect(ThemePackage.parseHexColor('#FF5722'), 0xFFFF5722);
      expect(ThemePackage.parseHexColor('FF5722'), 0xFFFF5722);
      expect(ThemePackage.parseHexColor('#80FF5722'), 0x80FF5722);
      expect(ThemePackage.parseHexColor('#F52'), isNull);
      expect(ThemePackage.parseHexColor('red'), isNull);
      expect(ThemePackage.parseHexColor(123), isNull);
      expect(ThemePackage.parseHexColor(null), isNull);
    });

    test('surfaces：o 缺省 0.5、o=0 视为关闭、o 超界收敛到 1、c 非法剔除', () {
      final pkg = ThemePackage.parse(
        pkgJson(
          payload: const {
            'surfaces': {
              'a': {'c': '#112233'},
              'b': {'c': '#112233', 'o': 0},
              'c': {'c': '#112233', 'o': 1.8},
              'd': {'c': 'oops', 'o': 0.5},
              'e': {'o': 0.5},
            },
          },
        ),
      )!;

      expect(pkg.surfaces['a']!.opacity, 0.5);
      expect(pkg.surfaces.containsKey('b'), isFalse);
      expect(pkg.surfaces['c']!.opacity, 1.0);
      expect(pkg.surfaces.containsKey('d'), isFalse);
      expect(pkg.surfaces.containsKey('e'), isFalse);
    });

    test('三类槽位的非字符串值剔除；未知槽位保留（渲染时才忽略）', () {
      final pkg = ThemePackage.parse(
        pkgJson(
          payload: const {
            'icons': {'nav.home': 'https://e/a.png', 'bad': 42, 'empty': '  '},
            'stickers': {'totally.unknown.slot': 'https://e/b.png'},
            'surfaces': {
              'unknown.slot': {'c': '#010203', 'o': 0.4},
            },
          },
        ),
      )!;

      expect(pkg.icons.keys, ['nav.home']);
      expect(pkg.stickers['totally.unknown.slot'], 'https://e/b.png');
      expect(pkg.surfaces.containsKey('unknown.slot'), isTrue);
    });

    test('id 稳定：同一包多次解析同 id，改名后不同', () {
      final a = ThemePackage.parse(pkgJson())!;
      final b = ThemePackage.parse(pkgJson())!;
      final c = ThemePackage.parse(pkgJson(name: '另一个'))!;

      expect(a.id, b.id);
      expect(a.id, isNot(c.id));
    });
  });

  group('ThemeLibraryNotifier', () {
    Future<ProviderContainer> boot() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(themeLibraryProvider.notifier).ready;
      await container.read(settingsProvider.future);
      return container;
    }

    test('导入有效包入列，重复导入同包只保留一条', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);

      expect(await n.importJson(pkgJson()), isNotNull);
      expect(c.read(themeLibraryProvider).packages, hasLength(1));

      expect(await n.importJson(pkgJson()), isNotNull);
      expect(
        c.read(themeLibraryProvider).packages,
        hasLength(1),
        reason: '同 id 覆盖而非堆副本',
      );

      final other = await n.importJson(pkgJson(name: '另一包'));
      expect(other, isNotNull);
      expect(c.read(themeLibraryProvider).packages, hasLength(2));
    });

    test('导入非法包返回 null 且不入列', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);

      expect(await n.importJson('{{{'), isNull);
      expect(await n.importJson(pkgJson(platform: 'desktop')), isNull);
      expect(c.read(themeLibraryProvider).packages, isEmpty);
    });

    test('激活：强调色与深浅模式写回既有设置，槽位查询入口生效', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson()))!;

      await n.activate(pkg.id);

      final settings = c.read(settingsProvider).valueOrNull!;
      expect(settings.accentColor, 0xFFFF5722);
      expect(settings.themeMode, ThemeModePreference.dark);

      final lib = c.read(themeLibraryProvider);
      expect(
        lib.themeIcon('nav.home'),
        endsWith('icon_nav.home.png'),
        reason: 'http(s) 图标导入时已下载落盘',
      );
      expect(
        lib.themeSticker('recognize.deco'),
        endsWith('sticker_recognize.deco.png'),
      );
      expect(lib.themeSurface('home.stat')!.color, 0xFF7C4DFF);
      expect(lib.themeIcon('未设置的槽'), isNull);
    });

    test('取消激活：槽位查询回落 null，主题色/深浅恢复激活前快照', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson()))!;
      final before = c.read(settingsProvider).valueOrNull!.accentColor;
      await n.activate(pkg.id);
      expect(
        c.read(settingsProvider).valueOrNull!.accentColor,
        0xFFFF5722,
        reason: '激活写入包主题色',
      );

      await n.deactivate();

      expect(c.read(themeLibraryProvider).themeIcon('nav.home'), isNull);
      // 57b3dffa 语义：取消应用恢复激活前快照（含主题色/深浅），
      // 用户设置回到激活前的值。
      expect(
        c.read(settingsProvider).valueOrNull!.accentColor,
        before,
        reason: '取消主题恢复激活前快照',
      );
    });

    test('重启后从 prefs 恢复导入列表与激活状态', () async {
      final first = await boot();
      final n = first.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson()))!;
      await n.activate(pkg.id);
      first.dispose();

      final second = ProviderContainer();
      addTearDown(second.dispose);
      await second.read(themeLibraryProvider.notifier).ready;

      final lib = second.read(themeLibraryProvider);
      expect(lib.packages, hasLength(1));
      expect(lib.activeId, pkg.id);
      expect(
        lib.themeIcon('nav.home'),
        endsWith('icon_nav.home.png'),
        reason: '落盘后的本地路径随 prefs 持久化',
      );
    });

    test('删除已激活的包：列表移除且激活状态回落为空', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson()))!;
      await n.activate(pkg.id);

      await n.remove(pkg.id);

      final lib = c.read(themeLibraryProvider);
      expect(lib.packages, isEmpty);
      expect(lib.activeId, isNull);
      expect(lib.themeIcon('nav.home'), isNull);
    });

    test('prefs 里的 activeId 指向已不存在的包时回落为空', () async {
      SharedPreferences.setMockInitialValues({
        'xianyu_theme_packs_v1': <String>[pkgJson()],
        'xianyu_active_theme_id_v1': 'deadbeef',
      });

      final c = await boot();
      final lib = c.read(themeLibraryProvider);

      expect(lib.packages, hasLength(1));
      expect(lib.activeId, isNull);
    });
  });

  group('我的下载 · 下载来源记录（docs/theme-center-downloads-handoff.md）', () {
    Future<ProviderContainer> boot() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(themeLibraryProvider.notifier).ready;
      await container.read(settingsProvider.future);
      return container;
    }

    test('默认导入不产生下载标记，fromSquare 导入产生', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);

      final local = (await n.importJson(pkgJson()))!;
      expect(
        c.read(themeLibraryProvider).downloadedIds,
        isNot(contains(local.id)),
      );

      final remote = (await n.importJson(
        pkgJson(name: '广场包'),
        fromSquare: true,
      ))!;
      expect(c.read(themeLibraryProvider).downloadedIds, contains(remote.id));
    });

    test('标记只增不减：先下载、后文件导入同 id 不抹除', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson(), fromSquare: true))!;

      await n.importJson(pkgJson());

      expect(c.read(themeLibraryProvider).downloadedIds, contains(pkg.id));
    });

    test('删除包时同步移除下载标记；再以文件导入不会诈尸', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson(), fromSquare: true))!;

      await n.remove(pkg.id);
      expect(c.read(themeLibraryProvider).downloadedIds, isEmpty);

      await n.importJson(pkgJson());
      expect(c.read(themeLibraryProvider).downloadedIds, isEmpty);
    });

    test('激活 / 取消激活不丢下载标记', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson(), fromSquare: true))!;

      await n.activate(pkg.id);
      expect(c.read(themeLibraryProvider).downloadedIds, contains(pkg.id));

      await n.deactivate();
      expect(c.read(themeLibraryProvider).downloadedIds, contains(pkg.id));
    });

    test('重启后从 prefs 恢复下载标记', () async {
      final first = await boot();
      final n = first.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(pkgJson(), fromSquare: true))!;
      first.dispose();

      final second = ProviderContainer();
      addTearDown(second.dispose);
      await second.read(themeLibraryProvider.notifier).ready;

      expect(second.read(themeLibraryProvider).downloadedIds, {pkg.id});
    });

    test('prefs 里指向已删除包的下载 id 被净化', () async {
      SharedPreferences.setMockInitialValues({
        'xianyu_theme_packs_v1': <String>[pkgJson()],
        'xianyu_downloaded_theme_ids_v1': <String>['deadbeef'],
      });

      final c = await boot();

      expect(c.read(themeLibraryProvider).downloadedIds, isEmpty);
    });
  });

  group('图标/贴纸渲染入口（阶段3 契约 §4.1）', () {
    Future<ProviderContainer> boot() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(themeLibraryProvider.notifier).ready;
      await container.read(settingsProvider.future);
      return container;
    }

    testWidgets('未激活主题时回落内置图标', (tester) async {
      final c = await boot();
      var captured = <Widget>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                captured = [
                  themeSlotIcon(ref, 'nav.home', fallback: Icons.home),
                ];
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(captured.single, isA<Icon>());
      expect((captured.single as Icon).icon, Icons.home);
    });

    testWidgets('激活后该槽出已物化的主题图，未设置的槽仍回落内置图标', (tester) async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      // 导入/激活会走 appGet → SSRF 校验（真实 DNS 解析）与落盘 IO，
      // 必须在 runAsync 的真实异步区完成，fake-async 区永远等不到。
      final pkg = (await tester.runAsync(() => n.importJson(pkgJson())))!;
      await tester.runAsync(() => n.activate(pkg.id));

      var captured = <String, Widget>{};
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                captured = {
                  'set': themeSlotIcon(
                    ref,
                    'nav.home',
                    fallback: Icons.home,
                    size: 22,
                  ),
                  'unset': themeSlotIcon(
                    ref,
                    'player.queue',
                    fallback: Icons.queue_music,
                    size: 22,
                  ),
                };
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      // 导入时 http 图标已下载落盘物化（主流形态），渲染走文件图分支；
      // CachedNetworkImage 分支仅剩 preview 与未物化存量包兜底。
      expect(captured['set'], isA<Image>());
      expect(captured['unset'], isA<Icon>());
      expect((captured['unset'] as Icon).icon, Icons.queue_music);
    });

    testWidgets('贴纸未设置时不渲染', (tester) async {
      final c = await boot();
      Widget? captured;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                captured = themeSlotSticker(ref, 'recognize.deco', width: 120);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(captured, isA<SizedBox>());
    });
  });

  group('叠色入口（阶段2 契约 §4.2）', () {
    Future<ProviderContainer> boot() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(themeLibraryProvider.notifier).ready;
      await container.read(settingsProvider.future);
      return container;
    }

    /// 在真实 Consumer 里取一次叠色结果。
    Future<Color> tintOf(
      WidgetTester tester,
      ProviderContainer c,
      String slotId,
      Color base,
    ) async {
      late Color out;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                out = themeTint(ref, slotId, base);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return out;
    }

    const base = Color(0xFF123456);

    testWidgets('未激活主题时原样返回 base —— 不装主题的用户零变化', (tester) async {
      final c = await boot();
      expect(await tintOf(tester, c, 'nav.bar', base), base);
    });

    testWidgets('激活但该槽未设置时同样原样返回', (tester) async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      // runAsync：导入/激活含真实 DNS 与落盘 IO（同上）
      final pkg = (await tester.runAsync(() => n.importJson(pkgJson())))!;
      await tester.runAsync(() => n.activate(pkg.id));

      // 样例包里只设了 home.stat，nav.bar 未设置。
      expect(await tintOf(tester, c, 'nav.bar', base), base);
    });

    testWidgets('该槽设置后按 o 叠在 base 之上，结果既非 base 也非纯主题色', (tester) async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      // runAsync：导入/激活含真实 DNS 与落盘 IO（同上）
      final pkg = (await tester.runAsync(() => n.importJson(pkgJson())))!;
      await tester.runAsync(() => n.activate(pkg.id));

      // home.stat: #7C4DFF @ 0.35
      final out = await tintOf(tester, c, 'home.stat', base);
      const themeColor = Color(0xFF7C4DFF);
      final expected = Color.alphaBlend(
        themeColor.withValues(alpha: 0.35),
        base,
      );

      expect(out, expected);
      expect(out, isNot(base));
      expect(out, isNot(themeColor));
    });

    testWidgets('themeTintOrNull：未设置返回 null，设置后返回带 alpha 的主题色', (tester) async {
      final c = await boot();
      Color? unset;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                unset = themeTintOrNull(ref, 'nav.bar');
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(unset, isNull, reason: '未激活时调用方不应新增容器');

      final n = c.read(themeLibraryProvider.notifier);
      // runAsync：导入/激活含真实 DNS 与落盘 IO（同上）
      final pkg = (await tester.runAsync(() => n.importJson(pkgJson())))!;
      await tester.runAsync(() => n.activate(pkg.id));

      Color? set;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                set = themeTintOrNull(ref, 'home.stat');
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(set, const Color(0xFF7C4DFF).withValues(alpha: 0.35));
    });
  });

  group('v3 页面壁纸：导入归一化落盘 + 页面解析', () {
    // 1x1 PNG，用于 data URL 落盘（魔数 89 50 4E 47 → 嗅探为 png）
    const pngB64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

    late Directory tempDir;

    /// path_provider_windows 走 FFI 不经方法通道，须 mock 平台接口本身
    PathProviderPlatform? savedProvider;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('xianyu_theme_wp_test');
      savedProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _DocsDirMock(tempDir.path);
    });

    tearDown(() async {
      if (savedProvider != null) {
        PathProviderPlatform.instance = savedProvider!;
      }
      // 同 tearDownAll：Windows 句柄占用时忽略删除失败
      await _safeDeleteTemp(tempDir);
    });

    Future<ProviderContainer> boot() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(themeLibraryProvider.notifier).ready;
      await container.read(settingsProvider.future);
      return container;
    }

    test('导入 v3 包：data URL 解码落盘并改写 ref，prefs 不存 base64', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(
        pkgJson(
          version: 3,
          payload: {
            'wallpapers': {
              'home': {'ref': 'data:image/png;base64,$pngB64'},
            },
          },
        ),
      ))!;

      final ref = pkg.wallpapers['home']!.ref;
      expect(ref, isNot(contains('data:')), reason: 'ref 已改写为本地路径');
      expect(ref, contains('themes'));
      expect(ref, contains(pkg.id));
      expect(ref, endsWith('wall_home.png'));

      final file = File(ref);
      expect(await file.exists(), isTrue);
      final bytes = await file.readAsBytes();
      expect(bytes[0], 0x89);
      expect(bytes[1], 0x50, reason: 'PNG 魔数原样落盘');

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList('xianyu_theme_packs_v1')!;
      expect(stored, hasLength(1));
      final decoded = jsonDecode(stored.single) as Map;
      // jsonDecode 已还原 JSON 转义，直接与实际路径比对
      final storedRef =
          ((((decoded['payload'] as Map)['wallpapers'] as Map)['home']
                  as Map)['ref']
              as String);
      expect(storedRef, ref, reason: '持久化的是改写后的本地路径');
      expect(
        stored.join(),
        isNot(contains('base64,')),
        reason: '巨型 base64 不得进 SharedPreferences',
      );
    });

    test('导入 v3 包：壁纸下载失败抛 ThemeAssetException 且不入列', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);

      await expectLater(
        n.importJson(
          pkgJson(
            version: 3,
            payload: {
              'wallpapers': {
                'home': {'ref': 'http://127.0.0.1:1/wall.jpg'},
              },
            },
          ),
        ),
        throwsA(isA<ThemeAssetException>()),
      );
      expect(c.read(themeLibraryProvider).packages, isEmpty);
    });

    test('删除 v3 包：壁纸资产目录一并清理', () async {
      final c = await boot();
      final n = c.read(themeLibraryProvider.notifier);
      final pkg = (await n.importJson(
        pkgJson(
          version: 3,
          payload: {
            'wallpapers': {
              'home': {'ref': 'data:image/png;base64,$pngB64'},
            },
          },
        ),
      ))!;
      final ref = pkg.wallpapers['home']!.ref;
      expect(File(ref).existsSync(), isTrue);

      await n.remove(pkg.id);

      expect(File(ref).existsSync(), isFalse);
      expect(
        Directory(p.join(tempDir.path, 'themes', pkg.id)).existsSync(),
        isFalse,
        reason: '资产目录随包删除',
      );
    });

    test('pageIdForLocation：覆盖路由路径映射，未映射回落 null', () {
      expect(pageIdForLocation('/settings', landscape: false), 'settings');
      expect(pageIdForLocation('/recognize', landscape: false), 'recognize');
      expect(pageIdForLocation('/search', landscape: false), 'search');
      expect(
        pageIdForLocation('/search/result', landscape: false),
        'search_result',
      );
      expect(pageIdForLocation('/player', landscape: false), 'player');

      expect(pageIdForLocation('/settings', landscape: true), 'ls-settings');
      expect(pageIdForLocation('/player', landscape: true), 'ls-player');
      expect(
        pageIdForLocation('/search', landscape: true),
        isNull,
        reason: '横屏未定义的页面回落全局壁纸',
      );

      expect(
        pageIdForLocation('/home', landscape: false),
        isNull,
        reason: '壳页页面 id 由作用域显式传入，不走路径映射',
      );
      expect(pageIdForLocation('/library', landscape: false), isNull);
      expect(pageIdForLocation(null, landscape: false), isNull);
      expect(pageIdForLocation('', landscape: false), isNull);
    });

    test('pageWallpaperToCustomBackground：缺省取默认值，横屏缺省回落竖屏', () {
      final def = pageWallpaperToCustomBackground(
        const PageWallpaper(ref: '/a.png'),
      );
      expect(def.enabled, isTrue);
      expect(def.mediaType, WallpaperMediaType.image);
      expect(def.imagePath, '/a.png');
      expect(def.blur, 20);
      expect(def.opacity, 100);
      expect(def.maskAlpha, 40);
      expect(def.scale, 100);
      expect(def.translateX, 0);
      expect(def.translateY, 0);
      expect(def.landscapeScale, 100);
      expect(def.landscapeTranslateX, 0);
      expect(def.landscapeTranslateY, 0);

      final full = pageWallpaperToCustomBackground(
        const PageWallpaper(
          ref: '/b.png',
          blur: 10,
          opacity: 80,
          maskAlpha: 0,
          scale: 150,
          translateX: -20,
          translateY: 30,
          landscapeScale: 200,
          landscapeTranslateX: -5,
          landscapeTranslateY: 5,
        ),
      );
      expect(full.maskAlpha, 0);
      expect(full.landscapeScale, 200);
      expect(full.landscapeTranslateX, -5);
      expect(full.landscapeTranslateY, 5);

      final partial = pageWallpaperToCustomBackground(
        const PageWallpaper(
          ref: '/c.png',
          scale: 180,
          translateX: -10,
          translateY: 20,
        ),
      );
      expect(partial.landscapeScale, 180);
      expect(partial.landscapeTranslateX, -10);
      expect(partial.landscapeTranslateY, 20);
    });
  });
}

/// 容错删除临时目录：Windows 下若有句柄未释放，重试几次后放弃
Future<void> _safeDeleteTemp(Directory dir) async {
  for (var i = 0; i < 3; i++) {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}

/// 文档目录指向临时目录：壁纸资产落盘测试的 path_provider 替身
class _DocsDirMock extends PathProviderPlatform {
  _DocsDirMock(this.docsPath);

  final String docsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => docsPath;

  // flutter_cache_manager（CachedNetworkImage 默认缓存后端）还需要
  // support（数据库）与 temp（文件缓存）路径；不 mock 会抛
  // UnimplementedError 并在 provider 内部无限重试 → testWidgets 挂死。
  @override
  Future<String?> getApplicationSupportPath() async => docsPath;

  @override
  Future<String?> getTemporaryPath() async => docsPath;
}

/// 任意 URL 返回 200 + 1x1 PNG 的 HTTP 替身：主题导入会把 http(s) 图标/
/// 贴纸下载落盘，flutter_test 默认拦截所有请求为 400 导致导入直接失败。
/// appGet 经共享 HttpClient（模块级懒初始化），构造时读取 HttpOverrides.global。
class _FakeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest();

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) async => _FakeRequest();

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeRequest();

  @override
  Future<HttpClientRequest> headUrl(Uri url) async => _FakeRequest();

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) async => _FakeRequest();

  @override
  void close({bool force = false}) {}

  @override
  set connectionTimeout(Duration? timeout) {}

  @override
  set autoUncompress(bool value) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  void add(List<int> data) {}

  @override
  Future<HttpClientResponse> close() async => _FakeResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  /// 1x1 PNG（与壁纸组 pngB64 同源），魔数嗅探落盘为 .png
  static final List<int> _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  @override
  int get statusCode => 200;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError = false,
  }) {
    return Stream<List<int>>.value(_png).listen(
      onData,
      onDone: onDone,
      onError: onError,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  List<String>? operator [](String name) => null;

  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
