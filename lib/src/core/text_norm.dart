import '../rust/api.dart' as rust;
import 'application_logger.dart';

/// 歌曲标题/歌手匹配归一化：优先走 Core（music/match_norm::simple_norm），
/// Rust 桥不可用时回退 Dart 原实现。所有同步/匹配场景共用同一语义。
String simpleMatchNorm(String text) {
  try {
    return rust.simpleNorm(text: text);
  } catch (e) {
    AppLog.debug('app', 'simpleMatchNorm Core 不可用，回退 Dart: $e');
  }
  return text.trim().toLowerCase();
}

/// 本地/云端歌曲匹配键：归一化标题 + 归一化歌手。
String matchMetaKey(String title, String artist) =>
    '${simpleMatchNorm(title)}|${simpleMatchNorm(artist)}';
