part of 'library_page.dart';

const double _kPaneHeaderHeight = 48.0;

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(tr('重试')),
          ),
        ],
      ),
    );
  }
}

List<Song> _filterSortSongs((List<Song>, String, int, bool, bool) args) {
  final (songs, query, sortIdx, hideDuplicates, asc) = args;
  List<Song> result = songs;
  if (query.isNotEmpty) {
    result = result
        .where(
          (s) =>
              s.title.toLowerCase().contains(query) ||
              s.artist.toLowerCase().contains(query) ||
              s.album.toLowerCase().contains(query),
        )
        .toList();
  }
  if (hideDuplicates) {
    final seen = <String, String>{};
    result = result.where((s) {
      final key = '${s.title.toLowerCase()}|${s.artist.toLowerCase()}';
      if (seen.containsKey(key)) return false;
      seen[key] = s.path;
      return true;
    }).toList();
  }
  final copy = [...result];
  // 排序键预计算：中文按拼音 A-Z（compute 隔离内运行，不卡 UI）
  final titleKeys = {for (final s in copy) s.path: pinyinSortKey(s.title)};
  final artistKeys = {for (final s in copy) s.path: pinyinSortKey(s.artist)};
  final albumKeys = {for (final s in copy) s.path: pinyinSortKey(s.album)};

  switch (_SongSort.values[sortIdx]) {
    case _SongSort.title:
      copy.sort(
        (a, b) => asc
            ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
            : titleKeys[b.path]!.compareTo(titleKeys[a.path]!),
      );
    case _SongSort.artist:
      copy.sort((a, b) {
        final c = asc
            ? artistKeys[a.path]!.compareTo(artistKeys[b.path]!)
            : artistKeys[b.path]!.compareTo(artistKeys[a.path]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
                  : titleKeys[b.path]!.compareTo(titleKeys[a.path]!));
      });
    case _SongSort.album:
      copy.sort((a, b) {
        final c = asc
            ? albumKeys[a.path]!.compareTo(albumKeys[b.path]!)
            : albumKeys[b.path]!.compareTo(albumKeys[a.path]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
                  : titleKeys[b.path]!.compareTo(titleKeys[a.path]!));
      });
    case _SongSort.addedAt:
      break;
    case _SongSort.none:
      // 默认排序反向：手动/扫描序倒序展示
      if (!asc) {
        final reversed = copy.reversed.toList();
        copy
          ..clear()
          ..addAll(reversed);
      }
  }
  return copy;
}

String _songSortLabel(_SongSort s) => switch (s) {
  _SongSort.none => tr('默认排序'),
  _SongSort.title => tr('按 A-Z'),
  _SongSort.artist => tr('按歌手'),
  _SongSort.album => tr('按专辑'),
  _SongSort.addedAt => tr('按添加时间'),
};
