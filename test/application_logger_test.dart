import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:xianyu_music_mobile/src/core/application_logger.dart';
import 'package:xianyu_music_mobile/src/share/log_export.dart';

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ApplicationLogManager / AppLog', () {
    late Directory tmp;
    late PathProviderPlatform saved;
    late ProviderContainer container;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('xianyu_log_test_');
      saved = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(tmp.path);
      container = ProviderContainer();
      AppLog.unbind();
      AppLog.bind(container.read(applicationLogsProvider.notifier));
    });

    tearDown(() async {
      AppLog.unbind();
      await container
          .read(applicationLogsProvider.notifier)
          .flushPersistForTest();
      container.dispose();
      PathProviderPlatform.instance = saved;
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('provider 拥有唯一日志状态，AppLog 门面只负责转发', () async {
      final manager = container.read(applicationLogsProvider.notifier);
      expect(AppLog.isBound, isTrue);
      expect(
        identical(manager, container.read(applicationLogsProvider.notifier)),
        isTrue,
      );

      AppLog.debug('t', 'debug-msg');
      AppLog.info('t', 'info-msg');
      AppLog.warn('t', 'warn-msg');
      AppLog.error('t', 'error-msg');
      final logs = container.read(applicationLogsProvider);
      expect(logs.map((e) => e.message).toList(), [
        'debug-msg',
        'info-msg',
        'warn-msg',
        'error-msg',
      ]);
      expect(logs.map((e) => e.level).toList(), [
        LogLevel.debug,
        LogLevel.info,
        LogLevel.warn,
        LogLevel.error,
      ]);

      final allText = formatAppLogExport(logs, onlyErrors: false);
      expect(allText, contains('debug-msg'));
      expect(allText, contains('error-msg'));
      final errorText = formatAppLogExport(logs, onlyErrors: true);
      expect(errorText, contains('error-msg'));
      expect(errorText, isNot(contains('info-msg')));

      AppLog.unbind();
      expect(AppLog.isBound, isFalse);
      AppLog.warn('t', 'ignored-after-unbind');
      expect(container.read(applicationLogsProvider).length, 4);

      AppLog.bind(manager);
      manager.clear();
      expect(container.read(applicationLogsProvider), isEmpty);
      await manager.flushPersistForTest();
    });

    test('fatal 日志 5 秒窗口内同源去重', () {
      AppLog.fatal('crash', 'same-failure');
      AppLog.fatal('crash', 'same-failure');
      AppLog.fatal('crash', 'other-failure');
      final logs = container.read(applicationLogsProvider);
      expect(logs.length, 2);
      expect(logs[0].message, 'same-failure');
      expect(logs[1].message, 'other-failure');
    });

    test('bootstrap 从落盘文件恢复日志，畸形条目被过滤', () async {
      final file = File('${tmp.path}/xianyu_application_logs.json');
      final now = DateTime.now().millisecondsSinceEpoch;
      await file.writeAsString(
        jsonEncode([
          {
            'id': '1',
            'timestamp': now,
            'level': 'error',
            'category': 'restore',
            'message': 'persisted',
          },
          {
            'id': 'legacy-secret',
            'timestamp': now,
            'level': 'warn',
            'category': 'cloud',
            'message': 'GET https://cdn.test/x?token=oldsecret failed',
          },
          {'id': '2', 'timestamp': 'bad', 'level': 'error'},
          'not-a-map',
        ]),
      );
      final manager = container.read(applicationLogsProvider.notifier);
      manager.bootstrap();
      for (var i = 0; i < 50; i++) {
        if (container.read(applicationLogsProvider).isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final logs = container.read(applicationLogsProvider);
      expect(logs.length, 2);
      expect(logs.first.message, 'persisted');
      expect(logs.first.level, LogLevel.error);
      expect(logs.last.message, isNot(contains('oldsecret')));
      expect(logs.last.message, contains('https://cdn.test/x?<redacted>'));
      await manager.flushPersistForTest();
    });

    test('AppLog.runWithSink 在 Zone 内隔离容器日志状态且不改动全局绑定', () {
      final c1 = ProviderContainer();
      final c2 = ProviderContainer();
      addTearDown(c1.dispose);
      addTearDown(c2.dispose);
      final m1 = c1.read(applicationLogsProvider.notifier);
      final m2 = c2.read(applicationLogsProvider.notifier);

      AppLog.runWithSink(m1, () {
        AppLog.warn('zone', 'only-c1');
      });
      AppLog.runWithSink(m2, () {
        AppLog.warn('zone', 'only-c2');
      });

      expect(c1.read(applicationLogsProvider).map((e) => e.message), [
        'only-c1',
      ]);
      expect(c2.read(applicationLogsProvider).map((e) => e.message), [
        'only-c2',
      ]);
      expect(
        container
            .read(applicationLogsProvider)
            .any((e) => e.message.startsWith('only-')),
        isFalse,
      );
    });

    test('次 isolate 未绑定 sink 时日志经 IsolateNameServer 转发回主 logger', () async {
      await Isolate.run(() {
        AppLog.info('isolate', 'forwarded-from-background');
      });
      for (var i = 0; i < 100; i++) {
        if (container
            .read(applicationLogsProvider)
            .any((e) => e.message == 'forwarded-from-background')) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        container
            .read(applicationLogsProvider)
            .any((e) => e.message == 'forwarded-from-background'),
        isTrue,
      );
    });

    test('AppLogEntry JSON 往返与非法字段过滤', () {
      const entry = AppLogEntry(
        id: 'id-1',
        timestamp: 123,
        level: LogLevel.fatal,
        category: 'cat',
        message: 'msg',
      );
      final back = AppLogEntry.fromJson(entry.toJson());
      expect(back, isNotNull);
      expect(back!.id, 'id-1');
      expect(back.timestamp, 123);
      expect(back.level, LogLevel.fatal);
      expect(back.category, 'cat');
      expect(back.message, 'msg');

      expect(AppLogEntry.fromJson(const {}), isNull);
      expect(
        AppLogEntry.fromJson(const {
          'id': 1,
          'timestamp': 2,
          'level': 'debug',
          'category': 'c',
          'message': 'm',
        }),
        isNull,
      );
      expect(
        AppLogEntry.fromJson(const {
          'id': '1',
          'timestamp': 2,
          'level': 'nope',
          'category': 'c',
          'message': 'm',
        }),
        isNull,
      );
    });

    test('日志写入前脱敏敏感 URL', () async {
      final manager = container.read(applicationLogsProvider.notifier);
      manager.clear();
      AppLog.warn(
        'cloud',
        'GET https://user:pw@host.test/a.flac?token=secret&sign=abc failed',
      );
      final live = container.read(applicationLogsProvider).last.message;
      expect(live, isNot(contains('secret')));
      expect(live, isNot(contains('user:pw')));
      expect(live, contains('https://host.test/a.flac?<redacted>'));
      await manager.flushPersistForTest();
    });

    testWidgets('帧外构建期 AppLog 写入推迟到帧末，不触发 Riverpod 断言', (tester) async {
      // 复现 runApp 首帧 RootWidget.attach 的路径：Timer 内直接 buildScope，
      // schedulerPhase 仍是 idle，只有 BuildOwner.debugBuilding 为真。
      // 此时深层子树 build 中同步写 state 会命中 Riverpod
      // 「构建中修改 provider」断言；异常打断挂载后，下一帧还会因残留在
      // GlobalKey 注册表却不在 _inactiveElements 的半死 element 触发
      // framework `_elements.contains(element)` 断言。
      const probeKey = ValueKey('applog-build-probe');
      var logInBuild = false;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Builder(
            key: probeKey,
            builder: (context) {
              if (logInBuild) AppLog.info('t', 'during-build-log');
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
      // 帧间直接 markNeedsBuild + buildScope，等价非帧内触发的一次构建。
      logInBuild = true;
      tester.element(find.byKey(probeKey)).markNeedsBuild();
      tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(
        container.read(applicationLogsProvider).map((e) => e.message),
        contains('during-build-log'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
