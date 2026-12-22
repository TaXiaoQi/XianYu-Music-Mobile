import 'settings.dart';

class ExtraField {
  final String key;
  final Object? Function(AppSettings) get;
  final AppSettings Function(AppSettings base, Object? cloud) set;
  const ExtraField(this.key, this.get, this.set);
}

bool? bOf(Object? v) => v is bool ? v : null;

int? iOf(Object? v) => v is num ? v.toInt() : null;

double? dOf(Object? v) => v is num ? v.toDouble() : null;

String? sOf(Object? v) => v is String ? v : null;

List<String>? lOf(Object? v) =>
    v is List ? v.map((e) => e.toString()).toList() : null;

T eOf<T extends Enum>(List<T> values, Object? v, T fallback) =>
    v is String ? (values.asNameMap()[v] ?? fallback) : fallback;
