import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../pages/library/song_list_page.dart';
import '../../pages/home/online_detail_page.dart';
import '../../pages/search/search_page.dart';
import 'shell.dart';

extension ShellScaffoldStatePart2 on ShellScaffoldState {
  void handleMetricsChanged() {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null || !mounted) return;
    final size = view.physicalSize / view.devicePixelRatio;
    final landscape = size.width >= size.height * 1.05;
    final noti = ref.read(isLandscapeProvider.notifier);
    if (noti.state != landscape) {
      noti.state = landscape;
    }
    final flipped =
        lastPhysicalLandscape != null && lastPhysicalLandscape != landscape;
    lastPhysicalLandscape = landscape;
    if (!flipped) return;

    // 横竖屏切换会重建/迁移部分页面；先释放后层账号等输入框的残留焦点，
    // 避免 IME 在播放页因尺寸变化被重新拉起。
    FocusManager.instance.primaryFocus?.unfocus();

    if (!landscape) {
      final lib = ref.read(landscapeLibraryProvider);
      final playlist = ref.read(landscapePlaylistOpenProvider);
      final searchOpen = ref.read(landscapeSearchOpenProvider);
      final searchResults = ref.read(landscapeSearchResultsProvider);
      final download = ref.read(landscapeDownloadOpenProvider);
      final account = ref.read(landscapeAccountOpenProvider);
      final content = ref.read(landscapeContentPathProvider);
      final detail = ref.read(landscapeDetailProvider);
      void closeAll() {
        ref.read(landscapeLibraryProvider.notifier).state = null;
        ref.read(landscapeSearchOpenProvider.notifier).state = false;
        ref.read(landscapeSearchResultsProvider.notifier).state = false;
        ref.read(landscapeDownloadOpenProvider.notifier).state = false;
        ref.read(landscapeAccountOpenProvider.notifier).state = false;
        ref.read(landscapePlaylistOpenProvider.notifier).state = null;
        ref.read(landscapeContentPathProvider.notifier).state = null;
        ref.read(landscapeDetailProvider.notifier).state = null;
      }

      final back = rotateBackPath;
      rotateBackPath = null;
      closeAll();
      final top = ShellScaffoldState.routerTopPath(
        shellRouter.routerDelegate.currentConfiguration,
      );
      final onShell = ShellScaffoldState.isRootPathOf(top);
      final onSettings = top == '/settings';
      if (onSettings && kLandscapeSettingPaths.contains(back)) {
        final category = ref.read(landscapeSettingsCategoryProvider);
        context.push(category ?? back!);
      } else if (onShell) {
        if (lib != null) {
          const libRoutes = [
            '/library',
            '/cloud-disk',
            '/favorites',
            '/recent',
            '/playlists',
            '/library/folders',
          ];
          context.push(libRoutes[lib.clamp(0, libRoutes.length - 1)]);
        } else if (searchOpen) {
          context.push(searchResults ? '/search/result' : '/search');
        } else if (content != null) {
          context.push(content);
        } else if (detail != null) {
          // 二级详情恢复为竖屏路由页（网盘分组无对应路由，退回网盘页）
          switch (detail) {
            case LandscapeSongListDetail d:
              context.push(
                '/song-list',
                extra: SongListArgs(title: d.title, loader: d.loader),
              );
            case LandscapeOnlineDetail d:
              context.push('/online-detail', extra: d.args);
            case LandscapeCloudGroupDetail _:
              context.push('/cloud-disk');
            case LandscapeFolderPickerDetail _:
              context.push('/library/folders');
            case LandscapeRemoteLibraryDetail _:
              context.push('/remote-library');
            case LandscapeCloudManageDetail _:
              context.push('/cloud');
            case LandscapeCloudPickerDetail d:
              context.push(
                '/cloud/folder-picker/${d.providerId}?account=${d.accountId}',
              );
          }
        } else if (playlist != null) {
          context.push('/playlist/$playlist');
        } else if (download) {
          context.push('/download');
        } else if (account) {
          context.push('/account');
        }
      }
      return;
    }
    final path = ShellScaffoldState.routerTopPath(
      shellRouter.routerDelegate.currentConfiguration,
    );
    const libRoutes = [
      '/library',
      '/cloud-disk',
      '/favorites',
      '/recent',
      '/playlists',
      '/library/folders',
    ];
    if (path == '/search' || path == '/search/result') {
      rotateBackPath = path;
      ref.read(landscapeSearchOpenProvider.notifier).state = true;
      ref.read(landscapeSearchResultsProvider.notifier).state =
          path == '/search/result';
      while (context.canPop()) {
        context.pop();
      }
    } else if (kLandscapeSettingPaths.contains(path)) {
      rotateBackPath = path;
      ref.read(landscapeSettingsCategoryProvider.notifier).state = path;
      final hasSettingsBelow = shellRouter
          .routerDelegate
          .currentConfiguration
          .matches
          .any((m) => m is RouteMatch && m.matchedLocation == '/settings');
      if (hasSettingsBelow) {
        context.pop();
      } else {
        context.go('/settings');
      }
    } else if (libRoutes.contains(path)) {
      rotateBackPath = path;
      deferLibPaneMount();
      ref.read(landscapeLibraryProvider.notifier).state = libRoutes.indexOf(
        path,
      );
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/home/daily' ||
        path == '/home/toplists' ||
        path == '/home/recommend-sheets' ||
        path == '/leaderboard') {
      rotateBackPath = path;
      ref.read(landscapeContentPathProvider.notifier).state = path;
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/download') {
      rotateBackPath = path;
      ref.read(landscapeDownloadOpenProvider.notifier).state = true;
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/account') {
      rotateBackPath = path;
      ref.read(landscapeAccountOpenProvider.notifier).state = true;
      while (context.canPop()) {
        context.pop();
      }
    } else if (path.startsWith('/playlist/')) {
      rotateBackPath = path;
      ref.read(landscapePlaylistOpenProvider.notifier).state = path
          .split('/')
          .last;
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/song-list' || path == '/online-detail') {
      // 竖屏打开的二级详情旋进横屏：转二级面板（载荷从路由 extra 取）
      final extra = shellRouter.routerDelegate.currentConfiguration.extra;
      if (extra is SongListArgs) {
        ref.read(landscapeDetailProvider.notifier).state =
            LandscapeSongListDetail(title: extra.title, loader: extra.loader);
      } else if (extra is OnlineDetailArgs) {
        ref.read(landscapeDetailProvider.notifier).state =
            LandscapeOnlineDetail(extra);
      }
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/remote-library') {
      rotateBackPath = path;
      ref.read(landscapeDetailProvider.notifier).state =
          const LandscapeRemoteLibraryDetail();
      while (context.canPop()) {
        context.pop();
      }
    } else if (path == '/cloud') {
      rotateBackPath = path;
      ref.read(landscapeDetailProvider.notifier).state =
          const LandscapeCloudManageDetail();
      while (context.canPop()) {
        context.pop();
      }
    } else if (path.startsWith('/cloud/folder-picker/')) {
      rotateBackPath = path;
      // _routerTopPath 只含 path 无 query，account 从完整 uri 取
      final account = shellRouter
          .routerDelegate
          .currentConfiguration
          .uri
          .queryParameters['account'];
      ref
          .read(landscapeDetailProvider.notifier)
          .state = LandscapeCloudPickerDetail(
        providerId: path.split('/').last,
        accountId: account ?? '',
      );
      while (context.canPop()) {
        context.pop();
      }
    } else if (!ShellScaffoldState.noRotateRedirectPaths.contains(path) &&
        path != '/settings') {
      rotateBackPath = path;
      while (context.canPop()) {
        context.pop();
      }
    }
  }
}
