part of 'settings_category_page.dart';

extension _SettingsCategoryPagePicksPart2 on _SettingsCategoryPageState {
  Future<void> _pickQuality(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s, {
    required bool isOnline,
  }) async {
    final cur = isOnline
        ? s?.onlineDefaultQuality ?? '320k'
        : s?.downloadQuality ?? '320k';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (dialogContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.6,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in <_Choice<String>>[
                _Choice(tr('低清'), 'mgg', subtitle: tr('96k · 极速云端试听')),
                _Choice(tr('普通'), '128k', subtitle: '128k'),
                _Choice(tr('中等'), '192k', subtitle: '192k'),
                _Choice('HQ', '320k', subtitle: tr('高品质 · 320k')),
                _Choice('SQ', 'flac', subtitle: tr('无损 · FLAC')),
                _Choice(
                  'Hi-Res',
                  'flac24bit',
                  subtitle: tr('高解析 · FLAC 24bit'),
                ),
                _Choice(tr('高解析度'), 'hires', subtitle: tr('Hi-Res 高解析无损')),
                _Choice(tr('黑胶'), 'vinyl', subtitle: tr('黑胶音色 · 无损')),
                _Choice(tr('杜比全景声'), 'dolby', subtitle: tr('Dolby Atmos 沉浸环绕')),
                _Choice(tr('DTS音质'), 'dts', subtitle: tr('DTS 沉浸声场')),
                _Choice(tr('臻品音质'), 'atmos', subtitle: tr('臻品立体空间声场')),
                _Choice(tr('臻品全景声'), 'atmos_plus', subtitle: tr('臻品全空间沉浸声')),
                _Choice(
                  tr('臻品全景声 916'),
                  'atmos_pro',
                  subtitle: tr('臻品全景声 916 声道'),
                ),
                _Choice(tr('臻品母带'), 'master', subtitle: tr('母带级无损臻品')),
              ])
                ListTile(
                  title: Text(c.label),
                  subtitle: c.subtitle == null ? null : Text(c.subtitle!),
                  trailing: c.value == cur
                      ? Icon(
                          Icons.check,
                          color: Theme.of(dialogContext).colorScheme.primary,
                        )
                      : null,
                  selected: c.value == cur,
                  onTap: () => Navigator.pop(dialogContext, c),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice != null) {
      final n = ref.read(settingsProvider.notifier);
      if (isOnline) {
        await n.setOnlineDefaultQuality(choice.value);
      } else {
        await n.setDownloadQuality(choice.value);
      }
    }
  }

  Future<void> _pickFailureBehavior(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.onlineFailureBehavior ?? 'stop';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (_) => _choiceSheet<String>(
        context,
        [
          _Choice(tr('自动换源'), 'autoswitch'),
          _Choice(tr('停止播放'), 'stop'),
          _Choice(tr('跳到下一首'), 'skip'),
        ],
        cur,
        labelOf: _failureBehaviorLabel,
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setOnlineFailureBehavior(choice.value);
    }
  }

  /// 首选换源音源：换源/重搜时优先命中的平台，空 = 按默认顺序
  Future<void> _pickPreferredSource(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.preferredOnlineSource ?? '';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (_) => _choiceSheet<String>(
        context,
        [
          _Choice(
            tr('自动'),
            '',
            subtitle: tr('按默认优先级换源（酷我 > QQ音乐 > 网易云 > 酷狗 > 咪咕）'),
          ),
          for (final src in kOnlineSources) _Choice(src.label, src.id),
        ],
        cur,
        labelOf: _preferredSourceLabel,
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setPreferredOnlineSource(choice.value);
    }
  }

  Future<void> _pickShareFailureBehavior(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.sharePlaybackFailureBehavior ?? 'pause';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (_) => _choiceSheet<String>(
        context,
        [
          _Choice(tr('暂停播放'), 'pause', subtitle: tr('分享歌曲起播失败时停止并显示错误')),
          _Choice(tr('替换播放'), 'replace', subtitle: tr('按来源信息走插件换源重播同一首歌')),
        ],
        cur,
        labelOf: _sharePlaybackFailureBehaviorLabel,
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setSharePlaybackFailureBehavior(choice.value);
    }
  }

  /// 曲间交叉淡入淡出的时长（秒）。
  Future<void> _pickCrossfadeSeconds(
    BuildContext context,
    AppSettings? s,
    SettingsNotifier n,
  ) async {
    final cur = s?.crossfadeSeconds ?? 5;
    final choice = await showSheetDialog<_Choice<int>>(
      context,
      (_) => _choiceSheet<int>(
        context,
        [
          for (final sec in const [2, 3, 5, 8, 12])
            _Choice('$sec s', sec, subtitle: sec == 5 ? tr('默认') : null),
        ],
        cur,
        labelOf: (v) => '$v s',
      ),
    );
    if (choice != null) {
      await n.setCrossfadeSeconds(choice.value);
    }
  }

  /// 跳过静音：静音判定阈值档位。
  Future<void> _pickSkipSilenceThreshold(
    BuildContext context,
    AppSettings? s,
    SettingsNotifier n,
  ) async {
    final cur = (s?.skipSilenceThresholdDb ?? -45.0).round();
    final choice = await showSheetDialog<_Choice<int>>(
      context,
      (_) => _choiceSheet<int>(
        context,
        [
          _Choice('-35 dB', -35, subtitle: tr('更灵敏：较安静的段落也会被剪')),
          _Choice('-40 dB', -40),
          _Choice('-45 dB', -45, subtitle: tr('默认：适合大多数歌曲')),
          _Choice('-50 dB', -50),
          _Choice('-55 dB', -55, subtitle: tr('更保守：只剪接近数字静音的段落')),
        ],
        cur,
        labelOf: (v) => '$v dB',
      ),
    );
    if (choice != null) {
      await n.setSkipSilenceThresholdDb(choice.value.toDouble());
    }
  }

  /// 跳过静音：静音段保留时长。
  Future<void> _pickSkipSilenceKeep(
    BuildContext context,
    AppSettings? s,
    SettingsNotifier n,
  ) async {
    final cur = s?.skipSilenceKeepMs ?? 500;
    final choice = await showSheetDialog<_Choice<int>>(
      context,
      (_) => _choiceSheet<int>(
        context,
        [
          _Choice('200 ms', 200, subtitle: tr('激进：长静音几乎只剩一小截')),
          _Choice('500 ms', 500, subtitle: tr('默认')),
          _Choice('1000 ms', 1000),
          _Choice('2000 ms', 2000, subtitle: tr('保守：只剪很长的静音段')),
        ],
        cur,
        labelOf: (v) => '$v ms',
      ),
    );
    if (choice != null) {
      await n.setSkipSilenceKeepMs(choice.value);
    }
  }

  Future<void> _pickQualityFallback(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.onlineQualityFallbackBehavior ?? 'lower';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (_) => _choiceSheet<String>(
        context,
        [
          _Choice(tr('暂停'), 'pause'),
          _Choice(tr('播放更低音质'), 'lower'),
          _Choice(tr('播放更高音质'), 'higher'),
        ],
        cur,
        labelOf: _qualityFallbackLabel,
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setOnlineQualityFallbackBehavior(choice.value);
    }
  }

  Future<void> _pickOutputDevice(BuildContext context, WidgetRef ref) async {
    final scheme = Theme.of(context).colorScheme;
    final supported = defaultTargetPlatform == TargetPlatform.android;
    final devices = await listOutputDevices();
    if (!context.mounted) return;
    final current =
        ref.read(settingsProvider).valueOrNull?.usbExclusiveDeviceId ?? -1;
    final byId = {for (final d in devices) d.id: d};

    final choice = await showSheetDialog<int>(context, (dialogContext) {
      final list = <(String, int)>[
        (tr('系统默认设备'), -1),
        for (final d in devices) (d.displayName, d.id),
      ];
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
              child: Text(
                tr('输出设备'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (!supported || devices.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  !supported ? tr('仅 Android 支持设备枚举') : tr('未检测到可用的输出设备'),
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (label, id) in list)
                        ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 0,
                          ),
                          selected: current == id,
                          title: Text(label),
                          subtitle: id == -1
                              ? null
                              : Text(
                                  _deviceFormatSubtitle(byId[id]) ?? '',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                          trailing: current == id
                              ? Icon(
                                  Icons.check,
                                  color: scheme.primary,
                                  size: 20,
                                )
                              : null,
                          onTap: () => Navigator.pop(dialogContext, id),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    });
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setUsbExclusiveDeviceId(choice);
    }
  }

  Future<void> _pickConcurrency(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = (s?.downloadConcurrency ?? 3).clamp(1, 5);
    final choice = await showSheetDialog<_Choice<int>>(
      context,
      (_) => _choiceSheet<int>(
        context,
        const [
          _Choice('1', 1),
          _Choice('2', 2),
          _Choice('3', 3),
          _Choice('4', 4),
          _Choice('5', 5),
        ],
        cur,
        labelOf: (v) => '$v',
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setDownloadConcurrency(choice.value);
    }
  }

  Future<void> _pickFileNameStyle(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.downloadFileNameStyle ?? 'artist-title';
    final choice = await showSheetDialog<_Choice<String>>(
      context,
      (_) => _choiceSheet<String>(
        context,
        [
          _Choice(tr('歌手 - 标题'), 'artist-title'),
          _Choice(tr('标题 - 歌手'), 'title-artist'),
          _Choice(tr('标题 - 歌手 - 专辑'), 'title-artist-album'),
        ],
        cur,
        labelOf: _fileNameStyleLabel,
      ),
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setDownloadFileNameStyle(choice.value);
    }
  }

  Future<void> _pickLyricsFormat(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.downloadLyricsFormat ?? 'lrc';
    final choice = await showModernChoiceSheet<String>(
      context: context,
      title: tr('歌词格式'),
      options: [
        ModernChoiceOption(
          label: 'LRC',
          value: 'lrc',
          subtitle: tr('带时间标签的歌词文件，支持同步显示'),
        ),
        ModernChoiceOption(
          label: 'TXT',
          value: 'txt',
          subtitle: tr('纯文本歌词，不带时间标签'),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setDownloadLyricsFormat(choice);
    }
  }

  Future<void> _pickLyricsStyle(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.downloadLyricsStyle ?? 'word-by-word';
    final choice = await showModernChoiceSheet<String>(
      context: context,
      title: tr('歌词风格'),
      options: [
        ModernChoiceOption(
          label: tr('内置逐字'),
          value: 'word-by-word',
          subtitle: tr('优先下载逐字歌词（无逐字时回退到逐行）'),
        ),
        ModernChoiceOption(
          label: tr('逐行'),
          value: 'line-by-line',
          subtitle: tr('仅下载标准逐行歌词'),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setDownloadLyricsStyle(choice);
    }
  }

  Future<void> _pickDownloadPath(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final curPath = s?.downloadPath ?? '';
    final isDefault = curPath.isEmpty;
    final curDisplay = SafChannel.isSafPath(curPath)
        ? SafChannel.friendlyFolderName(curPath)
        : curPath;

    final action = await showSheetDialog<String?>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('下载路径'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              isDefault
                  ? tr('当前使用默认下载目录')
                  : tr('当前路径：{path}', {'path': curDisplay}),
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              icon: const Icon(Icons.folder_open_outlined, size: 20),
              label: Text(tr('选择系统文件夹')),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: () => Navigator.pop(ctx, 'pick'),
            ),
            if (!isDefault) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.restore_outlined, size: 20),
                label: Text(tr('恢复默认下载目录')),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => Navigator.pop(ctx, 'default'),
              ),
            ],
          ],
        ),
      ),
    );

    if (action == null) return;

    if (action == 'default') {
      await ref.read(settingsProvider.notifier).setDownloadPath('');
      if (context.mounted) {
        showXianYuToast(context, tr('已恢复默认下载目录'));
      }
      return;
    }

    if (action == 'pick') {
      try {
        if (Platform.isAndroid && SafChannel.isSupported) {
          // Android 11+ 分区存储：以 SAF 目录树授权自选目录，不申请
          // MANAGE_EXTERNAL_STORAGE；写入由原生文档提供器在授权树内完成。
          final treeUri = await SafChannel.chooseFolderTree();
          if (treeUri == null || treeUri.isEmpty) return;
          await SafChannel.persistPermission(treeUri);
          await ref.read(settingsProvider.notifier).setDownloadPath(treeUri);
          if (context.mounted) {
            showXianYuToast(context, tr('下载路径已更新'));
          }
          return;
        }
        final selectedDir = await FilePicker.getDirectoryPath();
        if (selectedDir != null && selectedDir.trim().isNotEmpty) {
          final path = selectedDir.trim();
          if (path.startsWith('content://')) {
            if (context.mounted) {
              showXianYuToast(context, tr('该位置无法直接访问，请选择本地存储文件夹'));
            }
            return;
          }
          await ref.read(settingsProvider.notifier).setDownloadPath(path);
          if (context.mounted) {
            showXianYuToast(context, tr('下载路径已更新'));
          }
        }
      } catch (e) {
        if (context.mounted) {
          showXianYuToast(context, tr('选择目录失败：{e}', {'e': e}));
        }
      }
    }
  }
}
