part of 'shell.dart';

sealed class LandscapeDetail {
  const LandscapeDetail();
}

/// 本地歌曲列表（本地库歌手/专辑下钻、搜索页本地命中下钻）
class LandscapeSongListDetail extends LandscapeDetail {
  const LandscapeSongListDetail({required this.title, required this.loader});

  final String title;
  final Future<List<Song>> Function() loader;
}

/// 在线歌手/专辑/歌单/榜单详情
class LandscapeOnlineDetail extends LandscapeDetail {
  const LandscapeOnlineDetail(this.args);

  final OnlineDetailArgs args;
}

/// 网盘歌手/专辑分组下钻
class LandscapeCloudGroupDetail extends LandscapeDetail {
  const LandscapeCloudGroupDetail({required this.title, required this.items});

  final String title;
  final List<QueueItem> items;
}

/// 本地扫描目录勾选（文件夹页「添加目录」下钻）
class LandscapeFolderPickerDetail extends LandscapeDetail {
  const LandscapeFolderPickerDetail();
}

/// 远程音乐库管理（文件夹页左列入口下钻）
class LandscapeRemoteLibraryDetail extends LandscapeDetail {
  const LandscapeRemoteLibraryDetail();
}

/// 音源管理（文件夹页/网盘页/网盘浏览器入口下钻）
class LandscapeCloudManageDetail extends LandscapeDetail {
  const LandscapeCloudManageDetail();
}

/// 网盘已选文件夹管理（文件夹页网盘树「选择文件夹」下钻）
class LandscapeCloudPickerDetail extends LandscapeDetail {
  const LandscapeCloudPickerDetail({
    required this.providerId,
    required this.accountId,
  });

  final String providerId;
  final String accountId;
}

/// 壳层顶栏分支覆盖：分支页（如插件管理）把标题与右上角动作上交壳层，
/// 页面自身只渲染内容——底栏/顶栏/搜索条全部复用公共容器。
/// 页面 initState 注册、dispose 清除；未注册时顶栏走各分支默认形态
class ShellTopBarAction {
  const ShellTopBarAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
}

class ShellTopBarOverride {
  const ShellTopBarOverride({required this.title, required this.actions});

  final String title;
  final List<ShellTopBarAction> actions;

  /// 值等：重复注册同标题同动作（如横竖屏切换重写）不再触发
  /// shellTopBarOverrideProvider 的监听方（横屏壳 pane）无谓 rebuild。
  /// onPressed 闭包按同一函数实例判等（页面方法引用稳定）。
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ShellTopBarOverride &&
        other.title == title &&
        other.actions.length == actions.length &&
        () {
          for (var i = 0; i < actions.length; i++) {
            final a = actions[i];
            final b = other.actions[i];
            if (a.icon != b.icon || a.tooltip != b.tooltip) return false;
          }
          return true;
        }();
  }

  @override
  int get hashCode => Object.hash(title, actions.length);
}

class EmbeddedShellScope extends InheritedWidget {
  const EmbeddedShellScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EmbeddedShellScope>() != null;

  @override
  bool updateShouldNotify(EmbeddedShellScope oldWidget) => false;
}
