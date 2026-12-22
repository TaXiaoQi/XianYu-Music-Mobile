part of 'cloud_disk_page.dart';

extension _CloudDiskPageStatePart1 on _CloudDiskPageState {
  void _toggleDedup() => _setState(() => _hideDuplicates = !_hideDuplicates);

  /// 切来源/切视图即退出批量（选中集合不跨来源/视图残留）
  void _exitBatchIfNeeded() {
    if (_batch.batchMode) {
      _batch.exit();
      if (mounted) _setState(() {});
    }
  }

  void _onSearchChanged(String v) => _setState(() => _query = v.trim());

  void _clearSearch() {
    _searchCtrl.clear();
    _setState(() => _query = '');
  }

  Future<void> _loadSortPrefs() async {
    final (idx, asc) = await PageSortPrefs.load('cloud-disk');
    if (!mounted) return;
    _setState(() {
      _sort = _CloudSort.values[idx.clamp(0, _CloudSort.values.length - 1)];
      _sortAsc = asc;
    });
  }

  /// 应用排序（锚定下拉选中后回调），作用于「全部」列表
  void _applySort(_CloudSort type, bool asc) {
    if (type == _sort && asc == _sortAsc) return;
    _setState(() {
      _sort = type;
      _sortAsc = asc;
    });
    unawaited(
      guardFuture(
        PageSortPrefs.save('cloud-disk', type.index, asc),
        tag: 'lib/pages/cloud/cloud_disk_page.ext1.dart:38',
      ),
    );
  }

  /// 进入/退出批量模式（操作行右按钮）
  void _toggleBatch() {
    _setState(() {
      if (_batch.batchMode) {
        _batch.exit();
      } else {
        _batch.enter();
      }
    });
  }

  /// 批量模式下拦截系统返回：先退批量再退页（与本地页同款）
  Widget withBatchPop(Widget child) => PopScope(
    canPop: !_batch.batchMode,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) {
        _setState(() => _batch.exit());
      }
    },
    child: child,
  );

  Future<void> _applySources(List<CloudProvider> bound) async {
    // 相对顺序沿用音源管理页的拖拽排序（sortIndex 越小越靠前）
    final prefs = await PluginPreferences.getCloudSources();
    final indexed = <(int, CloudProvider)>[
      for (var i = 0; i < bound.length; i++)
        (prefs[bound[i].id]?.sortIndex ?? (1 << 30) + i, bound[i]),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final sources = indexed.map((e) => e.$2).toList();
    if (!mounted) return;
    ref
        .read(cloudDiskCacheProvider.notifier)
        .prune(sources.map((p) => p.id).toSet());
    _setState(() {
      _sources = sources;
      if (!sources.any((p) => p.id == _selectedId)) {
        _selectedId = sources.isEmpty ? '' : sources.first.id;
      }
      for (final p in sources) {
        _sourceKeys[p.id] ??= GlobalKey();
      }
      _sourceKeys.removeWhere((id, _) => !sources.any((p) => p.id == id));
      // 来源集合变化即重建控制器对齐选中页（绑定/解绑是低频操作）
      _pageCtrl?.dispose();
      _pageCtrl = null;
      if (sources.length > 1) {
        final idx = sources.indexWhere((p) => p.id == _selectedId);
        _pageCtrl = PageController(initialPage: idx < 0 ? 0 : idx);
      }
    });
    if (_selectedId.isNotEmpty) {
      unawaited(
        guardFuture(
          ref.read(cloudDiskCacheProvider.notifier).load(_selectedId),
          tag: 'lib/pages/cloud/cloud_disk_page.ext1.dart:98',
        ),
      );
    }
  }

  void _onPageChanged(int index) {
    if (!mounted || index < 0 || index >= _sources.length) return;
    final id = _sources[index].id;
    if (id == _selectedId) return;
    _exitBatchIfNeeded();
    _setState(() => _selectedId = id);
    unawaited(
      guardFuture(
        ref.read(cloudDiskCacheProvider.notifier).load(id),
        tag: 'lib/pages/cloud/cloud_disk_page.ext1.dart:113',
      ),
    );
    _ensureVisible(id);
  }

  void _onSourceTap(String id) {
    final idx = _sources.indexWhere((p) => p.id == id);
    if (idx < 0) return;
    if (id != _selectedId) {
      _exitBatchIfNeeded();
      _setState(() => _selectedId = id);
      unawaited(
        guardFuture(
          ref.read(cloudDiskCacheProvider.notifier).load(id),
          tag: 'lib/pages/cloud/cloud_disk_page.ext1.dart:128',
        ),
      );
      final ctrl = _pageCtrl;
      if (ctrl != null && ctrl.hasClients) {
        ctrl.animateToPage(
          idx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.fastLinearToSlowEaseIn,
        );
      }
    }
    _ensureVisible(id);
  }

  void _ensureVisible(String id) {
    final ctx = _sourceKeys[id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastLinearToSlowEaseIn,
        alignment: 0.5,
      );
    }
  }

  // 与本地页顶栏同款的搜索输入框
  Widget _buildSearchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 40,
      child: TextField(
        controller: _searchCtrl,
        onChanged: _onSearchChanged,
        textInputAction: TextInputAction.search,
        style: TextStyle(fontSize: 14.5, color: scheme.onSurface),
        decoration: InputDecoration(
          hintText: tr('搜索歌曲、歌手、专辑'),
          hintStyle: TextStyle(fontSize: 14.5, color: scheme.onSurfaceVariant),
          prefixIcon: Icon(
            Icons.search,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 40,
            minHeight: 40,
          ),
          suffixIcon: _query.isNotEmpty
              ? InkWell(
                  onTap: _clearSearch,
                  child: Icon(
                    Icons.close,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : null,
          suffixIconConstraints: const BoxConstraints(
            minWidth: 40,
            minHeight: 40,
          ),
          isDense: true,
          filled: true,
          fillColor: isDark ? const Color(0x14FFFFFF) : const Color(0x14000000),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 0,
            horizontal: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  /// 来源 pill 横滑行：固定态内边距 14、悬浮态 2、面板态 6（对齐各行头）
  Widget _buildSourceBar({double horizontalPadding = 14}) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        children: [
          for (final p in _sources)
            Padding(
              key: _sourceKeys[p.id],
              padding: const EdgeInsets.only(right: 8),
              child: FloatingSourcePill(
                name: p.displayName,
                selected: p.id == _selectedId,
                onTap: () => _onSourceTap(p.id),
              ),
            ),
        ],
      ),
    );
  }

  /// 刷新入口：面板 tab 行内为普通图标（内嵌胶囊条不画红底），
  /// floating 走玻璃胶囊钮（竖屏路由态顶栏）
  Widget _buildRefreshAction(bool refreshing, {required bool floating}) {
    final scheme = Theme.of(context).colorScheme;
    final loading = SizedBox(
      width: 18,
      height: 18,
      child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
    );
    if (floating) {
      return PressableScale(
        pressScale: 0.88,
        child: XianyuIconButton(
          icon: refreshing ? null : Icons.refresh,
          iconChild: refreshing ? loading : null,
          tooltip: tr('刷新'),
          color: scheme.primary,
          onTap: refreshing
              ? null
              : () => ref
                    .read(cloudDiskCacheProvider.notifier)
                    .load(_selectedId, force: true),
        ),
      );
    }
    // 面板 tab 行内嵌玻璃胶囊条：普通图标，不再画红色圆底
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        tooltip: tr('刷新'),
        icon: refreshing ? loading : const Icon(Icons.refresh),
        onPressed: refreshing
            ? null
            : () => ref
                  .read(cloudDiskCacheProvider.notifier)
                  .load(_selectedId, force: true),
      ),
    );
  }
}
