/// 网络请求统一策略常量：超时、重定向、响应体上限集中管理，避免散落魔法数字。
abstract final class NetworkPolicy {
  /// 通用建连超时（共享客户端/在线探测）。
  static const Duration connectionTimeout = Duration(seconds: 12);

  /// 默认重定向跟随上限（逐跳 SSRF 校验场景）。
  static const int defaultMaxRedirects = 5;

  /// 媒体下载/代理建连超时。
  static const Duration mediaConnectionTimeout = Duration(seconds: 10);
  static const Duration mediaResponseTimeout = Duration(seconds: 20);
  static const Duration mediaStallTimeout = Duration(seconds: 10);

  /// 探测类请求超时。
  static const Duration probeConnectionTimeout = Duration(seconds: 8);
  static const Duration probeResponseTimeout = Duration(seconds: 8);
  static const Duration probeReadTimeout = Duration(seconds: 3);

  /// 插件脚本下载超时与大小上限。
  static const Duration pluginConnectionTimeout = Duration(seconds: 15);
  static const Duration pluginResponseTimeout = Duration(seconds: 20);
  static const Duration pluginBodyTimeout = Duration(seconds: 60);
  static const int pluginScriptMaxBytes = 16 * 1024 * 1024;
  static const int pluginErrorBodyMaxBytes = 1024;
}
