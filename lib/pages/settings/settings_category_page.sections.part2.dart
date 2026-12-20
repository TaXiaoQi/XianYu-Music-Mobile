part of 'settings_category_page.dart';

extension _SettingsCategoryPageSectionsPart2 on _SettingsCategoryPageState {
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
}
