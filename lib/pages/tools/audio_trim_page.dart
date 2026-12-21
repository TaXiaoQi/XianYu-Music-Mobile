import '../../src/core/json_safe.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/i18n/i18n.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/tools/toolbox_service.dart';
part 'audio_trim_page.ext1.dart';
part 'audio_trim_page.ext2.dart';

class AudioTrimPage extends ConsumerStatefulWidget {
  const AudioTrimPage({super.key, this.embedded = false});

  /// 横屏设置面板嵌入模式（导航栏管理同款）：透明底、顶距自垫面板带高、
  /// 不画自身顶栏（标题由面板宿主统一带 head 位承载）
  final bool embedded;

  @override
  ConsumerState<AudioTrimPage> createState() => _AudioTrimPageState();
}

class _AudioTrimPageState extends ConsumerState<AudioTrimPage> {
  void _setState(VoidCallback fn) => setState(fn);

  String? _filePath;

  String? _originalDir;

  String _fileName = '';

  double _duration = 0;

  bool _probing = false;

  bool _trimming = false;

  double _start = 0;

  double _end = 0;

  final AudioPlayer _player = AudioPlayer();

  StreamSubscription<Duration>? _posSub;

  StreamSubscription<bool>? _playingSub;

  // 播放器是否已加载音源：不读 _player.sequence 判空——鸿蒙 fork (0.10.5) 里
  // sequence 不可空，判空恒真；换文件后需置 false 强制重新加载新源
  bool _playerLoaded = false;

  bool _isPlaying = false;

  bool _isLoading = false;

  double _playProgress = 0;

  double _playStartOffset = 0;

  bool _previewRange = true;

  String _recodeFmt = 'mp3';

  bool _keepCover = true;

  bool _keepLyrics = true;

  String? _outPath;

  String? _error;

  final _controllerStart = TextEditingController();

  final _controllerEnd = TextEditingController();

  static const _recodeFormats = ['mp3', 'wav', 'flac'];

  @override
  void initState() {
    super.initState();
    // 进度/播放态监听只注册一次：原先每次 _startPreview 都重复 listen 且从不
    // 注销，监听器随试听次数累积，回调和 setState 成倍触发
    _posSub = _player.positionStream.listen((pos) {
      final cur = pos.inMilliseconds / 1000.0;
      final max = _previewRange ? _end : _duration;
      if (cur >= max) {
        _player.stop();
        return;
      }
      if (mounted) setState(() => _playProgress = cur);
    });
    _playingSub = _player.playingStream.listen((playing) {
      if (mounted) setState(() => _isPlaying = playing);
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _playingSub?.cancel();
    _player.stop();
    _player.dispose();
    _controllerStart.dispose();
    _controllerEnd.dispose();
    super.dispose();
  }

  // ===== 格式化 =====

  static String _fmtSecs(double s) {
    if (s < 0) s = 0;
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final sec = (s % 60).toStringAsFixed(1).padLeft(4, '0');
    return '$m:$sec';
  }

  static double? _parseSecs(String s) {
    final parts = s.trim().split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final sec = double.tryParse(parts[1]);
      if (m != null && sec != null) return m * 60 + sec;
    }
    return double.tryParse(s.trim());
  }

  // ===== UI =====

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: widget.embedded
          ? Colors.transparent
          : appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: widget.embedded
                  ? landscapePanelBand(context, ref) + 8
                  : GlassTopBar.height(context),
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              children: [
                _buildBanner(scheme),
                const SizedBox(height: 16),
                _buildFileCard(scheme),
                if (_filePath != null) ...[
                  const SizedBox(height: 12),
                  _buildRangeCard(scheme),
                  const SizedBox(height: 12),
                  _buildPreviewCard(scheme),
                  const SizedBox(height: 12),
                  _buildOutputCard(scheme),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  _buildErrorCard(scheme),
                ],
                if (_outPath != null) ...[
                  const SizedBox(height: 12),
                  _buildResultCard(scheme),
                ],
              ],
            ),
          ),
          if (_filePath != null && _duration > 0)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: SafeArea(
                child: PressableScale(
                  pressScale: 0.92,
                  child: FilledButton.icon(
                    onPressed: _trimming ? null : _trim,
                    icon: _trimming
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.content_cut, size: 18),
                    label: Text(
                      _trimming
                          ? tr('剪辑中…')
                          : tr('导出剪辑 → {dur}s', {
                              'dur': (_end - _start).toStringAsFixed(1),
                            }),
                    ),
                  ),
                ),
              ),
            ),
          // 面板嵌入模式不画自身顶栏（标题由宿主统一带承载）
          if (!widget.embedded)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(tr('音频剪辑')),
              ),
            ),
        ],
      ),
    );
  }
}

extension _AudioTrimPageStatePart3 on _AudioTrimPageState {
  Future<void> _showSuccessDialog(BuildContext ctx, String outPath) async {
    await showDialog<void>(
      context: ctx,
      builder: (dctx) {
        return AlertDialog(
          icon: Icon(
            Icons.check_circle,
            color: Colors.green.shade700,
            size: 32,
          ),
          title: Text(tr('导出成功')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('文件已保存到：'),
                style: TextStyle(color: Theme.of(dctx).colorScheme.outline),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(dctx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  outPath,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          actions: [
            PressableScale(
              pressScale: 0.92,
              child: TextButton(
                onPressed: () async {
                  Navigator.pop(dctx);
                  await _share();
                },
                child: Text(tr('分享')),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: () => Navigator.pop(dctx),
                child: Text(tr('完成')),
              ),
            ),
          ],
        );
      },
    );
  }
}
