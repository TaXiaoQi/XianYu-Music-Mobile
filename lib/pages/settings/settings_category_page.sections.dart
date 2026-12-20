part of 'settings_category_page.dart';

extension _SettingsCategoryPageSections on _SettingsCategoryPageState {
  List<Widget> _buildItems(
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
        return _lyrics(context, ref, settings, notifier);
      case SettingsCategory.playback:
        return _playback(context, ref, settings, notifier, exclusivePlaying);
      case SettingsCategory.download:
        return _download(context, ref, settings, notifier);
      case SettingsCategory.tools:
        return _tools(context);
      case SettingsCategory.watch:
        return _watch(context, ref, settings, notifier);
      case SettingsCategory.dlna:
        return _dlna(context, ref, settings, notifier);
      case SettingsCategory.desktop:
        return [const DesktopLinkSection()];
      case SettingsCategory.advanced:
        return _advanced(context, settings, notifier);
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
      _sectionHeader(context, tr('DLNA 投放')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.cast_outlined,
            title: tr('选择设备投放'),
            subtitle: tr('将当前播放投送到电视、音箱等 DLNA 设备'),
            trailing: const SizedBox.shrink(),
            onTap: () => showDlnaDeviceDialog(context, ref),
          ),
        ],
      ),
      _sectionHeader(context, tr('DLNA 渲染器')),
      _CardGroup(
        children: [
          Builder(
            builder: (ctx) {
              final dlnaCast = ref.watch(dlnaCastProvider);
              return _switchTile(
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
          _tile(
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
            onTap: () => _editDlnaRendererName(context, ref),
          ),
        ],
      ),
      _sectionHeader(context, tr('说明')),
      _CardGroup(
        children: [
          _tile(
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
      _sectionHeader(context, tr('语言')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.language_outlined,
            title: tr('语言'),
            trailing: Text(_languageLabel(s?.language ?? AppLanguage.system)),
            onTap: () => _pickLanguage(context, ref, s),
          ),
        ],
      ),
      _sectionHeader(context, tr('反馈')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.vibration_outlined,
            title: tr('触觉反馈力度'),
            subtitle: tr('点击底部导航等操作的手感震动强度'),
            trailing: Text(_hapticLabel(s?.hapticStrength ?? 1)),
            onTap: () => _pickHaptic(context, ref, s),
          ),
        ],
      ),
      if (PlatformCaps.supportsInAppUpdate) ...[
        _sectionHeader(context, tr('检测更新')),
        _CardGroup(
          children: [
            _tile(
              context,
              icon: Icons.system_update_alt_outlined,
              title: tr('检测更新模式'),
              subtitle: tr('启动时自动检查 App 更新'),
              trailing: Text(_updateModeLabel(s?.updateCheckMode ?? 'startup')),
              onTap: () => _pickUpdateCheckMode(context, ref, s),
            ),
          ],
        ),
      ],
      _sectionHeader(context, tr('系统')),
      _CardGroup(
        children: [
          if (PlatformCaps.isIOS)
            _switchTile(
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
          _switchTile(
            context,
            icon: Icons.screen_lock_rotation_outlined,
            title: tr('保持屏幕常亮'),
            value: s?.keepScreenOn ?? true,
            onChanged: (v) => n.setKeepScreenOn(v),
          ),
        ],
      ),
      _sectionHeader(context, tr('列表显示')),
      _CardGroup(
        children: [
          _switchTile(
            context,
            icon: Icons.vertical_align_top_outlined,
            title: tr('显示回到顶部按钮'),
            subtitle: tr('歌曲列表滚动后显示返回顶部的悬浮按钮'),
            value: s?.enableScrollToTopButton ?? true,
            onChanged: (v) => n.setEnableScrollToTopButton(v),
          ),
        ],
      ),
      _sectionHeader(context, tr('存储空间')),
      const _StorageSettingsGroup(),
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
      _sectionHeader(context, tr('主题')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.palette_outlined,
            title: tr('主题模式'),
            trailing: _themeLabel(s),
            onTap: () => _pickThemeMode(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.color_lens_outlined,
            title: tr('主题色'),
            trailing: _ColorDot(color: Color(s?.accentColor ?? 0xFFEC4141)),
            onTap: () => _pickAccentColor(context, ref, s),
          ),
          _tile(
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
          _tile(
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
          _tile(
            context,
            icon: Icons.view_list_outlined,
            title: tr('列表大小'),
            subtitle: tr('歌曲 / 歌手 / 专辑 / 歌单列表项尺寸'),
            trailing: Text(listSizeLabel(s?.listSize ?? ListSize.medium)),
            onTap: () => _pickListSize(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.text_fields_outlined,
            title: tr('字体大小'),
            subtitle: tr('跟随系统缩放，或选择应用内固定字号'),
            trailing: Text(_fontSizeLabel(s?.fontSize ?? AppFontSize.system)),
            onTap: () => _pickFontSize(context, ref, s),
          ),
          if (s?.uiScaleUnified ?? true)
            _tile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('样式大小'),
              subtitle: tr('整套界面统一缩放，适配不同屏幕'),
              trailing: Text(_uiScaleLabel(s?.uiScaleIndex ?? 1)),
              onTap: () => _pickUiScale(context, ref, s),
            )
          else ...[
            _tile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('竖屏样式大小'),
              subtitle: tr('整套界面统一缩放，适配不同屏幕'),
              trailing: Text(_uiScaleLabel(s?.uiScaleIndex ?? 1)),
              onTap: () => _pickUiScale(context, ref, s),
            ),
            _tile(
              context,
              icon: Icons.photo_size_select_large_outlined,
              title: tr('横屏样式大小'),
              subtitle: tr('横屏单独使用的界面缩放'),
              trailing: Text(_uiScaleLabel(s?.uiScaleIndexLandscape ?? 1)),
              onTap: () => _pickUiScale(context, ref, s, landscape: true),
            ),
          ],
          _switchTile(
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
      _sectionHeader(context, tr('材质')),
      _CardGroup(
        children: [
          _switchTile(
            context,
            icon: Icons.blur_on_outlined,
            title: tr('毛玻璃材质'),
            subtitle: tr('顶栏、底栏与播放条透明磨砂质感，关闭时回退纯色'),
            value: s?.frostedGlass ?? false,
            onChanged: (v) => n.setFrostedGlass(v),
          ),
          if (s?.frostedGlass ?? false)
            _tile(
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
              onTap: () => _pickFrostedGlassLevel(context, ref, s),
            ),
          _switchTile(
            context,
            icon: Icons.gradient_outlined,
            title: tr('液态玻璃'),
            subtitle: tr('开启时自动切换到悬浮式底栏；底栏、迷你条、搜索框与播放页控制卡优先液态，其余表面由毛玻璃补齐'),
            value: s?.liquidGlass ?? false,
            onChanged: (v) => n.setLiquidGlass(v),
          ),
          if (s?.liquidGlass ?? false)
            _tile(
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
              onTap: () => _pickLiquidGlassQuality(context, ref, s),
            ),
        ],
      ),
      _sectionHeader(context, tr('导航栏与底栏')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.navigation_outlined,
            title: tr('导航栏位置'),
            trailing: Text(switch (s?.navBarPosition ?? NavBarPosition.bottom) {
              NavBarPosition.bottom => tr('底部导航'),
              NavBarPosition.side => tr('侧边悬浮'),
              NavBarPosition.top => tr('顶部导航'),
            }),
            onTap: () => _pickNavBarPosition(context, ref, s),
          ),
          // 悬浮式底栏仅竖屏底栏范式有意义，横屏嵌入面板不显示
          if ((s?.navBarPosition ?? NavBarPosition.bottom) ==
                  NavBarPosition.bottom &&
              !widget.embedded)
            _switchTile(
              context,
              icon: Icons.subtitles_outlined,
              title: tr('悬浮式底栏'),
              value: s?.floatingNavBar ?? true,
              onChanged: (v) => n.setFloatingNavBar(v),
            ),
          _switchTile(
            context,
            icon: Icons.manage_search_outlined,
            title: tr('悬浮顶部栏'),
            subtitle: tr('首页、我的页与横屏顶栏改为悬浮显示（控件独立悬浮），应用液态玻璃时同步生效'),
            value: s?.floatingSearchBar ?? false,
            onChanged: (v) => n.setFloatingSearchBar(v),
          ),
          _tile(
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
            _tile(
              context,
              icon: Icons.swap_vert_outlined,
              title: tr('侧边栏展开方向'),
              trailing: Text(switch (s?.sideBarExpandDirection ??
                  SideBarExpandDirection.down) {
                SideBarExpandDirection.down => tr('向下展开'),
                SideBarExpandDirection.up => tr('向上展开'),
              }),
              onTap: () => _pickSideBarExpandDirection(context, ref, s),
            ),
        ],
      ),
      _sectionHeader(context, tr('横竖屏动画')),
      _CardGroup(
        children: [
          _tile(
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
            onTap: () => _pickPageTransitionStyle(context, ref, s),
          ),
          _switchTile(
            context,
            icon: Icons.animation_outlined,
            title: tr('横屏切换动画'),
            subtitle: tr('横屏下首页/我的在右侧容器切换时淡进淡出'),
            value: s?.landscapeTransitionEnabled ?? true,
            onChanged: (v) => n.setLandscapeTransitionEnabled(v),
          ),
        ],
      ),
      _sectionHeader(context, tr('mini播放条')),
      _CardGroup(
        children: [
          _tile(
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
            onTap: () => _pickLandscapeBarSize(context, ref, s),
          ),
          _switchTile(
            context,
            icon: Icons.lock_outline,
            title: tr('竖屏模式播放条位置固定'),
            subtitle: tr('开启后竖屏 mini 播放条固定在当前拖放位置，不可拖动'),
            value: s?.miniBarLockPortrait ?? false,
            onChanged: (v) => n.setMiniBarLockPortrait(v),
          ),
          _switchTile(
            context,
            icon: Icons.lock_outline,
            title: tr('横屏模式播放条位置固定'),
            subtitle: tr('开启后横屏 mini 播放条固定在当前拖放位置，不可拖动'),
            value: s?.miniBarLockLandscape ?? false,
            onChanged: (v) => n.setMiniBarLockLandscape(v),
          ),
        ],
      ),
      _sectionHeader(context, tr('播放页')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.grid_view_outlined,
            title: tr('播放页样式'),
            subtitle: tr('切换正在播放页的布局风格'),
            trailing: Text(switch (s?.playerStyle ?? PlayerStyle.traditional) {
              PlayerStyle.advanced => tr('高级模式'),
              PlayerStyle.traditional => tr('传统模式'),
            }),
            onTap: () => _pickPlayerStyle(context, ref, s),
          ),
          _switchTile(
            context,
            icon: Icons.panorama_wide_angle_select_outlined,
            title: tr('沉浸式封面'),
            subtitle: tr('竖屏播放页用大幅封面铺满顶部，向下渐变融入播放信息'),
            value: s?.immersiveCover ?? false,
            onChanged: (v) => n.setImmersiveCover(v),
          ),
          _switchTile(
            context,
            icon: Icons.flip_outlined,
            title: tr('横屏自动隐藏顶栏/底栏'),
            subtitle: tr('横屏播放页无操作 3.5 秒后收起，触摸屏幕唤回'),
            value: s?.landscapeAutoHideChrome ?? true,
            onChanged: (v) => n.setLandscapeAutoHideChrome(v),
          ),
          _switchTile(
            context,
            icon: Icons.touch_app_outlined,
            title: tr('横屏点击收起顶栏/底栏'),
            subtitle: tr('横屏播放页顶栏/底栏显示时，点击画面空白处立即收起'),
            value: s?.landscapeTapToHideChrome ?? true,
            onChanged: (v) => n.setLandscapeTapToHideChrome(v),
          ),
          if ((s?.playerStyle ?? PlayerStyle.traditional) ==
              PlayerStyle.advanced) ...[
            _switchTile(
              context,
              icon: Icons.sync_alt_outlined,
              title: tr('播放页液态玻璃'),
              subtitle: tr('播放页控制卡使用液态玻璃材质'),
              value: s?.playerLiquidGlass ?? true,
              onChanged: (v) => n.setPlayerLiquidGlass(v),
            ),
            _switchTile(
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

  // ---- 歌词 ----
  List<Widget> _lyrics(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    final mvOn = ref.watch(mvProvider.select((state) => state.requested));
    return [
      _sectionHeader(context, tr('歌词显示')),
      _CardGroup(
        children: [
          _switchTile(
            context,
            icon: Icons.translate_outlined,
            title: tr('显示翻译'),
            value: s?.showLyricsTranslation ?? true,
            onChanged: (v) => n.setShowLyricsTranslation(v),
          ),
          _switchTile(
            context,
            icon: Icons.abc_outlined,
            title: tr('显示罗马音'),
            value: s?.showLyricsRomaji ?? false,
            onChanged: (v) => n.setShowLyricsRomaji(v),
          ),
          _switchTile(
            context,
            icon: Icons.spellcheck_outlined,
            title: tr('逐字动效'),
            value: s?.enableWordEffect ?? true,
            onChanged: (v) => n.setEnableWordEffect(v),
          ),
          _tile(
            context,
            icon: Icons.format_color_fill_outlined,
            title: tr('已播放颜色'),
            subtitle: tr('播放页主歌词已播放部分的颜色，默认纯白'),
            trailing: _ColorDot(
              color: (s?.lyricsPlayedColor ?? 0) == 0
                  ? Colors.white
                  : Color(s!.lyricsPlayedColor),
            ),
            onTap: () => _pickLyricsPlayedColor(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.format_color_reset_outlined,
            title: tr('未播放颜色'),
            subtitle: tr('播放页主歌词未播放部分的颜色，默认白系淡显'),
            trailing: _ColorDot(
              // 0 = 默认：以白色按淡度预览
              color: (s?.lyricsUnplayedColor ?? 0) == 0
                  ? Colors.white.withValues(alpha: 0.38)
                  : Color(s!.lyricsUnplayedColor),
            ),
            onTap: () => _pickLyricsUnplayedColor(context, ref, s),
          ),
        ],
      ),
      _sectionHeader(context, tr('歌词同步')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.sync_outlined,
            title: tr('同步偏移'),
            subtitle: tr('正值让歌词更晚显示，负值让歌词更早显示，用于修正歌词与音频的对齐差异'),
            trailing: _lyricsSyncOffsetSlider(s, n),
          ),
        ],
      ),
      if (PlatformCaps.supportsFloatingLyrics) ...[
        _sectionHeader(context, tr('桌面歌词')),
        _CardGroup(
          children: [
            _switchTile(
              context,
              icon: Icons.lyrics_outlined,
              title: tr('桌面歌词窗'),
              subtitle: mvOn ? tr('此功能不支持在MV期间使用') : tr('在其他应用上层显示卡拉OK逐字歌词'),
              enabled: !mvOn,
              value: s?.floatingLyricsEnabled ?? false,
              onChanged: (v) => _toggleFloatingLyrics(context, ref, n, v),
            ),
            _tile(
              context,
              icon: Icons.palette_outlined,
              title: tr('文字颜色'),
              trailing: _ColorDot(
                color: Color(s?.floatingLyricsTextColor ?? 0xFFFFFFFF),
              ),
              onTap: (s?.floatingLyricsEnabled ?? false)
                  ? () => _pickFloatingLyricsColor(context, ref, s)
                  : null,
            ),
            _tile(
              context,
              icon: Icons.contrast,
              title: tr('未播放颜色'),
              trailing: _ColorDot(
                // 0 = 跟随主色：以主色按淡度预览
                color: (s?.floatingLyricsUnplayedColor ?? 0) == 0
                    ? Color(
                        s?.floatingLyricsTextColor ?? 0xFFFFFFFF,
                      ).withValues(alpha: 0.38)
                    : Color(s!.floatingLyricsUnplayedColor),
              ),
              onTap: (s?.floatingLyricsEnabled ?? false)
                  ? () => _pickFloatingLyricsUnplayedColor(context, ref, s)
                  : null,
            ),
            _tile(
              context,
              icon: Icons.opacity_outlined,
              title: tr('不透明度'),
              trailing: _floatingLyricsOpacitySlider(s, n),
            ),
            _tile(
              context,
              icon: Icons.text_fields_outlined,
              title: tr('字号'),
              trailing: _floatingLyricsFontSlider(s, n),
            ),
            _tile(
              context,
              icon: Icons.subtitles_outlined,
              title: tr('副行字号'),
              trailing: _floatingLyricsSecondarySlider(s, n),
            ),
            _switchTile(
              context,
              icon: Icons.font_download_outlined,
              title: tr('使用歌词字体'),
              subtitle: tr('应用播放页设置的自定义歌词字体'),
              value: s?.floatingLyricsUseLyricFont ?? false,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsUseLyricFont(v)
                  : null,
            ),
            _switchTile(
              context,
              icon: Icons.translate_outlined,
              title: tr('显示翻译'),
              value: s?.floatingLyricsShowTranslation ?? true,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsShowTranslation(v)
                  : null,
            ),
            _switchTile(
              context,
              icon: Icons.skip_next_outlined,
              title: tr('显示下一句'),
              subtitle: tr('在下方提前显示下一句歌词；与「显示翻译」同开时会占三行'),
              value: s?.floatingLyricsShowNextLine ?? false,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsShowNextLine(v)
                  : null,
            ),
            _switchTile(
              context,
              icon: Icons.spellcheck_outlined,
              title: tr('显示罗马音'),
              value: s?.floatingLyricsShowRomanization ?? false,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsShowRomanization(v)
                  : null,
            ),
            _switchTile(
              context,
              icon: Icons.queue_music_outlined,
              title: tr('显示背景歌词'),
              value: s?.floatingLyricsShowBackground ?? true,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsShowBackground(v)
                  : null,
            ),
            _switchTile(
              context,
              icon: Icons.pause_outlined,
              title: tr('暂停时隐藏'),
              value: s?.floatingLyricsHideWhenPaused ?? false,
              onChanged: (s?.floatingLyricsEnabled ?? false)
                  ? (v) => n.setFloatingLyricsHideWhenPaused(v)
                  : null,
            ),
            // 以下位置类设置仅 Android 系统悬浮窗适用；iOS 走画中画
            // 小窗，位置/尺寸由系统与用户手势管理
            if (PlatformCaps.isAndroid) ...[
              _switchTile(
                context,
                icon: Icons.screen_lock_landscape_outlined,
                title: tr('横屏时隐藏'),
                value: s?.floatingLyricsHideInLandscape ?? false,
                onChanged: (s?.floatingLyricsEnabled ?? false)
                    ? (v) => n.setFloatingLyricsHideInLandscape(v)
                    : null,
              ),
              _tile(
                context,
                icon: Icons.width_full_outlined,
                title: tr('宽度'),
                trailing: _floatingLyricsWidthSlider(s, n),
              ),
              _tile(
                context,
                icon: Icons.swap_horiz_outlined,
                title: tr('水平位置'),
                trailing: _floatingLyricsXSlider(context, s, n),
              ),
              _tile(
                context,
                icon: Icons.swap_vert_outlined,
                title: tr('垂直位置'),
                trailing: _floatingLyricsYSlider(context, s, n),
              ),
              _switchTile(
                context,
                icon: Icons.lock_outline,
                title: tr('锁定位置'),
                subtitle: tr('锁定后不可拖动，通知栏解锁'),
                value: s?.floatingLyricsLocked ?? false,
                onChanged: (s?.floatingLyricsEnabled ?? false)
                    ? (v) => n.setFloatingLyricsLocked(v)
                    : null,
              ),
              _tile(
                context,
                icon: Icons.center_focus_strong_outlined,
                title: tr('重置位置'),
                trailing: const SizedBox.shrink(),
                onTap: (s?.floatingLyricsEnabled ?? false)
                    ? () => _resetFloatingLyricsPosition()
                    : null,
              ),
            ],
          ],
        ),
      ],
      // 车机歌词：歌词行写入媒体会话标题走蓝牙 AVRCP，Android/iOS 通用。
      // 通知栏歌词 tile 仅 Android（iOS 锁屏由播控卡片承担）
      if (PlatformCaps.supportsStatusBarLyrics ||
          PlatformCaps.supportsBluetoothLyrics) ...[
        _sectionHeader(context, tr('车机歌词')),
        _CardGroup(
          children: [
            if (PlatformCaps.supportsStatusBarLyrics)
              _switchTile(
                context,
                icon: Icons.notifications_active_outlined,
                title: tr('通知栏歌词'),
                subtitle: tr('把当前歌词行推送到系统通知栏 / 锁屏展示'),
                value: s?.statusBarLyricsEnabled ?? false,
                onChanged: (v) => n.setStatusBarLyricsEnabled(v),
              ),
            _switchTile(
              context,
              icon: Icons.bluetooth_audio_outlined,
              title: tr('蓝牙歌词'),
              subtitle: tr('把当前歌词行写入媒体会话，车机经蓝牙 AVRCP 显示歌词'),
              value: s?.bluetoothLyricsEnabled ?? false,
              onChanged: (v) => n.setBluetoothLyricsEnabled(v),
            ),
            _switchTile(
              context,
              icon: Icons.bluetooth_searching_outlined,
              title: tr('自动跟随蓝牙接入'),
              subtitle: tr('连上车机 / 蓝牙音箱时自动开启蓝牙歌词，断开自动恢复'),
              value: s?.bluetoothLyricsAutoEnabled ?? false,
              onChanged: (v) => n.setBluetoothLyricsAutoEnabled(v),
            ),
            _switchTile(
              context,
              icon: Icons.play_circle_outline_rounded,
              title: tr('蓝牙接入自动续播'),
              subtitle: tr('连上车机 / 蓝牙音箱后自动恢复播放'),
              value: s?.bluetoothAutoResumeEnabled ?? false,
              onChanged: (v) => n.setBluetoothAutoResumeEnabled(v),
            ),
          ],
        ),
      ],
    ];
  }

  // ---- 播放 ----
  List<Widget> _playback(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
    bool exclusivePlaying,
  ) {
    return [
      _sectionHeader(context, tr('播放设置')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.volume_up_outlined,
            title: exclusivePlaying ? tr('音量（直出已锁定）') : tr('音量'),
            trailing: _volumeSlider(s, n, locked: exclusivePlaying),
            subtitle: exclusivePlaying
                ? tr('Bit-perfect / DSD 直出中，音量由 DAC 控制')
                : null,
          ),
          _tile(
            context,
            icon: Icons.bedtime_outlined,
            title: tr('睡眠定时'),
            // 条自带 ›（_tile 对 onTap 行自动补），自绘的那份去掉
            trailing: const SizedBox.shrink(),
            subtitle: ref.watch(sleepTimerProvider).active
                ? tr('已开启，到点淡出并暂停')
                : tr('到点淡出并暂停播放'),
            onTap: () => showSleepTimerSheet(context),
          ),
          _switchTile(
            context,
            icon: Icons.mouse_outlined,
            title: tr('双击播放歌曲'),
            subtitle: tr('开启后双击歌曲播放，关闭后单击播放'),
            value: (s?.songClickAction ?? 'single') == 'double',
            onChanged: (v) => n.setSongClickAction(v ? 'double' : 'single'),
          ),
          _switchTile(
            context,
            icon: Icons.branding_watermark_outlined,
            title: tr('被打断后自动恢复播放'),
            subtitle: tr('来电、导航语音等临时打断结束后自动继续；被其他应用占用输出时始终暂停并提示'),
            value: s?.autoResumeAfterInterruption ?? true,
            onChanged: (v) => n.setAutoResumeAfterInterruption(v),
          ),
          if (PlatformCaps.supportsLyricsKeepAwake)
            _switchTile(
              context,
              icon: Icons.brightness_high_outlined,
              title: tr('歌词页常亮'),
              subtitle: tr('歌词页显示期间保持屏幕常亮，避免看歌词时息屏'),
              value: s?.lyricsKeepScreenOn ?? true,
              onChanged: (v) => n.setLyricsKeepScreenOn(v),
            ),
          _switchTile(
            context,
            icon: Icons.play_circle_outline,
            title: tr('自动播放'),
            subtitle: tr('打开软件后自动继续上次的播放进度'),
            value: s?.autoPlayOnLaunch ?? false,
            onChanged: (v) => n.setAutoPlayOnLaunch(v),
          ),
          _switchTile(
            context,
            icon: Icons.surround_sound_outlined,
            title: tr('同时播放'),
            subtitle: tr('不申请音频焦点，可与其他应用同时出声（此时来电、拔出耳机不会自动暂停）'),
            value: s?.simultaneousPlaybackEnabled ?? false,
            onChanged: (v) => n.setSimultaneousPlaybackEnabled(v),
          ),
          _switchTile(
            context,
            icon: Icons.balance_outlined,
            title: tr('音量平衡'),
            subtitle: tr('按歌曲内置的 ReplayGain 标签调整增益，让不同歌曲响度一致；无标签的歌曲保持原音量'),
            value: s?.volumeBalanceEnabled ?? false,
            onChanged: (v) => n.setVolumeBalanceEnabled(v),
          ),
          if (s?.volumeBalanceEnabled ?? false) ...[
            _tile(
              context,
              icon: Icons.tune_outlined,
              title: tr('整体增益偏移'),
              trailing: _gainOffsetSlider(s, n),
            ),
            _switchTile(
              context,
              icon: Icons.shield_outlined,
              title: tr('防削波破音保护'),
              subtitle: tr('增益可能超出 0 dB 极限时自动压低；无峰值标签的歌曲不提升音量'),
              value: s?.volumeBalancePreventClipping ?? true,
              onChanged: (v) => n.setVolumeBalancePreventClipping(v),
            ),
          ],
        ],
      ),
      _sectionHeader(context, tr('在线播放')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.high_quality_outlined,
            title: tr('播放默认音质'),
            trailing: Text(s?.onlineDefaultQuality ?? '320k'),
            onTap: () => _pickQuality(context, ref, s, isOnline: true),
          ),
          _switchTile(
            context,
            icon: Icons.straighten_outlined,
            title: tr('显示真实音质体积'),
            subtitle: tr(
              '开启后每首在线歌会向音源多请求约 5~8 次（预解析全部档位并探测真实体积），可能触发音源限流；关闭时仅按需解析，体积显示插件自报值',
            ),
            value: s?.showRealQualitySizes ?? false,
            onChanged: (v) => n.setShowRealQualitySizes(v),
          ),
          _tile(
            context,
            icon: Icons.vertical_align_bottom_outlined,
            title: tr('音质回退行为'),
            subtitle: tr('默认音质播放失败时如何切换音质档位'),
            trailing: Text(
              _qualityFallbackLabel(
                s?.onlineQualityFallbackBehavior ?? 'lower',
              ),
            ),
            onTap: () => _pickQualityFallback(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.play_disabled_outlined,
            title: tr('起播失败行为'),
            subtitle: tr('在线音源完全无法播放时的处理方式'),
            trailing: Text(
              _failureBehaviorLabel(s?.onlineFailureBehavior ?? 'stop'),
            ),
            onTap: () => _pickFailureBehavior(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.swap_horiz_outlined,
            title: tr('首选换源音源'),
            subtitle: tr('起播失败自动换源或重搜时，优先使用所选音源'),
            trailing: Text(
              _preferredSourceLabel(s?.preferredOnlineSource ?? ''),
            ),
            onTap: () => _pickPreferredSource(context, ref, s),
          ),
        ],
      ),
      _sectionHeader(context, tr('输出')),
      _CardGroup(
        children: [
          // USB 独占簇仅安卓/鸿蒙：iOS 无 USB 主机音频与设备独占 API，
          // 输出路由由系统接管（AVAudioSession），相关开关一律不展示
          if (!PlatformCaps.isIOS) ...[
            _tile(
              context,
              icon: Icons.speaker_outlined,
              title: tr('输出设备'),
              subtitle: tr('独占 / 共享 DSP 管线输出到所选设备，可查看设备支持格式'),
              trailing: Text(_outputDeviceLabel(s?.usbExclusiveDeviceId ?? -1)),
              onTap: () => _pickOutputDevice(context, ref),
            ),
            _switchTile(
              context,
              icon: Icons.usb_outlined,
              title: tr('USB 独占输出 (Bit-perfect)'),
              subtitle: PlatformCaps.isOhos
                  ? tr(
                      '鸿蒙：经 usbManager 独占驱动 DAC（v1 支持 16bit PCM；无 DAC 或格式不支持自动回退）',
                    )
                  : tr(
                      '绕过系统混音器直达 USB DAC，仅本地音乐生效；均衡器与音效走原生 DSP 管线，无 USB DAC 或启动失败时自动回退',
                    ),
              value: s?.usbExclusiveOutput ?? false,
              onChanged: (v) => n.setUsbExclusiveOutput(v),
            ),
            _switchTile(
              context,
              icon: Icons.high_quality,
              title: tr('Bit-perfect 直出'),
              subtitle: tr(
                'USB 独占输出时按源位深整数直出 DAC：绕过响度归一化/均衡器/音效/音量，仅保留安全限幅；DSD 仍需开启上方「DSD 原生直出」',
              ),
              value: s?.bitPerfectOutput ?? false,
              onChanged: (v) => n.setBitPerfectOutput(v),
            ),
            _switchTile(
              context,
              icon: Icons.graphic_eq_outlined,
              title: tr('DSD 原生直出'),
              subtitle: PlatformCaps.isOhos
                  ? tr('依赖 USB 独占输出（鸿蒙版暂不支持 DoP 直通）')
                  : tr(
                      'dsf/dff 本地文件按 DoP 打包直送 DSD-DAC，绕过解码与所有音效；需 USB DSD-DAC 支持，失败自动回退普通播放，直出时音量与均衡器自动锁定',
                    ),
              value: s?.dsdNativePassthrough ?? false,
              enabled: !PlatformCaps.isOhos,
              onChanged: (v) => n.setDsdNativePassthrough(v),
            ),
            // 荣耀高清音频播放：仅安卓且荣耀设备支持（isDeviceSupported +
            // 能力服务在列）时展示；非荣耀/未注册设备原生探测为不支持，隐藏
            if (PlatformCaps.isAndroid &&
                ref.watch(honorHiResProvider.select((st) => st.available)))
              _switchTile(
                context,
                icon: Icons.high_quality,
                title: tr('高清音频播放（荣耀）'),
                subtitle: tr(
                  '荣耀 AudioKit：开启后支持 96~192kHz 采样率无损播放；仅荣耀设备生效，断连自动重连',
                ),
                value: s?.honorHiResEnabled ?? false,
                onChanged: (v) =>
                    ref.read(honorHiResProvider.notifier).setEnabledFromUi(v),
              ),
          ],
          // iOS 说明条：替代安卓/鸿蒙的独占簇，管理用户预期（Apple Music 路线）
          if (PlatformCaps.isIOS)
            _tile(
              context,
              icon: Icons.speaker_outlined,
              title: tr('系统输出（iOS）'),
              trailing: const SizedBox.shrink(),
              subtitle: tr(
                '输出路由由 iOS 系统统一接管：接入外接 DAC / AirPlay 自动切换，'
                '起播时按源采样率向系统提交偏好，尽力贴近源规格（系统重采样，无 bit-perfect 保证）',
              ),
            ),
          _switchTile(
            context,
            icon: Icons.link,
            title: tr('无缝播放'),
            subtitle: tr(
              '本地曲目之间不留缝：当前曲播完直接在输出流里接上下一首。'
              '采样率或声道与当前流不一致时自动退回普通切歌',
            ),
            value: s?.gaplessEnabled ?? true,
            onChanged: (v) => n.setGaplessEnabled(v),
          ),
          _switchTile(
            context,
            icon: Icons.swap_horiz,
            title: tr('曲间淡入淡出'),
            subtitle: tr(
              '本地曲目之间按等功率曲线交叠换曲（交叉段本身就是无缝的，'
              '开启时优先于「无缝播放」）；太短的曲子不交叉',
            ),
            value: s?.crossfadeEnabled ?? false,
            onChanged: (v) => n.setCrossfadeEnabled(v),
          ),
          if (s?.crossfadeEnabled ?? false)
            _tile(
              context,
              icon: Icons.timer_outlined,
              title: tr('交叉时长'),
              trailing: Text('${s?.crossfadeSeconds ?? 5} s'),
              onTap: () => _pickCrossfadeSeconds(context, s, n),
            ),
          _switchTile(
            context,
            icon: Icons.content_cut,
            title: tr('跳过静音'),
            subtitle: tr(
              '把过长的静音段压到「保留时长」，多出来的直接跳过（播客/有声书/现场专辑友好）；'
              '只作用于走音效引擎的播放，进度条仍按原曲时间轴显示',
            ),
            value: s?.skipSilenceEnabled ?? false,
            onChanged: (v) => n.setSkipSilenceEnabled(v),
          ),
          if (s?.skipSilenceEnabled ?? false) ...[
            _tile(
              context,
              icon: Icons.vertical_align_center,
              title: tr('静音判定阈值'),
              trailing: Text(
                '${(s?.skipSilenceThresholdDb ?? -45).toStringAsFixed(0)} dB',
              ),
              onTap: () => _pickSkipSilenceThreshold(context, s, n),
            ),
            _tile(
              context,
              icon: Icons.timer_outlined,
              title: tr('静音保留时长'),
              trailing: Text('${s?.skipSilenceKeepMs ?? 500} ms'),
              onTap: () => _pickSkipSilenceKeep(context, s, n),
            ),
          ],
        ],
      ),
      _sectionHeader(context, tr('分享')),
      _CardGroup(
        children: [
          _shareValidityTile(context, s, n),
          _tile(
            context,
            icon: Icons.link_outlined,
            title: tr('分享链接播放失败行为'),
            subtitle: tr('通过分享链接播放的歌曲起播失败时：暂停播放，或按来源信息走插件换源重播同一首歌'),
            trailing: Text(
              _sharePlaybackFailureBehaviorLabel(
                s?.sharePlaybackFailureBehavior ?? 'pause',
              ),
            ),
            onTap: () => _pickShareFailureBehavior(context, ref, s),
          ),
        ],
      ),
    ];
  }

  Future<void> _editDlnaRendererName(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final s = ref.read(settingsProvider).valueOrNull;
    final name = await showModernInputDialog(
      context: context,
      title: tr('设备名称'),
      subtitle: tr('投送端看到的名字'),
      initialValue: (s?.dlnaRendererName ?? '').trim(),
      hintText: tr('弦予音乐-移动端'),
      keyboardType: TextInputType.text,
    );
    if (name == null) return;
    final trimmed = name.trim().substring(0, name.trim().length.clamp(0, 40));
    await ref.read(settingsProvider.notifier).setDlnaRendererName(trimmed);
    await ref.read(dlnaCastProvider.notifier).rebuildRendererIfRunning();
  }

  // ---- 下载 ----
  List<Widget> _download(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      _sectionHeader(context, tr('下载')),
      _CardGroup(
        children: [
          if (PlatformCaps.supportsBatchMoveToPublicDir)
            _tile(
              context,
              icon: Icons.drive_file_move_outline,
              title: tr('批量移动'),
              subtitle: tr('把下载的歌曲批量移动到手机公共目录（音乐/Documents 等）'),
              trailing: const SizedBox.shrink(),
              onTap: () => context.push('/download-move'),
            ),
          if (PlatformCaps.supportsCustomDownloadDir)
            _tile(
              context,
              icon: Icons.folder_outlined,
              title: tr('下载路径'),
              trailing: Text(
                s?.downloadPath == null || s!.downloadPath.isEmpty
                    ? tr('默认')
                    : tr('自定义'),
              ),
              onTap: () => _pickDownloadPath(context, ref, s),
            ),
          _tile(
            context,
            icon: Icons.download_outlined,
            title: tr('下载音质'),
            trailing: Text(s?.downloadQuality ?? '320k'),
            onTap: () => _pickQuality(context, ref, s, isOnline: false),
          ),
          _tile(
            context,
            icon: Icons.movie_outlined,
            title: tr('MV 默认画质'),
            trailing: Text(
              _mvQualityKeyLabel(s?.onlineDefaultMvQuality ?? '720p'),
            ),
            onTap: () => _pickMvQuality(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.movie_creation_outlined,
            title: tr('MV 下载画质'),
            trailing: Text(_mvQualityKeyLabel(s?.downloadMvQuality ?? '720p')),
            onTap: () => _pickDownloadMvQuality(context, ref, s),
          ),
          _switchTile(
            context,
            icon: Icons.lyrics_outlined,
            title: tr('下载独立歌词'),
            subtitle: tr('额外保存一份歌词文件，歌词默认已嵌入音频'),
            value: s?.downloadLyrics ?? false,
            onChanged: (v) => n.setDownloadLyrics(v),
          ),
          if (s?.downloadLyrics ?? false)
            _tile(
              context,
              icon: Icons.format_align_left,
              title: tr('歌词格式'),
              trailing: Text(
                (s?.downloadLyricsFormat ?? 'lrc') == 'txt' ? 'TXT' : 'LRC',
              ),
              onTap: () => _pickLyricsFormat(context, ref, s),
            ),
          _tile(
            context,
            icon: Icons.graphic_eq,
            title: tr('歌词风格'),
            subtitle: tr('同时影响独立歌词与内嵌歌词'),
            trailing: Text(
              (s?.downloadLyricsStyle ?? 'word-by-word') == 'line-by-line'
                  ? tr('逐行')
                  : tr('内置逐字'),
            ),
            onTap: () => _pickLyricsStyle(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.speed_outlined,
            title: tr('批量并发数'),
            trailing: Text('${s?.downloadConcurrency ?? 3}'),
            onTap: () => _pickConcurrency(context, ref, s),
          ),
          _tile(
            context,
            icon: Icons.label_outline,
            title: tr('文件名样式'),
            trailing: Text(
              _fileNameStyleLabel(s?.downloadFileNameStyle ?? 'artist-title'),
            ),
            onTap: () => _pickFileNameStyle(context, ref, s),
          ),
          _switchTile(
            context,
            icon: Icons.file_copy_outlined,
            title: tr('覆盖同名文件'),
            subtitle: tr('关闭时同名文件自动追加序号，避免覆盖'),
            value: s?.overwriteExisting ?? false,
            onChanged: (v) => n.setOverwriteExisting(v),
          ),
          _tile(
            context,
            icon: Icons.download_done_outlined,
            title: tr('下载管理'),
            trailing: const SizedBox.shrink(),
            onTap: () => context.push('/download'),
          ),
        ],
      ),
      _sectionHeader(context, tr('下载后嵌入')),
      _CardGroup(
        children: [
          _switchTile(
            context,
            icon: Icons.info_outline,
            title: tr('嵌入元数据'),
            value: s?.embedDownloadMetadata ?? true,
            onChanged: (v) => n.setEmbedDownloadMetadata(v),
          ),
          _switchTile(
            context,
            icon: Icons.lyrics_outlined,
            title: tr('嵌入歌词'),
            subtitle: tr('将歌词数据写入音频文件'),
            value: s?.embedDownloadLyrics ?? true,
            onChanged: (v) => n.setEmbedDownloadLyrics(v),
          ),
          _switchTile(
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
  List<Widget> _advanced(
    BuildContext context,
    AppSettings? s,
    SettingsNotifier n,
  ) {
    return [
      _sectionHeader(context, tr('应用备份')),
      const _AppBackupGroup(),
      _sectionHeader(context, tr('日志')),
      const _LogGroup(),
      // 预测返回为 Android 13+ 专属（iOS 侧滑返回由系统接管，无对应开关）
      if (PlatformCaps.isAndroid) ...[
        _sectionHeader(context, tr('导航')),
        _CardGroup(
          children: [
            _switchTile(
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
    if (MediaQuery.of(context).orientation == Orientation.landscape) {
      ref.read(landscapeSettingsCategoryProvider.notifier).state = path;
    } else {
      context.push(path);
    }
  }

  List<Widget> _tools(BuildContext context) {
    return [
      _sectionHeader(context, tr('工具')),
      _CardGroup(
        children: [
          _tile(
            context,
            icon: Icons.autorenew,
            title: tr('音频格式转换'),
            subtitle: tr('批量转换 WAV / FLAC / MP3 / AAC / Opus 等'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/audio-convert'),
          ),
          _tile(
            context,
            icon: Icons.content_cut,
            title: tr('音频剪辑'),
            subtitle: tr('截取音频区间，支持无损剪切 / 重编码'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/audio-trim'),
          ),
          _tile(
            context,
            icon: Icons.lock_open_outlined,
            title: tr('QMC 文件解密'),
            subtitle: tr('解密 QQ 音乐加密文件 .qmcflac / .qmcmp3'),
            trailing: const SizedBox.shrink(),
            onTap: () => _openToolPanel(context, '/qmc-decrypt'),
          ),
          _tile(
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
