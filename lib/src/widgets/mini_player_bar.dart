import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageFilter, PictureRecorder;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/settings.dart';
import '../core/application_logger.dart';
import '../player/player_provider.dart';
import '../theme/theme_icon.dart';
import '../theme/theme_store.dart' show themeLibraryProvider;
import '../theme/theme_tint.dart';
import 'xianyu_glass.dart';
import '../ui/blur_budget.dart';
import 'chrome_glass_frame.dart';
import 'ui_image_safe_dispose.dart';
import '../navigation/routes.dart'
    show appRouter, openPlayer, playerOpenNotifier;
import 'cover_hero.dart';
import '../ui/cover_image.dart';
import 'flying_cover.dart';
import 'predictive_cover_return.dart';
import 'play_pause_icon.dart';
import '../ui/press_scale.dart';
import '../ui/glass_settings.dart';
import 'liquid_droplet_lens.dart' show LiveLiquidSurface;
export 'liquid_droplet_lens.dart' show LiveLiquidSurface;
part 'mini_player_bar.ext1.dart';
part 'mini_player_bar.ext2.dart';

final batchBarLiftProvider = StateProvider<double>((ref) => 0.0);

/// 播放槽是否配置了自定义主题图（配置了就走平滑切换，未配置走形变）
bool _hasCustomPlayIcon(WidgetRef ref) =>
    ref.watch(themeLibraryProvider).themeIcon('player.play') != null;

Widget playbarGlassSurface(
  BuildContext context,
  WidgetRef ref, {
  required Widget child,
  double radius = 999,
}) {
  final lowPerf = ref.watch(
    settingsProvider.select(
      (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
    ),
  );
  final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);
  final wallpaper = wallpaperGlassActive(ref);
  // 壁纸模式与悬浮顶栏同轨：液态开即上液态（顶栏液态判断无壁纸排除）
  final liquid =
      (ref.watch(settingsProvider.select((s) => s.valueOrNull?.liquidGlass)) ??
          true) &&
      !lowPerf;

  if (liquid) {
    final quality = liquidGlassQualitySetting(ref);
    final glass = XianyuGlass(
      radius: radius,
      // chrome 缓存帧：mini 条是 shell 常驻 chrome 条之一，与底栏/悬浮
      // 顶栏同轨。push 二级页（如设置）时条在跑隐藏动画，逐帧 opacity
      // 变化会让液态 shader backdrop 层每帧重采样（我的⇄设置转场 raster
      // 三连卡主源）；缓存帧裁剪无采样，落定后交叉淡回实时渲染
      useChromeFrame: true,
      refract: xianyuRefractOf(quality),
      chroma: xianyuChromaOf(quality),
      blurSigma: surfaceBlurSigma(
        base: xianyuBackdropBlurOf(quality),
        budget: budget,
        type: BlurSurfaceType.bottomBar,
        crispAtRest: true,
      ),
      backgroundColor: themeTint(
        ref,
        'mini.bar',
        xianyuSurfaceTint(context, ref, quality),
      ),
      specular: xianyuSpecularOf(quality),
      edgeAmount: xianyuEdgeOf(quality),
      saturation: xianyuSaturationOf(quality),
      // 不用 alwaysLive：恒每帧重建 shader backdrop 层在新安卓真机
      // （Impeller）上采样读暗（均匀发灰）；idle 静帧、滚动/拖拽恢复
      // 波动，与底栏/条带垫同构（彼等保留层复用采样正常，互为对照）
      child: child,
    );
    // 不画悬浮投影：投影在 shader backdrop 采样范围内，新安卓真机
    // （Impeller）折射把投影环拉进采样区整条读暗（拖到屏幕顶部依旧黑，
    // 位置无关=自含型采样；旧设备无此现象）；液态底栏/条带垫均无投影
    // 且正常，互为对照
    return liquidGlassShell(context, child: glass, radius: radius);
  }

  final isDark = Theme.of(context).brightness == Brightness.dark;
  // 壁纸模式同步顶栏材质：不实底，恒走组件色块
  final solid = !wallpaper && glassShouldUseSolid(ref, lowPerf: lowPerf);
  final bg = solid
      ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
      : (wallpaper
            ? wallpaperGlassFill(context, ref)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.white.withValues(alpha: 0.52)));
  final fill = (solid || wallpaper) ? bg : surfaceFillWithBudget(bg, budget);
  final border = isDark
      ? Colors.white.withValues(alpha: 0.12)
      : Colors.white.withValues(alpha: 0.40);
  final navFloating =
      (ref.watch(
            settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
          ) ??
          false) ||
      (ref.watch(
            settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar),
          ) ??
          false);
  final sigma = navFloating ? frostedBlurSigma(ref) : navSurfaceBlurSigma(ref);
  final surface = Container(
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      // 壁纸模式同步顶栏材质：顶栏无描边
      border: wallpaper ? null : Border.all(color: border),
      // 投影按材质区分：液态分支保留（见 liquid 分支）；毛玻璃/液态降级
      // 材质不画——影子带会落进底栏玻璃采样区被玻璃化成灰黑横带（顶栏
      // 上方无投影所以干净，唯独底栏背锅）；实底（玻璃全关）无 backdrop
      // 采样，保留投影做与页面内容的层级分离
      boxShadow: solid ? navFloatShadows(context, ref) : const [],
    ),
    child: child,
  );
  if (solid) return surface;
  // 静态帧方案：显隐/转场动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
  // （同 glass_appbar 顶栏）
  return RepaintBoundary(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        // 不并入 navGlassKey 共享回读组：新安卓真机（Impeller）组捕获
        // 对紧邻堆叠的成员行为异常（悬浮底栏整条读黑）；独立回读
        // 换取正确性
        child: surface,
      ),
    ),
  );
}

/// mini 播放条拖放位置存储：横竖屏各自记忆并持久化（SharedPreferences），
/// 重启保留；「位置固定」开启后按当前方向恢复记忆位置并锁死
class MiniBarPositionStore {
  MiniBarPositionStore._();

  static Offset? _portrait;
  static Offset? _landscape;
  static Future<void>? _hydration;
  static const _kPortrait = 'miniBarPosPortrait';
  static const _kLandscape = 'miniBarPosLandscape';

  /// 首次访问时从磁盘水合（幂等）
  static Future<void> hydrate() {
    return _hydration ??= () async {
      final prefs = await SharedPreferences.getInstance();
      _portrait = _parse(prefs.getString(_kPortrait));
      _landscape = _parse(prefs.getString(_kLandscape));
    }();
  }

  static Offset? get(bool landscape) => landscape ? _landscape : _portrait;

  static void set(bool landscape, Offset? pos) {
    if (landscape) {
      _landscape = pos;
    } else {
      _portrait = pos;
    }
    unawaited(
      guardFuture(
        _write(landscape ? _kLandscape : _kPortrait, pos),
        tag: 'lib/src/widgets/mini_player_bar.dart:182',
      ),
    );
  }

  static Future<void> _write(String key, Offset? pos) async {
    final prefs = await SharedPreferences.getInstance();
    if (pos == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(
        key,
        '${pos.dx.toStringAsFixed(1)},${pos.dy.toStringAsFixed(1)}',
      );
    }
  }

  static Offset? _parse(String? raw) {
    if (raw == null) return null;
    final parts = raw.split(',');
    if (parts.length != 2) return null;
    final dx = double.tryParse(parts[0]);
    final dy = double.tryParse(parts[1]);
    if (dx == null || dy == null) return null;
    return Offset(dx, dy);
  }
}

class MiniPlayerBar extends ConsumerStatefulWidget {
  const MiniPlayerBar({
    super.key,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
    this.registerTarget = true,
    this.heroTag = 'player-cover',
    this.degraded = false,
  });

  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final VoidCallback? onPanCancel;

  final bool registerTarget;

  final String? heroTag;

  /// 磨砂降级：透明度<1 的淡入淡出窗口内产生 saveLayer，ImageFilter.shader
  /// 在其中采样图层自身内容（空）会渲染出黑底；普通 blur 不受 saveLayer
  /// 影响，故该窗口降级磨砂卡，其余时刻（含普通页面转场）保持实时液态
  final bool degraded;

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  late final AnimationController _spin;

  String? _lastSpinPath;

  final GlobalKey _coverKey = GlobalKey();

  /// 玻璃面测量键：供 chrome 帧裁剪条定位本面屏幕矩形（mini 条在 UI 缩放
  /// 子树外，localToGlobal 即外层逻辑屏幕坐标，与帧区域同口径）
  final GlobalKey _glassMeasureKey = GlobalKey();

  // ── chrome 帧快照背板（嵌套 backdrop 读黑免疫）────────────────────
  // 本面是 blur+shader 双 BackdropFilter 嵌套结构，shader 对嵌套 backdrop
  // 的实时采样在本机 Impeller 上静息读黑（四轮真机实证）；chrome 缓存帧
  // 裁剪条（预模糊）走 shader uSnapOn 快照分支——合成期零 backdrop 依赖，
  // 与顶层水滴透镜同一免疫路径。帧更新沿低频跟随（滚动 50ms 节流/落定
  // 补抓），帧置空保旧条（冻结好过回退实时采样读黑）
  ui.Image? _snapTex;

  Rect _snapRect = Rect.zero;

  double _snapDpr = 0;

  int _dbgSnaps = 0;

  // 上次快照对应的本面屏幕矩形/模糊档位：位置、尺寸、材质档位变化时
  // 触发重裁（否则裁剪条仍按旧位置/旧 sigma 采样，条移动后错位）
  Rect _snapGlobal = Rect.zero;

  double _snapSigma = -1;

  bool _snapCheckScheduled = false;

  Rect _coverRect = Rect.zero;

  Rect Function()? _targetProvider;

  Rect Function()? _returnSourceProvider;

  Rect Function()? _returnTargetProvider;

  Offset? _pos;

  GoRouter? _router;

  /// 横屏播放条档位高度：0 小 / 1 标准 / 2 大 / 3 更大；竖屏恒为标准
  static const List<double> _barHeights = [46.0, 58.0, 72.0, 88.0];

  bool? _lastLandscape;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.onPanUpdate == null && _router == null) {
      _router = appRouter;
      _router!.routerDelegate.addListener(_onRouteChanged);
    }
    final landscape = _isLandscape;
    if (_lastLandscape == null) {
      // 首次进入：异步水合磁盘记忆位并恢复；锁定时由 build 走锁定位置路径
      unawaited(
        guardFuture(
          MiniBarPositionStore.hydrate().then((_) {
            if (!mounted) return;
            setState(() {
              final p = MiniBarPositionStore.get(_isLandscape);
              if (p != null && !_posLocked) {
                _pos = _clampToPageGeometry(p);
              }
            });
          }),
          tag: 'lib/src/widgets/mini_player_bar.dart:306',
        ),
      );
    } else if (_lastLandscape != landscape) {
      // 方向切换：横竖屏位置独立，恢复另一方向各自的记忆位置
      final p = MiniBarPositionStore.get(landscape);
      _pos = (p == null || _posLocked) ? null : _clampToPageGeometry(p);
    }
    _lastLandscape = landscape;
  }

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    if (ref.read(playerProvider).isPlaying) _spin.repeat();
    // chrome 帧快照背板接线：首查（帧可能先于挂载就绪）+ 更新沿跟随
    chromeGlassFrame.addListener(_onChromeFrameChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateSnapBackdrop();
    });
  }

  @override
  void dispose() {
    chromeGlassFrame.removeListener(_onChromeFrameChanged);
    final old = _snapTex;
    _snapTex = null;
    if (old != null) {
      // 两帧延迟释放（口径同更新路径与 chrome 帧链：paint/raster 可能仍
      // 持旧引用）
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(old);
        });
      });
    }
    _spin.dispose();
    _router?.routerDelegate.removeListener(_onRouteChanged);
    final p = _targetProvider;
    if (p != null) ref.read(flyingCoverProvider).unregisterTarget(p);
    final rs = _returnSourceProvider;
    if (rs != null) {
      ref.read(predictiveCoverReturnProvider).unregisterSource(rs);
    }
    final rt = _returnTargetProvider;
    if (rt != null) {
      ref.read(predictiveCoverReturnProvider).unregisterTarget(rt);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(
      playerProvider.select(
        (s) => (
          current: s.current,
          playing: s.isPlaying,
          duration: s.duration,
          resolving: s.resolving,
        ),
      ),
    );
    ref.watch(batchBarLiftProvider);
    final current = p.current;
    if (current == null) return const SizedBox.shrink();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateCoverTarget();
    });

    _syncSpin(isPlaying: p.playing, resolving: p.resolving, path: current.path);

    final scheme = Theme.of(context).colorScheme;
    final isPlaying = p.playing;

    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    // 壁纸模式与悬浮顶栏同轨：液态开即上液态（顶栏液态判断无壁纸排除）
    final liquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.liquidGlass),
            ) ??
            true) &&
        !lowPerf;
    if (liquid) _scheduleSnapCheck();
    final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);

    // 横屏播放条档位（竖屏恒标准）：watch 触发换档重建，几何回调经 _barH 读取
    final barSize = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.landscapeBarSize ?? 1),
    );
    // 位置固定开关：watch 触发即时上锁/解锁重建（上锁时条动画弹回默认位）
    final posLocked =
        ref.watch(
          settingsProvider.select((s) {
            final v = s.valueOrNull;
            return _isLandscape
                ? (v?.miniBarLockLandscape ?? false)
                : (v?.miniBarLockPortrait ?? false);
          }),
        ) &&
        widget.onPanUpdate == null;
    final barH = _isLandscape ? _barHeights[barSize.clamp(0, 3)] : 58.0;
    final k = barH / 58.0;
    final coverSize = barH - 12.0;

    final cover = _RotatingDisc(
      key: _coverKey,
      current: current,
      duration: p.duration,
      spin: _spin,
      size: coverSize,
    );
    final coverWidget = (widget.heroTag == null)
        ? cover
        : Hero(
            tag: widget.heroTag!,
            flightShuttleBuilder: (ctx, animation, direction, fromCtx, toCtx) {
              return PlayerCoverShuttle(
                animation: animation,
                songPath: current.path,
                networkUrl: current.coverUrl,
                fromRadius: coverSize / 2,
                toRadius: 28,
                borderColor: Colors.white.withValues(alpha: 0.18),
                shadow: BoxShadow(
                  color: Theme.of(
                    ctx,
                  ).colorScheme.primary.withValues(alpha: 0.28),
                  blurRadius: 36,
                  spreadRadius: 2,
                ),
              );
            },
            child: cover,
          );

    // 顶层宿主模式（MaterialApp.builder）下无 Material 祖先，
    // Text 会落入 Flutter 的 _errorTextStyle（红字+黄色双下划线），
    // 显式提供与 Material 环境一致的默认文字样式
    final content = DefaultTextStyle(
      style: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
        child: Row(
          children: [
            coverWidget,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    current.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14 * k,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11 * k,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: themeSlotIcon(
                  ref,
                  'player.prev',
                  fallback: Icons.skip_previous,
                  size: 22 * k,
                ),
                iconSize: 22 * k,
                // 档位条高可低至 46：放宽默认 48 最小约束防溢出
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () => ref.read(playerProvider.notifier).previous(),
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                // 播放/暂停切换：无自定义主题图走形变过渡；有自定义图
                // 无法形变，退回缩小淡入的平滑切换
                icon: _hasCustomPlayIcon(ref)
                    ? AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: animation,
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(isPlaying),
                          child: themeSlotIcon(
                            ref,
                            'player.play',
                            fallback: isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                            size: 26 * k,
                            color: scheme.primary,
                          ),
                        ),
                      )
                    : PlayPauseMorphIcon(
                        playing: isPlaying,
                        size: 26 * k,
                        color: scheme.primary,
                      ),
                iconSize: 26 * k,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () =>
                    ref.read(playerProvider.notifier).toggle(origin: 'miniBar'),
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: themeSlotIcon(
                  ref,
                  'player.next',
                  fallback: Icons.skip_next,
                  size: 22 * k,
                ),
                iconSize: 22 * k,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 44 * k,
                  minHeight: coverSize,
                ),
                onPressed: () => ref.read(playerProvider.notifier).next(),
              ),
            ),
          ],
        ),
      ),
    );

    // 淡入/还原首帧的采样黑闪由 overlay 层 0.01 保底持续绘制 +
    // XianyuGlass 预烘焙图续展兜住，液态面保持实时玻璃不切实底
    final bar = PressableScale(
      pressScale: 0.92,
      child: GestureDetector(
        // 位置固定：不挂 pan 手势，条恒在默认位置（点击进播放页不受影响）
        onPanStart: posLocked ? null : _handlePanStart,
        onPanUpdate: posLocked ? null : _handlePanUpdate,
        onPanEnd: posLocked ? null : _handlePanEnd,
        onPanCancel: posLocked ? null : _handlePanCancel,
        onTap: () {
          final ro = _coverKey.currentContext?.findRenderObject();
          if (ro is RenderBox && ro.hasSize) {
            final from = ro.localToGlobal(Offset.zero) & ro.size;
            unawaited(
              guardFuture(
                ref
                    .read(flyingCoverProvider)
                    .launch(
                      fromRect: from,
                      songPath: current.path,
                      networkUrl: current.coverUrl,
                      // 网盘条目无 URL 封面：预探/兜底命中的内嵌封面
                      // 本地路径作为飞行源，否则飞行副本只能用占位块
                      thumbPath: current.coverPath,
                      radius: coverSize / 2,
                      // 飞入播放页期间隐藏目的地真封面，落地才露出
                      hideTarget: true,
                      targetProvider: () =>
                          ref
                              .read(flyingCoverProvider)
                              .outboundTargetProvider
                              ?.call() ??
                          from,
                    ),
                tag: 'lib/src/widgets/mini_player_bar.dart:601',
              ),
            );
          }
          openPlayer();
        },
        behavior: HitTestBehavior.opaque,
        child: liquid
            ? _liquidSurface(context, content)
            : _frostedSurface(
                context,
                content,
                lowPerf: lowPerf,
                budget: budget,
              ),
      ),
    );

    if (widget.onPanUpdate == null) {
      if (playerOpenNotifier.value) {
        final p = _targetProvider;
        if (p != null) {
          ref.read(flyingCoverProvider).unregisterTarget(p);
          _targetProvider = null;
        }
        return const SizedBox.shrink();
      }
      // 锁定＝固定在该方向记忆的拖放位置（无记忆则默认位）；解锁恢复
      // 可拖拽，拖放位置实时记忆并持久化
      final lockedPos = posLocked
          ? _clampToPageGeometry(
              MiniBarPositionStore.get(_isLandscape) ??
                  Offset(_defaultLeft, _defaultTop),
            )
          : Offset(_defaultLeft, _defaultTop);
      return Stack(
        children: [
          AnimatedPositioned(
            duration: (posLocked || _pos == null)
                ? const Duration(milliseconds: 320)
                : Duration.zero,
            curve: Curves.easeOutCubic,
            left: posLocked ? lockedPos.dx : (_pos?.dx ?? _defaultLeft),
            top: posLocked ? lockedPos.dy : (_pos?.dy ?? _defaultTop),
            width: _barWidth,
            child: bar,
          ),
        ],
      );
    }

    return bar;
  }
}

class _RotatingDisc extends ConsumerWidget {
  const _RotatingDisc({
    super.key,
    required this.current,
    required this.duration,
    required this.spin,
    this.size = 46.0,
  });

  final QueueItem current;
  final double duration;
  final AnimationController spin;

  /// 外径（含进度环）；内封面 = size - 2×环距
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerProvider.select((s) => s.position));
    final progress = duration <= 0
        ? 0.0
        : (position / duration).clamp(0.0, 1.0);
    final inset = 3.0 * size / 46.0;

    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(
            progress: progress,
            color: Theme.of(context).colorScheme.primary,
            stroke: inset,
          ),
          child: Padding(
            padding: EdgeInsets.all(inset),
            child: ClipOval(
              // RenderObject 级旋转：每帧只更新 transform 矩阵，不重建
              // CoverImage 子树（AnimatedBuilder 每帧重建会让 CachedNetworkImage
              // 等 image 组件跟着跑 build，低端机 UI 线程吃紧导致旋转掉帧）
              child: RotationTransition(
                turns: spin,
                child: CoverImage(
                  songPath: current.path,
                  networkUrl: current.coverUrl,
                  width: size - inset * 2,
                  height: size - inset * 2,
                  radius: 0,
                  icon: Icons.music_note,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    this.stroke = 3.0,
  });
  final double progress;
  final Color color;

  /// 环宽随碟面外径等比缩放（标准档 46 时为 3）
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = this.stroke;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - stroke / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white.withValues(alpha: 0.12);
    canvas.drawCircle(center, radius, track);
    if (progress > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress.clamp(0.0, 1.0),
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.stroke != stroke;
}
