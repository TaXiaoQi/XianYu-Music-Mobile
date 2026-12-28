import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletOverlayChannel, DropletHoleClipper, PaintOnlyHoleClip;

import '../core/settings.dart';
import '../cloud/cloud_credentials_store.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_provider.dart';
import '../theme/theme_tint.dart';
import 'xianyu_glass.dart';
import '../ui/blur_budget.dart';
import '../ui/glass_settings.dart';
import 'liquid_glass_tab_indicator.dart';
import 'page_search_bar.dart';
import '../ui/press_scale.dart';

part 'floating_search_bar.bars.dart';
part 'floating_search_bar.fields.dart';

Widget floatingChromeBar(
  BuildContext context, {
  Widget? leading,
  required Widget title,
  List<Widget> actions = const [],
  PreferredSizeWidget? bottom,
  TabController? bottomTabController,

  /// true：title 自带胶囊形态（横屏悬浮搜索条），直接 Expanded 撑满，
  /// 不再包 XianyuPill（防双层胶囊）；默认 false 走竖屏页签标题胶囊
  bool expandedTitle = false,

  /// 顶距覆盖：横屏延伸进摄像头区时 statusBar 是挖孔高度（60+），
  /// 悬浮 chrome 要贴顶，由调用方传 8 绕开
  double? topInset,

  /// 品牌胶囊：贴左独立悬浮（横屏悬浮态左缘「弦予音乐」，Rail 上方），
  /// 调用方自带胶囊形态与挖孔避让；工具行不从它续排
  Widget? brand,

  /// 工具行（leading/title/actions）左缩进：横屏悬浮态传 rail 宽-12，
  /// 工具行从 rail 中线起排跟手分隔线；默认 0 紧贴左缘（竖屏）
  double leadIndent = 0,
}) {
  final statusBar = topInset ?? MediaQuery.paddingOf(context).top;
  final bottomH = bottom?.preferredSize.height ?? 0;
  // leadIndent > 0（横屏首页 chrome）：品牌贴左独立悬浮、工具行从缩进处
  // 起排；leadIndent == 0（pane 内 chrome/竖屏）：品牌在流内续排不遮返回
  final brandInFlow = leadIndent <= 0 && brand != null;
  final lead = <Widget>[
    if (brandInFlow) ...[brand, const SizedBox(width: 10)],
    if (leading != null) ...[
      _chromeGlassAction(context, leading),
      const SizedBox(width: 10),
    ],
  ];
  Widget? bottomRow;
  if (bottom is PageSearchBarBottom) {
    bottomRow = SizedBox(
      height: bottomH,
      child: Align(
        alignment: Alignment.center,
        child: FloatingSearchBar(
          onTap: bottom.onTap,
          onRecognize: bottom.onRecognize,
        ),
      ),
    );
  } else if (bottom != null) {
    bottomRow = FloatingTabPill(
      height: bottomH,
      controller: bottomTabController,
      child: bottom,
    );
  }
  return RepaintBoundary(
    child: Padding(
      padding: EdgeInsets.fromLTRB(12, statusBar + 8, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: kToolbarHeight - 8,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // 工具行：leadIndent 从 rail 中线起排（拖分隔线联动）；
                // 无缩进时品牌已在 lead 流内
                Padding(
                  padding: EdgeInsets.only(left: leadIndent),
                  child: Row(
                    children: [
                      ...lead,
                      if (expandedTitle)
                        Expanded(child: title)
                      else ...[
                        XianyuPill(
                          radius: 20,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: SizedBox(
                              height: 40,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: DefaultTextStyle(
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.3,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
                                  child: title,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                      ],
                      for (final a in actions) ...[
                        const SizedBox(width: 10),
                        _chromeGlassAction(context, a),
                      ],
                    ],
                  ),
                ),
                // 品牌胶囊：贴左独立悬浮（Rail 上方），仅缩进布局时叠加
                if (brand != null && !brandInFlow)
                  Align(alignment: Alignment.centerLeft, child: brand),
              ],
            ),
          ),
          ?bottomRow,
        ],
      ),
    ),
  );
}

Widget _chromeGlassAction(BuildContext context, Widget w) {
  if (w is BackButton) {
    return XianyuIconButton(
      icon: Icons.arrow_back,
      onTap: w.onPressed ?? () => Navigator.of(context).maybePop(),
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    );
  }
  if (w is IconButton) {
    final ic = w.icon;
    return XianyuIconButton(
      icon: ic is Icon ? ic.icon : null,
      iconChild: ic is Icon ? null : ic,
      color: w.color ?? (ic is Icon ? ic.color : null),
      tooltip: w.tooltip,
      onTap: w.onPressed,
    );
  }
  if (w is SizedBox) return w;
  return XianyuPill(
    radius: 20,
    child: IconTheme(
      data: const IconThemeData(
        size: 20,
      ).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      child: w,
    ),
  );
}
