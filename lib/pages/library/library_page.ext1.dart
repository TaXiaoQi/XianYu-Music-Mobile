part of 'library_page.dart';

extension _LibraryPageStatePart1 on _LibraryPageState {
  void _setMainTab(int i) {
    if (_mainTab == i) return;
    _setState(() => _mainTab = i);
    // 批量模式是本地曲库专属，切到下载时退出
    if (i == 1 && _batch.batchMode) _batch.exit();
  }

  Widget _buildMainSwitchTabBar() {
    return TabBar(
      controller: _mainTabCtrl,
      onTap: _setMainTab,
      isScrollable: false,
      tabs: [
        Tab(text: tr('本地')),
        Tab(text: tr('下载')),
      ],
    );
  }

  Future<void> _loadSortPrefs() async {
    final (idx, asc) = await PageSortPrefs.load('library');
    if (!mounted) return;
    final sort = _SongSort.values[idx.clamp(0, _SongSort.values.length - 1)];
    _setState(() {
      _sort = sort;
      _sortAsc = asc;
    });
    // 曲库可能尚未加载完：非默认档先算一次，数据到达后由 build 内
    // listen 重算兜底
    if ((sort != _SongSort.none || _hideDuplicates) &&
        ref.read(libraryProvider).songs.isNotEmpty) {
      _runFilter();
    }
  }

  void _onBatchChanged() {
    if (!_batch.batchMode) {
      ref.read(batchBarLiftProvider.notifier).state = 0;
    }
  }

  void _onTabChanged() {
    if (!_tab.indexIsChanging) {
      _setState(() {});
    }
  }

  void _onCriteriaChanged() {
    _setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), _runFilter);
  }

  Future<void> _runFilter() async {
    final gen = ++_req;
    final songs = ref.read(libraryProvider).songs;
    final out = await compute(_filterSortSongs, (
      songs,
      '',
      _sort.index,
      _hideDuplicates,
      _sortAsc,
    ));
    if (!mounted || gen != _req) return;
    _setState(() => _result = out);
  }

  void _applySort(_SongSort type, bool asc) {
    _sort = type;
    _sortAsc = asc;
    unawaited(
      guardFuture(
        PageSortPrefs.save('library', type.index, asc),
        tag: 'lib/pages/library/library_page.ext1.dart:75',
      ),
    );
    _onCriteriaChanged();
  }

  void _showStats(BuildContext context, LibraryState lib) {
    final total = lib.songs.length;
    final durationMs = lib.songs.fold<int>(
      0,
      (sum, s) => sum + s.duration * 1000,
    );
    final formatMap = <String, int>{};
    for (final s in lib.songs) {
      final f = s.format.isEmpty ? tr('未知') : s.format.toUpperCase();
      formatMap[f] = (formatMap[f] ?? 0) + 1;
    }
    final formats = formatMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    showSheetDialog<void>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('曲库统计'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            _StatRow(label: tr('歌曲总数'), value: '$total 首'),
            _StatRow(label: tr('总时长'), value: _fmtDuration(durationMs)),
            _StatRow(label: tr('歌手'), value: '${lib.artists.length} 位'),
            _StatRow(label: tr('专辑'), value: '${lib.albums.length} 张'),
            _StatRow(label: tr('文件夹'), value: '${lib.folders.length} 个'),
            if (formats.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final f in formats)
                _StatRow(label: f.key, value: '${f.value} 首'),
            ],
            const SizedBox(height: 8),
            Icon(
              Icons.info_outline,
              size: 14,
              color: Theme.of(ctx).colorScheme.outline,
            ),
            const SizedBox(height: 4),
            Text(
              tr('统计基于本地曲库'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(ctx).colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtDuration(int ms) {
    final sec = (ms / 1000).round();
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    if (h > 0) return '$h 小时 $m 分钟';
    return '$m 分钟';
  }

  Widget _buildSongsActions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (PlatformCaps.showsLibraryAddEntry) ...[
          IconButton(
            tooltip: tr('文件夹'),
            // 横屏音乐库容器内：切换右侧容器到文件夹管理页；竖屏走路由
            onPressed: ref.watch(landscapeLibraryProvider) != null
                ? () => ref.read(landscapeLibraryProvider.notifier).state = 5
                : () => context.push('/library/folders'),
            icon: const Icon(Icons.add, size: 22),
          ),
          const SizedBox(width: 2),
        ],
        Tooltip(
          message: _hideDuplicates ? tr('已隐藏重复歌曲') : tr('隐藏重复歌曲'),
          child: IconButton(
            icon: Icon(
              _hideDuplicates ? Icons.flip_to_front : Icons.flip_to_back,
              color: _hideDuplicates ? scheme.primary : null,
            ),
            onPressed: () {
              _hideDuplicates = !_hideDuplicates;
              _onCriteriaChanged();
            },
          ),
        ),
        IconButton(
          icon: const Icon(Icons.bar_chart),
          tooltip: tr('曲库统计'),
          onPressed: () => _showStats(context, ref.read(libraryProvider)),
        ),
        // ListenableBuilder 跟随批量控制器：enter/exit 不走页面 setState，
        // 按钮图标与回调需自行监听刷新，否则闭包持旧 inBatch 再点只会
        // 重复 enter（批量无法点击退出）
        ListenableBuilder(
          listenable: _batch,
          builder: (context, _) {
            final inBatch = _batch.batchMode;
            return IconButton(
              // 图标与网盘页面板 tab 行批量钮统一（checklist/check 切换）
              icon: Icon(
                inBatch ? Icons.check_rounded : Icons.checklist_rounded,
                size: 22,
                color: inBatch ? scheme.primary : null,
              ),
              tooltip: inBatch ? tr('完成') : tr('批量'),
              onPressed: () => inBatch ? _batch.exit() : _batch.enter(),
            );
          },
        ),
        const SizedBox(width: 2),
        // 桌面端同款锚定排序下拉（非居中弹窗）
        SortMenuButton<_SongSort>(
          options: [
            for (final s in _SongSort.values)
              SortOption(value: s, label: _songSortLabel(s)),
          ],
          current: _sort,
          ascending: _sortAsc,
          isDirectional: _songSortDirectional,
          defaultAscending: _songSortDefaultAsc,
          onChanged: _applySort,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 2),
                if (_sort != _SongSort.none)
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
    );
  }

  void _onSearchChanged(String v) {
    _setState(() => _query = v.trim().toLowerCase());
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 160), _runSearch);
  }

  Future<void> _runSearch() async {
    final gen = ++_searchReq;
    final q = _query;
    final songs = ref.read(libraryProvider).songs;
    if (q.isEmpty) {
      if (mounted) _setState(() => _searchResult = null);
      return;
    }
    final out = await compute(_filterSortSongs, (
      songs,
      q,
      _SongSort.none.index,
      false,
      true,
    ));
    if (!mounted || gen != _searchReq) return;
    _setState(() => _searchResult = out);
  }

  void _clearSearch() {
    _searchCtrl.clear();
    _searchDebounce?.cancel();
    _setState(() {
      _query = '';
      _searchResult = null;
    });
  }
}
