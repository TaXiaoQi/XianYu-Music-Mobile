import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_models.dart';

void main() {
  group('Plugin 模型畸形 JSON 容错', () {
    test('PluginSource.fromJson 对错误字段类型回退默认值', () {
      final s = PluginSource.fromJson(const {
        'id': 7,
        'name': null,
        'format': 'musicfree',
        'version': 123,
        'importedAt': '456',
        'enabled': 'yes',
        'enabledUpdatedAt': 12.9,
        'updateAvailable': 1,
        'sources': [1, 'main', null],
        'isBuiltin': 'true',
        'sortOrder': '9',
      });
      expect(s.id, '7');
      expect(s.name, '');
      expect(s.format, PluginFormat.musicfree);
      expect(s.version, '123');
      expect(s.importedAt, 456);
      expect(s.enabled, isTrue);
      expect(s.enabledUpdatedAt, 12);
      expect(s.updateAvailable, isFalse);
      expect(s.sources, ['main']);
      expect(s.isBuiltin, isFalse);
      expect(s.sortOrder, 9);

      final empty = PluginSource.fromJson(const {});
      expect(empty.id, '');
      expect(empty.enabled, isTrue);
      expect(empty.sources, isEmpty);
      expect(empty.sortOrder, isNull);
    });

    test('EngineLoadResult/EngineCallResult 解析字符串与畸形记录', () {
      final load = EngineLoadResult.fromJsonString(
        '{"ok":"yes","error":123,"metadata":{"name":"m"},"logs":[{"level":"warn","message":"m","callId":"3"},"bad"]}',
      );
      expect(load.ok, isFalse);
      expect(load.error, '123');
      expect(load.metadata, {'name': 'm'});
      expect(load.logs.length, 1);
      expect(load.logs.first.level, 'warn');
      expect(load.logs.first.callId, 3);

      final badLoad = EngineLoadResult.fromJsonString('not-json');
      expect(badLoad.ok, isFalse);
      expect(badLoad.error, isNotNull);

      final call = EngineCallResult.fromJsonString(
        '{"ok":true,"data":{"x":1},"logs":[{"level":null,"message":2,"callId":null}]}',
      );
      expect(call.ok, isTrue);
      expect(call.data, {'x': 1});
      expect(call.logs.single.level, 'log');
      expect(call.logs.single.message, '2');
      expect(call.logs.single.callId, 0);

      final badCall = EngineCallResult.fromJsonString('[]');
      expect(badCall.ok, isFalse);
      expect(badCall.error, isNotNull);
    });

    test('LxSourceInfo 与 PluginSearchResult 列表/Map 过滤', () {
      final info = LxSourceInfo.fromJson(const {
        'type': null,
        'name': 123,
        'actions': ['play', 2],
        'qualitys': '320k',
      });
      expect(info.type, 'music');
      expect(info.name, '123');
      expect(info.actions, ['play']);
      expect(info.qualitys, isEmpty);

      final result = PluginSearchResult.fromJson(const {
        'name': 'Song',
        'singer': 42,
        'types': [
          {'quality': '320k'},
          'bad',
        ],
        '_types': {'a': 1},
        'rawData': 'not-map',
      });
      expect(result.name, 'Song');
      expect(result.singer, '42');
      expect(result.types, [
        {'quality': '320k'},
      ]);
      expect(result.lxTypes, {'a': 1});
      expect(result.rawData, isNull);
    });
  });
}
