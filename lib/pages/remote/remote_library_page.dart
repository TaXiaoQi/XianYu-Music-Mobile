import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/library/library_provider.dart';
import '../../src/remote/remote_library_service.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/core/app_colors.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';

part 'remote_library_page.source_card.dart';
part 'remote_library_page.source_editor.dart';
part 'remote_library_page.dir_browser.dart';

class RemoteLibraryPage extends ConsumerWidget {
  const RemoteLibraryPage({super.key, this.paneEmbedded = false});

  /// 横屏右容器详情面板专用：无自带顶栏，返回与标题交给壳层顶栏
  final bool paneEmbedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(remoteLibraryProvider);

    final fab = PressableScale(
      pressScale: 0.92,
      child: FloatingActionButton.extended(
        onPressed: () => _showSourceEditor(context, ref),
        icon: const Icon(Icons.add),
        label: Text(tr('添加 WebDAV 音乐库')),
      ),
    );
    final content = RepaintBoundary(
      child: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 10),
                child: Text(
                  tr('挂载 WebDAV 服务器上的音乐，同步后远程歌曲会加入本地曲库；播放时优先使用缓存，未缓存则在线流式播放'),
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (state.sources.isEmpty && !state.loading)
                _buildEmptyHint(context, ref, scheme)
              else
                for (final source in state.sources) _SourceCard(source: source),
            ],
          ),
        ],
      ),
    );
    if (paneEmbedded) {
      return Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        resizeToAvoidBottomInset: false,
        floatingActionButton: fab,
        body: content,
      );
    }
    return Scaffold(
      backgroundColor: appScaffoldBackground(context, ref),
      resizeToAvoidBottomInset: false,
      floatingActionButton: fab,
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(top: GlassTopBar.height(context)),
            child: content,
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopBar(
              leading: const BackButton(),
              title: Text(tr('远程音乐库 (WebDAV)')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyHint(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
  ) => Container(
    padding: const EdgeInsets.symmetric(vertical: 36),
    decoration: BoxDecoration(
      color: appCardFill(context, ref),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      children: [
        Icon(
          Icons.cloud_off_outlined,
          size: 44,
          color: scheme.outline.withValues(alpha: 0.6),
        ),
        const SizedBox(height: 12),
        Text(
          tr('还没有远程音乐库'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr('点击下方按钮添加 WebDAV 服务器'),
          style: TextStyle(fontSize: 12, color: scheme.outline),
        ),
      ],
    ),
  );

  Future<void> _showSourceEditor(
    BuildContext context,
    WidgetRef ref, {
    RemoteSourceInfo? editing,
  }) {
    return showSheetDialog<void>(
      context,
      (_) => _SourceEditorSheet(editing: editing),
    );
  }
}
