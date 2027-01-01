part of 'player_page.traditional.dart';

extension _TraditionalPlayerLayoutStatePart3 on TraditionalPlayerLayoutState {
  Widget _lyricsActionItem(BuildContext context, bool lyricsEnabled) {
    if (showLyrics) {
      return PressableScale(
        pressScale: 0.88,
        child: IconButton(
          iconSize: 28,
          tooltip: tr('歌词调节'),
          icon: StateSwapIcon(
            stateKey: showLyrics,
            child: Icon(
              Icons.tune_rounded,
              size: 22,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
          onPressed: () => TraditionalPlayerLayoutState.showLyricAdjustMenu(
            context,
            ref,
            hasRomaji: lyricsViewHasRomaji,
            showAlign: true,
          ),
        ),
      );
    }
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        iconSize: 28,
        tooltip: tr('更多'),
        icon: StateSwapIcon(
          stateKey: showLyrics,
          child: themeSlotIcon(
            ref,
            'action.more',
            fallback: Icons.more_horiz,
            size: 24,
            color: Colors.white.withValues(alpha: 0.85),
          ),
        ),
        onPressed: () => _showCoverMoreSheet(context, lyricsEnabled),
      ),
    );
  }

  Future<void> _showCoverMoreSheet(
    BuildContext context,
    bool lyricsEnabled,
  ) async {
    final c = widget.current;
    if (c == null) return;
    await showSheetDialog<void>(context, (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      // 横屏视口矮，内容超出弹窗可用高时滚动，避免 Column 直接溢出截断
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  c.title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  c.artist.isEmpty ? tr('未知歌手') : c.artist,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              StatefulBuilder(
                builder: (ctx, setSheetState) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sheetSegmentRow(
                      ctx,
                      label: tr('迷你歌词对齐'),
                      current: _coverLyricAlign,
                      options: [
                        (value: 'left', label: tr('左对齐')),
                        (value: 'center', label: tr('居中')),
                        (value: 'right', label: tr('右对齐')),
                      ],
                      onSelected: (v) {
                        setSheetState(() {});
                        _setCoverLyricAlign(v);
                      },
                    ),
                    _sheetSegmentRow(
                      ctx,
                      label: tr('封面大小'),
                      current: _coverSizeTier,
                      options: [
                        (value: 'large', label: tr('大')),
                        (value: 'medium', label: tr('中')),
                        (value: 'small', label: tr('小')),
                      ],
                      onSelected: (v) {
                        setSheetState(() {});
                        _setCoverSizeTier(v);
                      },
                    ),
                  ],
                ),
              ),
              // 睡眠定时入口（复用全局设置的 showSleepTimerSheet 弹窗）
              Consumer(
                builder: (context, sheetRef, _) {
                  final active = sheetRef.watch(sleepTimerProvider).active;
                  return PressableScale(
                    child: ListTile(
                      leading: Icon(
                        Icons.bedtime_outlined,
                        color: active
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        size: 22,
                      ),
                      title: Text(tr('睡眠定时')),
                      onTap: () {
                        Navigator.pop(ctx);
                        showSleepTimerSheet(ctx);
                      },
                    ),
                  );
                },
              ),
              if (widget.mvSupported &&
                  widget.onToggleMv != null &&
                  !PlatformCaps.isOhos)
                PressableScale(
                  child: ListTile(
                    leading: widget.mvLoading
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: scheme.primary,
                            ),
                          )
                        : Icon(
                            widget.mvEnabled
                                ? Icons.movie
                                : Icons.movie_creation_outlined,
                            color: widget.mvEnabled
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            size: 22,
                          ),
                    title: Text(
                      widget.mvLoading
                          ? (widget.mvPhase == 'init'
                                ? (widget.mvBufferedSec > 0
                                      ? tr('MV 加载中（已缓冲 {sec} 秒）', {
                                          'sec': widget.mvBufferedSec,
                                        })
                                      : tr('MV 加载中（准备画面）'))
                                : tr('MV 加载中（解析地址）'))
                          : tr(widget.mvEnabled ? '关闭 MV' : '开启 MV'),
                    ),
                    onTap: widget.mvLoading
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            widget.onToggleMv?.call();
                          },
                  ),
                ),
              PressableScale(
                child: ListTile(
                  leading: Icon(
                    Icons.playlist_add,
                    color: scheme.primary,
                    size: 22,
                  ),
                  title: Text(tr('添加到歌单')),
                  onTap: () {
                    Navigator.pop(ctx);
                    showAddToPlaylistSheet(ctx, ref, [
                      importedSongFromQueueItem(c),
                    ]);
                  },
                ),
              ),
              // 横屏：行内已有桌面歌词快捷按钮（词），菜单里换成歌词调节入口
              if (MediaQuery.orientationOf(context) == Orientation.landscape)
                PressableScale(
                  child: ListTile(
                    leading: Icon(
                      Icons.tune_rounded,
                      color: scheme.primary,
                      size: 22,
                    ),
                    title: Text(tr('歌词调节')),
                    onTap: () {
                      Navigator.pop(ctx);
                      TraditionalPlayerLayoutState.showLyricAdjustMenu(
                        context,
                        ref,
                        hasRomaji: lyricsViewHasRomaji,
                      );
                    },
                  ),
                )
              else
                PressableScale(
                  child: ListTile(
                    enabled: !widget.mvEnabled,
                    leading: Icon(
                      Icons.closed_caption_outlined,
                      color: widget.mvEnabled
                          ? scheme.outline
                          : (lyricsEnabled
                                ? scheme.primary
                                : scheme.onSurfaceVariant),
                      size: 22,
                    ),
                    title: Text(tr('桌面歌词')),
                    trailing: Text(
                      lyricsEnabled ? tr('已开启') : tr('已关闭'),
                      style: TextStyle(
                        fontSize: 12,
                        color: widget.mvEnabled
                            ? scheme.outline
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      toggleFloatingLyrics(ctx, ref, lyricsEnabled);
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }

  Widget _sheetSegmentRow(
    BuildContext ctx, {
    required String label,
    required String current,
    required List<({String value, String label})> options,
    required ValueChanged<String> onSelected,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: SheetSegmentButton(
                    label: options[i].label,
                    selected: current == options[i].value,
                    onTap: () => onSelected(options[i].value),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _downloadActionItem(
    BuildContext context, {
    required bool isLocal,
    required bool dlActive,
    required bool dlDone,
    required VoidCallback onTap,
  }) {
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        iconSize: 28,
        tooltip: dlDone ? tr('已下载') : (dlActive ? tr('下载中') : tr('下载')),
        icon: StateSwapIcon(
          stateKey: (dlActive, dlDone),
          child: dlActive
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                )
              : themeSlotIcon(
                  ref,
                  'action.download',
                  fallback: dlDone
                      ? Icons.check_circle_outline
                      : Icons.download_outlined,
                  color: dlDone
                      ? const Color(0xFF07C160)
                      : Colors.white.withValues(alpha: 0.85),
                ),
        ),
        onPressed: onTap,
      ),
    );
  }

  Widget _qualityActionItem(
    BuildContext context, {
    required String? quality,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tr('音质'),
      child: PressableScale(
        pressScale: 0.88,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            alignment: Alignment.center,
            decoration: const BoxDecoration(shape: BoxShape.circle),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  qualityAbbr(quality),
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
                // 主题提供倍速/音效图时才出现；未启用主题时是零尺寸，观感不变。
                themeSlotWidget(
                  ref,
                  'player.speed',
                  size: 18,
                  fallback: const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionItem(
    BuildContext context, {
    required IconData icon,
    Widget? iconWidget,
    String? tooltip,
    bool active = false,
    Color? iconColor,
    bool enabled = true,
    required VoidCallback onTap,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        iconSize: 28,
        tooltip: tooltip,
        icon:
            iconWidget ??
            Icon(
              icon,
              color: enabled
                  ? (iconColor ??
                        (active
                            ? accent
                            : Colors.white.withValues(alpha: 0.85)))
                  : Colors.white.withValues(alpha: 0.32),
            ),
        onPressed: enabled ? onTap : null,
      ),
    );
  }
}
