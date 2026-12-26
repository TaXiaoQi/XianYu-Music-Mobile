// 与 Core `loose_norm` 字符集完全一致的预编译正则（模块级只编译一次，
// 替代每次 FFI 调用 Rust 侧 Regex::new 的开销；显式空白集保证 U+0085/U+FEFF 口径一致）。
final RegExp _looseSepRe = RegExp(
  r'[\t\n\x0B\x0C\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\-_（）()【】\[\].、，,·/\\+&]',
);

/// 宽松标题归一化（纯 Dart 快速路径，与 Core `loose_norm` 逐字符等价）。
String looseMatchNormText(String s) {
  return s.toLowerCase().replaceAll(_looseSepRe, '');
}

/// 宽松标题包含判定（纯 Dart，与 Core `loose_contains` 规则一致：
/// 任一归一后为空 → false；相等 → true；双方 Unicode 字符数均 ≥3 才做互含判定）。
bool looseMatchContainsText(String a, String b) {
  final na = looseMatchNormText(a);
  final nb = looseMatchNormText(b);
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  // Dart length 是 UTF-16 码元数；先排除 <3 码元，再核对 runes（Core 为 Unicode 标量数）
  if (na.length < 3 || nb.length < 3) return false;
  if (na.runes.length < 3 || nb.runes.length < 3) return false;
  return na.contains(nb) || nb.contains(na);
}
