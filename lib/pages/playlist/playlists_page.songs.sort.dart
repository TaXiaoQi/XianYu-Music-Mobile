part of 'playlists_page.dart';

enum _PlaylistSort {
  custom,
  titleAsc,
  titleDesc,
  nameAsc,
  nameDesc,
  artistAsc,
  artistDesc,
  addedAtAsc,
  addedAtDesc,
}

bool _playlistSortIsDesc(_PlaylistSort sort) => switch (sort) {
  _PlaylistSort.titleDesc ||
  _PlaylistSort.nameDesc ||
  _PlaylistSort.artistDesc ||
  _PlaylistSort.addedAtDesc => true,
  _ => false,
};

/// 排序档归并为排序下拉的维度档（升序作代表）
_PlaylistSort _playlistSortDimension(_PlaylistSort sort) => switch (sort) {
  _PlaylistSort.titleAsc || _PlaylistSort.titleDesc => _PlaylistSort.titleAsc,
  _PlaylistSort.nameAsc || _PlaylistSort.nameDesc => _PlaylistSort.nameAsc,
  _PlaylistSort.artistAsc ||
  _PlaylistSort.artistDesc => _PlaylistSort.artistAsc,
  _PlaylistSort.addedAtAsc ||
  _PlaylistSort.addedAtDesc => _PlaylistSort.addedAtAsc,
  _PlaylistSort.custom => _PlaylistSort.custom,
};

/// 下拉维度档 + 方向 → 完整排序档（自定义档无方向）
_PlaylistSort _playlistSortFromDimension(_PlaylistSort dim, bool asc) =>
    switch (dim) {
      _PlaylistSort.titleAsc =>
        asc ? _PlaylistSort.titleAsc : _PlaylistSort.titleDesc,
      _PlaylistSort.nameAsc =>
        asc ? _PlaylistSort.nameAsc : _PlaylistSort.nameDesc,
      _PlaylistSort.artistAsc =>
        asc ? _PlaylistSort.artistAsc : _PlaylistSort.artistDesc,
      _PlaylistSort.addedAtAsc =>
        asc ? _PlaylistSort.addedAtAsc : _PlaylistSort.addedAtDesc,
      _ => _PlaylistSort.custom,
    };

int _playlistSortCompare(_PlaylistSort sort, ImportedSong a, ImportedSong b) {
  switch (sort) {
    case _PlaylistSort.titleAsc || _PlaylistSort.titleDesc:
      final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return _playlistSortIsDesc(sort) ? -c : c;
    case _PlaylistSort.artistAsc || _PlaylistSort.artistDesc:
      final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      return _playlistSortIsDesc(sort) ? -c : c;
    case _PlaylistSort.nameAsc || _PlaylistSort.nameDesc:
      String base(ImportedSong s) {
        var v = s.path.split('/').last;
        if (v.contains('\\')) v = v.split('\\').last;
        return v;
      }

      final c = base(a).toLowerCase().compareTo(base(b).toLowerCase());
      return _playlistSortIsDesc(sort) ? -c : c;
    case _PlaylistSort.addedAtAsc || _PlaylistSort.addedAtDesc:
      final aa = a.addedAt?.millisecondsSinceEpoch;
      final bb = b.addedAt?.millisecondsSinceEpoch;
      if (aa == null && bb == null) return 0;
      if (aa == null) return 1; // 旧数据无时间戳沉底（不随方向翻转）
      if (bb == null) return -1;
      final c = aa.compareTo(bb);
      return _playlistSortIsDesc(sort) ? -c : c;
    case _PlaylistSort.custom:
      return 0;
  }
}

PopupMenuItem<_PlaylistSort> _playlistSortItem(
  BuildContext context, {
  required _PlaylistSort value,
  required String label,
  required _PlaylistSort? current,
}) => CheckedPopupMenuItem(
  value: value,
  checked: current == value,
  child: Text(tr(label)),
);

/// 排序菜单项（桌面端同款交互）：当前档显示方向箭头，点击反向；
/// 未选中的档点击进入默认向（descDefault：添加时间新→旧，文本档升序）
PopupMenuItem<_PlaylistSort> _sortDimensionItem(
  BuildContext context, {
  required _PlaylistSort asc,
  required _PlaylistSort desc,
  required String label,
  required _PlaylistSort? current,
  bool descDefault = false,
}) {
  final isAsc = current == asc;
  final isDesc = current == desc;
  final scheme = Theme.of(context).colorScheme;
  return PopupMenuItem(
    value: isAsc
        ? desc
        : isDesc
        ? asc
        : (descDefault ? desc : asc),
    child: Row(
      children: [
        Expanded(child: Text(tr(label))),
        if (isAsc || isDesc)
          Icon(
            isDesc ? Icons.arrow_downward : Icons.arrow_upward,
            size: 15,
            color: scheme.primary,
          ),
      ],
    ),
  );
}

/// 歌单行时长显示（秒 → m:ss）
String _fmtPlaylistDuration(int secs) {
  final t = secs <= 0 ? 0 : secs;
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

QueueItem _queueItemFromImported(ImportedSong song) {
  if (song.isLocal) {
    return QueueItem(
      path: song.path,
      title: song.title,
      artist: song.artist,
      album: song.album,
      durationMs: song.duration * 1000,
    );
  }
  final songJson = <String, dynamic>{
    'pluginId': song.pluginId,
    'source': song.source,
    'format': song.format,
    'musicInfo': song.musicInfo,
  };
  return QueueItem(
    path: song.path,
    title: song.title,
    artist: song.artist,
    album: song.album,
    durationMs: song.duration * 1000,
    coverUrl: song.coverUrl,
    onlineSongJson: jsonEncodeSafe(songJson),
    onlineQuality: '320k',
  );
}
