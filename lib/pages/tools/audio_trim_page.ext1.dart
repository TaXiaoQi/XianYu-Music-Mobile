part of 'audio_trim_page.dart';

extension _AudioTrimPageStatePart1 on _AudioTrimPageState {
  // ===== 试听 =====

  Future<void> _startPreview({bool fromStartPoint = true}) async {
    if (_filePath == null || _duration <= 0 || _isLoading) return;

    _setState(() {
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
    if (mounted) _setState(() => _isLoading = false);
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
    if (mounted) _setState(() => _playProgress = 0);
  }

  Future<void> _seekPreview(double secs) async {
    await _player.seek(Duration(milliseconds: (secs * 1000).round()));
    if (mounted) _setState(() => _playProgress = secs);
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
    if (path != null && path.isNotEmpty && await File(path).exists()) {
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
    _setState(() {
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
    _setState(() {
      _duration = d;
      _end = d;
      _controllerStart.text = _AudioTrimPageState._fmtSecs(0);
      _controllerEnd.text = _AudioTrimPageState._fmtSecs(d);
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
    _setState(() {
      _start = v.clamp(0.0, math.max(_end - 0.1, 0.0));
      _controllerStart.text = _AudioTrimPageState._fmtSecs(_start);
    });
  }

  void _onEndSlider(double v) {
    if (_duration <= 0) return;
    _setState(() {
      _end = v.clamp(math.min(_start + 0.1, _duration), _duration);
      _controllerEnd.text = _AudioTrimPageState._fmtSecs(_end);
    });
  }

  void _onStartFieldSubmit() {
    final v = _AudioTrimPageState._parseSecs(_controllerStart.text);
    if (v == null) {
      _controllerStart.text = _AudioTrimPageState._fmtSecs(_start);
      return;
    }
    _onStartSlider(v);
  }

  void _onEndFieldSubmit() {
    final v = _AudioTrimPageState._parseSecs(_controllerEnd.text);
    if (v == null) {
      _controllerEnd.text = _AudioTrimPageState._fmtSecs(_end);
      return;
    }
    _onEndSlider(v);
  }

  // ===== 导出 =====

  Future<void> _trim() async {
    if (_trimming || _filePath == null || _duration <= 0) return;
    final outDir = await _pickOutDir();
    if (outDir == null || !mounted) return;

    _setState(() {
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
      final r = jsonMap(jsonDecode(raw)) ?? const <String, dynamic>{};
      if (r['success'] == true) {
        _setState(() => _outPath = jsonNullableString(r['outputPath']));
        if (mounted && _outPath != null) _showSuccessDialog(context, _outPath!);
      } else {
        _setState(() {
          _error = jsonNullableString(r['error']) ?? tr('未知错误');
        });
      }
    } catch (e) {
      if (!mounted) return;
      _setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }

    if (mounted) _setState(() => _trimming = false);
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
    if (p == null || !await File(p).exists()) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(p)],
        text: tr('已剪辑：{name}', {'name': _fileName}),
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
                      ? tr('总时长 {t}', {
                          't': _AudioTrimPageState._fmtSecs(_duration),
                        })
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
}
