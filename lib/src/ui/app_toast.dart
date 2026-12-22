import 'dart:async';

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';

OverlayEntry? _currentToast;

/// 提示宿主 overlay（app.dart builder 栈顶）：toast 一律插这里，
/// 高于一切路由——弹窗/屏障/浮层打开时提示仍可见
final GlobalKey<OverlayState> appToastOverlayKey = GlobalKey<OverlayState>();

OverlayState? _hostOverlay() => appToastOverlayKey.currentState;

void showXianYuToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 1800),
}) {
  _showToast(
    _hostOverlay() ?? Overlay.of(context, rootOverlay: true),
    message,
    duration: duration,
  );
}

void showXianYuToastByOverlay(
  OverlayState overlay,
  String message, {
  Duration duration = const Duration(milliseconds: 1800),
}) {
  // 旧签名兼容：overlay 参数仅作宿主未挂载时的回退，一律优先插宿主层
  _showToast(_hostOverlay() ?? overlay, message, duration: duration);
}

void _showToast(
  OverlayState overlay,
  String message, {
  required Duration duration,
}) {
  final previous = _currentToast;
  _currentToast = null;
  if (previous != null && previous.mounted) previous.remove();

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _XianYuToast(
      message: message,
      duration: duration,
      onDismissed: () {
        if (identical(_currentToast, entry)) _currentToast = null;
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _currentToast = entry;
  overlay.insert(entry);
}

class XianYuProgressToastHandle {
  XianYuProgressToastHandle._();

  final ValueNotifier<String> _text = ValueNotifier('');
  final ValueNotifier<double?> _progress = ValueNotifier(null);
  final ValueNotifier<bool> _done = ValueNotifier(false);
  final ValueNotifier<bool> _cancelled = ValueNotifier(false);
  VoidCallback? _onCancel;
  OverlayEntry? _entry;
  bool _finished = false;
  Timer? _removeTimer;

  /// 是否已由用户点击取消（供轮询侧判断，不代表任务已终止）
  bool get cancelled => _cancelled.value;

  /// 点击取消按钮的回调（onCancel 挂钩）；null=不可取消
  VoidCallback? get onCancel => _onCancel;

  void _requestCancel() {
    if (_finished || _cancelled.value) return;
    _cancelled.value = true;
    _onCancel?.call();
  }

  void update(String text, {double? progress}) {
    if (_finished) return;
    _text.value = text;
    if (progress != null) _progress.value = progress.clamp(0.0, 1.0);
  }

  void complete(String text) => _finish(text);

  void fail(String text) => _finish(text);

  void close() {
    if (_finished) return;
    _finished = true;
    _done.value = true;
    _remove();
  }

  void _finish(String text) {
    if (_finished) return;
    _finished = true;
    _text.value = text;
    _done.value = true;
    _removeTimer = Timer(const Duration(milliseconds: 2400), _remove);
  }

  void _remove() {
    _removeTimer?.cancel();
    _removeTimer = null;
    final entry = _entry;
    _entry = null;
    if (entry != null && entry.mounted) entry.remove();
  }
}

XianYuProgressToastHandle showXianYuProgressToast(
  BuildContext context,
  String message, {
  VoidCallback? onCancel,
}) {
  final handle = XianYuProgressToastHandle._()
    .._text.value = message
    .._onCancel = onCancel;
  final entry = OverlayEntry(
    builder: (ctx) => _XianYuProgressToast(handle: handle),
  );
  handle._entry = entry;
  (_hostOverlay() ?? Overlay.of(context, rootOverlay: true)).insert(entry);
  return handle;
}

class _XianYuProgressToast extends StatelessWidget {
  const _XianYuProgressToast({required this.handle});

  final XianYuProgressToastHandle handle;

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final mediaViewPadding = MediaQuery.viewPaddingOf(context);
    return Positioned(
      width: mediaSize.width,
      left: 0,
      bottom: mediaViewPadding.bottom + 28,
      // 不可取消的进度提示整体穿透点击；带取消按钮时仅卡片本身可交互
      //（Align 命中测试不覆盖空白区域），卡片外的界面仍可正常点按
      child: IgnorePointer(
        ignoring: handle.onCancel == null,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            constraints: BoxConstraints(maxWidth: mediaSize.width * 0.85),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xE6323232),
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<String>(
                  valueListenable: handle._text,
                  builder: (context, text, _) => Text(
                    text,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      height: 1.3,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: handle._done,
                  builder: (context, done, _) {
                    if (done) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: ValueListenableBuilder<double?>(
                        valueListenable: handle._progress,
                        builder: (context, progress, _) {
                          final value = progress;
                          if (value == null) {
                            return const LinearProgressIndicator(
                              minHeight: 3,
                              borderRadius: BorderRadius.all(
                                Radius.circular(1.5),
                              ),
                            );
                          }
                          return ClipRRect(
                            borderRadius: const BorderRadius.all(
                              Radius.circular(1.5),
                            ),
                            child: LinearProgressIndicator(
                              value: value,
                              minHeight: 3,
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
                // 手动同步的可取消按钮：点击后仅置取消标志，任务在下一项边界停止
                ValueListenableBuilder<bool>(
                  valueListenable: handle._cancelled,
                  builder: (context, cancelled, _) {
                    if (handle.onCancel == null || cancelled) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SizedBox(
                        height: 26,
                        child: TextButton(
                          onPressed: handle._requestCancel,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 0,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            tr('取消'),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _XianYuToast extends StatefulWidget {
  const _XianYuToast({
    required this.message,
    required this.duration,
    required this.onDismissed,
  });

  final String message;

  final Duration duration;

  final VoidCallback onDismissed;

  @override
  State<_XianYuToast> createState() => _XianYuToastState();
}

class _XianYuToastState extends State<_XianYuToast>
    with SingleTickerProviderStateMixin {
  static const Duration _fade = Duration(milliseconds: 180);

  late final AnimationController _controller;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _fade);
    _fadeIn();
  }

  void _fadeIn() async {
    await _controller.forward();
    if (!mounted) return;
    _hideTimer = Timer(widget.duration, () {
      if (!mounted) return;
      _controller.reverse().then((_) {
        if (!mounted) return;
        widget.onDismissed();
      });
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final mediaViewPadding = MediaQuery.viewPaddingOf(context);
    return Positioned(
      width: mediaSize.width,
      left: 0,
      bottom: mediaViewPadding.bottom + 28,
      child: IgnorePointer(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: FadeTransition(
            opacity: _controller,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: 64,
                maxWidth: mediaSize.width * 0.85,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xE6323232),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    height: 1.3,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
