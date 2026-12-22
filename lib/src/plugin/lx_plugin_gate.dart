import 'package:xianyu_client_shared/lx_plugin_gate.dart';

import 'host_sheet_import.dart';
import 'plugin_models.dart';

/// 判断 lx 直接引擎的平台门控（对应平台有已启用插件才放开）。
///
/// 规则实现统一在共享 Dart 包 `xianyu_client_shared/lx_plugin_gate.dart`，
/// 与桌面端 lxPluginGate.ts 同步；App 端只负责把本地模型映射为共享条目。
/// - wy/tx/kw/kg/mg：必须有启用的 lx 插件且声明了该平台 source；
/// - qishui：除 lx 的 qs source 外，还允许 musicfree/anime 源且
///   `QishuiSheetImport.isQishuiSource` 判定命中汽水。
bool hasEnabledLxPluginFor(List<PluginSource> plugins, String platform) {
  return hasEnabledLxPluginForPlatform(
    plugins: plugins.map(
      (p) => LxPluginGateEntry(
        enabled: p.enabled,
        isLx: p.format == PluginFormat.lx,
        sources: p.sources,
        name: p.name,
      ),
    ),
    platform: platform,
    isQishuiSource: QishuiSheetImport.isQishuiSource,
  );
}
