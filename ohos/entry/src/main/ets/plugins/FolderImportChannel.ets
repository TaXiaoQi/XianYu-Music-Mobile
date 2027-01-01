import {
  BinaryMessenger,
  Log,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';

// ArkTS 禁止 any/unknown（arkts-no-any-unknown），返回结构用显式
// interface 声明（对象字面量带显式类型即合法）。
interface ImportResult {
  imported: number;
  failed: string[];
}

interface ExportResult {
  exported: number;
  skipped: string[];
  failed: string[];
}

const TAG = 'FolderImportChannel';

/**
 * 鸿蒙曲库「导入文件夹」通道（channel: xianyu/ohos_folder）。
 *
 * 职责：DocumentViewPicker 文件夹选择（selectMode=FOLDER，临时授权、
 * 免权限声明）→ 递归列出受支持音频 → 物化（复制）到应用沙盒。
 * 授权仅存活于前台，复制完成后不再依赖授权；重启重扫扫的是沙盒副本，
 * 因此不做持久化授权（FILE_ACCESS_PERSIST）。
 *
 * 协议对应 Dart 侧 lib/src/library/ohos_folder_channel.dart：
 * - pickFolder → string?（取消/不支持/失败均 null）
 * - listAudioFiles(folderUri, exts) → [{name, rel}]（rel 以 / 开头的相对路径）
 * - importFiles(folderUri, rels[], destDir) → {imported, failed}
 *   （保持相对目录结构落盘，沙盒递归扫描天然兼容）
 * - exportFiles(folderUri, paths[]) → {exported, skipped, failed}
 *   （沙盒真实路径 → 授权目录子文件 uri；目标已存在跳过不覆盖）
 */
export class FolderImportChannel {
  static attach(messenger: BinaryMessenger, context: common.UIAbilityContext): void {
    const channel = new MethodChannel(messenger, 'xianyu/ohos_folder');
    channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        switch (call.method) {
          case 'pickFolder':
            FolderImportChannel.pickFolder(context, result);
            break;
          case 'listAudioFiles':
            FolderImportChannel.listAudioFiles(call, result);
            break;
          case 'importFiles':
            FolderImportChannel.importFiles(call, result);
            break;
          case 'exportFiles':
            FolderImportChannel.exportFiles(call, result);
            break;
          default:
            result.notImplemented();
        }
      },
    });
  }

  private static pickFolder(context: common.UIAbilityContext, result: MethodResult): void {
    if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
      Log.w(TAG, 'FolderSelection syscap not supported');
      result.success(null);
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1; // 目录选择单次仅 1 个（API 23 起才放开）
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    const documentPicker = new picker.DocumentViewPicker(context);
    documentPicker.select(options).then((uris: string[]) => {
      result.success(uris != null && uris.length > 0 ? uris[0] : null);
    }).catch((err: BusinessError<Error>) => {
      // 用户取消（13900042?）/拉起失败一律静默回 null，与 Android SAF 取消语义一致
      Log.w(TAG, `pickFolder failed: code=${err.code} msg=${err.message}`);
      result.success(null);
    });
  }

  private static listAudioFiles(call: MethodCall, result: MethodResult): void {
    const uri: string = call.argument('folderUri') as string;
    const exts: string[] = call.argument('exts') as string[];
    const extSet: Set<string> = new Set((exts ?? []).map((e: string): string => e.toLowerCase()));
    // listFileSync 的 File 重载在当前 SDK 不可用（仅 string path），
    // 直接传 picker 授权 uri。部分 API 版本/机型对含百分号编码段的
    // picker 目录 uri 返回 ENOENT、或 recursion 实现异常，依次兜底：
    // 1) uri 递归列出 → 2) 解码后 uri 递归列出 → 3) 非递归手动遍历。
    let rels: string[] | null = null;
    let lastErr = '';
    try {
      rels = fs.listFileSync(uri, { recursion: true });
    } catch (e) {
      lastErr = `${e}`;
      Log.w(TAG, `listFile(uri, recursion) failed: ${e}`);
    }
    if (rels == null) {
      try {
        rels = fs.listFileSync(FolderImportChannel.decodeUri(uri), { recursion: true });
      } catch (e) {
        lastErr = `${e}`;
        Log.w(TAG, `listFile(decoded, recursion) failed: ${e}`);
      }
    }
    if (rels == null) {
      try {
        const acc: string[] = [];
        FolderImportChannel.walk(uri, '', acc, 0);
        rels = acc;
      } catch (e) {
        lastErr = `${e}`;
        Log.w(TAG, `manual walk failed: ${e}`);
      }
    }
    if (rels == null) {
      Log.e(TAG, `listAudioFiles failed: ${lastErr}`);
      result.error('LIST_FAILED', lastErr, null);
      return;
    }
    // ArkTS 禁止无类型对象字面量（arkts-no-untyped-obj-literals），
    // 条目用 Map<string, string> 表达（Dart 侧同为 Map，协议不变）。
    const out: Array<Map<string, string>> = [];
    for (const rawRel of rels) {
      // listFileSync 返回不带前导 / 的相对路径，walk 兜底带 /：统一成
      // Dart 契约的「单个 / 开头」形式，避免两端拼接出目录外路径。
      const rel = FolderImportChannel.normalizeRel(rawRel);
      const name: string = rel.substring(rel.lastIndexOf('/') + 1);
      const dot = name.lastIndexOf('.');
      const ext = dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
      if (!extSet.has(ext)) {
        continue;
      }
      const item = new Map<string, string>();
      item.set('name', name);
      item.set('rel', rel);
      out.push(item);
    }
    result.success(out);
  }

  // 统一为单个前导 / 的相对路径（不使用正则，兼容 ArkTS 严格模式）。
  private static normalizeRel(rel: string): string {
    let clean = rel;
    while (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    return `/${clean}`;
  }

  // picker uri 各段为百分号编码；个别版本 listFile 按字面路径解析，
  // 编码段匹配不到真实目录导致 ENOENT，解码后再试。
  private static decodeUri(uri: string): string {
    try {
      return decodeURIComponent(uri);
    } catch (_) {
      return uri;
    }
  }

  // listFileSync 单层列出，raw uri 失败时退回解码 uri。
  private static listDirEntries(dirUri: string): string[] {
    try {
      return fs.listFileSync(dirUri);
    } catch (e) {
      Log.w(TAG, `listFile(${dirUri}) failed: ${e}`);
      return fs.listFileSync(FolderImportChannel.decodeUri(dirUri));
    }
  }

  // 手动遍历兜底：逐层 listFileSync + statSync 判目录，rel 以 / 开头。
  private static walk(baseUri: string, prefix: string, acc: string[], depth: number): void {
    if (depth >= 10) {
      return;
    }
    const dirUri = prefix.length === 0 ? baseUri : FolderImportChannel.childUri(baseUri, prefix);
    const entries: string[] = FolderImportChannel.listDirEntries(dirUri);
    for (const name of entries) {
      const rel = `${prefix}/${name}`;
      const child = FolderImportChannel.childUri(baseUri, rel);
      let isDir = false;
      try {
        isDir = fs.statSync(child).isDirectory();
      } catch (_) {
        isDir = false;
      }
      if (isDir) {
        FolderImportChannel.walk(baseUri, rel, acc, depth + 1);
      } else {
        acc.push(rel);
      }
    }
  }

  private static importFiles(call: MethodCall, result: MethodResult): void {
    const folderUri: string = call.argument('folderUri') as string;
    const rels: string[] = call.argument('rels') as string[];
    const destDir: string = call.argument('destDir') as string;
    const cleanDest = destDir.endsWith('/')
      ? destDir.substring(0, destDir.length - 1) : destDir;
    try {
      fs.mkdirSync(cleanDest, true);
    } catch (_) {
      // 已存在则忽略
    }
    let imported = 0;
    const failed: string[] = [];
    for (const rawRel of rels) {
      const rel = FolderImportChannel.normalizeRel(rawRel);
      const name: string = rel.substring(rel.lastIndexOf('/') + 1);
      // cleanRel 恒以 / 开头且 base 无尾 /：destPath 必落在 cleanDest 内。
      const destPath = `${cleanDest}${rel}`;
      const parent = destPath.substring(0, destPath.lastIndexOf('/'));
      if (parent.length > 0 && parent !== cleanDest) {
        try {
          fs.mkdirSync(parent, true);
        } catch (_) {
          // 已存在则忽略
        }
      }
      let src: fs.File | null = null;
      try {
        src = fs.openSync(FolderImportChannel.childUri(folderUri, rel), fs.OpenMode.READ_ONLY);
        fs.copyFileSync(src.fd, destPath);
        imported++;
      } catch (e) {
        Log.e(TAG, `copy ${rel} failed: ${e}`);
        failed.push(name);
      } finally {
        if (src != null) {
          try {
            fs.closeSync(src);
          } catch (_) {
            // ignore
          }
        }
      }
    }
    const done: ImportResult = { imported, failed };
    result.success(done);
  }

  // picker 返回的 folderUri 各段已 URL 编码，而 listFile 返回的相对路径是
  // 原始文件名（中文/空格未编码），子文件 uri 需对每段重新编码后拼接。
  private static childUri(folderUri: string, rel: string): string {
    const segs: string[] = rel.split('/').filter((s: string): boolean => s.length > 0);
    const encoded: string = segs.map((s: string): string => encodeURIComponent(s)).join('/');
    return `${folderUri}/${encoded}`;
  }

  /**
   * 导出沙盒文件到 picker 授权目录（「批量移动/导出」）。
   * src 为沙盒真实路径，dest 为授权目录下子文件 uri。目标已存在时：
   * 大小一致视为同一内容（此前导出的副本）→ 计入 exported（不重复复制，
   * 调用方可据此删原件实现重复「移动」）；大小不一致 → skipped 防误覆盖。
   * 复制失败进 failed。skipped/failed 均为文件名名单（调用方据此确定
   * 可安全删除原件的成功集合）。协议：{exported, skipped[], failed[]}。
   */
  private static exportFiles(call: MethodCall, result: MethodResult): void {
    const folderUri: string = call.argument('folderUri') as string;
    const paths: string[] = call.argument('paths') as string[];
    let exported = 0;
    const skipped: string[] = [];
    const failed: string[] = [];
    for (const p of paths) {
      const name: string = p.substring(p.lastIndexOf('/') + 1);
      const dest = `${folderUri}/${encodeURIComponent(name)}`;
      let exists = false;
      try {
        fs.accessSync(dest);
        exists = true;
      } catch (_) {
        // 不存在 → 正常导出
      }
      if (exists) {
        let same = false;
        try {
          same = fs.statSync(p).size === fs.statSync(dest).size;
        } catch (_) {
          same = false;
        }
        if (same) {
          exported++;
        } else {
          skipped.push(name);
        }
        continue;
      }
      try {
        fs.copyFileSync(p, dest);
        exported++;
      } catch (e) {
        Log.e(TAG, `export ${name} failed: ${e}`);
        failed.push(name);
      }
    }
    const done: ExportResult = { exported, skipped, failed };
    result.success(done);
  }
}
