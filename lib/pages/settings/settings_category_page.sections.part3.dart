import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/system_ui.dart';
import '../../src/core/settings.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/navigation/shell.dart' show landscapeSettingsCategoryProvider;
import 'settings_category_page.dart';

extension SettingsCategoryPageSectionsPart3 on SettingsCategoryPageState {
  // ---- 下载 ----
  List<Widget> download(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      sectionHeader(context, tr('下载')),
      CardGroup(
        children: [
          if (PlatformCaps.supportsBatchMoveToPublicDir)
            buildTile(
              context,
              icon: Icons.drive_file_move_outline,
              title: tr('批量移动'),
              subtitle: tr('把下载的歌曲批量移动到手机公共目录（音乐/Documents 等）'),
              trailing: const SizedBox.shrink(),
              onTap: () => context.push('/download-move'),
            ),
          if (PlatformCaps.supportsCustomDownloadDir)
            buildTile(
              context,
              icon: Icons.folder_outlined,
              title: tr('下载路径'),
              trailing: Text(
                s?.downloadPath == null || s!.downloadPath.isEmpty
                    ? tr('默认')
                    : tr('自定义'),
              ),
              onTap: () => pickDownloadPath(context, ref, s),
            ),
          buildTile(
            context,
            icon: Icons.download_outlined,
            title: tr('下载音质'),
            trailing: Text(s?.downloadQuality ?? '320k'),
            onTap: () => pickQuality(context, ref, s, isOnline: false),
          ),
          buildTile(
            context,
            icon: Icons.movie_outlined,
            title: tr('MV 默认画质'),
            trailing: Text(
              mvQualityKeyLabel(s?.onlineDefaultMvQuality ?? '720p'),
            ),
            onTap: () => pickMvQuality(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.movie_creation_outlined,
            title: tr('MV 下载画质'),
            trailing: Text(mvQualityKeyLabel(s?.downloadMvQuality ?? '720p')),
            onTap: () => pickDownloadMvQuality(context, ref, s),
          ),
          switchTile(
            context,
            icon: Icons.lyrics_outlined,
            title: tr('下载独立歌词'),
            subtitle: tr('额外保存一份歌词文件，歌词默认已嵌入音频'),
            value: s?.downloadLyrics ?? false,
            onChanged: (v) => n.setDownloadLyrics(v),
          ),
          if (s?.downloadLyrics ?? false)
            buildTile(
              context,
              icon: Icons.format_align_left,
              title: tr('歌词格式'),
              trailing: Text(
                (s?.downloadLyricsFormat ?? 'lrc') == 'txt' ? 'TXT' : 'LRC',
              ),
              onTap: () => pickLyricsFormat(context, ref, s),
            ),
          buildTile(
            context,
            icon: Icons.graphic_eq,
            title: tr('歌词风格'),
            subtitle: tr('同时影响独立歌词与内嵌歌词'),
            trailing: Text(
              (s?.downloadLyricsStyle ?? 'word-by-word') == 'line-by-line'
                  ? tr('逐行')
                  : tr('内置逐字'),
            ),
            onTap: () => pickLyricsStyle(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.speed_outlined,
            title: tr('批量并发数'),
            trailing: Text('${s?.downloadConcurrency ?? 3}'),
            onTap: () => pickConcurrency(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.label_outline,
            title: tr('文件名样式'),
            trailing: Text(
              fileNameStyleLabel(s?.downloadFileNameStyle ?? 'artist-title'),
            ),
            onTap: () => pickFileNameStyle(context, ref, s),
          ),
          switchTile(
            context,
            icon: Icons.file_copy_outlined,
            title: tr('覆盖同名文件'),
            subtitle: tr('关闭时同名文件自动追加序号，避免覆盖'),
            value: s?.overwriteExisting ?? false,
            onChanged: (v) => n.setOverwriteExisting(v),
          ),
          buildTile(
            context,
            icon: Icons.download_done_outlined,
            title: tr('下载管理'),
            trailing: const SizedBox.shrink(),
            onTap: () => context.push('/download'),
          ),
        ],
      ),
      sectionHeader(context, tr('下载后嵌入')),
      CardGroup(
        children: [
          switchTile(
            context,
            icon: Icons.info_outline,
            title: tr('嵌入元数据'),
            value: s?.embedDownloadMetadata ?? true,
            onChanged: (v) => n.setEmbedDownloadMetadata(v),
          ),
          switchTile(
            context,
            icon: Icons.lyrics_outlined,
            title: tr('嵌入歌词'),
            subtitle: tr('将歌词数据写入音频文件'),
            value: s?.embedDownloadLyrics ?? true,
            onChanged: (v) => n.setEmbedDownloadLyrics(v),
          ),
          switchTile(
            context,
            icon: Icons.image_outlined,
            title: tr('嵌入封面'),
            value: s?.embedDownloadCover ?? true,
            onChanged: (v) => n.setEmbedDownloadCover(v),
          ),
        ],
      ),
    ];
  }

  // ---- 高级设置 ----
  List<Widget> advanced(
    BuildContext context,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      sectionHeader(context, tr('应用备份')),
      const AppBackupGroup(),
      sectionHeader(context, tr('日志')),
      const LogGroup(),
      // 预测返回为 Android 13+ 专属（iOS 侧滑返回由系统接管，无对应开关）
      if (PlatformCaps.isAndroid) ...[
        sectionHeader(context, tr('导航')),
        CardGroup(
          children: [
            switchTile(
              context,
              icon: Icons.arrow_back_outlined,
              title: tr('预测返回手势'),
              subtitle: tr('开启后所有页面支持安卓系统预测返回动画（需 Android 13+ 手势导航）'),
              value: s?.enablePredictiveBack ?? false,
              onChanged: (v) => _togglePredictiveBack(context, v, n),
            ),
          ],
        ),
      ],
    ];
  }

  /// 预测返回开关兜底：安卓 13 以下系统无 OnBackInvokedCallback 链路，
  /// 不给开并提示原因。
  Future<void> _togglePredictiveBack(
    BuildContext context,
    bool v,
    SettingsNotifier n,
  ) async {
    if (!v) {
      await n.setEnablePredictiveBack(false);
      return;
    }
    if (PlatformCaps.isAndroid && await SystemUiChannel.androidSdkInt() < 33) {
      if (context.mounted) showXianYuToast(context, tr('需要 Android 13+'));
      return;
    }
    await n.setEnablePredictiveBack(true);
  }

  /// 工具子页入口：横屏改挂设置右面板容器（/audio-convert 等已注册为
  /// 嵌入面板，导航栏管理同款），竖屏维持全屏路由推送
  void _openToolPanel(BuildContext context, String path) {
    if (MediaQuery.orientationOf(context) == Orientation.landscape) {
      ref.read(landscapeSettingsCategoryProvider.notifier).state = path;
    } else {
      context.push(path);
    }
  }

  List<Widget> tools(BuildContext context) {
    return [
      sectionHeader(context, tr('工具')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.autorenew,
            title: tr('音频格式转换'),
            subtitle: tr('批量转换 WAV / FLAC / MP3 / AAC / Opus 等'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/audio-convert'),
          ),
          buildTile(
            context,
            icon: Icons.content_cut,
            title: tr('音频剪辑'),
            subtitle: tr('截取音频区间，支持无损剪切 / 重编码'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/audio-trim'),
          ),
          buildTile(
            context,
            icon: Icons.lock_open_outlined,
            title: tr('QMC 文件解密'),
            subtitle: tr('解密 QQ 音乐加密文件 .qmcflac / .qmcmp3'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/qmc-decrypt'),
          ),
          buildTile(
            context,
            icon: Icons.drive_file_rename_outline,
            title: tr('批量重命名'),
            subtitle: tr('按模板批量重命名文件'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/batch-rename'),
          ),
        ],
      ),
    ];
  }
}
