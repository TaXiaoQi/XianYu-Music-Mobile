import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../i18n/i18n.dart';
import '../cloud/cloud_credentials_store.dart';
import '../plugin/plugin_provider.dart';
import '../theme/theme_icon.dart';
import '../ui/glass_settings.dart';
import '../ui/press_scale.dart';

class PageSearchBarBottom extends StatelessWidget
    implements PreferredSizeWidget {
  const PageSearchBarBottom({super.key, required this.onTap, this.onRecognize});

  final VoidCallback onTap;

  final VoidCallback? onRecognize;

  @override
  Size get preferredSize => const Size.fromHeight(58);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
      child: PageSearchBar(onTap: onTap, onRecognize: onRecognize),
    );
  }
}

class PageSearchBar extends ConsumerWidget {
  const PageSearchBar({super.key, required this.onTap, this.onRecognize});

  final VoidCallback onTap;

  final VoidCallback? onRecognize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    return PressableScale(
      pressScale: 0.92,
      child: Material(
        color: searchBoxFill(context, ref),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 44,
            padding: const EdgeInsets.fromLTRB(18, 0, 6, 0),
            child: Row(
              children: [
                themeSlotIcon(
                  ref,
                  'entry.search',
                  fallback: Icons.search,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('搜索歌曲、歌手、专辑'),
                    style: TextStyle(
                      fontSize: 14,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
                // 识曲入口：有启用插件或已绑定网盘任一即显示——
                // 识别结果可经插件在线匹配，也可在网盘曲库内命中
                if (onRecognize != null)
                  ListenableBuilder(
                    listenable: ref.read(cloudCredentialsStoreProvider),
                    builder: (context, _) {
                      if (!(hasPlugin ||
                          ref
                              .read(cloudCredentialsStoreProvider)
                              .hasAnyBound)) {
                        return const SizedBox.shrink();
                      }
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 8),
                          PressableScale(
                            pressScale: 0.88,
                            child: GestureDetector(
                              onTap: onRecognize,
                              behavior: HitTestBehavior.opaque,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFFEC4141,
                                  ).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: themeSlotIcon(
                                  ref,
                                  'entry.mic',
                                  fallback: Icons.mic_none,
                                  size: 17,
                                  color: const Color(0xFFEC4141),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
