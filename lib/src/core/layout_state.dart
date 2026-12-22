import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 当前是否处于横屏布局（shell 写入，响应式控件读取）。
final isLandscapeProvider = StateProvider<bool>((ref) => false);
