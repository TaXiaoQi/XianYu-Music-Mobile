part of 'online_detail_page.dart';

extension _OnlineDetailPageStatePart2 on _OnlineDetailPageState {
  void _songActions(int index) {
    final source = _source;
    if (source == null) return;
    final item = _queueItemOf(_songs[index]);
    showSongActionsSheet(
      context,
      ref: ref,
      item: item,
      onPlay: () => _play(index),
    );
  }

  Widget _buildSongList() {
    final scheme = Theme.of(context).colorScheme;
    final m = ListMetrics.ofRef(ref);
    final favorites = ref.watch(favoritesProvider);
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_songs.isEmpty) {
      return Center(
        child: Text(
          _sourceMissing ? tr('音源不可用') : tr('暂无歌曲'),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) {
              _loadSongs();
            }
            return false;
          },
          child: ListView.separated(
            controller: _songScroll,
            padding: EdgeInsets.only(
              top: 6,
              bottom: MediaQuery.paddingOf(context).bottom + 100,
            ),
            itemCount: _songs.length + 1,
            separatorBuilder: (_, _) => const SizedBox.shrink(),
            itemBuilder: (context, i) {
              if (i == _songs.length) {
                if (_isEnd) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Text(
                        tr('已经到底啦'),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                }
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }
              final r = _songs[i];
              final item = _queueItem(i);
              final isFav = item != null && favorites.contains(item.path);
              return _stagger.wrap(
                i,
                _rowShell(
                  i,
                  _queueItemOf(r).path,
                  Builder(
                    builder: (rowContext) {
                      BuildContext? coverCtx;
                      final q = _queueItemOf(r);
                      final g = songRowPlay(
                        ref,
                        onPlay: () async {
                          final ok = await launchFlyCover(
                            rowContext,
                            coverContext: coverCtx,
                            coverSize: m.songCover,
                            vPad: m.vPad,
                            networkUrl: r.img,
                            radius: m.songRadius,
                          );
                          if (ok) _play(i);
                        },
                      );
                      return g.wrap(
                        CoverRow(
                          cover: Builder(
                            builder: (c) {
                              coverCtx = c;
                              return OnlineCover(
                                url: r.img,
                                size: m.songCover,
                                radius: m.songRadius,
                              );
                            },
                          ),
                          onTap: g.onTap,
                          onLongPress: () => _songActions(i),
                          verticalPadding: m.vPad,
                          title: Text(
                            r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: m.titleSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            r.singer.isEmpty
                                ? r.albumName
                                : '${r.singer} · ${r.albumName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: m.subtitleSize,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(
                                  isFav
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  size: 20,
                                  color: isFav
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                tooltip: tr('收藏'),
                                onPressed: () => _toggleFavorite(i),
                              ),
                              IconButton(
                                icon: const Icon(Icons.more_horiz, size: 22),
                                color: scheme.onSurfaceVariant,
                                tooltip: tr('更多'),
                                onPressed: () => _songActions(i),
                              ),
                              // 来源标与时长上下叠放（收藏页同款行尾）
                              SongTrailingMeta(
                                path: q.path,
                                isOnline: true,
                                source: r.source,
                                pluginId: widget.args.pluginId,
                                durationText: r.interval.isNotEmpty
                                    ? r.interval
                                    : null,
                                fontSize: m.subtitleSize,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
        SongListScrollFabs(
          controller: _songScroll,
          paths: [for (final r in _songs) _queueItemOf(r).path],
          rowTopOf: (i) => 6 + i * (m.songCover + 2 * m.vPad),
          itemExtent: m.songCover + 2 * m.vPad,
          bottom: MediaQuery.paddingOf(context).bottom + 100 + 8,
          right: 12,
        ),
      ],
    );
  }

  /// 行首槽位：序号/播放标识（桌面端同款），在线详情不可拖拽
  Widget _rowShell(int i, String songPath, Widget row) => Stack(
    children: [
      Padding(padding: const EdgeInsets.only(left: 34), child: row),
      Positioned(
        left: 8,
        top: 0,
        bottom: 0,
        width: 36,
        child: Center(
          child: SongRowLeading(index: i, songPath: songPath),
        ),
      ),
    ],
  );

  Widget _buildAlbumList(ColorScheme scheme) {
    if (_albums.isEmpty) {
      return Center(
        child: Text(
          tr('暂无专辑'),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    final m = ListMetrics.ofRef(ref);
    return ListView.separated(
      padding: EdgeInsets.only(
        top: 6,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      itemCount: _albums.length,
      separatorBuilder: (_, _) => const SizedBox.shrink(),
      itemBuilder: (context, i) {
        final album = _albums[i];
        return CoverRow(
          cover: OnlineCover(
            url: album.coverUrl,
            size: m.songCover,
            radius: m.songRadius,
          ),
          title: Text(
            album.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: m.titleSize,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: album.artist.isEmpty
              ? null
              : Text(
                  album.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: m.subtitleSize,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
          verticalPadding: m.vPad,
          trailing: Icon(
            Icons.chevron_right,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () {
            final args = OnlineDetailArgs(
              type: OnlineDetailType.album,
              pluginId: album.pluginId,
              title: album.name,
              subtitle: album.artist,
              coverUrl: album.coverUrl,
              raw: album.raw,
            );
            // 横屏：二级面板内替换当前详情（歌手→专辑）；竖屏走原路由
            if (useLandscape(ref)) {
              ref.read(landscapeDetailProvider.notifier).state =
                  LandscapeOnlineDetail(args);
              return;
            }
            context.push('/online-detail', extra: args);
          },
        );
      },
    );
  }

  Widget _buildIntro(ColorScheme scheme) {
    if (!_introLoaded) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_intro.isEmpty) {
      return Center(
        child: Text(
          tr('暂无简介'),
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text(
          _intro,
          style: TextStyle(
            fontSize: 14,
            height: 1.8,
            color: scheme.onSurface.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
  }
}
