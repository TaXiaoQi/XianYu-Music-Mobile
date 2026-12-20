import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';

class TopListsPreview {
  final bool checking;
  final bool loading;
  final bool loaded;
  final bool hasSource;
  final String? sourceName;
  final List<MfSheetItem> boards;

  const TopListsPreview({
    this.checking = true,
    this.loading = false,
    this.loaded = false,
    this.hasSource = false,
    this.sourceName,
    this.boards = const [],
  });

  bool get noSources => loaded && !hasSource && !loading;
}

class TopListsPreviewNotifier extends StateNotifier<TopListsPreview> {
  TopListsPreviewNotifier(this._ref) : super(const TopListsPreview()) {
    _ref.listen<PluginListState>(pluginManagerProvider, (_, next) async {
      // 插件顺序（主页榜单卡片的展示顺序来源）变化时按新顺序重取预览；
      // 其余变化（如启停）不打扰已加载的预览，避免闪烁与重复请求
      final sig = next.sources.map((s) => s.id).join(',');
      final orderChanged = _lastOrderSig != null && _lastOrderSig != sig;
      _lastOrderSig = sig;
      if (state.loaded && state.hasSource && !state.loading) {
        if (orderChanged) await _run();
        return;
      }
      if (!state.loading) await _run();
    });
    _run();
  }

  final Ref _ref;
  String? _lastOrderSig;
  bool _running = false;
  // 首页榜单行是横向滚动列表：预览条数按宽屏（平板/车机）一屏约 12 张
  // 取 16，源数据够长即可顶满视口，多余部分滚动可见
  static const _previewCount = 16;

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      var sources = _ref.read(pluginManagerProvider).sources;
      if (sources.isEmpty) {
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          final s = _ref.read(pluginManagerProvider).sources;
          if (s.isNotEmpty) {
            sources = s;
            break;
          }
        }
      }
      final catalog = PluginCatalogService(engine, sources);
      // MF 源需过插件方法检测，LX 源由 lx_toplist 兜底模块保证能力
      final mfCandidates = catalog.musicFreeSources;
      final lxSources = catalog.lxToplistSources;
      if (mfCandidates.isEmpty && lxSources.isEmpty) {
        state = const TopListsPreview(loaded: true, checking: false);
        return;
      }

      final basePlugins = <PluginSource>[];
      await Future.wait(
        mfCandidates.map((s) async {
          if (await catalog.supportsTopLists(s)) basePlugins.add(s);
        }),
      );
      basePlugins.addAll(lxSources);
      if (basePlugins.isEmpty) {
        state = const TopListsPreview(
          loaded: true,
          checking: false,
          boards: [],
        );
        return;
      }

      // 基础源先排序，LX 源再按内部平台拆分（与搜索结果页同款）
      const lxKeys = {'wy', 'kg', 'kw', 'tx'};
      final ordered = <({PluginSource plugin, String? lxKey, String name})>[];
      for (final p in sortPluginSources(basePlugins)) {
        if (p.format != PluginFormat.lx) {
          ordered.add((plugin: p, lxKey: null, name: p.name));
          continue;
        }
        final keys = p.sources.where(lxKeys.contains).toSet();
        if (keys.length <= 1) {
          final key = keys.isEmpty ? null : keys.first;
          ordered.add((plugin: p, lxKey: key, name: p.name));
        } else {
          for (final key in keys) {
            ordered.add((
              plugin: p,
              lxKey: key,
              name: lxPlatformDisplayName(key),
            ));
          }
        }
      }

      state = TopListsPreview(
        checking: false,
        loading: true,
        loaded: true,
        hasSource: true,
        sourceName: ordered.first.name,
      );
      var chosen = ordered.first;
      var boards = const <MfSheetItem>[];
      for (final c in ordered) {
        final b = await catalog.getTopLists(c.plugin, lxKey: c.lxKey);
        if (b.isNotEmpty) {
          chosen = c;
          boards = b;
          break;
        }
      }
      final previewBoards = boards.take(_previewCount).toList();
      state = TopListsPreview(
        checking: false,
        loading: false,
        loaded: true,
        hasSource: true,
        sourceName: chosen.name,
        boards: previewBoards,
      );
      // 插件榜单常为静态图标占位（API 无封面），先展示再后台回填真实封面
      final enriched = await catalog.enrichTopListCovers(
        chosen.plugin,
        previewBoards,
      );
      if (!identical(enriched, previewBoards)) {
        state = TopListsPreview(
          checking: false,
          loading: false,
          loaded: true,
          hasSource: true,
          sourceName: chosen.name,
          boards: enriched,
        );
      }
    } catch (e) {
      AppLog.warn('home', '榜单预览刷新失败: $e');
      if (mounted) {
        state = TopListsPreview(
          loaded: true,
          checking: false,
          hasSource: _ref.read(pluginManagerProvider).sources.isNotEmpty,
        );
      }
    } finally {
      _running = false;
    }
  }
}

final topListsPreviewProvider =
    StateNotifierProvider<TopListsPreviewNotifier, TopListsPreview>(
      (ref) => TopListsPreviewNotifier(ref),
    );
