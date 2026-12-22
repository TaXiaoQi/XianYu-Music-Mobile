import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../src/core/platform_caps.dart';
import '../../src/security/app_lock.dart';
import '../../src/core/settings.dart';
import '../../src/player/cast_provider.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/widgets/dlna_device_dialog.dart';
import '../../src/navigation/shell.dart' show landscapeSettingsCategoryProvider;
import 'desktop_link_page.dart';
import 'settings_category_page.dart';

extension SettingsCategoryPageSections on SettingsCategoryPageState {
  List<Widget> buildItems(
    BuildContext context,
    WidgetRef ref,
    SettingsCategory category,
    AppSettings? settings,
    SettingsNotifier notifier,
    bool exclusivePlaying,
  ) {
    switch (category) {
      case SettingsCategory.general:
        return _general(context, ref, settings, notifier);
      case SettingsCategory.appearance:
        return _appearance(context, ref, settings, notifier);
      case SettingsCategory.lyrics:
        return lyrics(context, ref, settings, notifier);
      case SettingsCategory.playback:
        return playback(context, ref, settings, notifier, exclusivePlaying);
      case SettingsCategory.download:
        return download(context, ref, settings, notifier);
      case SettingsCategory.tools:
        return tools(context);
      case SettingsCategory.watch:
        return buildWatchSection(context, ref, settings, notifier);
      case SettingsCategory.dlna:
        return _dlna(context, ref, settings, notifier);
      case SettingsCategory.desktop:
        return [const DesktopLinkSection()];
      case SettingsCategory.advanced:
        return advanced(context, settings, notifier);
    }
  }

  // ---- DLNA 投放 ----
  List<Widget> _dlna(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      sectionHeader(context, tr('DLNA 投放')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.cast_outlined,
            title: tr('选择设备投放'),
            subtitle: tr('将当前播放投送到电视、音箱等 DLNA 设备'),
            trailing: const SizedBox.shrink(),
            onTap: () => showDlnaDeviceDialog(context, ref),
          ),
        ],
      ),
      sectionHeader(context, tr('DLNA 渲染器')),
      CardGroup(
        children: [
          Builder(
            builder: (ctx) {
              final dlnaCast = ref.watch(dlnaCastProvider);
              return switchTile(
                context,
                icon: Icons.album_outlined,
                title: tr('接收其它设备投屏'),
                subtitle: dlnaCast.rendererRunning
                    ? tr('运行中 · 端口 {port}', {
                        'port': dlnaCast.rendererPort.toString(),
                      })
                    : tr('开启后本机作为 DLNA 设备出现在局域网，其它 App 可直接投歌到本端'),
                value: s?.dlnaRendererEnabled ?? false,
                onChanged: (v) async {
                  await n.setDlnaRendererEnabled(v);
                  await ref
                      .read(dlnaCastProvider.notifier)
                      .applyRendererSetting();
                },
              );
            },
          ),
          buildTile(
            context,
            icon: Icons.badge_outlined,
            title: tr('设备名称'),
            subtitle: tr('投送端看到的名字'),
            trailing: Text(
              (s?.dlnaRendererName ?? '').trim().isEmpty
                  ? tr('弦予音乐-移动端')
                  : s!.dlnaRendererName.trim(),
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => editDlnaRendererName(context, ref),
          ),
        ],
      ),
      sectionHeader(context, tr('说明')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.info_outline,
            title: tr('同一局域网'),
            subtitle: tr('接收设备需与手机连接同一 Wi-Fi；播放页分享面板中也可发起投放'),
            trailing: const SizedBox.shrink(),
            showChevron: false,
          ),
        ],
      ),
    ];
  }

  // ---- 常规 ----
  List<Widget> _general(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      sectionHeader(context, tr('语言')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.language_outlined,
            title: tr('语言'),
            trailing: Text(languageLabel(s?.language ?? AppLanguage.system)),
            onTap: () => pickLanguage(context, ref, s),
          ),
        ],
      ),
      sectionHeader(context, tr('反馈')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.vibration_outlined,
            title: tr('触觉反馈力度'),
            subtitle: tr('点击底部导航等操作的手感震动强度'),
            trailing: Text(hapticLabel(s?.hapticStrength ?? 1)),
            onTap: () => pickHaptic(context, ref, s),
          ),
        ],
      ),
      if (PlatformCaps.supportsInAppUpdate) ...[
        sectionHeader(context, tr('检测更新')),
        CardGroup(
          children: [
            buildTile(
              context,
              icon: Icons.system_update_alt_outlined,
              title: tr('检测更新模式'),
              subtitle: tr('启动时自动检查 App 更新'),
              trailing: Text(updateModeLabel(s?.updateCheckMode ?? 'startup')),
              onTap: () => pickUpdateCheckMode(context, ref, s),
            ),
          ],
        ),
      ],
      sectionHeader(context, tr('系统')),
      CardGroup(
        children: [
          if (PlatformCaps.isIOS)
            switchTile(
              context,
              icon: Icons.lock_outline,
              title: tr('应用锁'),
              subtitle: tr('打开或切回软件时需 Face ID / 触控 ID 验证'),
              value: s?.appLockEnabled ?? false,
              onChanged: (v) async {
                if (v) {
                  // 开启前先验证一次：确认生物识别可用，避免开了锁却解不开
                  final ok = await AppLock.authenticate(reason: '验证以开启应用锁');
                  if (!ok) {
                    if (context.mounted) {
                      showXianYuToast(context, tr('验证未通过，未开启应用锁'));
                    }
                    return;
                  }
                }
                await n.setAppLockEnabled(v);
              },
            ),
          switchTile(
            context,
            icon: Icons.screen_lock_rotation_outlined,
            title: tr('保持屏幕常亮'),
            value: s?.keepScreenOn ?? true,
            onChanged: (v) => n.setKeepScreenOn(v),
          ),
        ],
      ),
      sectionHeader(context, tr('列表显示')),
      CardGroup(
        children: [
          switchTile(
            context,
            icon: Icons.vertical_align_top_outlined,
            title: tr('显示回到顶部按钮'),
            subtitle: tr('歌曲列表滚动后显示返回顶部的悬浮按钮'),
            value: s?.enableScrollToTopButton ?? true,
            onChanged: (v) => n.setEnableScrollToTopButton(v),
          ),
        ],
      ),
      sectionHeader(context, tr('存储空间')),
      const StorageSettingsGroup(),
    ];
  }

  // ---- 外观 ----
  List<Widget> _appearance(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      sectionHeader(context, tr('主题')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.palette_outlined,
            title: tr('主题模式'),
            trailing: themeLabel(s),
            onTap: () => pickThemeMode(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.color_lens_outlined,
            title: tr('主题色'),
            trailing: ColorDot(color: Color(s?.accentColor ?? 0xFFEC4141)),
            onTap: () => pickAccentColor(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.palette_outlined,
            title: tr('主题中心'),
            subtitle: tr('导入主题包并应用图标、贴纸与组件色块'),
            trailing: const SizedBox.shrink(),
            // 横屏嵌在设置面板里：切面板内容；竖屏路由页：正常 push
            onTap: widget.embedded
                ? () =>
                      ref
                              .read(landscapeSettingsCategoryProvider.notifier)
                              .state =
                          '/theme'
                : () => context.push('/theme'),
          ),
          buildTile(
            context,
            icon: Icons.wallpaper_outlined,
            title: tr('壁纸中心'),
            subtitle: tr('自定义背景与动态壁纸'),
            trailing: const SizedBox.shrink(),
            onTap: widget.embedded
                ? () =>
                      ref
                              .read(landscapeSettingsCategoryProvider.notifier)
                              .state =
                          '/wallpaper'
                : () => context.push('/wallpaper'),
          ),
          buildTile(
            context,
            icon: Icons.view_list_outlined,
            title: tr('列表大小'),
            subtitle: tr('歌曲 / 歌手 / 专辑 / 歌单列表项尺寸'),
            trailing: Text(listSizeLabel(s?.listSize ?? ListSize.medium)),
            onTap: () => pickListSize(context, ref, s),
          ),
          buildTile(
            context,
            icon: Icons.text_fields_outlined,
            title: tr('字体大小'),
            subtitle: tr('跟随系统缩放，或选择应用内固定字号'),
            trailing: Text(fontSizeLabel(s?.fontSize ?? AppFontSize.system)),
            onTap: () => pickFontSize(context, ref, s),
          ),
          if (s?.uiScaleUnified ?? true)
            buildTile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('样式大小'),
              subtitle: tr('整套界面统一缩放，适配不同屏幕'),
              trailing: Text(uiScaleLabel(s?.uiScaleIndex ?? 1)),
              onTap: () => pickUiScale(context, ref, s),
            )
          else ...[
            buildTile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('竖屏样式大小'),
              subtitle: tr('整套界面统一缩放，适配不同屏幕'),
              trailing: Text(uiScaleLabel(s?.uiScaleIndex ?? 1)),
              onTap: () => pickUiScale(context, ref, s),
            ),
            buildTile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('横屏样式大小'),
              subtitle: tr('横屏单独使用的界面缩放'),
              trailing: Text(uiScaleLabel(s?.uiScaleIndexLandscape ?? 1)),
              onTap: () => pickUiScale(context, ref, s, landscape: true),
            ),
          ],
          switchTile(
            context,
            icon: Icons.screen_rotation_alt_outlined,
            title: tr('横竖屏统一调整'),
            subtitle: tr('横竖屏共用同一档样式大小，关闭后分别设置'),
            value: s?.uiScaleUnified ?? true,
            onChanged: (v) =>
                n.setUiScaleUnified(v, inheritFrom: s?.uiScaleIndex ?? 1),
          ),
        ],
      ),
      sectionHeader(context, tr('材质')),
      CardGroup(
        children: [
          switchTile(
            context,
            icon: Icons.blur_on_outlined,
            title: tr('毛玻璃材质'),
            subtitle: tr('顶栏、底栏与播放条透明磨砂质感，关闭时回退纯色'),
            value: s?.frostedGlass ?? false,
            onChanged: (v) => n.setFrostedGlass(v),
          ),
          if (s?.frostedGlass ?? false)
            buildTile(
              context,
              icon: Icons.tune_outlined,
              title: tr('毛玻璃效果'),
              subtitle: tr('调整毛玻璃模糊强度'),
              trailing: Text(switch (s?.frostedGlassLevel ??
                  FrostedGlassLevel.medium) {
                FrostedGlassLevel.strongest => tr('最强'),
                FrostedGlassLevel.medium => tr('中等'),
                FrostedGlassLevel.light => tr('轻度'),
              }),
              onTap: () => pickFrostedGlassLevel(context, ref, s),
            ),
          switchTile(
            context,
            icon: Icons.gradient_outlined,
            title: tr('液态玻璃'),
            subtitle: tr('开启时自动切换到悬浮式底栏；底栏、迷你条、搜索框与播放页控制卡优先液态，其余表面由毛玻璃补齐'),
            value: s?.liquidGlass ?? false,
            onChanged: (v) => n.setLiquidGlass(v),
          ),
          if (s?.liquidGlass ?? false)
            buildTile(
              context,
              icon: Icons.tune_outlined,
              title: tr('液态玻璃效果'),
              subtitle: tr('调整玻璃透亮与磨砂程度'),
              trailing: Text(switch (s?.liquidGlassQuality ??
                  LiquidGlassQuality.medium) {
                LiquidGlassQuality.low => tr('低 · 透亮'),
                LiquidGlassQuality.high => tr('高 · 磨砂'),
                LiquidGlassQuality.medium => tr('中 · 均衡'),
              }),
              onTap: () => pickLiquidGlassQuality(context, ref, s),
            ),
        ],
      ),
      sectionHeader(context, tr('导航栏与底栏')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.navigation_outlined,
            title: tr('导航栏位置'),
            trailing: Text(switch (s?.navBarPosition ?? NavBarPosition.bottom) {
              NavBarPosition.bottom => tr('底部导航'),
              NavBarPosition.side => tr('侧边悬浮'),
              NavBarPosition.top => tr('顶部导航'),
            }),
            onTap: () => pickNavBarPosition(context, ref, s),
          ),
          // 悬浮式底栏仅竖屏底栏范式有意义，横屏嵌入面板不显示
          if ((s?.navBarPosition ?? NavBarPosition.bottom) ==
                  NavBarPosition.bottom &&
              !widget.embedded)
            switchTile(
              context,
              icon: Icons.subtitles_outlined,
              title: tr('悬浮式底栏'),
              value: s?.floatingNavBar ?? true,
              onChanged: (v) => n.setFloatingNavBar(v),
            ),
          switchTile(
            context,
            icon: Icons.manage_search_outlined,
            title: tr('悬浮顶部栏'),
            subtitle: tr('首页、我的页与横屏顶栏改为悬浮显示（控件独立悬浮），应用液态玻璃时同步生效'),
            value: s?.floatingSearchBar ?? false,
            onChanged: (v) => n.setFloatingSearchBar(v),
          ),
          buildTile(
            context,
            icon: Icons.extension_outlined,
            title: tr('导航栏管理'),
            subtitle: tr('调整竖屏与横屏导航的页签顺序，开启插件页签'),
            trailing: const SizedBox.shrink(),
            // 横屏嵌在设置面板里：不 push 全屏路由，切面板内容；
            // 竖屏路由页：正常 push
            onTap: widget.embedded
                ? () =>
                      ref
                              .read(landscapeSettingsCategoryProvider.notifier)
                              .state =
                          '/nav-manage'
                : () => context.push('/nav-manage'),
          ),
          if ((s?.navBarPosition ?? NavBarPosition.side) == NavBarPosition.side)
            buildTile(
              context,
              icon: Icons.swap_vert_outlined,
              title: tr('侧边栏展开方向'),
              trailing: Text(switch (s?.sideBarExpandDirection ??
                  SideBarExpandDirection.down) {
                SideBarExpandDirection.down => tr('向下展开'),
                SideBarExpandDirection.up => tr('向上展开'),
              }),
              onTap: () => pickSideBarExpandDirection(context, ref, s),
            ),
        ],
      ),
      sectionHeader(context, tr('横竖屏动画')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.screen_rotation_alt_outlined,
            title: tr('竖屏切换动画'),
            subtitle: tr('覆盖：新页盖住旧页；平滑：新旧两页平行平移；缩放：从点击处展开'),
            trailing: Text(switch (s?.pageTransitionStyle ??
                PageTransitionStyle.cover) {
              PageTransitionStyle.cover => tr('覆盖'),
              PageTransitionStyle.smooth => tr('平滑'),
              PageTransitionStyle.zoom => tr('缩放'),
            }),
            onTap: () => pickPageTransitionStyle(context, ref, s),
          ),
          switchTile(
            context,
            icon: Icons.animation_outlined,
            title: tr('横屏切换动画'),
            subtitle: tr('横屏下首页/我的在右侧容器切换时淡进淡出'),
            value: s?.landscapeTransitionEnabled ?? true,
            onChanged: (v) => n.setLandscapeTransitionEnabled(v),
          ),
        ],
      ),
      sectionHeader(context, tr('mini播放条')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.picture_in_picture_alt_outlined,
            title: tr('横屏播放条大小'),
            subtitle: tr('横屏迷你播放条的尺寸档位，竖屏不受影响'),
            trailing: Text(switch (s?.landscapeBarSize ?? 1) {
              0 => tr('小'),
              2 => tr('大'),
              3 => tr('更大'),
              _ => tr('标准'),
            }),
            onTap: () => pickLandscapeBarSize(context, ref, s),
          ),
          switchTile(
            context,
            icon: Icons.lock_outline,
            title: tr('竖屏模式播放条位置固定'),
            subtitle: tr('开启后竖屏 mini 播放条固定在当前拖放位置，不可拖动'),
            value: s?.miniBarLockPortrait ?? false,
            onChanged: (v) => n.setMiniBarLockPortrait(v),
          ),
          switchTile(
            context,
            icon: Icons.lock_outline,
            title: tr('横屏模式播放条位置固定'),
            subtitle: tr('开启后横屏 mini 播放条固定在当前拖放位置，不可拖动'),
            value: s?.miniBarLockLandscape ?? false,
            onChanged: (v) => n.setMiniBarLockLandscape(v),
          ),
        ],
      ),
      sectionHeader(context, tr('播放页')),
      CardGroup(
        children: [
          buildTile(
            context,
            icon: Icons.grid_view_outlined,
            title: tr('播放页样式'),
            subtitle: tr('切换正在播放页的布局风格'),
            trailing: Text(switch (s?.playerStyle ?? PlayerStyle.traditional) {
              PlayerStyle.advanced => tr('高级模式'),
              PlayerStyle.traditional => tr('传统模式'),
            }),
            onTap: () => pickPlayerStyle(context, ref, s),
          ),
          switchTile(
            context,
            icon: Icons.panorama_wide_angle_select_outlined,
            title: tr('沉浸式封面'),
            subtitle: tr('竖屏播放页用大幅封面铺满顶部，向下渐变融入播放信息'),
            value: s?.immersiveCover ?? false,
            onChanged: (v) => n.setImmersiveCover(v),
          ),
          switchTile(
            context,
            icon: Icons.flip_outlined,
            title: tr('横屏自动隐藏顶栏/底栏'),
            subtitle: tr('横屏播放页无操作 3.5 秒后收起，触摸屏幕唤回'),
            value: s?.landscapeAutoHideChrome ?? true,
            onChanged: (v) => n.setLandscapeAutoHideChrome(v),
          ),
          switchTile(
            context,
            icon: Icons.touch_app_outlined,
            title: tr('横屏点击收起顶栏/底栏'),
            subtitle: tr('横屏播放页顶栏/底栏显示时，点击画面空白处立即收起'),
            value: s?.landscapeTapToHideChrome ?? true,
            onChanged: (v) => n.setLandscapeTapToHideChrome(v),
          ),
          if ((s?.playerStyle ?? PlayerStyle.traditional) ==
              PlayerStyle.advanced) ...[
            switchTile(
              context,
              icon: Icons.sync_alt_outlined,
              title: tr('播放页液态玻璃'),
              subtitle: tr('播放页控制卡使用液态玻璃材质'),
              value: s?.playerLiquidGlass ?? true,
              onChanged: (v) => n.setPlayerLiquidGlass(v),
            ),
            switchTile(
              context,
              icon: Icons.auto_awesome_outlined,
              title: tr('沉浸流光背景'),
              subtitle: tr('使用随封面颜色缓慢流动的多边形背景'),
              value: s?.playerFlowingBackground ?? true,
              onChanged: (v) => n.setPlayerFlowingBackground(v),
            ),
          ],
        ],
      ),
    ];
  }
}
