part of 'library_page.dart';

extension _LibraryPageStatePart2 on _LibraryPageState {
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

  Widget _buildSearchResults(double topInset) {
    final result = _searchResult;
    if (result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (result.isEmpty) {
      return Center(child: Text(tr('没有找到相关歌曲')));
    }
    return SongsListView(
      songs: result,
      highlight: _query,
      enableScrollFabs: true,
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.paddingOf(context).bottom,
      ),
      onPlay: (list, i) => ref
          .read(playerProvider.notifier)
          .playQueue(list.map((s) => s.toQueueItem()).toList(), startIndex: i),
    );
  }

  Widget _buildPaneHeader(
    BuildContext context,
    Widget tabBar,
    bool floating, {
    required bool showSwitch,
    required bool inDownloadTab,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // 行内容（不带高度）：悬浮态交给 FloatingTabPill 控高并注入胶囊指示
    // 块主题，内层严禁再包 Theme 覆盖 tabBarTheme——copyWith 传 tabBarTheme
    // 是整体替换、且 Theme.of 在外层 context 立即求值，会抹掉胶囊回落
    // 下划线；固定态无胶囊可保，仅去 divider
    Widget themed(Widget child) => floating
        ? child
        : Theme(
            data: Theme.of(context).copyWith(
              tabBarTheme: Theme.of(
                context,
              ).tabBarTheme.copyWith(dividerColor: Colors.transparent),
            ),
            child: child,
          );
    final switchRow = themed(_buildMainSwitchTabBar());
    final tabRow = Row(
      children: [
        Expanded(child: themed(tabBar)),
        _buildSongsActions(context),
        const SizedBox(width: 4),
      ],
    );
    if (floating) {
      // 悬浮态两行各套收藏页同款玻璃胶囊条，行间留 10 间距；
      // 切到下载时 tab 行（含曲库动作）整行隐藏，右容器内嵌下载管理
      // 玻璃水滴指示器要求 pill 只包纯 TabBar（指示器按 pill 宽均分
      // tab 槽），曲库动作按钮挪出 pill 右侧外挂（FloatingSearchTopBar
      // 同款 action 布局）
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSwitch) ...[
            FloatingTabPill(controller: _mainTabCtrl, child: switchRow),
            if (!inDownloadTab) const SizedBox(height: 10),
          ],
          if (!inDownloadTab)
            Row(
              children: [
                Expanded(
                  child: FloatingTabPill(controller: _tab, child: tabBar),
                ),
                _buildSongsActions(context),
                const SizedBox(width: 4),
              ],
            ),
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
          if (showSwitch)
            SizedBox(height: _kPaneHeaderHeight, child: switchRow),
          if (!inDownloadTab)
            SizedBox(height: _kPaneHeaderHeight, child: tabRow),
        ],
      ),
    );
  }
}
