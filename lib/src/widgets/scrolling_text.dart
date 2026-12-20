// 单行滚动文本（跑马灯）。
//
// 文本不超宽时按普通 Text 居左显示（无动画开销）；超宽时循环横向滚动，
// 用于列表行歌名/歌手等「省略号会丢信息」的场景（播放页 _Marquee 同款
// 逻辑提炼为公共组件）。无障碍朗读走 tooltip 保留完整文本。

import 'dart:async';

import 'package:flutter/material.dart';

class ScrollingText extends StatefulWidget {
  const ScrollingText({
    super.key,
    required this.text,
    required this.style,
    this.maxLines = 1,
  });

  final String text;

  final TextStyle style;

  final int maxLines;

  @override
  State<ScrollingText> createState() => _ScrollingTextState();
}

class _ScrollingTextState extends State<ScrollingText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _textWidth = 0;
  static const _gap = 60.0;
  static const _speed = 42.0;
  // 滚完一轮停留：停稳再开下一轮，避免无限连滚观感奇怪
  static const _pause = Duration(milliseconds: 1200);
  bool _pausing = false;
  Timer? _pauseTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this)
      ..addListener(() {
        // 不再 setState：dx 消费经 AnimatedBuilder 只重建两个 Positioned，
        // 其余子树（Semantics/手势/ClipRect/Text）保持实例不变零重建。
        // 这里仅监听「一轮滚完」用于停顿调度。
        if (_controller.status == AnimationStatus.completed && !_pausing) {
          _pausing = true;
          _pauseTimer?.cancel();
          _pauseTimer = Timer(_pause, () {
            if (!mounted) return;
            _pausing = false;
            _controller.forward(from: 0);
          });
        }
      });
  }

  @override
  void didUpdateWidget(covariant ScrollingText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.style != widget.style) {
      _pauseTimer?.cancel();
      _pausing = false;
      _controller.value = 0;
      _measure();
    }
  }

  TextScaler? _lastScaler;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler != _lastScaler) {
      _lastScaler = scaler;
      _measure();
    }
  }

  void _measure() {
    final scaler = _lastScaler ?? MediaQuery.textScalerOf(context);
    final tp = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _textWidth = tp.width;
    tp.dispose();
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        final maxWidth = cons.maxWidth;
        if (!maxWidth.isFinite || _textWidth <= maxWidth) {
          _controller.stop();
          return Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.text,
              maxLines: widget.maxLines,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: widget.style,
            ),
          );
        }
        final total = _textWidth + _gap;
        final seconds = total / _speed;
        if ((_controller.duration?.inMilliseconds ?? 0) !=
            (seconds * 1000).round()) {
          _controller.duration = Duration(
            milliseconds: (seconds * 1000).round(),
          );
        }
        if (!_pausing && !_controller.isAnimating) {
          _controller.forward(from: _controller.value >= 1 ? 0 : null);
        }
        final lineHeight = widget.style.fontSize != null
            ? (widget.style.fontSize! * 1.2).ceilToDouble()
            : 20.0;
        // 两个 Text 用同一实例：AnimatedBuilder 每帧只重建 Positioned 的
        // left 值，Text 子树因 widget identical 被 element 直接跳过
        final marqueeText = Text(
          widget.text,
          maxLines: 1,
          softWrap: false,
          style: widget.style,
        );
        return Semantics(
          label: widget.text,
          child: MouseRegion(
            cursor: SystemMouseCursors.basic,
            child: GestureDetector(
              onTapDown: (_) => _controller.stop(),
              onTapUp: (_) {
                if (!_pausing && !_controller.isAnimating) {
                  _controller.forward(from: _controller.value >= 1 ? 0 : null);
                }
              },
              child: ClipRect(
                child: SizedBox(
                  height: lineHeight,
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      final d = -_controller.value * total;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: d,
                            top: 0,
                            child: marqueeText,
                          ),
                          Positioned(
                            left: d + _textWidth + _gap,
                            top: 0,
                            child: marqueeText,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
