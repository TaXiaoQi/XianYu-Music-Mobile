import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import '../../src/core/application_logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../src/auth/account_api.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/app_http.dart';
import '../../src/core/json_safe.dart';
import '../../src/core/media_assets.dart';
import '../../src/core/motion_photo.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/routes.dart' show coverPageRoute;
import '../../src/navigation/shell.dart';
import '../../src/theme/page_wallpaper.dart'
    show PageWallpaper, themeLibraryProvider;
import '../../src/widgets/custom_background.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/widgets/press_scale.dart';
part 'wallpaper_center_page.gallery.dart';
part 'wallpaper_center_page.upload.dart';
part 'wallpaper_center_page.downloads.dart';
part 'wallpaper_center_page.editor.dart';

part 'wallpaper_center_page.editor.ext1.dart';
part 'wallpaper_center_page.editor.ext2.dart';
part 'wallpaper_center_page.gallery.ext1.dart';

final ValueNotifier<int> _downloadsRevision = ValueNotifier<int>(0);

class WallpaperCenterPage extends ConsumerStatefulWidget {
  const WallpaperCenterPage({super.key, this.embedded = false});

  /// 横屏设置面板嵌入：裸内容（TabBar 行 + 页签视图），
  /// 标题/返回由面板宿主绘制
  final bool embedded;

  @override
  ConsumerState<WallpaperCenterPage> createState() =>
      _WallpaperCenterPageState();
}

class _WallpaperCenterPageState extends ConsumerState<WallpaperCenterPage>
    with HideMiniBar, TickerProviderStateMixin {
  late TabController _tab;
  bool _tabReady = false;
  bool? _lastLoggedIn;

  TabController _buildTab(bool loggedIn) =>
      TabController(length: loggedIn ? 4 : 1, vsync: this);

  PreferredSizeWidget get _tabBar => TabBar(
    controller: _tab,
    // 固定不滚动,tab 等宽平均分布(与主题中心同口径)
    isScrollable: false,
    // 嵌入面板时 TabBar 装进圆角玻璃胶囊，M3 默认底部分隔线会与
    // 胶囊下缘叠成两根线，关掉
    dividerColor: Colors.transparent,
    tabs: [
      if (_lastLoggedIn == true) ...[
        Tab(text: tr('壁纸广场')),
        Tab(text: tr('我的上传')),
        Tab(text: tr('我的下载')),
      ],
      Tab(text: tr('自定义壁纸')),
    ],
  );

  @override
  void dispose() {
    if (_tabReady) _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = ref.watch(authProvider.select((a) => a.isLoggedIn));
    if (!_tabReady || _lastLoggedIn != loggedIn) {
      // 登录态翻转需要重建 TabController（tab 数量变化）。旧控制器不能在
      // build 阶段同步 dispose：同帧渲染的旧 TabBar/TabBarView 状态仍持有
      // 它，dispose 会触发「used after being disposed」断言。推迟到帧末
      // （旧状态已卸载）再释放
      if (_tabReady) {
        final stale = _tab;
        WidgetsBinding.instance.addPostFrameCallback((_) => stale.dispose());
      }
      _tab = _buildTab(loggedIn);
      _tabReady = true;
      _lastLoggedIn = loggedIn;
    }
    final portraitFloating =
        MediaQuery.orientationOf(context) != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);
    // 横屏面板宿主顶栏覆盖式（悬浮/固定同构）：顶距自垫栏高（宿主标题
    // 带 + 自带 TabBar 行玻璃带），页签内容从带下穿过被实时模糊
    final panelBand = landscapePanelBand(context, ref);
    final topInset = widget.embedded
        // +14：Tab 胶囊带下移 6 + 上下内距 8，内容初屏不被胶囊压住
        ? panelBand + _tabBar.preferredSize.height + 14
        : (portraitFloating
              ? MediaQuery.paddingOf(context).top +
                    66 +
                    _tabBar.preferredSize.height +
                    6
              : 0.0);
    // 横屏面板嵌入：面板宿主画标题，页面画 TabBar 行 + 页签视图。
    // 覆盖式（悬浮/固定同构）：内容全屏铺，TabBar 行玻璃带贴在宿主
    // 标题带下沿
    if (widget.embedded) {
      return Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: TabBarView(
                controller: _tab,
                children: [
                  if (_lastLoggedIn == true) ...[
                    _WallpaperBrowseTab(topInset: topInset),
                    _MyUploadsTab(topInset: topInset),
                    _MyDownloadsTab(topInset: topInset),
                  ],
                  CustomWallpaperEditor(topInset: topInset),
                ],
              ),
            ),
          ),
          Positioned(
            top: panelBand + 6,
            left: 12,
            right: 12,
            child: GlassBand(
              // 搜索胶囊同款圆角玻璃胶囊；独立回读：宿主左列带先画，
              // 同组会复用其制备纹理
              sharedNavGroup: false,
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Material(color: Colors.transparent, child: _tabBar),
              ),
            ),
          ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          _tabHost(
            portraitFloating,
            topInset,
            RepaintBoundary(
              child: TabBarView(
                controller: _tab,
                children: [
                  if (_lastLoggedIn == true) ...[
                    _WallpaperBrowseTab(topInset: topInset),
                    _MyUploadsTab(topInset: topInset),
                    _MyDownloadsTab(topInset: topInset),
                  ],
                  CustomWallpaperEditor(topInset: topInset),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              leading: const BackButton(),
              title: Text(tr('壁纸中心')),
              bottom: _tabBar,
              bottomTabController: _tab,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabHost(bool floating, double topInset, Widget child) {
    if (floating) return Positioned.fill(child: RepaintBoundary(child: child));
    return Padding(
      padding: EdgeInsets.only(
        top: GlassTopBar.height(context, bottom: _tabBar),
      ),
      child: child,
    );
  }
}

extension _WallpaperPreviewPageStatePart2 on _WallpaperPreviewPageState {
  Future<void> _openCustomEditor(String path) async {
    if (!mounted) return;
    // 动态壁纸：静帧封面与视频双保留，编辑器内可像本地动态图一样切换展示形态
    var imagePath = path;
    String? videoPath;
    if (_hasVideo) {
      _setState(() => _busy = true);
      try {
        final poster = await _ensurePosterLocal();
        if (_isVideo) {
          if (poster != null) {
            imagePath = poster;
            videoPath = path;
          }
          // 封面拉取失败：退回纯视频模式（与旧行为一致）
        } else {
          // 默认展示图片：主文件是静帧，进入编辑器前补拉视频
          videoPath = await _ensureLocal(preferVideo: true, silent: true);
        }
      } catch (_) {
        videoPath = null;
      } finally {
        if (mounted) _setState(() => _busy = false);
      }
    }
    if (!mounted) return;
    final applied = await Navigator.of(context).push<bool?>(
      coverPageRoute<bool>(
        context,
        (_) => WallpaperCustomApplyPage(
          imagePath: imagePath,
          mediaType: _isVideo,
          videoPath: videoPath,
        ),
      ),
    );
    if (!mounted) return;
    if (applied == true) {
      Navigator.of(context).pop(true);
      return;
    }
    showXianYuToast(context, tr('请在自定义界面点击「保存并使用」完成应用'));
  }

  Future<Uint8List> consolidateBytes(HttpClientResponse res) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> _recordDownload(
    Map<String, dynamic> wallpaper,
    String localPath,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('xianyu_downloaded_wallpapers_v1');
      final list = raw == null
          ? <Map<String, dynamic>>[]
          : jsonMapList(jsonDecode(raw));
      list.removeWhere((m) => m['id'] == wallpaper['id']);
      list.insert(0, {
        ...wallpaper,
        'localPath': localPath,
        'downloadedAt': DateTime.now().toIso8601String(),
      });
      await prefs.setString(
        'xianyu_downloaded_wallpapers_v1',
        jsonEncode(list),
      );
    } catch (e) {
      AppLog.warn('wallpaper', '记录下载壁纸失败: $e');
    }
  }

  Widget _spinner({double size = 16}) => SizedBox(
    width: size,
    height: size,
    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
  );
}
