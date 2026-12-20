/// 外部 JSON 字段的安全转换工具：避免因单条字段类型异常直接抛
/// `TypeError`，也避免在多处重复写 `is String ? ... : ...`。
String jsonString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

String? jsonNullableString(Object? value) {
  if (value == null) return null;
  if (value is String) return value;
  return value.toString();
}

int jsonInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

double? jsonNullableDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

Map<String, dynamic>? jsonMap(Object? value) {
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return null;
}

List<Map<String, dynamic>> jsonMapList(Object? value) {
  if (value is! List) return const [];
  return jsonMapIterable(value);
}

List<Map<String, dynamic>> jsonMapIterable(Iterable<Object?> values) {
  return [
    for (final item in values)
      if (item is Map) item.map((key, val) => MapEntry(key.toString(), val)),
  ];
}
