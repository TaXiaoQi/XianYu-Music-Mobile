import 'dart:io';

import 'package:flutter/foundation.dart';

import 'library_platform.dart';

abstract final class PlatformCaps {
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  static bool get isIOS => !kIsWeb && Platform.isIOS;

  static bool get isOhos => !kIsWeb && Platform.operatingSystem == 'ohos';

  /// 本地音乐文件管理的能力矩阵（目录授权 / 扫描 / 删除 / 排序），
  /// 全部来自共享核心 `music::library_platform`。新平台接入时只需改核心表，
  /// 页面判断改读这里而不是继续堆 `Platform.isAndroid || Platform.isIOS`。
  static LibraryPlatformCaps get libraryCaps => LibraryPlatformCaps.current;

  /// 桌面歌词：Android 走系统悬浮窗；iOS 走画中画（PiP）小窗，
  /// 两者都是「跨应用悬浮」的合法手段，Dart 层协议一致
  static bool get supportsFloatingLyrics => isAndroid || isIOS;

  static bool get supportsStatusBarLyrics => isAndroid;

  /// 蓝牙/车机歌词：歌词行写入媒体会话标题走蓝牙 AVRCP。
  /// Android 走 MediaSession，iOS 走 Now Playing（audio_service），
  /// 两端媒体会话都承载，iOS 同样可用
  static bool get supportsBluetoothLyrics => isAndroid || isIOS;

  static bool get supportsHomeWidgets => isAndroid;

  static bool get supportsLiveActivity => isIOS;

  /// 直接扫描系统目录（Android SAF tree / 桌面真实路径），不需要沙盒导入。
  /// 判定来自共享能力矩阵，页面不再写 `Platform.isAndroid`。
  static bool get supportsFolderScan => libraryCaps.supportsDirectScan;

  /// 需要把文件纳入「应用可见范围」的曲库模型：鸿蒙复制进沙盒、
  /// iOS 走安全作用域书签授权。这类平台的「添加文件夹」是导入分支。
  static bool get supportsSandboxLibrary => libraryCaps.usesSandboxLibrary;

  /// 下载歌曲批量移动到系统公共目录：仅鸿蒙有公共目录写权限
  static bool get supportsBatchMoveToPublicDir =>
      libraryCaps.supportsPublicDirExport;

  static bool get showsLibraryAddEntry => libraryCaps.showsAddFolderEntry;

  static bool get supportsCustomDownloadDir => isAndroid;

  static bool get supportsQQShare => isAndroid || isIOS || isOhos;

  static bool get supportsInAppUpdate => isAndroid;

  /// 歌词界面常亮：wakelock_plus 官方覆盖 Android/iOS/桌面端，
  /// ohos 无实现（调用会抛 MissingPluginException），跳过
  static bool get supportsLyricsKeepAwake => isAndroid || isIOS;

  static bool get supportsDownloadNotification => isAndroid;
}
