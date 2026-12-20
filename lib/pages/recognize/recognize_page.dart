import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/favorites/favorites_provider.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/haptics.dart';
import '../../src/core/app_colors.dart';
import '../../src/theme/theme_icon.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/core/db_path.dart';
import '../../src/library/library_provider.dart';
import '../../src/online/online_search_provider.dart';
import '../../src/plugin/plugin_backup_import.dart';
import '../../src/plugin/plugin_dispatch.dart';
import '../../src/plugin/plugin_engine.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/recognize/recognize_service.dart';
import '../../src/navigation/shell.dart';
import '../../src/rust/api.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/online_cover.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';

class RecognizePage extends ConsumerStatefulWidget {
  const RecognizePage({super.key});

  @override
  ConsumerState<RecognizePage> createState() => _RecognizePageState();
}

enum _Phase { idle, recording, recognizing, done }

class _RecognizePageState extends ConsumerState<RecognizePage>
    with HidesShellChrome, SingleTickerProviderStateMixin {
  final RecognizeService _service = RecognizeService();
  _Phase _phase = _Phase.idle;
  double _progress = 0;
  List<RecognizeMatch> _matches = const [];
  String? _error;

  AnimationController? _pulseC;
  AnimationController get _pulse => _pulseC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  // CurvedAnimation 只建一次：_MicView 在 active 切换时可能反复重建，
  // 每次 build 都新建会向 pulse 控制器累积监听器
  CurvedAnimation? _pulseCurved;
  CurvedAnimation get _pulseAnim =>
      _pulseCurved ??= CurvedAnimation(parent: _pulse, curve: Curves.easeInOut);

  @override
  void dispose() {
    _pulseCurved?.dispose();
    _pulseC?.dispose();
    _service.dispose();
    super.dispose();
  }

  bool get _active =>
      _phase == _Phase.recording || _phase == _Phase.recognizing;

  Future<void> _start() async {
    if (_active) return;
    setState(() {
      _phase = _Phase.recording;
      _progress = 0;
      _error = null;
      _matches = const [];
    });
    try {
      final matches = await _service.recordAndRecognize(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onRecorded: () {
          if (mounted) setState(() => _phase = _Phase.recognizing);
        },
      );
      if (!mounted) return;
      if (matches.isNotEmpty) {
        triggerHaptic(HapticStrength.normal);
      }
      setState(() {
        _matches = matches;
        _phase = _Phase.done;
        if (matches.isEmpty && _error == null) {
          _error = tr('没有识别到匹配的歌曲，请靠近音源重试');
        }
      });
    } on RecognizeException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        if (e.message == tr('识别已取消')) {
          _error = null;
        } else {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        _error = tr('识别失败：{e}', {'e': e});
      });
    }
  }

  Future<void> _cancel() async {
    await _service.cancel();
  }

  QueueItem _toQueueItem(RecognizeMatch m) {
    final musicInfo = <String, dynamic>{
      'name': m.name,
      'singer': m.singer,
      'albumName': m.albumName,
      'songmid': m.songmid,
      'source': 'kg',
      'interval': m.interval,
      'img': m.img,
      'hash': m.hash,
      'types': [
        for (final e in m.types.entries)
          {'type': e.key, 'size': '', 'hash': (e.value as Map)['hash']},
      ],
      '_types': m.types,
    };
    return QueueItem(
      path: 'lx://kg/${m.songmid}',
      title: m.name,
      artist: m.singer,
      album: m.albumName,
      durationMs: 0,
      onlineSongJson: jsonEncode(musicInfo),
      onlineQuality: _bestQuality(m),
      coverUrl: m.img,
      source: 'kg',
    );
  }

  String _bestQuality(RecognizeMatch m) {
    for (final q in ['flac', '320k', '128k']) {
      if (m.types.containsKey(q)) return q;
    }
    return '320k';
  }

  Future<void> _play(RecognizeMatch m) async {
    final notifier = ref.read(playerProvider.notifier);
    final local = await _findLocalMatch(m);
    if (local != null) {
      await ref.read(libraryProvider.notifier).playList([local], 0);
      if (mounted) {
        showXianYuToast(
          context,
          tr('已匹配本地歌曲'),
          duration: const Duration(seconds: 1),
        );
      }
      return;
    }
    if (mounted) {
      showXianYuToast(
        context,
        tr('正在搜索可播放音源…'),
        duration: const Duration(seconds: 2),
      );
    }
    final online = await _findOnlineMatch(m);
    QueueItem? toPlay = online;
    toPlay ??= await _buildKgFallbackItem(m);
    if (toPlay == null) {
      if (mounted) {
        showXianYuToast(
          context,
          tr('无法播放：请安装支持该音源（酷狗等）的插件'),
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }
    try {
      await notifier.playQueue([toPlay]);
    } catch (e) {
      if (mounted) {
        showXianYuToast(
          context,
          tr('播放失败：{e}', {'e': e.toString()}),
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }
    if (mounted) {
      showXianYuToast(
        context,
        tr('正在解析播放链接…'),
        duration: const Duration(seconds: 1),
      );
    }
  }

  static String _normTitle(String s) {
    // Core 优先（music/match_norm::loose_norm，7202283）；桥异常回退 Dart 原实现
    try {
      return looseNorm(text: s);
    } catch (e) {
      AppLog.debug('app', 'recognize_page 忽略异常: $e');
    }
    return s.toLowerCase().replaceAll(
      RegExp(r'[\s\-_（）()【】\[\].、，,·/\\+&]'),
      '',
    );
  }

  static bool _titleMatches(String a, String b) {
    // Core 优先（music/match_norm::loose_contains：归一后为空 → false、双方 ≥3 字互含）
    try {
      return looseContains(a: a, b: b);
    } catch (e) {
      AppLog.debug('app', 'recognize_page 忽略异常: $e');
    }
    final na = _normTitle(a);
    final nb = _normTitle(b);
    if (na.isEmpty || nb.isEmpty) return false;
    if (na == nb) return true;
    if (na.length >= 3 && nb.length >= 3) {
      return na.contains(nb) || nb.contains(na);
    }
    return false;
  }

  static bool _artistMatches(String a, String b) {
    // 归一走 Core（loose_norm）；互含规则保留 Dart 原语义（无 ≥3 字限制）
    final na = _normTitle(a);
    final nb = _normTitle(b);
    if (na.isEmpty || nb.isEmpty) return false;
    return na.contains(nb) || nb.contains(na);
  }

  Future<Song?> _findLocalMatch(RecognizeMatch m) async {
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      final json = await searchLibrarySongs(
        dbPath: dbPath,
        query: m.name,
        limit: BigInt.from(50),
      );
      final list = (jsonDecode(json) as List)
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      Song? titleOnly;
      for (final s in list) {
        if (!_titleMatches(m.name, s.title)) continue;
        if (_artistMatches(m.singer, s.artist)) return s;
        titleOnly ??= s;
      }
      return titleOnly;
    } catch (_) {
      return null;
    }
  }

  Future<QueueItem?> _buildKgFallbackItem(RecognizeMatch m) async {
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final plugins = await engine.store.loadSources();
      final enabled = plugins.where((p) => p.enabled).toList();
      final plugin = findPluginForPlatform(
        platformLabel: 'kg',
        installedPlugins: enabled,
        format: PluginFormat.lx,
        allowCrossFormat: true,
      );
      if (plugin == null) return null;
      final musicInfo = <String, dynamic>{
        'name': m.name,
        'singer': m.singer,
        'albumName': m.albumName,
        'songmid': m.songmid,
        'source': 'kg',
        'interval': m.interval,
        'img': m.img,
        'hash': m.hash,
        '_types': m.types,
      };
      final isMusicFree = plugin.format.usesMfSandbox;
      final songJson = <String, dynamic>{
        'pluginId': plugin.id,
        'format': isMusicFree ? plugin.format.value : 'lx',
        if (!isMusicFree) 'source': 'kg',
        'musicInfo': musicInfo,
      };
      for (final q in ['320k', '128k', 'flac']) {
        try {
          if (isMusicFree) {
            final r = await pluginGetMediaUrl(
              engine,
              plugin,
              musicInfo,
              preferred: q,
              fallback: 'pause',
            ).timeout(const Duration(seconds: 4));
            if (r != null) {
              return _toQueueItem(m).copyWithOnlineSource(
                onlineSongJson: jsonEncode(songJson),
                source: 'kg',
              );
            }
          } else {
            final r = await engine
                .getMusicUrl(plugin, 'kg', musicInfo, q)
                .timeout(const Duration(seconds: 4));
            if (r != null && r['url'] != null) {
              return _toQueueItem(m).copyWithOnlineSource(
                onlineSongJson: jsonEncode(songJson),
                source: 'kg',
              );
            }
          }
        } catch (e) {
          AppLog.debug('recognize', 'kg 取链失败: $e');
        }
      }
    } catch (e) {
      AppLog.warn('recognize', 'kg 兜底匹配失败: $e');
    }
    return null;
  }

  Future<QueueItem?> _findOnlineMatch(RecognizeMatch m) async {
    final keyword = m.singer.trim().isEmpty
        ? m.name.trim()
        : '${m.name.trim()} ${m.singer.trim()}';
    if (keyword.isEmpty) return null;

    final engine = await ref.read(pluginEngineProvider.future);
    final plugins = await engine.store.loadSources();
    final enabled = plugins.where((p) => p.enabled).toList();
    if (enabled.isEmpty) return null;

    for (final src in kOnlineSources) {
      final plugin = findPluginForPlatform(
        platformLabel: src.id,
        installedPlugins: enabled,
        format: PluginFormat.lx,
        allowCrossFormat: true,
      );
      if (plugin == null) continue;
      try {
        final res = await lxSearch(source: src.id, keyword: keyword, limit: 10);
        final list = (jsonDecode(res) as List).cast<Map<String, dynamic>>();
        final matches = <Map<String, dynamic>>[];
        for (final raw in list) {
          final track = OnlineTrack.fromJson(raw);
          if (!_titleMatches(m.name, track.title)) continue;
          if (_artistMatches(m.singer, track.artist)) {
            matches.insert(0, raw);
          } else {
            matches.add(raw);
          }
        }
        for (final hit in matches.take(3)) {
          final item = await _buildPlayableItem(engine, plugin, src.id, hit);
          if (item != null) return item;
        }
      } catch (e) {
        AppLog.warn('recognize', '在线匹配失败(${src.id}): $e');
      }
    }
    return null;
  }

  Future<QueueItem?> _buildPlayableItem(
    PluginEngine engine,
    PluginSource plugin,
    String sourceKey,
    Map<String, dynamic> raw,
  ) async {
    final track = OnlineTrack.fromJson(raw);
    final isMusicFree = plugin.format.usesMfSandbox;
    final songJson = <String, dynamic>{
      'pluginId': plugin.id,
      'format': isMusicFree ? plugin.format.value : 'lx',
      if (!isMusicFree) 'source': sourceKey,
      'musicInfo': raw,
    };
    final qualities = ['320k', '128k', 'flac'];
    for (final q in qualities) {
      try {
        if (isMusicFree) {
          final r = await pluginGetMediaUrl(
            engine,
            plugin,
            raw,
            preferred: q,
            fallback: 'pause',
          ).timeout(const Duration(seconds: 4));
          if (r != null) {
            return _queueItemFromTrack(track, songJson, sourceKey);
          }
        } else {
          final r = await engine
              .getMusicUrl(plugin, sourceKey, raw, q)
              .timeout(const Duration(seconds: 4));
          if (r != null && r['url'] != null) {
            return _queueItemFromTrack(track, songJson, sourceKey);
          }
        }
      } catch (e) {
        AppLog.debug('recognize', '在线取链失败($sourceKey): $e');
      }
    }
    return null;
  }

  QueueItem _queueItemFromTrack(
    OnlineTrack track,
    Map<String, dynamic> songJson,
    String sourceKey,
  ) => QueueItem(
    path: 'lx://$sourceKey/${track.songmid}',
    title: track.title,
    artist: track.artist,
    album: track.album,
    durationMs: track.durationSeconds * 1000,
    coverUrl: track.coverUrl,
    source: sourceKey,
    onlineSongJson: jsonEncode(songJson),
    onlineQuality: '320k',
  );

  void _toggleFavorite(RecognizeMatch m) {
    final item = _toQueueItem(m);
    final wasFav = ref.read(favoritesProvider).contains(item.path);
    ref.read(favoritesProvider.notifier).toggle(item);
    showXianYuToast(
      context,
      wasFav ? tr('已取消收藏') : tr('已收藏'),
      duration: const Duration(seconds: 1),
    );
  }

  void _addToPlaylist(RecognizeMatch m) {
    final item = _toQueueItem(m);
    showAddToPlaylistSheet(context, ref, [importedSongFromQueueItem(item)]);
  }

  String get _statusText => switch (_phase) {
    _Phase.recording => tr('正在聆听 {cur}s / {max}s', {
      'cur': (RecognizeService.maxSeconds * _progress).round(),
      'max': RecognizeService.maxSeconds,
    }),
    _Phase.recognizing => tr('识别中…'),
    _Phase.done =>
      _matches.isEmpty ? tr('识别失败') : tr('识别到 {n} 首匹配', {'n': _matches.length}),
    _Phase.idle => tr('点击麦克风开始识别'),
  };

  @override
  Widget build(BuildContext context) {
    final success = _phase == _Phase.done && _matches.isNotEmpty;

    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      body: Stack(
        children: [
          // 主题提供底部装饰贴纸时才出现；未启用主题时零尺寸，观感不变。
          // 放在 Stack 首位（内容之下），避免遮挡识别按钮；IgnorePointer 保证不拦手势。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: themeSlotSticker(
                ref,
                'recognize.deco',
                width: MediaQuery.sizeOf(context).width,
                height: 120,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: GlassTopBar.height(context)),
            child: Stack(
              children: [
                if (success)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 70),
                    child: _MatchListView(
                      matches: _matches,
                      onPlay: _play,
                      onFavorite: _toggleFavorite,
                      isFavorite: (m) => ref
                          .read(favoritesProvider)
                          .contains(_toQueueItem(m).path),
                      onAddToPlaylist: _addToPlaylist,
                      onRestart: () => setState(() => _phase = _Phase.idle),
                      onStart: _start,
                    ),
                  )
                else
                  _MicView(
                    phase: _phase,
                    active: _active,
                    pulse: _pulseAnim,
                    statusText: _statusText,
                    error: !success ? _error : null,
                    onTap: _active ? _cancel : _start,
                    onRestart: () => setState(() => _phase = _Phase.idle),
                  ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              leading: const BackButton(),
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.mic, size: 18, color: const Color(0xFFEC4141)),
                  const SizedBox(width: 8),
                  Text(
                    tr('听歌识曲'),
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 麦克风主视图 ====================

class _MicView extends ConsumerWidget {
  const _MicView({
    required this.phase,
    required this.active,
    required this.pulse,
    required this.statusText,
    required this.error,
    required this.onTap,
    required this.onRestart,
  });

  final _Phase phase;
  final bool active;
  final Animation<double> pulse;
  final String statusText;
  final String? error;
  final VoidCallback onTap;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final primary = const Color(0xFFEC4141);
    final recognizing = phase == _Phase.recognizing;
    final failed = phase == _Phase.done && error != null && error!.isNotEmpty;

    return ListView(
      padding: EdgeInsets.fromLTRB(24, 28, 24, 32),
      children: [
        // 分层发光：外圈柔光 + 中圈光环 + 实心圆盘带辉光。
        // 原来空闲态只是一个 alpha 0.10 的暗圆盘，看不出是"按钮"。
        SizedBox(
          height: 132,
          child: Center(
            child: SizedBox(
              width: 128,
              height: 128,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 122,
                    height: 122,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: primary.withValues(alpha: 0.05),
                    ),
                  ),
                  if (active && !recognizing)
                    ScaleTransition(
                      scale: Tween(begin: 0.94, end: 1.06).animate(pulse),
                      child: Container(
                        width: 98,
                        height: 98,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: primary.withValues(alpha: 0.18),
                        ),
                      ),
                    )
                  else
                    Container(
                      width: 98,
                      height: 98,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: primary.withValues(alpha: 0.10),
                      ),
                    ),
                  PressableScale(
                    pressScale: 0.92,
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: primary.withValues(
                              alpha: active ? 0.32 : 0.18,
                            ),
                            blurRadius: 22,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: Material(
                        color: themeTint(
                          ref,
                          'recognize.btn',
                          active && !recognizing
                              ? primary
                              : primary.withValues(alpha: 0.16),
                        ),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onTap,
                          child: SizedBox(
                            width: 76,
                            height: 76,
                            child: themeSlotIcon(
                              ref,
                              'recognize.mic',
                              fallback: recognizing
                                  ? Icons.mic_off
                                  : active
                                  ? Icons.mic
                                  : Icons.mic_none_rounded,
                              color: active && !recognizing
                                  ? Colors.white
                                  : primary,
                              size: 32,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        const SizedBox(height: 18),
        Text(
          statusText,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: active ? primary : scheme.onSurface,
          ),
        ),

        const SizedBox(height: 14),
        if (phase == _Phase.recording)
          const _Waveform(color: Color(0xFFEC4141))
        else
          Align(
            alignment: Alignment.center,
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outline.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

        const SizedBox(height: 16),
        if (failed && error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          )
        else if (failed)
          const SizedBox.shrink()
        else
          // 空闲/失败态：把原来两行 11px 淡字收进一张卡片，并补上"识别成功后会怎样"。
          // 这一页原来下半屏是纯黑，信息密度太低，看着就"简陋"。
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: themeTint(
                ref,
                'recognize.hint',
                scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                for (final (icon, text) in <(IconData, String)>[
                  if (active)
                    (Icons.stop_circle_outlined, tr('再次点击麦克风即停止识别'))
                  else
                    (Icons.volume_up_outlined, tr('请先让音乐外放，再点上面的麦克风')),
                  (Icons.library_music_outlined, tr('优先匹配本地曲库，本地没有的走在线音源解析')),
                  (Icons.play_circle_outline, tr('识别成功后可直接播放、收藏或加入歌单')),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 16, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        if (failed && !active) ...[
          const SizedBox(height: 24),
          Center(child: _ReRecognizeButton(onTap: onRestart)),
        ],
      ],
    );
  }
}

class _Waveform extends StatefulWidget {
  const _Waveform({required this.color});

  final Color color;

  @override
  State<_Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<_Waveform>
    with SingleTickerProviderStateMixin {
  AnimationController? _cC;
  AnimationController get _c => _cC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat();

  @override
  void dispose() {
    _cC?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return SizedBox(
          height: 28,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 7; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 4,
                    height:
                        8 +
                        20 *
                            (0.5 +
                                0.5 *
                                    math.sin(2 * math.pi * (_c.value + i / 7))),
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ==================== 匹配结果列表 ====================

class _MatchListView extends ConsumerWidget {
  const _MatchListView({
    required this.matches,
    required this.onPlay,
    required this.onFavorite,
    required this.isFavorite,
    required this.onAddToPlaylist,
    required this.onRestart,
    required this.onStart,
  });

  final List<RecognizeMatch> matches;
  final void Function(RecognizeMatch) onPlay;
  final void Function(RecognizeMatch) onFavorite;
  final bool Function(RecognizeMatch) isFavorite;
  final void Function(RecognizeMatch) onAddToPlaylist;
  final VoidCallback onRestart;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: appCardFill(context, ref),
          child: Text(
            tr('识别到 {n} 首匹配', {'n': matches.length}),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: matches.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              if (index == matches.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: _ReRecognizeButton(onTap: onRestart),
                );
              }
              final m = matches[index];
              return _MatchRow(
                match: m,
                fav: isFavorite(m),
                onPlay: () => onPlay(m),
                onFavorite: () => onFavorite(m),
                onAddToPlaylist: () => onAddToPlaylist(m),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MatchRow extends StatefulWidget {
  const _MatchRow({
    required this.match,
    required this.fav,
    required this.onPlay,
    required this.onFavorite,
    required this.onAddToPlaylist,
  });

  final RecognizeMatch match;
  final bool fav;
  final VoidCallback onPlay;
  final VoidCallback onFavorite;
  final VoidCallback onAddToPlaylist;

  @override
  State<_MatchRow> createState() => _MatchRowState();
}

class _MatchRowState extends State<_MatchRow> {
  BuildContext? _coverCtx;

  Future<void> _handlePlay() async {
    final ok = await launchFlyCover(
      context,
      coverContext: _coverCtx,
      coverSize: 52,
      networkUrl: widget.match.img,
      radius: 8,
    );
    if (ok) widget.onPlay();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = const Color(0xFFEC4141);
    final pct = (widget.match.confidence * 100).round();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Column(
              children: [
                Text(
                  '$pct%',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFEC4141),
                  ),
                ),
                Text(
                  tr('匹配度'),
                  style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Builder(
            builder: (c) {
              _coverCtx = c;
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: OnlineCover(url: widget.match.img, size: 52),
                ),
              );
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.match.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    widget.match.singer,
                    widget.match.albumName,
                  ].where((e) => e.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(Icons.play_circle_fill, size: 30, color: primary),
                  tooltip: tr('播放'),
                  onPressed: _handlePlay,
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(
                    widget.fav ? Icons.favorite : Icons.favorite_border,
                    size: 22,
                    color: widget.fav ? primary : scheme.onSurfaceVariant,
                  ),
                  tooltip: widget.fav ? tr('已收藏') : tr('收藏'),
                  onPressed: widget.onFavorite,
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(
                    Icons.playlist_add,
                    size: 22,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: tr('添加到歌单'),
                  onPressed: widget.onAddToPlaylist,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReRecognizeButton extends StatelessWidget {
  const _ReRecognizeButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      pressScale: 0.92,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: const Color(0xFFEC4141).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.refresh, size: 18, color: Color(0xFFEC4141)),
              SizedBox(width: 6),
              Text(
                tr('重新识别'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFEC4141),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
