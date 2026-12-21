import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/json_safe.dart';

void main() {
  group('json_safe', () {
    test('字符串/布尔/数值解析容错畸形输入', () {
      expect(jsonString(null, 'fallback'), 'fallback');
      expect(jsonString('ok'), 'ok');
      expect(jsonString(123), '123');
      expect(jsonString({'a': 1}), '{a: 1}');

      expect(jsonNullableString(null), isNull);
      expect(jsonNullableString(''), '');
      expect(jsonNullableString(42), '42');

      expect(jsonBool(true), isTrue);
      expect(jsonBool('true'), isFalse);
      expect(jsonBool(null, true), isTrue);
      expect(jsonNullableBool(true), isTrue);
      expect(jsonNullableBool('true'), isNull);

      expect(jsonDouble(3), 3.0);
      expect(jsonDouble(' 2.5 '), 2.5);
      expect(jsonDouble('not-a-number', 1.5), 1.5);
      expect(jsonDouble(const [], 7), 7.0);

      expect(jsonInt(4), 4);
      expect(jsonInt(4.9), 4);
      expect(jsonInt(' 12 '), 12);
      expect(jsonInt('abc', -1), -1);
      expect(jsonInt(null), 0);

      expect(jsonNullableInt(5), 5);
      expect(jsonNullableInt(5.8), 5);
      expect(jsonNullableInt(' 9 '), 9);
      expect(jsonNullableInt('x'), isNull);
      expect(jsonNullableInt(null), isNull);

      expect(jsonNullableDouble(2), 2.0);
      expect(jsonNullableDouble(' 2.25 '), 2.25);
      expect(jsonNullableDouble('x'), isNull);
      expect(jsonNullableDouble(null), isNull);
    });

    test('列表与 Map 解析只保留合法条目并字符串化键', () {
      expect(jsonList(null), isEmpty);
      expect(jsonList('not-list'), isEmpty);
      expect(jsonList([1, 2]), [1, 2]);

      final map = jsonMap({1: 'one', 'two': 2});
      expect(map, {'1': 'one', 'two': 2});
      expect(jsonMap(const []), isNull);

      final maps = jsonMapList([
        {'id': 'a'},
        42,
        {2: 'b'},
        null,
      ]);
      expect(maps, [
        {'id': 'a'},
        {'2': 'b'},
      ]);
      expect(jsonMapList('x'), isEmpty);

      expect(
        jsonMapIterable([
          {'a': 1},
          'skip',
        ]),
        [
          {'a': 1},
        ],
      );
      expect(jsonStringMap({'a': 'x', 2: null}), {'a': 'x', '2': 'null'});
      expect(jsonStringMap(null), isNull);
      expect(jsonStringMap(const []), isNull);
    });
  });
}
