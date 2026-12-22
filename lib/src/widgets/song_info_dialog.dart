import '../core/json_safe.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../library/library_provider.dart';
import '../player/player_provider.dart';
import '../rust/api.dart';
// ignore: unused_import — LyricsStorageSource 由 music/types.dart 提供，
// 经 api.dart 无导出，需单独引入（见 frb 生成物结构）
import '../rust/music/types.dart' show LyricsStorageSource;

import '../ui/predictive_dialog_route.dart';
import '../ui/app_toast.dart';
import '../ui/press_scale.dart';
import '../i18n/i18n.dart';

Future<void> showSongInfoDialog(
  BuildContext context,
  WidgetRef ref,
  QueueItem item,
) async {
  await showPredictiveDialog<void>(
    context: context,
    builder: (ctx) =>
        _SongInfoDialog(item: item, editable: !item.isOnline, ref: ref),
  );
}

class _SongInfoDialog extends ConsumerStatefulWidget {
  const _SongInfoDialog({
    required this.item,
    required this.editable,
    required this.ref,
  });

  final QueueItem item;
  final bool editable;
  final WidgetRef ref;

  @override
  ConsumerState<_SongInfoDialog> createState() => _SongInfoDialogState();
}

enum _InfoMode { view, edit, lyrics }

class _SongInfoDialogState extends ConsumerState<_SongInfoDialog> {
  _InfoMode _mode = _InfoMode.view;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _detail;

  late final _titleCtrl = TextEditingController(text: widget.item.title);
  late final _artistCtrl = TextEditingController(text: widget.item.artist);
  late final _albumCtrl = TextEditingController(text: widget.item.album);
  final _trackCtrl = TextEditingController();
  final _discCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();

  final _lyricsCtrl = TextEditingController();
  LyricsStorageSource _lyricsSource = LyricsStorageSource.empty;
  String? _lyricsSourcePath;
  bool _lyricsLoaded = false;
  int? _localFileBytes;

  @override
  void initState() {
    super.initState();
    _loadDetail();
    _loadLocalFileStat();
  }

  Future<void> _loadLocalFileStat() async {
    final item = widget.item;
    if (item.isOnline || item.isCloud) return;
    try {
      final stat = await File(item.path).stat();
      if (!mounted || widget.item.path != item.path) return;
      final bytes = stat.type == FileSystemEntityType.file ? stat.size : null;
      if (bytes != null && mounted) setState(() => _localFileBytes = bytes);
    } catch (e) {
      AppLog.debug('ui', '读取音频文件大小失败: $e');
    }
  }

  Future<void> _loadDetail() async {
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      final json = await getSongDetail(dbPath: dbPath, path: widget.item.path);
      final j = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
      _trackCtrl.text = jsonString(j['trackNumber']);
      _discCtrl.text = jsonString(j['discNumber']);
      _yearCtrl.text = jsonString(j['year']);
      if (mounted) setState(() => _detail = j);
    } catch (e) {
      AppLog.warn('ui', '读取歌曲详情失败: $e');
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    _trackCtrl.dispose();
    _discCtrl.dispose();
    _yearCtrl.dispose();
    _lyricsCtrl.dispose();
    super.dispose();
  }

  Future<void> _enterLyricsMode() async {
    setState(() {
      _mode = _InfoMode.lyrics;
      _error = null;
    });
    if (!_lyricsLoaded) {
      try {
        final json = await getSongLyricsForEdit(path: widget.item.path);
        final j = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
        _lyricsCtrl.text = jsonString(j['lyrics']);
        _lyricsSource = LyricsStorageSource.values.firstWhere(
          (v) => v.name == jsonNullableString(j['source'])?.toLowerCase(),
          orElse: () => LyricsStorageSource.empty,
        );
        _lyricsSourcePath = jsonNullableString(j['sourcePath']);
        _lyricsLoaded = true;
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) {
          setState(() => _error = tr('读取歌词失败：{e}', {'e': e}));
        }
      }
    }
  }

  String _sourceLabel() {
    switch (_lyricsSource) {
      case LyricsStorageSource.embedded:
        return tr('内嵌歌词');
      case LyricsStorageSource.sidecar:
        return tr('侧车文件（LRC）');
      case LyricsStorageSource.empty:
        return tr('暂无歌词');
    }
  }

  Future<void> _saveLyrics() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await saveSongLyrics(
        path: widget.item.path,
        lyrics: _lyricsCtrl.text,
        source:
            _lyricsCtrl.text.trim().isEmpty &&
                _lyricsSource == LyricsStorageSource.empty
            ? LyricsStorageSource.embedded.name
            : _lyricsSource.name,
        sourcePath: _lyricsSourcePath,
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _mode = _InfoMode.view;
      });
      showXianYuToast(context, tr('歌词已保存'));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _saveTags() async {
    if (_saving) return;
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _error = tr('歌名不能为空'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      final payload = {
        'title': title,
        'artist': _artistCtrl.text.trim(),
        'album': _albumCtrl.text.trim(),
        if (_trackCtrl.text.trim().isNotEmpty)
          'trackNumber': _trackCtrl.text.trim(),
        if (_discCtrl.text.trim().isNotEmpty)
          'discNumber': _discCtrl.text.trim(),
        if (_yearCtrl.text.trim().isNotEmpty) 'year': _yearCtrl.text.trim(),
      };
      await saveSongInfo(
        dbPath: dbPath,
        path: widget.item.path,
        payloadJson: jsonEncode(payload),
      );
      widget.ref.read(libraryProvider.notifier).load();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _mode = _InfoMode.view;
      });
      showXianYuToast(context, tr('歌曲信息已保存'));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(switch (_mode) {
        _InfoMode.view => tr('歌曲信息'),
        _InfoMode.edit => tr('编辑歌曲信息'),
        _InfoMode.lyrics => tr('编辑歌词'),
      }),
      content: SizedBox(
        width: double.maxFinite,
        child: _mode == _InfoMode.view
            ? _buildView(scheme)
            : _mode == _InfoMode.edit
            ? _buildTagEditor(scheme)
            : _buildLyricsEditor(scheme),
      ),
      actions: _buildActions(scheme),
    );
  }

  List<Widget> _buildActions(ColorScheme scheme) {
    switch (_mode) {
      case _InfoMode.view:
        return [
          if (widget.editable)
            PressableScale(
              child: TextButton(
                onPressed: () => setState(() {
                  _mode = _InfoMode.edit;
                  _error = null;
                }),
                child: Text(tr('编辑信息')),
              ),
            ),
          if (widget.editable)
            PressableScale(
              child: TextButton(
                onPressed: _enterLyricsMode,
                child: Text(tr('编辑歌词')),
              ),
            ),
          PressableScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('关闭')),
            ),
          ),
        ];
      case _InfoMode.edit:
        return [
          PressableScale(
            child: TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
          ),
          PressableScale(
            child: FilledButton(
              onPressed: _saving ? null : _saveTags,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(tr('保存')),
            ),
          ),
        ];
      case _InfoMode.lyrics:
        return [
          PressableScale(
            child: TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
          ),
          PressableScale(
            child: FilledButton(
              onPressed: _saving ? null : _saveLyrics,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(tr('保存')),
            ),
          ),
        ];
    }
  }

  Widget _buildView(ColorScheme scheme) {
    final item = widget.item;

    String sizeText = '--';
    String quality = item.onlineQuality ?? '--';
    String pathText = item.path;
    String sourceText = tr('在线音源');

    if (item.isCloud) {
      sourceText = tr('网盘');
    } else if (!item.isOnline) {
      sourceText = tr('本地音乐');
      quality = tr('原始音质');
      final bytes = _localFileBytes;
      if (bytes != null) {
        sizeText = '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
        if (item.durationMs > 0) {
          final kbps = bytes * 8 ~/ item.durationMs;
          quality = '$kbps kbps';
        }
      }
      final ext = item.path.split('.').last.toLowerCase();
      if (ext.isNotEmpty && ext.length <= 5) {
        sourceText = tr('本地音乐 · {ext}', {'ext': ext.toUpperCase()});
      }
    } else if (item.path.startsWith('lx://')) {
      sourceText = tr('洛雪音源 · {source}', {'source': item.source ?? ''});
    } else {
      sourceText = tr('MusicFree 插件');
    }

    final duration = item.durationMs ~/ 1000;
    final durationText =
        '${(duration ~/ 60).toString().padLeft(2, '0')}:${(duration % 60).toString().padLeft(2, '0')}';

    final rows = <Widget>[
      _row(tr('标题'), item.title, scheme),
      _row(tr('歌手'), item.artist.isEmpty ? tr('未知歌手') : item.artist, scheme),
      _row(tr('专辑'), item.album.isEmpty ? tr('未知专辑') : item.album, scheme),
      _row(tr('时长'), durationText, scheme),
      _row(tr('来源'), sourceText, scheme),
      _row(tr('音质'), quality, scheme),
      _row(tr('大小'), sizeText, scheme),
    ];

    final detail = _detail;
    if (detail != null) {
      final genre = jsonNullableString(detail['genre']);
      final year = jsonNullableString(detail['year']);
      final track = jsonNullableString(detail['trackNumber']);
      final disc = jsonNullableString(detail['discNumber']);
      if (genre != null && genre.isNotEmpty) {
        rows.add(_row(tr('流派'), genre, scheme));
      }
      if (year != null && year.isNotEmpty) {
        rows.add(_row(tr('年份'), year, scheme));
      }
      if (track != null && track.isNotEmpty) {
        rows.add(_row(tr('音轨'), track, scheme));
      }
      if (disc != null && disc.isNotEmpty) {
        rows.add(_row(tr('碟号'), disc, scheme));
      }
    }

    if (detail != null) {
      final tech = <(String, String)>[];
      final sr = jsonNullableDouble(detail['sampleRate']);
      final bd = jsonNullableDouble(detail['bitDepth']);
      final br = jsonNullableDouble(detail['bitrate']);
      final fmt = jsonNullableString(detail['format'])?.trim();
      final container = jsonNullableString(detail['container'])?.trim();
      final codec = jsonNullableString(detail['codec'])?.trim();
      if (sr != null && sr > 0) tech.add((tr('采样率'), _fmtSampleRate(sr)));
      if (bd != null && bd > 0) tech.add((tr('位深'), '$bd bit'));
      if (br != null && br > 0) tech.add((tr('码率'), '$br kbps'));
      if (codec != null && codec.isNotEmpty) {
        tech.add((tr('编码'), codec.toUpperCase()));
      } else if (fmt != null && fmt.isNotEmpty) {
        tech.add((tr('编码'), fmt.toUpperCase()));
      }
      if (container != null && container.isNotEmpty) {
        tech.add((tr('封装'), container.toUpperCase()));
      }
      if (tech.isNotEmpty) {
        rows.add(_techHeader(scheme));
        for (final entry in tech) {
          rows.add(_row(entry.$1, entry.$2, scheme));
        }
      }
    }

    rows.add(_row(tr('路径'), pathText, scheme, selectable: true));

    if (_error != null) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _error!,
            style: TextStyle(color: scheme.error, fontSize: 12),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _buildTagEditor(ColorScheme scheme) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field(tr('标题'), _titleCtrl),
          const SizedBox(height: 10),
          _field(tr('歌手'), _artistCtrl),
          const SizedBox(height: 10),
          _field(tr('专辑'), _albumCtrl),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _field(tr('音轨号'), _trackCtrl, number: true)),
              const SizedBox(width: 10),
              Expanded(child: _field(tr('碟号'), _discCtrl, number: true)),
              const SizedBox(width: 10),
              Expanded(child: _field(tr('年份'), _yearCtrl, number: true)),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              tr('修改将写入音频文件标签（ID3/Vorbis/MP4）'),
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsEditor(ColorScheme scheme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              _lyricsLoaded ? _sourceLabel() : tr('读取歌词中…'),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 300,
          child: TextField(
            controller: _lyricsCtrl,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            decoration: InputDecoration(
              hintText: tr('[00:00.00] 歌词内容…'),
              border: const OutlineInputBorder(),
              isDense: true,
              enabled: !_saving,
            ),
            style: const TextStyle(fontSize: 12.5, height: 1.5),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _error!,
              style: TextStyle(color: scheme.error, fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController ctrl, {
    bool number = false,
  }) {
    return TextField(
      controller: ctrl,
      enabled: !_saving,
      keyboardType: number ? TextInputType.number : null,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      style: const TextStyle(fontSize: 13),
    );
  }
}

Widget _row(
  String label,
  String value,
  ColorScheme scheme, {
  bool selectable = false,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: selectable
              ? SelectableText(value, style: const TextStyle(fontSize: 12.5))
              : Text(value, style: const TextStyle(fontSize: 12.5)),
        ),
      ],
    ),
  );
}

Widget _techHeader(ColorScheme scheme) {
  return Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 2),
    child: Row(
      children: [
        Icon(Icons.memory_outlined, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 5),
        const Expanded(child: Divider(height: 1)),
        const SizedBox(width: 8),
        Text(
          tr('技术信息'),
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

String _fmtSampleRate(num v) {
  if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(2)} MHz';
  final k = v / 1000;
  return k == k.roundToDouble()
      ? '${k.round()} kHz'
      : '${k.toStringAsFixed(1)} kHz';
}
