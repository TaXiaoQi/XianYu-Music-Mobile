/// 歌曲标题/歌手匹配归一化。
///
/// 直接以纯 Dart 计算（与 Core `simple_norm` / `strong_norm` 字符口径一致），
/// 避免歌单批量匹配时每首歌跨 FFI 拷贝字符串，以及 Rust 侧每次编译 Unicode 正则。
library;

// 与 Rust `White_Space`（char::is_whitespace / regex \s）完全一致的显式空白集，
// 规避 Dart RegExp \s / String.trim 对 U+0085、U+FEFF 的 ECMAScript 差异。
const String _unicodeWsClass =
    r'\t\n\x0B\x0C\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000';

final RegExp _edgeWsRe = RegExp(
  '^[$_unicodeWsClass]+|[$_unicodeWsClass]+\$',
);

final RegExp _strongBracketRe = RegExp(r'[（(【\[][^）)】\]]*[）)】\]]');

final RegExp _strongPunctRe = RegExp(
  "[$_unicodeWsClass'’`·・~～!！?？.。,，、]",
);

String _trimCoreWhitespace(String text) => text.replaceAll(_edgeWsRe, '');

/// 简单归一（与 Core `simple_norm` = trim + lowercase 一致）：仅去首尾空白 + 小写。
String simpleMatchNorm(String text) {
  return _trimCoreWhitespace(text).toLowerCase();
}

/// 强归一（与 Core `strong_norm` 一致）：小写、去括号段、去空白与指定标点。
/// 去掉括号段后剩余字符中所有空白都在 _strongPunctRe 内，故直接剔除即可，
/// 无需再做一次 trim（与 Core trim 后剔字符结果逐字符等价）。
String strongMatchNormText(String text) {
  final lower = text.toLowerCase();
  final noBracket = lower.replaceAll(_strongBracketRe, '');
  return noBracket.replaceAll(_strongPunctRe, '');
}

/// 本地/云端歌曲匹配键：归一化标题 + 归一化歌手。
String matchMetaKey(String title, String artist) =>
    '${simpleMatchNorm(title)}|${simpleMatchNorm(artist)}';
