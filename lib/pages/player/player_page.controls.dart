part of 'player_page.dart';

class _GlassControlCard extends ConsumerWidget {
  const _GlassControlCard({
    required this.notifier,
    required this.current,
    this.landscape = false,
    this.onMore,
  });
  final PlayerNotifier notifier;
  final QueueItem? current;
  final bool landscape;

  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    final playerLiquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.playerLiquidGlass),
            ) ??
            true) &&
        !lowPerf;
    final frosted = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.frostedGlass ?? false),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.drawerOrSheet);
    final error = ref.watch(playerProvider.select((s) => s.error));

    final content = Padding(
      padding: landscape
          ? const EdgeInsets.fromLTRB(8, 10, 8, 12)
          : const EdgeInsets.fromLTRB(20, 10, 20, 14),
      child: current == null
          ? Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text(tr('暂无播放'))),
            )
          : landscape
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  child: _ProgressBar(notifier: notifier, showTime: false),
                ),
                const SizedBox(height: 4),
                _LandscapeControlsRow(
                  notifier: notifier,
                  current: current,
                  onMore: onMore,
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TitleRow(current: current!),
                if (error != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.error_outline, size: 15, color: scheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                RepaintBoundary(child: _ProgressBar(notifier: notifier)),
                const SizedBox(height: 2),
                _Controls(notifier: notifier),
              ],
            ),
    );

    if (lowPerf || (!frosted && !playerLiquid)) {
      return Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
          ),
        ),
        child: content,
      );
    }

    if (playerLiquid) {
      final quality = liquidGlassQualitySetting(ref);
      return XianyuGlass(
        radius: 26,
        refract: xianyuRefractOf(quality),
        chroma: xianyuChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: 4,
          budget: budget,
          type: BlurSurfaceType.drawerOrSheet,
        ),
        backgroundColor: xianyuSurfaceTint(context, ref, quality),
        specular: xianyuSpecularOf(quality),
        edgeAmount: xianyuEdgeOf(quality),
        saturation: xianyuSaturationOf(quality),
        child: content,
      );
    }

    final glassColor = wallpaperGlassActive(ref)
        ? wallpaperGlassFill(context, ref)
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.6));

    final sigma = wallpaperGlassActive(ref)
        ? navSurfaceBlurSigma(ref)
        : surfaceBlurSigma(
            base: 15,
            budget: budget,
            type: BlurSurfaceType.drawerOrSheet,
          );
    // 静态帧：转场/动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: cheapBackdropBlur(sigma),
          child: Container(
            decoration: BoxDecoration(
              color: surfaceFillWithBudget(glassColor, budget),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _TitleRow extends ConsumerWidget {
  const _TitleRow({required this.current});
  final QueueItem current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final chain = _resolveAudioChain(ref, current);
    final isFav = ref.watch(favoritesProvider).contains(current.path);
    final currentQuality = ref.watch(
      playerProvider.select((s) => s.currentQuality),
    );
    final lyricsEnabled = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.floatingLyricsEnabled ?? false,
      ),
    );
    final mvRequested = ref.watch(mvProvider.select((s) => s.requested));
    final mvQuality = ref.watch(
      mvProvider.select((s) => s.source?.videoQuality),
    );
    final mvQualityShown =
        mvRequested && mvQuality != null && mvQuality.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      current.title.isEmpty ? tr('未知曲目') : current.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      current.artist.isEmpty ? tr('未知歌手') : current.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _showQualitySheet(context, ref),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        mvQualityShown
                            ? mvQuality
                            : _qualityLabel(currentQuality),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color:
                              (mvQualityShown ||
                                  (currentQuality != null &&
                                      isLosslessQuality(currentQuality)))
                              ? scheme.primary
                              : const Color(0xFFEC4141).withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                  ),
                ),
              if (chain.known) ...[
                const SizedBox(width: 6),
                _AudioFormatBadge(chain: chain, dense: true),
              ],
              const _SpatialAudioBadge(),
              const SizedBox(width: 4),
              PressableScale(
                pressScale: 0.88,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: mvRequested
                      ? null
                      : () =>
                            _toggleFloatingLyrics(context, ref, lyricsEnabled),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: _StateSwapIcon(
                      stateKey: lyricsEnabled,
                      child: Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: !mvRequested && lyricsEnabled
                              ? scheme.primary.withValues(alpha: 0.14)
                              : Colors.transparent,
                        ),
                        child: Text(
                          tr('词'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: mvRequested
                                ? Colors.white.withValues(alpha: 0.32)
                                : lyricsEnabled
                                ? scheme.primary
                                : Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: _StateSwapIcon(
                    stateKey: isFav,
                    child: themeSlotIcon(
                      ref,
                      'action.favorite',
                      fallback: isFav ? Icons.favorite : Icons.favorite_border,
                      size: 22,
                      color: isFav
                          ? const Color(0xFFEC4141)
                          : Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  tooltip: tr('收藏'),
                  onPressed: () =>
                      ref.read(favoritesProvider.notifier).toggle(current),
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: themeSlotIcon(
                    ref,
                    'action.share',
                    fallback: Icons.ios_share,
                    size: 22,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                  tooltip: tr('分享歌曲'),
                  onPressed: () => _shareCurrent(context, ref, current),
                ),
              ),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: themeSlotIcon(
                      ref,
                      'action.download',
                      fallback: Icons.download_outlined,
                      size: 22,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    tooltip: tr('下载歌曲'),
                    onPressed: () =>
                        _showDownloadQualitySheet(context, ref, current),
                  ),
                ),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: themeSlotIcon(
                      ref,
                      'player.comment',
                      fallback: Icons.mode_comment_outlined,
                      size: 22,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    tooltip: tr('评论'),
                    onPressed: () => showSheetDialog<void>(
                      context,
                      (_) => CommentSheet(songJson: current.onlineSongJson),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> _shareCurrent(
  BuildContext context,
  WidgetRef ref,
  QueueItem current,
) async {
  await showSongShareSheet(context, ref: ref, song: current);
}

void _showQualitySheet(BuildContext context, WidgetRef ref) {
  final mv = ref.read(mvProvider);
  if (mv.requested) {
    showSheetDialog<void>(context, (_) => const _MvQualitySheet());
    return;
  }
  final notifier = ref.read(playerProvider.notifier);
  showSheetDialog<void>(context, (_) => _QualitySheet(notifier: notifier));
}

void _showDownloadQualitySheet(
  BuildContext context,
  WidgetRef ref,
  QueueItem song,
) {
  final notifier = ref.read(playerProvider.notifier);
  final mv = ref.read(mvProvider);
  if (mv.requested && mv.ready && mv.source != null) {
    showSheetDialog<void>(context, (_) => _MvDownloadSheet(song: song));
    return;
  }
  showSheetDialog<void>(
    context,
    (_) => _DownloadQualitySheet(notifier: notifier, song: song),
  );
}

String _qualityLabel(String? q) {
  if (q == null || q.isEmpty) return 'HQ';
  switch (q) {
    case 'mgg':
      return 'MGG';
    case '128k':
      return '128K';
    case '192k':
      return '192K';
    case '320k':
      return '320K';
    case 'flac':
      return 'FLAC';
    case 'flac24bit':
      return 'FLAC24';
    case 'hires':
      return 'Hi-Res';
    case 'vinyl':
      return tr('黑胶');
    case 'dolby':
      return tr('杜比');
    case 'dts':
      return 'DTS';
    case 'atmos':
      return 'Atmos';
    case 'atmos_plus':
      return 'Atmos+';
    case 'atmos_pro':
      return tr('全景声916');
    case 'master':
      return 'Master';
    case 'spatial':
      return tr('空间音频');
    default:
      return q.toUpperCase();
  }
}

String _fmtKhz(int rate) {
  final k = rate % 1000 == 0
      ? '${rate ~/ 1000}'
      : (rate / 1000).toStringAsFixed(1);
  return '${k}kHz';
}

/// 当前播放链路的音频格式快照：源文件格式 + Rust 管线实际输出格式。
///
/// 源格式取自曲库扫描结果（`sample_rate`/`bit_depth`/`codec`），输出格式取自
/// AAudio 流的真实参数，所以能判断出「有没有被重采样」以及是否 bit-perfect。

class _AudioChain {
  const _AudioChain({
    required this.codecLabel,
    required this.sourceRate,
    required this.sourceBits,
    required this.outRate,
    required this.outChannels,
    required this.sourceChannels,
    required this.bitPerfect,
    required this.exclusive,
    required this.dspActive,
  });

  final String codecLabel;
  final int sourceRate;
  final int? sourceBits;
  final int outRate;
  final int outChannels;

  /// 管线内源文件声道数（0=未知/非管线播放）：>2 即多声道源。
  final int sourceChannels;
  final bool bitPerfect;
  final bool exclusive;
  final bool dspActive;

  bool get known =>
      codecLabel.isNotEmpty ||
      sourceRate > 0 ||
      sourceBits != null ||
      sourceChannels > 2;

  /// 是否走 Rust 管线（USB 独占或共享 DSP），否则是系统播放器。
  bool get rustEngine => exclusive || dspActive;

  /// 输出采样率与源不一致即发生重采样。
  bool get resampled =>
      rustEngine && outRate > 0 && sourceRate > 0 && outRate != sourceRate;

  /// 源格式短标签：`FLAC 24bit/96kHz`、`MP3 44.1kHz`、`在线 320K`
  String get sourceLabel {
    final parts = <String>[];
    if (codecLabel.isNotEmpty) parts.add(codecLabel);
    if (sourceRate > 0 && sourceBits != null) {
      parts.add('${sourceBits}bit/${_fmtKhz(sourceRate)}');
    } else if (sourceRate > 0) {
      parts.add(_fmtKhz(sourceRate));
    } else if (sourceBits != null) {
      parts.add('${sourceBits}bit');
    }
    return parts.join(' ');
  }

  /// 源声道标签：8ch→7.1、6ch→5.1，其余 >2 显示 Nch；非多声道为空。
  String get channelLabel {
    if (sourceChannels >= 8) return '7.1';
    if (sourceChannels >= 6) return '5.1';
    if (sourceChannels > 2) return '${sourceChannels}ch';
    return '';
  }

  /// 输出格式短标签：`96kHz 立体声`、`48kHz 5.1`（独占多声道直出）
  String get outLabel {
    if (outRate <= 0) return '';
    final ch = switch (outChannels) {
      1 => ' 单声道',
      2 => ' 立体声',
      8 => ' 7.1',
      6 => ' 5.1',
      _ => ' ${outChannels}ch',
    };
    return '${_fmtKhz(outRate)}$ch';
  }

  /// 状态短标签：`直出` / `重采样` / `独占输出` / `音效引擎` / `系统混音`
  String get statusLabel {
    if (!rustEngine) return tr('系统混音');
    if (bitPerfect) return tr('直出');
    if (resampled) return tr('重采样');
    return exclusive ? tr('独占输出') : tr('音效引擎');
  }

  /// 徽标上的单行摘要。
  String get badge {
    final parts = rustEngine
        ? [sourceLabel, channelLabel, statusLabel]
        : [sourceLabel, channelLabel];
    return parts.where((e) => e.isNotEmpty).join(' · ');
  }
}

/// 组装当前音频链路快照。只在曲目或输出参数变化时触发重建，
/// 不被 250ms 的进度轮询带着刷。
_AudioChain _resolveAudioChain(WidgetRef ref, QueueItem? item) {
  final sel = ref.watch(
    playerProvider.select(
      (s) => (
        s.usbExclusive,
        s.dspActive,
        s.outSampleRate,
        s.outChannels,
        s.outBitPerfect,
        s.sourceChannels,
        s.cloudSourceRate,
        s.cloudSourceBits,
        s.cloudSourceKbps,
      ),
    ),
  );
  var codec = '';
  var rate = 0;
  int? bits;
  if (item != null) {
    if (!item.isOnline) {
      final song = ref.watch(songByPathProvider.select((m) => m[item.path]));
      if (song != null) {
        codec = (song.codec ?? song.format).toUpperCase().trim();
        rate = song.sampleRate;
        bits = song.bitDepth;
      } else if (item.isCloud) {
        // 网盘曲目：path 是 cloud://<provider>/<account>/<urlEncodedJson>，
        // 取尾段扩展名会吐 URL 编码乱码，改从上下文里的原始文件名取；
        // 采样率/位深/码率来自起播后的直链头部探测（见 _probeCloudSourceFormat）。
        try {
          final file = (jsonDecode(item.cloudInfoJson!) as Map)['file'] as Map?;
          final name = (file?['name'] ?? '').toString();
          final dot = name.lastIndexOf('.');
          if (dot >= 0 && dot < name.length - 1) {
            codec = name.substring(dot + 1).toUpperCase();
          }
        } catch (e) {
          AppLog.debug('app', 'player_page.controls 忽略异常: $e');
        }
        rate = sel.$7;
        bits = sel.$8 > 0 ? sel.$8 : null;
        // 有损流（MP3 等）：位深无意义，把码率并入编码标签，如 MP3 320K
        if (rate == 0 && sel.$9 > 0 && codec.isNotEmpty) {
          codec = '$codec ${sel.$9}K';
        }
      } else {
        // 不在曲库里的本地/远程文件：退到扩展名，至少能显示容器类型
        final dot = item.path.lastIndexOf('.');
        if (dot > 0 && dot < item.path.length - 1) {
          codec = item.path.substring(dot + 1).toUpperCase();
        }
      }
    }
  }
  return _AudioChain(
    codecLabel: codec,
    sourceRate: rate,
    sourceBits: bits,
    outRate: sel.$3,
    outChannels: sel.$4,
    sourceChannels: sel.$6,
    bitPerfect: sel.$5,
    exclusive: sel.$1,
    dspActive: sel.$2,
  );
}

/// 紧凑的音频格式徽标：`FLAC 24bit/96kHz · 直出`。
/// 点击弹出音频详情面板（源/输出/引擎全参数，发烧友向）。

class _AudioFormatBadge extends ConsumerWidget {
  const _AudioFormatBadge({required this.chain, this.dense = false});

  final _AudioChain chain;
  final bool dense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!chain.known || chain.badge.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final color = chain.bitPerfect
        ? scheme.primary
        : chain.resampled
        ? Colors.white.withValues(alpha: 0.62)
        : Colors.white.withValues(alpha: 0.80);
    return GestureDetector(
      onTap: () => showSheetDialog<void>(
        context,
        (sheetContext) => _AudioDetailSheet(chain: chain),
      ),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: dense ? 7 : 9,
          vertical: dense ? 2 : 3,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Text(
          chain.badge,
          style: TextStyle(
            fontSize: dense ? 10 : 11,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// 输出设备 → (标签, 图标)。徽标与详情面板共用。

(String, IconData)? _outputDeviceInfo(AudioDeviceInfoX? active) {
  if (active == null) return null;
  final name = active.name.trim();
  return switch (active) {
    _ when active.isLeAudio => ('LE Audio', Icons.bluetooth_audio_rounded),
    _ when active.isBt => (tr('蓝牙'), Icons.bluetooth_audio_rounded),
    _ => switch (active.type) {
      11 || 22 || 12 => ('USB', Icons.usb_rounded),
      3 || 4 || 5 => (tr('有线'), Icons.headphones_outlined),
      9 || 10 => ('HDMI', Icons.settings_input_hdmi_rounded),
      2 || 21 => (tr('扬声器'), Icons.speaker_outlined),
      // 未知类型（多屏协同/虚拟输出等）：只显示设备名，避免误导
      _ => (name.isEmpty ? tr('输出') : name, Icons.speaker_outlined),
    },
  };
}

/// 音频详情面板：徽标点击弹出，展示当前曲目「源 → 引擎 → 输出」全链路
/// 参数（编码/采样率/位深/声道/重采样/直出/输出设备/蓝牙 codec/直通支持），
/// 发烧友向。

class _AudioDetailSheet extends ConsumerStatefulWidget {
  const _AudioDetailSheet({required this.chain});

  final _AudioChain chain;

  @override
  ConsumerState<_AudioDetailSheet> createState() => _AudioDetailSheetState();
}

class _AudioDetailSheetState extends ConsumerState<_AudioDetailSheet> {
  /// BLUETOOTH_CONNECT 运行时权限一次会话只申请一次（防反复弹系统权限框）。
  static bool _btPermissionAsked = false;

  /// 直通支持查询缓存：输出格式（encoding/rate/channels）变化才重新查询。
  String? _directKey;
  Future<bool?>? _directFuture;

  @override
  void initState() {
    super.initState();
    final devices = ref.read(audioDevicesProvider);
    final active = devices.active;
    final btActive = active != null && (active.isBt || active.isLeAudio);
    if (btActive && devices.codecName == null && !_btPermissionAsked) {
      _btPermissionAsked = true;
      Future.microtask(() {
        if (!mounted) return;
        ref.read(audioDevicesProvider.notifier).ensureBtPermission();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final player = ref.watch(
      playerProvider.select(
        (s) => (
          s.current,
          s.currentQuality,
          s.usbExclusive,
          s.dspActive,
          s.outSampleRate,
          s.outChannels,
          s.outBitPerfect,
          s.sourceChannels,
        ),
      ),
    );
    final item = player.$1;
    final quality = player.$2;
    final dev = ref.watch(
      audioDevicesProvider.select(
        (s) => (s.hasExternalOutput, s.active, s.codecName, s.codecSampleRate),
      ),
    );
    final spatial = ref.watch(spatialAudioProvider);
    final chain = widget.chain;

    final rowsTop = <List<String>>[
      if (quality != null) [tr('音质档位'), _qualityLabel(quality)],
      if (chain.codecLabel.isNotEmpty) [tr('编码格式'), chain.codecLabel],
      if (chain.sourceRate > 0) [tr('源采样率'), _fmtKhz(chain.sourceRate)],
      if (chain.sourceBits != null) [tr('源位深'), '${chain.sourceBits}bit'],
      if (chain.sourceChannels > 0 || chain.rustEngine)
        [
          tr('源声道'),
          if (chain.sourceChannels > 2)
            chain.channelLabel
          else if (chain.sourceChannels == 2)
            tr('立体声')
          else if (chain.sourceChannels == 1)
            tr('单声道')
          else
            tr('未知'),
        ],
      if (chain.rustEngine) ...[
        [tr('输出采样率'), chain.outRate > 0 ? _fmtKhz(chain.outRate) : tr('未知')],
        [
          tr('输出声道'),
          switch (chain.outChannels) {
            1 => tr('单声道'),
            2 => tr('立体声'),
            8 => '7.1',
            6 => '5.1',
            _ => chain.outChannels > 0 ? '${chain.outChannels}ch' : tr('未知'),
          },
        ],
        [tr('重采样'), chain.resampled ? tr('是') : tr('否')],
        [tr('Bit-perfect'), chain.bitPerfect ? tr('是') : tr('否')],
        [tr('播放引擎'), chain.exclusive ? 'AAudio ${tr('独占输出')}' : 'AAudio DSP'],
      ] else ...[
        [tr('播放引擎'), tr('系统播放器')],
      ],
      [tr('输出设备'), _outputDeviceInfo(dev.$2)?.$1 ?? tr('未知')],
      // 蓝牙 codec 行：仅当前输出为蓝牙类（A2DP/LE Audio）且已查到 codec 时
      // 展示（LE Audio 不经 A2DP 报告 codec，无权限/查询失败同样不展示），
      // 采样率已知时如「LDAC · 96kHz」
      if (_isBtOutput(dev.$2) && dev.$3 != null)
        [
          tr('蓝牙 codec'),
          dev.$4 != null && dev.$4! > 0
              ? '${dev.$3} · ${_fmtKhz(dev.$4!)}'
              : dev.$3!,
        ],
    ];
    final rowsBottom = <List<String>>[
      if (spatial.supported) [tr('空间音频'), spatial.active ? tr('是') : tr('否')],
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('音频详情'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          if (item != null) ...[
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
            if (item.artist.isNotEmpty)
              Text(
                item.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
          ],
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              children: [
                for (final row in rowsTop)
                  _AudioDetailRow(label: row[0], value: row[1]),
                // 直通支持行（引擎接管且输出格式已知时异步查询展示）
                ?_directSupportRow(chain),
                for (final row in rowsBottom)
                  _AudioDetailRow(label: row[0], value: row[1]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool _isBtOutput(AudioDeviceInfoX? d) => d != null && (d.isBt || d.isLeAudio);

  /// 「直通支持」行：引擎接管（独占或 DSP）且输出参数已知时才展示；
  /// 系统播放器输出无 direct 语义（混音），不查询。
  Widget? _directSupportRow(_AudioChain chain) {
    if (!chain.rustEngine || chain.outRate <= 0 || chain.outChannels <= 0) {
      return null;
    }
    final encoding = _directEncoding(chain);
    if (encoding == null) return null;
    final key = '$encoding/${chain.outRate}/${chain.outChannels}';
    if (_directKey != key) {
      _directKey = key;
      _directFuture = ref
          .read(audioDevicesProvider.notifier)
          .directSupport(
            encoding: encoding,
            sampleRate: chain.outRate,
            channels: chain.outChannels,
          );
    }
    return FutureBuilder<bool?>(
      future: _directFuture,
      builder: (context, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        return _AudioDetailRow(
          label: tr('直通支持'),
          value: snap.data == true ? tr('支持') : tr('不支持'),
        );
      },
    );
  }

  /// 输出编码 → direct 检测的 encoding 字符串：共享 DSP 管线 AAudio 首选
  /// Float32 打开（Rust 管线格式尝试序 [Float32, Int16]）→ 'float'；
  /// 独占按源位深选整型（16→pcm16、24→pcm24、32→pcm32，未知按 16bit）。
  String? _directEncoding(_AudioChain chain) {
    if (chain.dspActive && !chain.exclusive) return 'float';
    if (chain.exclusive) {
      final b = chain.sourceBits;
      if (b == null || b <= 16) return 'pcm16';
      if (b == 24) return 'pcm24';
      return 'pcm32';
    }
    return null;
  }
}

class _AudioDetailRow extends StatelessWidget {
  const _AudioDetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 空间音频徽标：系统空间音效已开启且切实作用于当前输出路由（耳机）
/// 时显示（荣耀耳机空间音频即经标准 Spatializer 接口开放，API 32+）。
/// 扬声器输出 available=false，或用户未在系统设置开启时不展示。
/// （播放页仅保留此徽标；输出设备信息只在「音频详情」弹层展示。）

class _SpatialAudioBadge extends ConsumerWidget {
  const _SpatialAudioBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spatial = ref.watch(spatialAudioProvider);
    if (!spatial.active) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.graphic_eq_rounded, size: 11, color: scheme.primary),
          const SizedBox(width: 3),
          Text(
            spatial.headTracker ? tr('空间音频 · 头追') : tr('空间音频'),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 音质弹层里的「当前音频」只读区块：源 / 输出 / 引擎。

class _AudioChainPanel extends StatelessWidget {
  const _AudioChainPanel({required this.chain});

  final _AudioChain chain;

  @override
  Widget build(BuildContext context) {
    if (!chain.known) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final engine = chain.exclusive
        ? (chain.bitPerfect ? tr('USB 独占 · bit-perfect 直出') : tr('USB 独占输出'))
        : chain.dspActive
        ? tr('Rust DSP 共享管线')
        : tr('系统播放器（未走音效引擎）');
    final rows = <(String, String)>[
      (tr('源格式'), chain.sourceLabel.isEmpty ? tr('未知') : chain.sourceLabel),
      if (chain.rustEngine)
        (
          tr('输出'),
          chain.outLabel.isEmpty
              ? tr('未知')
              : '${chain.outLabel} · ${chain.statusLabel}',
        ),
      (tr('引擎'), engine),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.graphic_eq, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                tr('当前音频'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _compactSize(int bytes) {
  final mb = bytes / 1024 / 1024;
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)}G';
  if (mb >= 1) return '${mb.toStringAsFixed(1)}M';
  final kb = bytes / 1024;
  if (kb >= 1) return '${kb.round()}K';
  return '${bytes}B';
}

String _qualitySizeSuffix(String q, Map<String, QualitySizeInfo> sizes) {
  final info = sizes[q];
  if (info == null) return '';
  return ' · ${_compactSize(info.bytes)}';
}

String _nearestAvailable(
  String preferred,
  List<String> available,
  String behavior,
) {
  if (available.isEmpty || available.contains(preferred)) return preferred;
  int rank(String q) {
    final i = kQualityLadder.indexOf(q);
    return i < 0 ? kQualityLadder.length : i;
  }

  final prefRank = rank(preferred);
  final sorted = [...available]..sort((a, b) => rank(a).compareTo(rank(b)));
  if (behavior == 'higher') {
    return sorted.firstWhere(
      (q) => rank(q) > prefRank,
      orElse: () => sorted.last,
    );
  }
  return sorted.reversed.firstWhere(
    (q) => rank(q) < prefRank,
    orElse: () => sorted.first,
  );
}

class _ProgressBar extends ConsumerWidget {
  const _ProgressBar({required this.notifier, this.showTime = true});
  final PlayerNotifier notifier;

  final bool showTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final mvCtrl = ref.watch(
      mvProvider.select(
        (s) => (s.audioTakenOver && s.ready) ? s.controller : null,
      ),
    );
    if (mvCtrl != null && mvCtrl.value.isInitialized) {
      return ListenableBuilder(
        listenable: mvCtrl,
        builder: (context, _) {
          final v = mvCtrl.value;
          return _bar(
            context,
            scheme,
            position: v.position.inMilliseconds / 1000.0,
            dur: v.duration.inMilliseconds / 1000.0,
            onCommit: (secs) =>
                ref.read(mvProvider.notifier).seekToMvSeconds(secs),
          );
        },
      );
    }
    final position = ref.watch(playerProvider.select((s) => s.position));
    final dur = ref.watch(playerProvider.select((s) => s.duration));
    return _bar(
      context,
      scheme,
      position: position,
      dur: dur,
      onCommit: (v) => _seekAudioWithMv(ref, notifier, v),
    );
  }

  Widget _bar(
    BuildContext context,
    ColorScheme scheme, {
    required double position,
    required double dur,
    required void Function(double secs) onCommit,
  }) {
    return _SeekArea(
      position: position,
      dur: dur,
      onCommit: onCommit,
      showTime: showTime,
    );
  }
}

/// 进度条 + 拖动时间气泡（桌面端同款：拖动时缩略图上方显示「当前/总时长」）
class _SeekArea extends StatefulWidget {
  const _SeekArea({
    required this.position,
    required this.dur,
    required this.onCommit,
    required this.showTime,
  });

  final double position;
  final double dur;
  final void Function(double secs) onCommit;
  final bool showTime;

  @override
  State<_SeekArea> createState() => _SeekAreaState();
}

class _SeekAreaState extends State<_SeekArea> {
  double? _draft;

  String _fmt(double s) {
    final m = s ~/ 60;
    final sec = (s % 60).floor();
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasDuration = widget.dur > 0;
    final v = hasDuration
        ? (_draft ?? widget.position).clamp(0.0, widget.dur)
        : 0.0;
    final ratio = hasDuration ? (v / widget.dur).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            // 与下方 SliderTheme 的 overlay/thumb 半径对应：轨道两端各缩进 14
            final thumbX = 14 + ratio * (w - 28);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: scheme.onSurface.withValues(
                      alpha: 0.12,
                    ),
                    thumbColor: scheme.primary,
                    overlayColor: scheme.primary.withValues(alpha: 0.16),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: CommittedSlider(
                    value: v,
                    min: 0,
                    max: hasDuration ? widget.dur : 1.0,
                    enabled: hasDuration,
                    onChangeLive: hasDuration
                        ? (x) => setState(() => _draft = x)
                        : null,
                    onCommit: hasDuration
                        ? (x) {
                            setState(() => _draft = null);
                            widget.onCommit(x);
                          }
                        : null,
                  ),
                ),
                if (_draft != null && hasDuration)
                  Positioned(
                    left: (thumbX - 45).clamp(0.0, math.max(0.0, w - 90)),
                    bottom: 34,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${_fmt(v)}/${_fmt(widget.dur)}',
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.0,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (widget.showTime)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _fmt(v),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  hasDuration ? _fmt(widget.dur) : '--:--',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.notifier});
  final PlayerNotifier notifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playMode = ref.watch(playerProvider.select((s) => s.playMode));
    final resolving = ref.watch(playerProvider.select((s) => s.resolving));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotWidget(
                    ref,
                    'player.mode',
                    size: 28,
                    fallback: _PlayModeIcon(
                      mode: playMode,
                      color: scheme.onSurfaceVariant,
                      size: 28,
                    ),
                  ),
                  onPressed: notifier.cyclePlayMode,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_previous),
                  onPressed: notifier.previous,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.4),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: resolving
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : PressableScale(
                        pressScale: 0.92,
                        child: IconButton(
                          icon: PlayPauseMorphIcon(
                            playing: isPlaying,
                            size: 34,
                            color: Colors.white,
                          ),
                          iconSize: 34,
                          onPressed: notifier.toggle,
                        ),
                      ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_next),
                  onPressed: notifier.next,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotIcon(
                    ref,
                    'player.queue',
                    fallback: Icons.queue_music,
                    size: 28,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => _showQueueSheet(context, ref),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showQueueSheet(BuildContext context, WidgetRef ref) {
    showSheetDialog<void>(
      context,
      (_) => _QueueSheet(player: ref.read(playerProvider)),
    );
  }
}

String _qualityAbbr(String? q) {
  switch (q) {
    case null:
    case '':
      return 'HQ';
    case 'mgg':
      return 'LQ';
    case '128k':
      return '128';
    case '192k':
      return '192';
    case '320k':
      return 'HQ';
    case 'flac':
      return 'SQ';
    case 'flac24bit':
      return 'HR';
    case 'hires':
      return 'HRA';
    case 'vinyl':
      return 'VL';
    case 'dolby':
      return 'DA';
    case 'dts':
      return 'DT';
    case 'atmos':
      return 'AT';
    case 'atmos_plus':
      return 'AT+';
    case 'atmos_pro':
      return 'AT9';
    case 'master':
      return 'MS';
    default:
      return q.toUpperCase();
  }
}

/// 状态切换图标的统一形变动效，与播放顺序图标同款：
/// 旧态反向旋转收缩淡出，新态四分之一圈回弹摆入。
/// [stateKey] 变化即触发切换动画，[child] 为当前态图标。
class _StateSwapIcon extends StatelessWidget {
  const _StateSwapIcon({required this.stateKey, required this.child});

  final Object stateKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}

class _PlayModeIcon extends StatelessWidget {
  const _PlayModeIcon({
    required this.mode,
    required this.color,
    this.size = 24,
  });

  final int mode;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    // 模式切换：旧图标反向旋转收缩淡出，新图标四分之一圈旋转回弹淡入
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(mode),
        child: CustomPaint(
          size: Size.square(size),
          painter: _PlayModePainter(mode: mode, color: color),
        ),
      ),
    );
  }
}

class _PlayModePainter extends CustomPainter {
  _PlayModePainter({required this.mode, required this.color});

  final int mode;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final s = size.width / 24;
    final path = Path();
    if (mode == 0 || mode == 1) {
      path
        ..moveTo(4 * s, 4 * s)
        ..lineTo(4 * s, 9 * s)
        ..lineTo(4.582 * s, 9 * s)
        ..moveTo(19.938 * s, 11 * s)
        ..arcToPoint(
          Offset(4.582 * s, 9 * s),
          radius: Radius.circular(8.001 * s),
          largeArc: false,
          clockwise: false,
        )
        ..moveTo(4.582 * s, 9 * s)
        ..lineTo(9 * s, 9 * s)
        ..moveTo(20 * s, 20 * s)
        ..lineTo(20 * s, 15 * s)
        ..lineTo(19.419 * s, 15 * s)
        ..arcToPoint(
          Offset(4.062 * s, 13 * s),
          radius: Radius.circular(8.003 * s),
          largeArc: false,
          clockwise: true,
        )
        ..moveTo(19.419 * s, 15 * s)
        ..lineTo(15 * s, 15 * s);
    } else {
      path
        ..moveTo(16 * s, 3 * s)
        ..lineTo(21 * s, 3 * s)
        ..lineTo(21 * s, 8 * s)
        ..moveTo(4 * s, 20 * s)
        ..lineTo(21 * s, 3 * s)
        ..moveTo(21 * s, 16 * s)
        ..lineTo(21 * s, 21 * s)
        ..lineTo(16 * s, 21 * s)
        ..moveTo(15 * s, 15 * s)
        ..lineTo(21 * s, 21 * s)
        ..moveTo(4 * s, 4 * s)
        ..lineTo(9 * s, 9 * s);
    }
    canvas.drawPath(path, paint);

    if (mode == 1) {
      final tp = TextPainter(
        text: TextSpan(
          text: '1',
          style: TextStyle(
            fontSize: 10 * s,
            fontWeight: FontWeight.bold,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2),
      );
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _PlayModePainter oldDelegate) =>
      oldDelegate.mode != mode || oldDelegate.color != color;
}

Future<void> _toggleFloatingLyrics(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  final n = ref.read(settingsProvider.notifier);
  if (enabled) {
    await n.setFloatingLyricsEnabled(false);
    return;
  }
  final granted = await FloatingLyricsController.isPermissionGranted();
  if (!granted) {
    if (!context.mounted) return;
    final go = await showPredictiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('桌面歌词需要悬浮窗权限')),
        content: Text(tr('开启后歌词窗可显示在其他应用上层。需要前往系统设置授予「显示在其他应用上层」权限。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('去授权')),
          ),
        ],
      ),
    );
    if (go == true) {
      // 不立即切换开关：跳系统设置，回前台后由控制器复检权限，
      // 授权成功才开启；被拦截则保持关闭
      await ref
          .read(floatingLyricsControllerProvider)
          .requestEnableViaSettings();
    }
    return;
  }
  await n.setFloatingLyricsEnabled(true);
}

String _cleanLyricText(String raw) {
  if (raw.isEmpty) return '';

  String text = raw;

  text = text.replaceAll(
    RegExp(
      r'\[(ar|ti|al|by|offset|kuwo|kugou|hash|sign|qq|total|language|types):[^\]]*\]',
      caseSensitive: false,
    ),
    '',
  );

  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');

  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');

  text = text.replaceAll(RegExp(r'<[^>]*>'), '');

  return text.trim();
}

String _cleanLyricWordText(String raw) {
  if (raw.isEmpty) return '';

  String text = raw.replaceAll('\u200b', '').replaceAll('\u2063', '');

  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');

  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');

  text = text.replaceAll(RegExp(r'<[^>]*>'), '');

  return text;
}

List<_LyricLineItem> _parseLyricsJson(String jsonStr) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonStr);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final map = decoded.map((key, value) => MapEntry(key.toString(), value));
  final rawLinesValue =
      map['displayLines'] ?? map['display_lines'] ?? map['lines'];
  final List<dynamic> rawLines = rawLinesValue is List
      ? rawLinesValue
      : const <dynamic>[];
  final lines = <_LyricLineItem>[];
  for (final rawItem in rawLines) {
    if (rawItem is! Map) continue;
    final item = rawItem.map((key, value) => MapEntry(key.toString(), value));
    {
      double timeSec = 0.0;
      if (item['time'] is num) {
        timeSec = (item['time'] as num).toDouble();
      } else if (item['timeMs'] is num) {
        timeSec = (item['timeMs'] as num).toDouble() / 1000.0;
      } else if (item['startTime'] is num) {
        timeSec = (item['startTime'] as num).toDouble();
      } else if (item['startTimeMs'] is num) {
        timeSec = (item['startTimeMs'] as num).toDouble() / 1000.0;
      }

      double endTimeSec = 0.0;
      final rawEndTime = item['endTime'] ?? item['end_time'];
      if (rawEndTime is num) {
        endTimeSec = rawEndTime.toDouble();
      } else if (item['endTimeMs'] is num) {
        endTimeSec = (item['endTimeMs'] as num).toDouble() / 1000.0;
      }

      final rawText = item['text'] is String ? item['text'] as String : '';
      final text = _cleanLyricText(rawText);

      final rawTrans = item['translation'] is String
          ? item['translation'] as String
          : null;
      final translation = rawTrans != null ? _cleanLyricText(rawTrans) : null;

      final rawRomaji = item['romaji'] is String
          ? (item['romaji'] as String).trim()
          : null;
      final romaji = (rawRomaji != null && rawRomaji.isNotEmpty)
          ? rawRomaji
          : null;

      final words = <_LyricWordItem>[];
      final rawWordsValue = item['words'];
      final List<dynamic> rawWords = rawWordsValue is List
          ? rawWordsValue
          : const <dynamic>[];
      if (rawWords.isNotEmpty) {
        for (final rawWord in rawWords) {
          if (rawWord is! Map) continue;
          final word = rawWord.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          final wText = _cleanLyricWordText(
            word['text'] is String ? word['text'] as String : '',
          );
          final wStart = word['start'] is num
              ? (word['start'] as num).toDouble()
              : 0.0;
          final wEnd = word['end'] is num
              ? (word['end'] as num).toDouble()
              : 0.0;
          if (wText.isNotEmpty) {
            words.add(_LyricWordItem(text: wText, start: wStart, end: wEnd));
          }
        }
      }

      if (text.isNotEmpty) {
        lines.add(
          _LyricLineItem(
            timeMs: (timeSec * 1000).toInt(),
            endTimeMs: (endTimeSec * 1000).round(),
            text: text,
            translation: (translation != null && translation.isNotEmpty)
                ? translation
                : null,
            romaji: romaji,
            words: words,
          ),
        );
      }
    }
  }
  return lines;
}

List<_LyricLineItem> _normalizeBoundaries(List<_LyricLineItem> lines) {
  // Core 优先（music/lyrics/lyric_boundary 单点移植，7202283）：桥异常回退
  // 下方 Dart 原实现。
  try {
    final out = jsonDecode(
      normalizeLyricBoundaries(
        linesJson: jsonEncode([
          for (final line in lines)
            {
              'time_ms': line.timeMs,
              'end_ms': line.endTimeMs,
              'text': line.text,
              if (line.translation != null) 'translation': line.translation,
              if (line.romaji != null) 'romaji': line.romaji,
              'words': [
                for (final w in line.words)
                  {'text': w.text, 'start': w.start, 'end': w.end},
              ],
            },
        ]),
      )!,
    );
    if (out is List) {
      return [
        for (final m in out)
          _LyricLineItem(
            timeMs: ((m['time_ms'] as num?) ?? 0).toInt(),
            endTimeMs: ((m['end_ms'] as num?) ?? 0).toInt(),
            text: (m['text'] as String?) ?? '',
            translation: m['translation'] as String?,
            romaji: m['romaji'] as String?,
            words: [
              for (final w in (m['words'] as List? ?? const []))
                _LyricWordItem(
                  text: (w['text'] as String?) ?? '',
                  start: ((w['start'] as num?) ?? 0).toDouble(),
                  end: ((w['end'] as num?) ?? 0).toDouble(),
                ),
            ],
          ),
      ];
    }
  } catch (_) {
    // Core 桥异常：走 Dart 原实现
  }
  final result = <_LyricLineItem>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final startMs = line.timeMs.toDouble();
    final nextStartMs = i + 1 < lines.length
        ? lines[i + 1].timeMs.toDouble()
        : double.infinity;

    var endMs = line.endTimeMs.toDouble();
    if (endMs <= startMs) {
      if (nextStartMs.isFinite) {
        final gap = nextStartMs - startMs;
        final leadIn = math.min(300.0, gap * 0.25);
        endMs = nextStartMs - leadIn;
      } else {
        endMs = startMs + 5000;
      }
    }
    endMs = math.max(endMs, startMs + 40);

    final words = <_LyricWordItem>[];
    for (var j = 0; j < line.words.length; j++) {
      final w = line.words[j];
      final wStartMs = w.start * 1000.0;
      var wEndMs = w.end * 1000.0;
      if (j + 1 < line.words.length) {
        wEndMs = math.min(wEndMs, line.words[j + 1].start * 1000.0);
      }
      wEndMs = math.min(wEndMs, endMs);
      wEndMs = math.max(wEndMs, wStartMs + 20);

      final chars = w.text.runes.toList();
      if (chars.length > 1) {
        final durMs = (wEndMs - wStartMs) / chars.length;
        for (var c = 0; c < chars.length; c++) {
          words.add(
            _LyricWordItem(
              text: String.fromCharCode(chars[c]),
              start: (wStartMs + durMs * c) / 1000.0,
              end: (wStartMs + durMs * (c + 1)) / 1000.0,
            ),
          );
        }
      } else {
        words.add(
          _LyricWordItem(
            text: w.text,
            start: wStartMs / 1000.0,
            end: wEndMs / 1000.0,
          ),
        );
      }
    }

    result.add(
      _LyricLineItem(
        timeMs: line.timeMs,
        endTimeMs: endMs.round(),
        text: line.text,
        translation: line.translation,
        romaji: line.romaji,
        words: words,
      ),
    );
  }
  return result;
}

class _DislikeStrokePainter extends CustomPainter {
  final Color color;
  const _DislikeStrokePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.14, size.height * 0.14),
      Offset(size.width * 0.86, size.height * 0.86),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DislikeStrokePainter old) => old.color != color;
}
