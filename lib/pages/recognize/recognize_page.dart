import '../../src/core/json_safe.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../src/favorites/favorites_provider.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/text_match.dart';
import '../../src/core/haptics.dart';
import '../../src/theme/app_colors.dart';
import '../../src/theme/theme_icon.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/library/library_provider.dart';
import '../../src/online/online_search_provider.dart';
import '../../src/online/online_search_service.dart';
import '../../src/plugin/plugin_backup_import.dart';
import '../../src/plugin/plugin_dispatch.dart';
import '../../src/plugin/plugin_engine.dart';
import '../../src/plugin/plugin_models.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/recognize/recognize_service.dart';
import '../../src/navigation/shell.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/ui/online_cover.dart';
import '../../src/ui/press_scale.dart';
import '../../src/i18n/i18n.dart';
part 'recognize_page.widgets.dart';
part 'recognize_page.ext1.dart';
part 'recognize_page.ext2.dart';

class RecognizePage extends ConsumerStatefulWidget {
  const RecognizePage({super.key});

  @override
  ConsumerState<RecognizePage> createState() => _RecognizePageState();
}

class _RecognizePageState extends ConsumerState<RecognizePage>
    with HidesShellChrome, SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  final RecognizeService _service = RecognizeService();

  _Phase _phase = _Phase.idle;

  double _progress = 0;

  List<RecognizeMatch> _matches = const [];

  String? _error;

  AnimationController? _pulseC;

  // CurvedAnimation 只建一次：_MicView 在 active 切换时可能反复重建，
  // 每次 build 都新建会向 pulse 控制器累积监听器
  CurvedAnimation? _pulseCurved;

  @override
  void dispose() {
    _pulseCurved?.dispose();
    _pulseC?.dispose();
    _service.dispose();
    super.dispose();
  }

  static String _normTitle(String s) {
    // Core 优先（music/match_norm::loose_norm，7202283）；桥异常回退 Dart 原实现
    try {
      return looseMatchNormText(s);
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
      return looseMatchContainsText(a, b);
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
                  Column(
                    children: [
                      Expanded(
                        child: _MicView(
                          phase: _phase,
                          active: _active,
                          pulse: _pulseAnim,
                          statusText: _statusText,
                          error: !success ? _error : null,
                          onTap: _active ? _cancel : _start,
                          onRestart: () => setState(() => _phase = _Phase.idle),
                        ),
                      ),
                      if (_error != null && _error!.contains('麦克风权限'))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(32, 0, 32, 24),
                          child: Column(
                            children: [
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 10),
                              InkWell(
                                onTap: () async {
                                  await openAppSettings();
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFFEC4141,
                                    ).withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.settings_outlined,
                                        size: 18,
                                        color: Color(0xFFEC4141),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        tr('去设置'),
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFFEC4141),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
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
                  const Icon(Icons.mic, size: 18, color: Color(0xFFEC4141)),
                  const SizedBox(width: 8),
                  Text(
                    tr('听歌识曲'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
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
