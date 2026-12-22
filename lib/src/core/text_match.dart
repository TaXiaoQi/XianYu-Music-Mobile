import '../rust/api.dart' as rust;
import 'application_logger.dart';

/// 宽松标题归一化（Core 优先，异常回退 Dart 实现）。
String looseMatchNormText(String s) {
  try {
    return rust.looseNorm(text: s);
  } catch (e) {
    AppLog.debug('match', 'looseNorm 失败，回退 Dart 实现: $e');
  }
  return s.toLowerCase().replaceAll(RegExp(r'[\s\-_（）()【】\[\].，,。/\\+&]'), '');
}

/// 宽松标题包含判定（Core 优先，异常回退 Dart 实现）。
bool looseMatchContainsText(String a, String b) {
  try {
    return rust.looseContains(a: a, b: b);
  } catch (e) {
    AppLog.debug('match', 'looseContains 失败，回退 Dart 实现: $e');
  }
  final na = looseMatchNormText(a);
  final nb = looseMatchNormText(b);
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  if (na.length >= 3 && nb.length >= 3) {
    return na.contains(nb) || nb.contains(na);
  }
  return false;
}
