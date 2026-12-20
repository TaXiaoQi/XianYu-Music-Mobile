part of 'plugin_provider.dart';

extension PluginManagerPart2 on PluginManager {
  Future<void> toggleAll(bool enabled) async {
    final changed = _extState.sources
        .where((s) => s.enabled != enabled)
        .toList();
    if (changed.isEmpty) return;
    final engine = await _getEngine();
    final now = DateTime.now().millisecondsSinceEpoch;
    // 仅实际切换的插件打点（enabled LWW 依据），未变更项时间戳保持不动
    final list = _extState.sources
        .map(
          (s) => s.enabled == enabled
              ? s
              : s.copyWith(enabled: enabled, enabledUpdatedAt: now),
        )
        .toList();
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
    for (final s in changed) {
      if (!enabled) {
        await engine.destroy(s.id);
      }
      bakaManager.clearCache(s.id);
    }
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  Future<void> remove(String id) async {
    final engine = await _getEngine();
    await engine.destroy(id);
    await engine.store.deleteScript(id);
    final list = _extState.sources.where((s) => s.id != id).toList();
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
    bakaManager.clearCache(id);
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  Future<void> reorder(List<String> orderedIds) async {
    final engine = await _getEngine();
    final current = _extState.sources;
    final idToIndex = <String, int>{
      for (var i = 0; i < orderedIds.length; i++) orderedIds[i]: i,
    };
    final remapped = current
        .map(
          (s) => idToIndex.containsKey(s.id)
              ? s.copyWith(sortOrder: idToIndex[s.id]!)
              : s,
        )
        .toList();
    final list = sortPluginSources(remapped);
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  /// 更新换 id 后沿用旧插件的排序位置，避免更新后插件沉底（用户反馈）。
  Future<void> inheritSortOrder(String id, int sortOrder) async {
    final current = _extState.sources.where((s) => s.id == id).toList();
    if (current.isEmpty || current.first.sortOrder == sortOrder) return;
    final engine = await _getEngine();
    final list = sortPluginSources(
      _extState.sources
          .map((s) => s.id == id ? s.copyWith(sortOrder: sortOrder) : s)
          .toList(),
    );
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  Future<bool> reload(String id) async {
    final engine = await _getEngine();
    final source = _extState.sources.where((s) => s.id == id).toList();
    if (source.isEmpty) return false;
    final info = await engine.ensureLoaded(source.first);
    return info != null;
  }

  Future<void> updateScript(String oldId, String newScript) async {
    final oldSource = _extState.sources.where((s) => s.id == oldId).toList();
    if (oldSource.isEmpty) throw PluginEngineException(tr('插件不存在'));
    final engine = await _getEngine();
    final newSource = await installFromScript(
      newScript,
      nameOverride: oldSource.first.name,
      sourceUrl: oldSource.first.sourceUrl,
    );
    if (newSource.id == oldId) return;
    // 更新换 id 后保持原插件在列表中的排序位置，避免更新即沉底
    final oldIndex = _extState.sources.indexWhere((s) => s.id == oldId);
    final oldOrder = oldIndex >= 0
        ? (_extState.sources[oldIndex].sortOrder ?? oldIndex)
        : null;
    await engine.destroy(oldId);
    await engine.store.deleteScript(oldId);
    final list = _extState.sources.where((s) => s.id != oldId).toList();
    await engine.store.saveSources(list);
    // id 变更入别名表：收藏/播放队列存的旧 pluginId 仍可换算到现行插件
    //（来源标签、播放解析都依赖 id 匹配）；链尾若也是旧键则压缩成直达
    final aliases = Map<String, String>.of(_extState.idAliases)
      ..removeWhere((_, v) => v == oldId)
      ..[oldId] = newSource.id;
    await engine.store.saveAliases(aliases);
    _extState = _extState.copyWith(sources: list, idAliases: aliases);
    if (oldOrder != null) {
      await inheritSortOrder(newSource.id, oldOrder);
    }
    bakaManager.clearCache(oldId);
    if (newSource.id != oldId) bakaManager.clearCache(newSource.id);
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  /// 更新换 id 后补别名：收藏/播放队列存的旧 pluginId 仍可换算到现行插件
  ///（来源标签、播放解析都依赖 id 匹配）；链尾若也是旧键则压缩成直达。
  /// 须在旧插件 remove 之后调用，否则别名会被 destroy 清掉。
  Future<void> linkPluginAlias(String oldId, String newId) async {
    if (oldId.isEmpty || newId.isEmpty || oldId == newId) return;
    final engine = await _getEngine();
    final aliases = Map<String, String>.of(_extState.idAliases)
      ..removeWhere((_, v) => v == oldId)
      ..[oldId] = newId;
    await engine.store.saveAliases(aliases);
    engine.linkAlias(oldId, newId);
    _extState = _extState.copyWith(idAliases: aliases);
  }

  Future<List<PluginUserVar>> getUserVars(String pluginId) async {
    final engine = await _getEngine();
    final source = _extState.sources.where((s) => s.id == pluginId).toList();
    if (source.isEmpty) return const [];
    return getPluginUserVars(engine, source.first);
  }

  Future<void> saveUserVars(String pluginId, Map<String, String> values) async {
    final engine = await _getEngine();
    await _ref
        .read(pluginUserVarValuesProvider.notifier)
        .save(pluginId, values);
    await syncBilibiliCookiesFromVars(pluginId, values);
    await engine.destroy(pluginId);
    final source = _extState.sources.where((s) => s.id == pluginId).toList();
    if (source.isNotEmpty && source.first.enabled) {
      await engine.ensureLoaded(source.first);
    }
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  Future<void> syncBilibiliCookiesFromVars(
    String pluginId,
    Map<String, String> values,
  ) async {
    final isBili = _extState.sources.any(
      (s) =>
          s.id == pluginId &&
          (s.name == 'bilibili' || s.id.contains('bilibili')),
    );
    if (!isBili) return;
    final cookies = <String, Map<String, String>>{};
    void put(String name, String value) {
      final v = value.trim();
      if (name.isEmpty || v.isEmpty) return;
      cookies[name] = {'value': v, 'domain': 'bilibili.com'};
    }

    for (final e in values.entries) {
      if (_bilibiliCookieKeys.contains(e.key)) put(e.key, e.value);
    }
    for (final raw in values.values) {
      final t = raw.trim();
      if (!(t.startsWith('[') || t.startsWith('{'))) continue;
      try {
        final parsed = jsonDecode(t);
        final List<dynamic> items = parsed is List
            ? parsed
            : parsed is Map
            ? parsed.entries.toList()
            : const <dynamic>[];
        for (final it in items) {
          if (it is Map) {
            final name = it['name']?.toString() ?? '';
            final value = it['value'];
            if (name.isNotEmpty && value != null) put(name, value.toString());
          }
        }
      } catch (_) {
        /* 行内容解析失败，跳过该条 */
      }
    }
    if (cookies.isEmpty) return;
    try {
      await frb.pluginEngineStoreImport(
        dataDir: await _ref.read(appDataDirProvider.future),
        payloadJson: jsonEncode({
          'cookies': cookies,
          'storage': <String, String>{},
          'overwriteCookies': true,
        }),
      );
    } catch (e) {
      AppLog.warn('plugin', '导入插件 Cookie 失败: $e');
    }
  }

  List<String> _extractSources(bool isLx, Map<String, dynamic>? metadata) {
    if (metadata == null) return const [];
    if (isLx) {
      final sources = metadata['sources'];
      if (sources is Map) {
        return sources.keys.map((k) => k.toString()).toList();
      }
      return const [];
    }
    final platforms = metadata['platforms'];
    if (platforms is List && platforms.isNotEmpty) {
      return platforms.map((e) => e.toString()).toList();
    }
    final platform = metadata['platform'];
    if (platform is String && platform.isNotEmpty) return [platform];
    return const [];
  }
}
