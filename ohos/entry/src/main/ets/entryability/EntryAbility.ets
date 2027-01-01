
import { FlutterAbility, FlutterEngine, MethodChannel } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { FolderImportChannel } from '../plugins/FolderImportChannel';
import { DeviceInfoChannel } from '../plugins/DeviceInfoChannel';
import { UsbExclusivePlayer } from '../plugins/UsbExclusivePlayer';
import { fileIo as fs } from '@kit.CoreFileKit';
import { AbilityConstant, Want } from '@kit.AbilityKit';
import { WatchLinkServerDispatcher } from './WatchLinkServerDispatcher';

export default class EntryAbility extends FlutterAbility {
  private pendingDeepLink: string = '';
  private deepLinkChannel: MethodChannel | null = null;

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    // 曲库「导入文件夹」通道：picker 选公共目录 → 物化进沙盒（免权限声明）
    FolderImportChannel.attach(
      flutterEngine.dartExecutor.getBinaryMessenger(), this.context)
    // 设备信息通道：反馈/日志上报带品牌机型与鸿蒙版本号
    DeviceInfoChannel.attach(
      flutterEngine.dartExecutor.getBinaryMessenger(), this.context)
    // USB 独占输出（椒盐式）：Rust 管线产 PCM，本类 claim UAC 接口后
    // 等时传输直写 DAC；控制面 start/stop + 数据面 push（Dart 每 8ms 推）
    UsbExclusivePlayer.attach(flutterEngine.dartExecutor.getBinaryMessenger())
    // 手表联动 SPP 通道（ohos 服务端角色）：协议与安卓 WatchLink.kt
    // 一致（字节管道 + Dart 侧帧/心跳），实机差异见 WatchLinkServerDispatcher。
    WatchLinkServerDispatcher.attach(
      flutterEngine.dartExecutor.getBinaryMessenger(), this.context)
    // xianyu:// 深链桥：协议与 Android MainActivity / iOS SceneDelegate 完全一致 ——
    // Dart → 原生 `getInitialDeepLink`（取冷启动暂存），原生 → Dart `onDeepLink`
    // （运行期投递）。Dart 侧 lib/src/deeplink/deep_link_handler.dart 无需改动。
    this.deepLinkChannel = new MethodChannel(
      flutterEngine.dartExecutor.getBinaryMessenger(), 'xianyu/deeplink');
    this.deepLinkChannel.setMethodCallHandler({
      onMethodCall: (call, result) => {
        if (call.method === 'getInitialDeepLink') {
          result.success(this.pendingDeepLink === '' ? null : this.pendingDeepLink);
          this.pendingDeepLink = '';
        } else {
          result.notImplemented();
        }
      }
    });
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onCreate(want, launchParam)
    // 冷启动带 .js 打开：此刻 Flutter 侧尚未注册 handler，投递会丢失，
    // 暂存 pendingDeepLink 由 Dart 启动时经 getInitialDeepLink 主动拉取。
    this.handleOpenWant(want)
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onNewWant(want, launchParam)
    this.handleOpenWant(want)
  }

  onDestroy(): void {
    WatchLinkServerDispatcher.releaseAll()
    UsbExclusivePlayer.releaseAll()
    super.onDestroy()
  }

  onWindowStageDestroy(): void {
    WatchLinkServerDispatcher.releaseAll()
    UsbExclusivePlayer.releaseAll()
    super.onWindowStageDestroy()
  }

  // 文件管理器/浏览器「打开」受支持文件（module.json5 skills 声明
  // general.javascript / general.audio 等 UTD + viewData）：把 want.uri 物化到
  // 沙盒缓存（沙盒副本不随原文件移动/删除失效），按类型封装成与 Android 端
  // MainActivity / iOS SceneDelegate 同构的 xianyu://open 深链，复用 Dart 派发
  // 管线：.js 插件脚本 → target=plugin（导入插件）；.json 主题包 →
  // target=theme（导入并应用）；音频 → target=file（直接播放）。
  private async handleOpenWant(want: Want): Promise<void> {
    const uri = want.uri;
    if (!uri) {
      return;
    }
    const rawName = uri.substring(uri.lastIndexOf('/') + 1);
    let fileName = rawName;
    try {
      fileName = decodeURIComponent(rawName);
    } catch (_) {
      fileName = rawName;
    }
    const dot = fileName.lastIndexOf('.');
    const ext = dot > 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    const isJs = ext === 'js';
    // .json 主题包：文件管理器「打开」→ 导入并应用（target=theme）。
    // 与 general.javascript（插件）/ general.audio（音频）同一管线。
    const isTheme = ext === 'json';
    if (!isJs && !isTheme && !EntryAbility.audioExtensions.has(ext)) {
      return;
    }
    let src: fs.File | null = null;
    try {
      // 异步打开/拷贝，避免在 Ability 主线程同步拷贝大音频文件；
      // 目标重名时追加时间戳后缀，不覆盖仍在导入/播放的上一份副本。
      const dest = this.uniqueCacheDest(fileName);
      src = await fs.open(uri, fs.OpenMode.READ_ONLY);
      await fs.copyFile(src.fd, dest);
      const target = isJs ? 'plugin' : isTheme ? 'theme' : 'file';
      const link =
        `xianyu://open?target=${target}&name=${encodeURIComponent(fileName)}` +
        `&file=${encodeURIComponent(dest)}`;
      this.pendingDeepLink = link;
      this.deepLinkChannel?.invokeMethod('onDeepLink', link);
    } catch (e) {
      // 读取失败（无 URI 读权限/云文件未下载等）：静默放弃，不影响正常启动
    } finally {
      if (src != null) {
        try {
          await fs.close(src);
        } catch (_) {
          // 关闭失败：避免影响主流程
        }
      }
    }
  }

  // 缓存目录下生成不覆盖既有文件的目标路径（重名追加 _时间戳_序号）。
  private uniqueCacheDest(fileName: string): string {
    const first = `${this.context.cacheDir}/${fileName}`;
    try {
      if (!fs.accessSync(first)) {
        return first;
      }
    } catch (_) {
      return first;
    }
    const dot = fileName.lastIndexOf('.');
    const stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    const ext = dot > 0 ? fileName.substring(dot) : '';
    const stamp = Date.now();
    let seq = 0;
    let candidate = `${this.context.cacheDir}/${stem}_${stamp}_${seq}${ext}`;
    while (true) {
      try {
        if (!fs.accessSync(candidate)) {
          return candidate;
        }
      } catch (_) {
        return candidate;
      }
      seq++;
      candidate = `${this.context.cacheDir}/${stem}_${stamp}_${seq}${ext}`;
    }
  }

  // 音频扩展名集合：与桌面端文件关联清单（audioFileAssociations.ts /
  // file_assoc.rs AUDIO_EXTENSIONS）及 Android 端 intent-filter 对齐。
  private static readonly audioExtensions = new Set([
    'aac', 'aif', 'aiff', 'flac', 'm4a', 'm4b', 'mp3', 'mp4', 'oga', 'ogg', 'opus', 'wav',
  ]);
}
