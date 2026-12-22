import '../../src/core/json_safe.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/application_logger.dart';
import '../../src/library/library_provider.dart';
import '../../src/player/online_quality_probe.dart';
import '../../src/player/player_provider.dart';
import '../../src/player/spatial_audio.dart';
import '../../src/player/audio_device_service.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'dart:async';
import 'player_page.controls.dart';

/// 当前播放链路的音频格式快照：源文件格式 + Rust 管线实际输出格式。
///
/// 源格式取自曲库扫描结果（`sample_rate`/`bit_depth`/`codec`），输出格式取自
/// AAudio 流的真实参数，所以能判断出「有没有被重采样」以及是否 bit-perfect。

class AudioChain {
  const AudioChain({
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
      parts.add('${sourceBits}bit/${fmtKhz(sourceRate)}');
    } else if (sourceRate > 0) {
      parts.add(fmtKhz(sourceRate));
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
    return '${fmtKhz(outRate)}$ch';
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
AudioChain resolveAudioChain(WidgetRef ref, QueueItem? item) {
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
          final file = jsonMap(
            (jsonMap(jsonDecode(item.cloudInfoJson!)) ??
                const <String, dynamic>{})['file'],
          );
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
  return AudioChain(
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

class AudioFormatBadge extends ConsumerWidget {
  const AudioFormatBadge({super.key, required this.chain, this.dense = false});

  final AudioChain chain;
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

  final AudioChain chain;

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
      if (quality != null) [tr('音质档位'), qualityLabel(quality)],
      if (chain.codecLabel.isNotEmpty) [tr('编码格式'), chain.codecLabel],
      if (chain.sourceRate > 0) [tr('源采样率'), fmtKhz(chain.sourceRate)],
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
        [tr('输出采样率'), chain.outRate > 0 ? fmtKhz(chain.outRate) : tr('未知')],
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
              ? '${dev.$3} · ${fmtKhz(dev.$4!)}'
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
  Widget? _directSupportRow(AudioChain chain) {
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
  String? _directEncoding(AudioChain chain) {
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

class SpatialAudioBadge extends ConsumerWidget {
  const SpatialAudioBadge({super.key});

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

class AudioChainPanel extends StatelessWidget {
  const AudioChainPanel({super.key, required this.chain});

  final AudioChain chain;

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

String compactSize(int bytes) {
  final mb = bytes / 1024 / 1024;
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)}G';
  if (mb >= 1) return '${mb.toStringAsFixed(1)}M';
  final kb = bytes / 1024;
  if (kb >= 1) return '${kb.round()}K';
  return '${bytes}B';
}

String qualitySizeSuffix(String q, Map<String, QualitySizeInfo> sizes) {
  final info = sizes[q];
  if (info == null) return '';
  return ' · ${compactSize(info.bytes)}';
}

String nearestAvailable(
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
