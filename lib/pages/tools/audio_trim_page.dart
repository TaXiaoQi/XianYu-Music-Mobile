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

class AudioTrimPage extends ConsumerStatefulWidget {
  const AudioTrimPage({super.key, this.embedded = false});

  /// 横屏设置面板嵌入模式（导航栏管理同款）：透明底、顶距自垫面板带高、
  /// 不画自身顶栏（标题由面板宿主统一带 head 位承载）
  final bool embedded;

  @override
  ConsumerState<AudioTrimPage> createState() => _AudioTrimPageState();
}

class _AudioTrimPageState extends ConsumerState<AudioTrimPage> {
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

  // ===== 试听 =====

  Future<void> _startPreview({bool fromStartPoint = true}) async {
    if (_filePath == null || _duration <= 0 || _isLoading) return;

    setState(() {
      _isLoading = true;
      _playStartOffset = fromStartPoint ? _start : 0;
    });

    try {
      await _player.setFilePath(_filePath!);
      _playerLoaded = true;
      await _player.seek(
        Duration(milliseconds: (_playStartOffset * 1000).round()),
      );
      await _player.play();
    } catch (_) {
      // ignore
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _togglePreview() async {
    if (_isPlaying) {
      await _player.pause();
    } else {
      if (_playerLoaded) {
        final curMs = _player.position.inMilliseconds;
        final startMs = (_playStartOffset * 1000).round();
        final maxMs = (_previewRange ? _end : _duration).round() * 1000;
        // 已播到选区末尾、或仍停在起点之前（上次 stop 归零/手动拖动过），都回到起点续播
        if (curMs >= maxMs - 100 || curMs < startMs - 50) {
          await _player.seek(Duration(milliseconds: startMs));
        }
        await _player.play();
      } else {
        await _startPreview(fromStartPoint: _previewRange);
      }
    }
  }

  Future<void> _stopPreview() async {
    await _player.stop();
    if (mounted) setState(() => _playProgress = 0);
  }

  Future<void> _seekPreview(double secs) async {
    await _player.seek(Duration(milliseconds: (secs * 1000).round()));
    if (mounted) setState(() => _playProgress = secs);
  }

  // ===== 文件选择 + 时长探测 =====

  Future<void> _pickFile() async {
    if (_trimming || _probing) return;
    // pickFiles（而非 12.x 新增的 pickFile）：鸿蒙态 vendored file_picker
    // (10.3.8+静态门面 shim) 无 pickFile 成员，全工程其余调用点均为 pickFiles
    final files = await FilePicker.pickFiles(type: FileType.audio);
    if (files.isEmpty || !mounted) return;
    final f = files.first;

    final tmpDir = await getTemporaryDirectory();
    String? fallbackDir;
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final m = RegExp(r'(/storage/emulated/\d+)').firstMatch(ext.path);
        if (m != null) fallbackDir = '${m.group(1)}/Music';
      }
    } catch (e) {
      AppLog.debug('audio', '获取外部存储目录失败，回退临时目录: $e');
    }
    fallbackDir ??= tmpDir.path;

    String? path = f.path;
    String originalDir;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      originalDir = Directory(path).parent.path;
    } else {
      final bytes = await f.readAsBytes();
      if (bytes.isEmpty) return;
      final safe = f.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final tmp = File('${tmpDir.path}/$safe');
      await tmp.writeAsBytes(bytes);
      path = tmp.path;
      originalDir = fallbackDir;
    }
    // 换文件后停掉旧源并强制下次试听重新加载新文件（否则已加载标志会把
    // 旧音源当成仍有效，续播的是上一首歌）
    _playerLoaded = false;
    await _player.stop();
    if (!mounted) return;
    setState(() {
      _filePath = path;
      _originalDir = originalDir;
      _fileName = f.name.isNotEmpty
          ? f.name
          : path!.split(RegExp(r'[\\/]')).last;
      _duration = 0;
      _start = 0;
      _end = 0;
      _outPath = null;
      _error = null;
      _probing = true;
    });
    final d = await _probeDuration(path);
    if (!mounted) return;
    setState(() {
      _duration = d;
      _end = d;
      _controllerStart.text = _fmtSecs(0);
      _controllerEnd.text = _fmtSecs(d);
      _probing = false;
    });
  }

  Future<double> _probeDuration(String path) async {
    try {
      final v = await ref
          .read(toolboxServiceProvider)
          .audioProbeDuration(path: path);
      if (v > 0) return v;
    } catch (e) {
      AppLog.debug('audio', '音频时长探测失败: $e');
    }
    return 0;
  }

  // ===== 起止点 =====

  void _onStartSlider(double v) {
    if (_duration <= 0) return;
    setState(() {
      _start = v.clamp(0.0, math.max(_end - 0.1, 0.0));
      _controllerStart.text = _fmtSecs(_start);
    });
  }

  void _onEndSlider(double v) {
    if (_duration <= 0) return;
    setState(() {
      _end = v.clamp(math.min(_start + 0.1, _duration), _duration);
      _controllerEnd.text = _fmtSecs(_end);
    });
  }

  void _onStartFieldSubmit() {
    final v = _parseSecs(_controllerStart.text);
    if (v == null) {
      _controllerStart.text = _fmtSecs(_start);
      return;
    }
    _onStartSlider(v);
  }

  void _onEndFieldSubmit() {
    final v = _parseSecs(_controllerEnd.text);
    if (v == null) {
      _controllerEnd.text = _fmtSecs(_end);
      return;
    }
    _onEndSlider(v);
  }

  // ===== 导出 =====

  Future<void> _trim() async {
    if (_trimming || _filePath == null || _duration <= 0) return;
    final outDir = await _pickOutDir();
    if (outDir == null || !mounted) return;

    setState(() {
      _trimming = true;
      _outPath = null;
      _error = null;
    });

    final base = _fileName.contains('.')
        ? _fileName.substring(0, _fileName.lastIndexOf('.'))
        : _fileName;
    final safeBase = base.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    try {
      final options = jsonEncode({
        'targetFormat': _recodeFmt,
        'sampleRate': null,
        'startSecs': _start,
        'endSecs': _end,
        'keepCover': _keepCover,
        'keepLyrics': _keepLyrics,
        'outStem': '${safeBase}_trim',
      });
      final raw = await ref
          .read(toolboxServiceProvider)
          .trimAudio(
            inputPath: _filePath!,
            outDir: outDir,
            optionsJson: options,
          );
      if (!mounted) return;
      final r = jsonDecode(raw) as Map<String, dynamic>;
      if (r['success'] == true) {
        setState(() => _outPath = r['outputPath'] as String?);
        if (mounted && _outPath != null) _showSuccessDialog(context, _outPath!);
      } else {
        setState(() {
          _error = (r['error'] as String?) ?? tr('未知错误');
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }

    if (mounted) setState(() => _trimming = false);
  }

  Future<String?> _pickOutDir() async {
    if (!mounted) return null;
    final defaultDir = _originalDir != null
        ? _originalDir!
        : (await getTemporaryDirectory()).path;
    if (!mounted) return null;

    String? choice;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('选择保存位置')),
        content: Text(tr('剪辑后的文件将保存在哪里？')),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('取消')),
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: TextButton(
              onPressed: () async {
                final d = await FilePicker.getDirectoryPath();
                if (d != null && ctx.mounted) {
                  choice = d;
                  Navigator.pop(ctx);
                }
              },
              child: Text(tr('自定义…')),
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () {
                choice = defaultDir;
                Navigator.pop(ctx);
              },
              child: Text(tr('原文件夹')),
            ),
          ),
        ],
      ),
    );
    return choice;
  }

  Future<void> _share() async {
    final p = _outPath;
    if (p == null || !File(p).existsSync()) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(p)],
        text: tr('已剪辑：{name}', {'name': _fileName}),
      ),
    );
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

  Widget _buildBanner(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.content_cut, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('选择一个音频文件，拖选起止点，导出剪辑片段。输出支持 MP3 / WAV / FLAC，可保留封面和内嵌歌词。'),
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFileCard(ColorScheme scheme) {
    if (_filePath == null) {
      return PressableScale(
        pressScale: 0.92,
        child: OutlinedButton.icon(
          onPressed: _trimming || _probing ? null : _pickFile,
          icon: const Icon(Icons.audiotrack, size: 18),
          label: Text(tr('选择音频文件')),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.music_note, size: 22, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _probing
                      ? tr('探测时长中…')
                      : _duration > 0
                      ? tr('总时长 {t}', {'t': _fmtSecs(_duration)})
                      : tr('探测失败'),
                  style: TextStyle(fontSize: 11.5, color: scheme.outline),
                ),
              ],
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: TextButton.icon(
              onPressed: _trimming || _probing ? null : _pickFile,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(tr('换一个')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRangeCard(ColorScheme scheme) {
    final totalSecs = _fmtSecs(_duration);
    final selectedSecs = _fmtSecs(_end - _start);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                tr('选取区间'),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                tr('总长 {t} / 选区 {s}', {'t': totalSecs, 's': selectedSecs}),
                style: TextStyle(fontSize: 11.5, color: scheme.outline),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _labeledSlider(
            scheme: scheme,
            label: tr('开始'),
            value: _start,
            max: _duration,
            controller: _controllerStart,
            onChanged: _onStartSlider,
            onFieldSubmit: _onStartFieldSubmit,
          ),
          const SizedBox(height: 10),
          _labeledSlider(
            scheme: scheme,
            label: tr('结束'),
            value: _end,
            max: _duration,
            controller: _controllerEnd,
            onChanged: _onEndSlider,
            onFieldSubmit: _onEndFieldSubmit,
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tr('0'),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
              Text(
                tr('{dur}s 选区', {'dur': selectedSecs}),
                style: TextStyle(fontSize: 11.5, color: scheme.primary),
              ),
              Text(
                tr('{d}', {'d': totalSecs}),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _labeledSlider({
    required ColorScheme scheme,
    required String label,
    required double value,
    required double max,
    required TextEditingController controller,
    required ValueChanged<double> onChanged,
    required VoidCallback onFieldSubmit,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 32,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(0.0, max),
            min: 0,
            max: max > 0 ? max : 1,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 72,
          height: 32,
          child: TextField(
            controller: controller,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.zero,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: scheme.outline),
              ),
            ),
            onSubmitted: (_) => onFieldSubmit(),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewCard(ColorScheme scheme) {
    final previewTotal = _previewRange ? (_end - _start) : _duration;
    final previewPos = _previewRange
        ? (_playProgress - _playStartOffset).clamp(0.0, previewTotal)
        : _playProgress;
    final running = _isPlaying || _isLoading;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.play_circle_outline, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                tr('试听'),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              PressableScale(
                pressScale: 0.92,
                child: SegmentedButton<bool>(
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(
                        tr('选区'),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text(
                        tr('全曲'),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                  selected: {_previewRange},
                  onSelectionChanged: running
                      ? null
                      : (sel) {
                          _stopPreview();
                          setState(() => _previewRange = sel.first);
                        },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              PressableScale(
                pressScale: 0.88,
                child: IconButton.filled(
                  onPressed: _togglePreview,
                  icon: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          _isPlaying ? Icons.pause : Icons.play_arrow,
                          size: 20,
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  children: [
                    Slider(
                      value: previewPos.clamp(0.0, previewTotal),
                      min: 0,
                      max: previewTotal > 0 ? previewTotal : 1,
                      onChanged: running ? _seekPreview : null,
                    ),
                    Row(
                      children: [
                        Text(
                          _fmtSecs(
                            _previewRange
                                ? _playStartOffset + previewPos
                                : previewPos,
                          ),
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.outline,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '/ ${_fmtSecs(_previewRange ? _end : _duration)}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.outline,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  onPressed: _stopPreview,
                  icon: Icon(Icons.stop, size: 18, color: scheme.outline),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOutputCard(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.settings_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                tr('输出选项'),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _recodeFormats.map((f) {
              final selected = _recodeFmt == f;
              return PressableScale(
                pressScale: 0.92,
                child: ChoiceChip(
                  label: Text(f.toUpperCase()),
                  selected: selected,
                  onSelected: (_) => setState(() => _recodeFmt = f),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 4),
          PressableScale(
            child: SwitchListTile.adaptive(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 2,
              ),
              secondary: Icon(
                Icons.image_outlined,
                size: 18,
                color: scheme.primary,
              ),
              title: Text(tr('保留内置封面'), style: const TextStyle(fontSize: 13)),
              value: _keepCover,
              onChanged: _trimming
                  ? null
                  : (v) => setState(() => _keepCover = v),
            ),
          ),
          PressableScale(
            child: SwitchListTile.adaptive(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 2,
              ),
              secondary: Icon(
                Icons.subtitles_outlined,
                size: 18,
                color: scheme.primary,
              ),
              title: Text(
                tr('保留内置歌词 / 元数据'),
                style: const TextStyle(fontSize: 13),
              ),
              value: _keepLyrics,
              onChanged: _trimming
                  ? null
                  : (v) => setState(() => _keepLyrics = v),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('失败：{e}', {'e': _error!}),
              style: TextStyle(fontSize: 12, color: scheme.error),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultCard(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle, size: 20, color: Colors.green.shade700),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('剪辑完成'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _outPath!.split(RegExp(r'[\\/]')).last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.outline),
                ),
              ],
            ),
          ),
          PressableScale(
            pressScale: 0.92,
            child: TextButton.icon(
              onPressed: _share,
              icon: const Icon(Icons.share_outlined, size: 17),
              label: Text(tr('分享')),
            ),
          ),
        ],
      ),
    );
  }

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
