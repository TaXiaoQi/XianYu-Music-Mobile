part of 'audio_trim_page.dart';

extension _AudioTrimPageStatePart2 on _AudioTrimPageState {
  Widget _buildRangeCard(ColorScheme scheme) {
    final totalSecs = _AudioTrimPageState._fmtSecs(_duration);
    final selectedSecs = _AudioTrimPageState._fmtSecs(_end - _start);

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
                          _setState(() => _previewRange = sel.first);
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
                          _AudioTrimPageState._fmtSecs(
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
                          '/ ${_AudioTrimPageState._fmtSecs(_previewRange ? _end : _duration)}',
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
            children: _AudioTrimPageState._recodeFormats.map((f) {
              final selected = _recodeFmt == f;
              return PressableScale(
                pressScale: 0.92,
                child: ChoiceChip(
                  label: Text(f.toUpperCase()),
                  selected: selected,
                  onSelected: (_) => _setState(() => _recodeFmt = f),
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
                  : (v) => _setState(() => _keepCover = v),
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
                  : (v) => _setState(() => _keepLyrics = v),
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
}
