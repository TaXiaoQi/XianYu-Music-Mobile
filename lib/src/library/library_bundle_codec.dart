import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/json_safe.dart';

/// 曲库 bundle / 快照解析后的纯 JSON 结构（不依赖 `LibraryState` 或模型类，避免循环引用）。
typedef LibraryBundleJson = ({
  List<Map<String, dynamic>> songs,
  List<String> folders,
  List<Map<String, dynamic>> artists,
  List<Map<String, dynamic>> albums,
  List<Map<String, dynamic>> folderRoot,
  String hash,
});

const List<int> _snapshotMagicBytes = <int>[
  0x58, 0x59, 0x4C, 0x49, 0x42, 0x53, 0x30, 0x31, // XYLIBS01
];

/// 由库文件路径推导同目录快照路径。
String librarySnapshotPathForDb(String dbPath) =>
    p.join(p.dirname(dbPath), 'library_snapshot.bin');

/// 后台 isolate 中执行：解析二进制快照容器与五段 JSON。
LibraryBundleJson decodeLibrarySnapshotBytes(List<int> raw) {
  if (raw.length < 24) throw const FormatException('快照长度不足');
  for (var i = 0; i < _snapshotMagicBytes.length; i++) {
    if (raw[i] != _snapshotMagicBytes[i]) {
      throw const FormatException('快照 magic 不匹配');
    }
  }
  final data = ByteData.sublistView(Uint8List.fromList(raw));
  var pos = 8;
  final version = data.getUint32(pos, Endian.little);
  pos += 4;
  if (version != 1) throw FormatException('快照版本不支持: $version');
  final hashLen = data.getUint32(pos, Endian.little);
  pos += 4;
  if (pos + hashLen > raw.length) throw const FormatException('快照 hash 越界');
  final hash = utf8.decode(raw.sublist(pos, pos + hashLen));
  pos += hashLen;
  final sections = <String>[];
  for (var i = 0; i < 5; i++) {
    if (pos + 8 > raw.length) throw const FormatException('快照段越界');
    final len = data.getUint64(pos, Endian.little);
    pos += 8;
    if (len > raw.length - pos) throw const FormatException('快照内容越界');
    sections.add(utf8.decode(raw.sublist(pos, pos + len)));
    pos += len;
  }
  if (pos != raw.length) throw const FormatException('快照尾部多余数据');
  return decodeLibraryBundleJson(<String>[...sections, hash]);
}

/// 后台 isolate 中执行：`libraryLoadBundle` 返回的六段 JSON → 纯数据结构。
LibraryBundleJson decodeLibraryBundleJson(List<String> bundle) {
  if (bundle.length < 6) throw const FormatException('曲库 bundle 段数不足');
  List<Map<String, dynamic>> maps(String s) => jsonMapList(jsonDecode(s));
  return (
    songs: maps(bundle[0]),
    folders: [
      for (final e in maps(bundle[1]))
        if (jsonString(e['path']).isNotEmpty) jsonString(e['path']),
    ],
    artists: maps(bundle[2]),
    albums: maps(bundle[3]),
    folderRoot: maps(bundle[4]),
    hash: bundle[5],
  );
}
