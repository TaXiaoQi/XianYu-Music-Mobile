import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../src/cloud/cloud_credentials_store.dart';
import '../../src/cloud/cloud_folder_selection_store.dart';
import '../../src/cloud/cloud_provider.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_types.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/bounded_cache.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/settings.dart';
import '../../src/library/ios_folder_channel.dart';
import '../../src/library/library_provider.dart';
import '../../src/library/ohos_folder_channel.dart';
import '../../src/library/saf_channel.dart';
import '../../src/library/scan_settings_provider.dart';
import '../../src/remote/remote_library_service.dart';
import '../../src/navigation/routes.dart' show coverPageRoute;
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/floating_search_bar.dart' show FloatingGlassSurface;
import '../../src/player/player_provider.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/widgets/predictive_dialog_route.dart';
import '../../src/widgets/press_scale.dart';
import '../settings/folder_picker_page.dart';
import 'song_list_page.dart';
import '../../src/i18n/i18n.dart';
part 'library_folder_page.actions.dart';
part 'library_folder_page.cards.dart';
part 'library_folder_page.views.dart';

part 'library_folder_page.cards.scan.dart';

class LibraryFolderPage extends ConsumerStatefulWidget {
  const LibraryFolderPage({super.key, this.embedded = false});

  /// 横屏音乐库容器内嵌（右侧容器）模式：不显示自带顶栏/返回键，
  /// 顶部偏移跟随壳层全局顶栏（与 LibraryPage 的 pane 头部同口径）。
  final bool embedded;

  @override
  ConsumerState<LibraryFolderPage> createState() => _LibraryFolderPageState();
}

class _LibraryFolderPageState extends ConsumerState<LibraryFolderPage>
    with HideMiniBar {
  void _pageSetState(VoidCallback fn) => setState(fn);
  final Set<String> _expanded = {};
  bool _scanning = false;
  bool _adding = false;

  int _lastDuration = 60;

  /// 「按文件大小过滤」开启时使用的阈值（MB）。
  double _lastFileSizeMb = 1;

  /// 横屏右列当前展示的网盘（null = 本地已扫描目录树）：
  /// 点左列网盘项内嵌展示已选文件夹，对齐桌面端树形态，不跳全屏浏览器
  MapEntry<CloudProvider, CloudAccount>? _cloudDrive;

  /// 已选文件夹版本号：选择器保存/移除后 +1，左列计数与右列列表据此刷新
  int _cloudRev = 0;

  String? get _cloudDriveKey {
    final d = _cloudDrive;
    return d == null ? null : '${d.key.id}|${d.value.accountId}';
  }

  void _toggleCloudDrive(MapEntry<CloudProvider, CloudAccount>? e) =>
      setState(() => _cloudDrive = e);

  void _onCloudFoldersChanged() => setState(() => _cloudRev++);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(libraryProvider.notifier).checkSafFolderAuthorization();
      }
    });
    Future.microtask(_seedSandboxFolders);
  }

  // 必须与 Rust `SUPPORTED_LIBRARY_EXTENSIONS` 保持一致：
  // 少一种会让文件"看得见却永远扫不进来"，多一种（如 wma）则永远解析失败。
  static const _audioExts = [
    'aac',
    'aif',
    'aiff',
    'ape',
    'dff',
    'dsf',
    'flac',
    'm4a',
    'm4b',
    'mp3',
    'mp4',
    'oga',
    'ogg',
    'opus',
    'wav',
    'wv',
    'mgg',
    'mgg0',
    'mggl',
    'mflac',
    'mflac0',
    'qmc0',
    'qmc2',
    'qmc3',
    'qmcflac',
    'qmcogg',
  ];

  @override
  Widget build(BuildContext context) {
    final root = ref.watch(libraryProvider.select((s) => s.folderRoot));
    final lost = ref.watch(
      libraryProvider.select((s) => s.unauthorizedFolders),
    );
    final foldersAsync = ref.watch(scanFoldersProvider);
    // select 两字段：任一无关设置 setter 不再重建整页 tiles 树
    final (minDuration, minFileSizeMb) = ref.watch(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.libraryMinDurationSeconds ?? 0,
          s.valueOrNull?.libraryMinFileSizeMb ?? 0.0,
        ),
      ),
    );

    final tiles = <Widget>[];
    _buildNodes(context, root, tiles);

    if (widget.embedded) {
      // 嵌入横屏音乐库右侧容器：横竖屏都渲染 pane 布局（pane 仅在横屏挂载，
      // 竖屏旋转时壳层会关闭 pane 并走路由回退）
      return _buildLandscape(
        context,
        embedded: true,
        root: root,
        lost: lost,
        foldersAsync: foldersAsync,
        minDuration: minDuration,
        minFileSizeMb: minFileSizeMb,
        tiles: tiles,
      );
    }

    return LandscapeGate(
      portrait: _buildPortrait(
        context,
        root: root,
        lost: lost,
        foldersAsync: foldersAsync,
        minDuration: minDuration,
        minFileSizeMb: minFileSizeMb,
        tiles: tiles,
      ),
      landscape: _buildLandscape(
        context,
        root: root,
        lost: lost,
        foldersAsync: foldersAsync,
        minDuration: minDuration,
        minFileSizeMb: minFileSizeMb,
        tiles: tiles,
      ),
    );
  }

  static const double _kPaneHeaderHeight = 48.0;
}

extension _LibraryFolderPageNodes on _LibraryFolderPageState {
  void _buildNodes(
    BuildContext context,
    List<FolderNodeData> nodes,
    List<Widget> out,
  ) {
    for (final n in nodes) {
      final hasChildren = n.children.isNotEmpty || n.childCount > 0;
      final isExpanded = _expanded.contains(n.path);
      out.add(
        _FolderTile(
          node: n,
          hasChildren: hasChildren,
          isExpanded: isExpanded,
          onToggle: () {
            _pageSetState(() {
              if (isExpanded) {
                _expanded.remove(n.path);
              } else {
                _expanded.add(n.path);
              }
            });
          },
          onOpen: () {
            if (n.songCount > 0) {
              // 横屏：内嵌右容器详情面板；竖屏走路由
              if (useLandscape(ref)) {
                ref
                    .read(landscapeDetailProvider.notifier)
                    .state = LandscapeSongListDetail(
                  title: n.name,
                  loader: () =>
                      ref.read(libraryProvider.notifier).songsByFolder(n.path),
                );
              } else {
                context.push(
                  '/song-list',
                  extra: SongListArgs(
                    title: n.name,
                    loader: () => ref
                        .read(libraryProvider.notifier)
                        .songsByFolder(n.path),
                  ),
                );
              }
            }
          },
          onImport: () => _importAsPlaylist(n),
        ),
      );
      if (isExpanded && n.children.isNotEmpty) {
        _buildNodes(context, n.children, out);
      }
    }
  }
}

class _FolderTile extends StatelessWidget {
  final FolderNodeData node;
  final bool hasChildren;
  final bool isExpanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final VoidCallback onImport;
  const _FolderTile({
    required this.node,
    required this.hasChildren,
    required this.isExpanded,
    required this.onToggle,
    required this.onOpen,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    final tile = ListTile(
      leading: const Icon(Icons.folder),
      title: Text(
        node.name.isNotEmpty ? node.name : node.path.split('/').last,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        tr('{n} 首', {'n': node.songCount}),
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasChildren)
            IconButton(
              icon: AnimatedRotation(
                turns: isExpanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.expand_more),
              ),
              onPressed: onToggle,
            ),
          if (node.songCount > 0)
            IconButton(icon: const Icon(Icons.play_arrow), onPressed: onOpen),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, size: 20),
            tooltip: tr('更多'),
            onSelected: (action) {
              if (action == 'import') onImport();
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'import',
                enabled: node.songCount > 0,
                child: Text(tr('导入为歌单')),
              ),
            ],
          ),
        ],
      ),
      onTap: hasChildren ? onToggle : onOpen,
    );
    return PressableScale(child: tile);
  }
}
