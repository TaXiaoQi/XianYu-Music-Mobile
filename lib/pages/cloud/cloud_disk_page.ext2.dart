part of 'cloud_disk_page.dart';

extension _CloudDiskPageStatePart2 on _CloudDiskPageState {
  /// 面板头部：tab 行（均分 tab + 胶囊选中块，与收藏页面板同款；右侧
  /// 排序/批量入口 + 普通刷新图标）+ 来源 pill 横滑行；排序/批量从列表内
  /// 操作行上移至此（tab 右、刷新左），仅「全部」视图非搜索态显示；
  /// 固定态整体带底部分隔线，悬浮态 tab 行套收藏页同款玻璃胶囊条、
  /// 来源行裸排（pill 自带玻璃）
  Widget _buildPaneHeader(
    BuildContext context,
    Widget tabBar,
    bool floating, {
    required bool refreshing,
    required String query,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final showSortEntry = _viewTabCtrl.index == 0 && query.isEmpty;
    // 监听批量控制器：底部操作条「完成」退出时头部勾选态图标同步刷新
    final tabActions = ListenableBuilder(
      listenable: _batch,
      builder: (context, _) {
        final inBatch = _batch.batchMode;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showSortEntry) ...[
              Tooltip(
                message: _hideDuplicates ? tr('已隐藏重复歌曲') : tr('隐藏重复歌曲'),
                child: IconButton(
                  icon: Icon(
                    _hideDuplicates ? Icons.flip_to_front : Icons.flip_to_back,
                    color: _hideDuplicates ? scheme.primary : null,
                  ),
                  onPressed: _toggleDedup,
                ),
              ),
              IconButton(
                tooltip: inBatch ? tr('完成') : tr('批量'),
                onPressed: _toggleBatch,
                icon: Icon(
                  inBatch ? Icons.check_rounded : Icons.checklist_rounded,
                  size: 22,
                  color: inBatch ? scheme.primary : null,
                ),
              ),
              // 桌面端同款锚定排序下拉（非居中弹窗）
              SortMenuButton<_CloudSort>(
                options: [
                  for (final s in _CloudSort.values)
                    SortOption(value: s, label: _cloudSortLabel(s)),
                ],
                current: _sort,
                ascending: _sortAsc,
                isDirectional: _cloudSortDirectional,
                defaultAscending: _cloudSortDefaultAsc,
                onChanged: _applySort,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sort,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 2),
                      if (_sort != _CloudSort.none)
                        Icon(
                          Icons.arrow_drop_down,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
    // tab 行内容（不带高度）：悬浮态交给 FloatingTabPill 控高并注入胶囊
    // 指示块主题，内层严禁再包 Theme 覆盖 tabBarTheme——copyWith 传
    // tabBarTheme 是整体替换、且 Theme.of 在外层 context 立即求值，
    // 会抹掉胶囊回落下划线；固定态无胶囊可保，仅去 divider
    final tabBarRow = Row(
      children: [
        Expanded(
          child: floating
              ? tabBar
              : Theme(
                  data: Theme.of(context).copyWith(
                    tabBarTheme: Theme.of(
                      context,
                    ).tabBarTheme.copyWith(dividerColor: Colors.transparent),
                  ),
                  child: tabBar,
                ),
        ),
        tabActions,
        _buildRefreshAction(refreshing, floating: false),
        const SizedBox(width: 4),
      ],
    );
    // 来源 pill 行：与路由态头部 bottom 同款横滑行（内边距对齐 tab 行）
    final sourcesRow = SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: _buildSourceBar(horizontalPadding: 6),
      ),
    );
    if (floating) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 与收藏页面板同款胶囊条：均分 tab + 胶囊选中块
          // 玻璃水滴指示器要求 pill 只包纯 TabBar（指示器按 pill 宽均
          // 分 tab 槽），批量/排序/刷新按钮挪出 pill 右侧外挂
          Row(
            children: [
              Expanded(
                child: FloatingTabPill(controller: _viewTabCtrl, child: tabBar),
              ),
              tabActions,
              _buildRefreshAction(refreshing, floating: true),
              const SizedBox(width: 4),
            ],
          ),
          sourcesRow,
        ],
      );
    }
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.06)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: 48, child: tabBarRow),
          sourcesRow,
        ],
      ),
    );
  }

  Widget _buildBody(String query) {
    if (_sources.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_outlined,
              size: 48,
              color: scheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              tr('尚未绑定网盘'),
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                // 横屏：内嵌右容器详情面板；竖屏走路由
                if (useLandscape(ref)) {
                  ref.read(landscapeDetailProvider.notifier).state =
                      const LandscapeCloudManageDetail();
                } else {
                  context.push('/cloud');
                }
              },
              child: Text(tr('去绑定')),
            ),
          ],
        ),
      );
    }
    final ctrl = _pageCtrl;
    if (ctrl == null) {
      return _CloudSourceList(
        provider: _sources.first,
        query: query,
        viewTab: _viewTabCtrl.index,
        sort: _sort,
        sortAsc: _sortAsc,
        hideDuplicates: _hideDuplicates,
        inPane: widget.paneEmbedded,
        onSortChanged: _applySort,
        onToggleDedup: _toggleDedup,
        onToggleBatch: _toggleBatch,
        batch: _batch,
      );
    }
    return PageView.builder(
      controller: ctrl,
      onPageChanged: _onPageChanged,
      itemCount: _sources.length,
      itemBuilder: (context, i) => _CloudSourceList(
        provider: _sources[i],
        query: query,
        viewTab: _viewTabCtrl.index,
        sort: _sort,
        sortAsc: _sortAsc,
        hideDuplicates: _hideDuplicates,
        inPane: widget.paneEmbedded,
        onSortChanged: _applySort,
        onToggleDedup: _toggleDedup,
        onToggleBatch: _toggleBatch,
        batch: _batch,
      ),
    );
  }
}
