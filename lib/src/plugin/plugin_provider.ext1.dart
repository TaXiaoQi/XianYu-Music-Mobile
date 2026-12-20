part of 'plugin_provider.dart';

extension PluginManagerPart1 on PluginManager {
  List<PluginSource> get sources => _extState.sources;

  Future<PluginEngine> _getEngine() async {
    final cached = _engine;
    if (cached != null) return cached;
    final engine = await _ref.read(pluginEngineProvider.future);
    _engine = engine;
    return engine;
  }

  Future<void> refresh() async {
    final engine = await _getEngine();
    final sources = await engine.store.loadSources();
    final idAliases = await engine.store.loadAliases();
    _extState = PluginListState(sources: sources, idAliases: idAliases);
  }

  Future<PluginSource> installFromScript(
    String script, {
    String? fileName,
    String? nameOverride,
    String? versionOverride,
    String? sourceUrl,
  }) async {
    final engine = await _getEngine();
    final trimmed = script.trim();
    if (trimmed.isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }
    final bytes = utf8.encode(trimmed);
    if (bytes.length > 2 * 1024 * 1024) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }

    // 格式判定优先用服务端下发规则（失败回退内置）
    await engine.ensureFormatRules();
    final isLx = engine.isLxPluginScript(trimmed);
    final isAnime = !isLx && engine.isAnimePluginScript(trimmed);
    final isBakaV2 = !isLx && !isAnime && engine.isBakaV2PluginScript(trimmed);
    final info = engine.parseLxScriptInfo(trimmed);
    final id = sha256.convert(bytes).toString();

    final existing = _extState.sources.where((s) => s.id == id).toList();
    if (existing.isNotEmpty) {
      return existing.first;
    }

    Map<String, dynamic>? metadata;
    if (isLx) {
      metadata = await engine.loadLx(id, trimmed, scriptInfo: info);
      if (metadata == null) {
        throw PluginEngineException(tr('LX 插件初始化失败'));
      }
    } else {
      metadata = await engine.loadMusicFree(id, trimmed);
      if (metadata == null) {
        throw PluginEngineException(tr('插件加载失败'));
      }
    }

    final path = await engine.store.saveScript(id, trimmed);

    final sources = _extractSources(isLx, metadata);
    final fallbackName =
        _firstNonEmptyText(
          isLx
              ? [info['name'], fileName]
              : [metadata['pluginName'], metadata['platform'], fileName],
        ) ??
        tr('未知插件');
    final mAuthor = isLx
        ? (info['author'] ?? '')
        : (metadata['author']?.toString() ?? '');
    final mVersion =
        versionOverride ??
        (isLx
            ? (info['version'] ?? '')
            : (metadata['version']?.toString() ?? ''));
    final mDesc = isLx
        ? (info['description'] ?? '')
        : (metadata['description']?.toString() ?? '');
    // name 落库前去不可见字符：nameOverride（订阅 JSON 的 name 字段）同样可能
    // 被零宽混淆，纯混淆串会连带 fallback 链失效（存进去渲染为空白）
    final rawName = (nameOverride ?? fallbackName).toString();
    final cleanName = stripInvisibleChars(rawName).trim();
    final finalName = cleanName.isNotEmpty ? cleanName : tr('未知插件');
    final newFormat = isLx
        ? PluginFormat.lx
        : (isAnime
              ? PluginFormat.anime
              : (isBakaV2 ? PluginFormat.baka : PluginFormat.musicfree));

    // 同名替换护栏（对齐桌面端 installSinglePluginScript）：脚本字节不同
    // → sha256 id 不同 → 直接 append 会堆出重复卡片。按名字去重：
    // 同格式须新版本更高才替换；跨格式迁移（mf 兼容脚本 → baka v2 首行
    // 标记脚本）会重置版本号（v1.0.x < 已装 mf v1.3.x），豁免版本比较
    // （桌面端 8cc10aa9 同款护栏语义）
    final namesakes = _extState.sources
        .where(
          (s) =>
              !s.isBuiltin &&
              s.id != id &&
              stripInvisibleChars(s.name).trim() == finalName,
        )
        .toList();
    if (namesakes.isNotEmpty) {
      final old = namesakes.first;
      final sameFormat = old.format == newFormat;
      final versionCmp = await compareVersionsWithCore(
        mVersion.isEmpty ? '0' : mVersion,
        old.version.isEmpty ? '0' : old.version,
      );
      if (sameFormat && versionCmp <= 0) {
        // 新版本未更高：跳过安装返回现有插件（云同步重复下发的根因）
        return old;
      }
      // 跨格式迁移或版本提升：原位替换旧记录（保排序位置与开关状态），
      // 迁移用户变量/别名/云端记账，与桌面端及 performPluginUpdate 的
      // 换 id 语义一致
      final source = PluginSource(
        id: id,
        name: finalName,
        format: newFormat,
        version: mVersion,
        author: mAuthor,
        description: mDesc,
        filePath: path,
        sourceUrl: sourceUrl ?? '',
        importedAt: DateTime.now().millisecondsSinceEpoch,
        enabled: old.enabled,
        sources: sources,
        sortOrder: old.sortOrder ?? _extState.sources.indexOf(old),
      );
      try {
        final oldVars = await _ref
            .read(pluginUserVarValuesProvider.notifier)
            .valuesOf(old.id);
        if (oldVars.isNotEmpty) {
          await _ref
              .read(pluginUserVarValuesProvider.notifier)
              .save(source.id, oldVars);
        }
      } catch (e) {
        AppLog.warn('plugin', '同名替换迁移用户变量失败(${old.id}): $e');
      }
      await engine.destroy(old.id);
      await engine.store.deleteScript(old.id);
      bakaManager.clearCache(old.id);
      await linkPluginAlias(old.id, source.id);
      final replaced = [..._extState.sources];
      replaced[replaced.indexOf(old)] = source;
      await engine.store.saveSources(replaced);
      _extState = _extState.copyWith(sources: replaced);
      await PluginSyncState.clearTombstones([source.id]);
      // 云端记账：旧 id 不再从云端恢复，云端旧版本删除（对齐 performPluginUpdate）
      try {
        final wasSynced = await PluginSyncState.isSynced(old.id);
        await PluginSyncState.addDownloadSkipIds([old.id]);
        await PluginSyncState.removeSyncedIds([old.id]);
        final ciyuanxiId = _ref.read(accountApiProvider).ciyuanxiId;
        if (wasSynced && ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
          await _ref.read(accountApiProvider).deleteCloudPlugins([old.id]);
        }
      } catch (e) {
        AppLog.warn('plugin', '同名替换云端记账失败(${old.id}): $e');
      }
      return source;
    }

    final source = PluginSource(
      id: id,
      name: finalName,
      // Baka V2 插件（首行 '// @baka-provider 2'）：一等 baka 格式，
      // 走 BakaPluginManager 专用处理
      format: newFormat,
      version: mVersion,
      author: mAuthor,
      description: mDesc,
      filePath: path,
      sourceUrl: sourceUrl ?? '',
      importedAt: DateTime.now().millisecondsSinceEpoch,
      enabled: true,
      sources: sources,
      sortOrder: _extState.sources.length,
    );

    final list = [..._extState.sources, source];
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
    await PluginSyncState.clearTombstones([source.id]);
    return source;
  }

  Future<PluginInstallResult> installFromUrl(
    String url, {
    void Function(String message, double? progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    void checkCancelled() {
      if (cancelled?.call() ?? false) throw const PluginInstallCancelled();
    }

    checkCancelled();
    onProgress?.call(tr('正在获取插件脚本...'), null);
    final script = await _fetchScript(url, cancelled: cancelled);
    checkCancelled();
    if (script == null || script.isEmpty) {
      throw PluginEngineException(tr('无法获取插件脚本，请检查 URL 与网络'));
    }

    final batch = _parsePluginList(script, sourceUrl: url);
    if (batch != null && batch.isNotEmpty) {
      final result = await _installBatch(
        batch,
        onProgress: onProgress,
        cancelled: cancelled,
      );
      if (result.success) {
        await _recordSubscription(url);
      }
      return result;
    }

    checkCancelled();
    final source = await installFromScript(
      script,
      fileName: url,
      sourceUrl: url,
    );
    await _recordSubscription(url, name: source.name);
    return PluginInstallResult(names: [source.name]);
  }

  Future<void> _recordSubscription(String url, {String? name}) async {
    try {
      await _ref
          .read(pluginSubscriptionsProvider.notifier)
          .addFromInstall(url, name: name);
    } catch (e) {
      AppLog.warn('plugin', '记录订阅来源失败: $e');
    }
  }

  List<Map<String, dynamic>>? _parsePluginList(
    String content, {
    String? sourceUrl,
  }) {
    final trimmed = content.trim();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return null;
    try {
      final json = jsonDecode(trimmed);
      final List<dynamic>? list;
      if (json is List) {
        list = json;
      } else if (json is Map) {
        var v = json['plugins'] ?? json['plugin'];
        if (v is! List) {
          // Baka V2 订阅清单（/bakav2?key=...）的宽容形状
          for (final key in const [
            'packages',
            'items',
            'providers',
            'platforms',
            'data',
          ]) {
            if (json[key] is List) {
              v = json[key];
              break;
            }
          }
        }
        list = v is List ? v : null;
      } else {
        list = null;
      }
      if (list == null || list.isEmpty) return null;
      // Baka V2 包项可能无 url 只有平台参数（p/platform/...）：
      // 按 <订阅URL>&p=<平台> 拼出各平台包地址
      final isBakav2Url =
          sourceUrl != null &&
          RegExp(r'/bakav2(\?|$)').hasMatch(sourceUrl.trim());
      final items = jsonMapList(list)
          .map((e) {
            if ((e['url'] ?? '').toString().isNotEmpty) return e;
            if (!isBakav2Url) return e;
            final p =
                (e['p'] ??
                        e['platform'] ??
                        e['platformKey'] ??
                        e['package'] ??
                        '')
                    .toString()
                    .trim();
            if (p.isEmpty) return e;
            final base = sourceUrl.trim();
            final url =
                '$base${base.contains('?') ? '&' : '?'}p=${Uri.encodeQueryComponent(p)}';
            return <String, dynamic>{...e, 'url': url};
          })
          .where((e) => (e['url'] ?? '').toString().isNotEmpty)
          .toList();
      if (items.isEmpty) return null;
      return items;
    } catch (e) {
      AppLog.warn('plugin', 'plugin list parse failed: $e');
      return null;
    }
  }

  Future<PluginInstallResult> _installBatch(
    List<Map<String, dynamic>> items, {
    void Function(String message, double? progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    final names = <String>[];
    final errors = <String>[];
    final total = items.length;
    for (var i = 0; i < items.length; i++) {
      // 批量导入逐项响应取消（PluginInstallCancelled 向上穿透，
      // 由 installFromUrl 的调用方静默处理）
      if (cancelled?.call() ?? false) throw const PluginInstallCancelled();
      final item = items[i];
      final url = item['url'].toString();
      final label = (item['name'] ?? url).toString();
      onProgress?.call(
        tr('正在导入 {label} ({i}/{total})', {
          'label': label,
          'i': i + 1,
          'total': total,
        }),
        i / total,
      );
      try {
        final script = await _fetchScript(url, cancelled: cancelled);
        if (cancelled?.call() ?? false) {
          throw const PluginInstallCancelled();
        }
        if (script == null || script.isEmpty) {
          errors.add(tr('{label}: 获取脚本失败', {'label': label}));
          continue;
        }
        final source = await installFromScript(
          script,
          fileName: url,
          nameOverride: item['name']?.toString(),
          versionOverride: item['version']?.toString(),
          sourceUrl: url,
        );
        names.add(source.name);
      } on PluginInstallCancelled {
        // 取消不能被吞成单项失败：向上穿透交给调用方静默处理
        rethrow;
      } on PluginEngineException catch (e) {
        errors.add('$label: ${e.message}');
      } catch (_) {
        errors.add(tr('{label}: 安装失败', {'label': label}));
      }
    }
    return PluginInstallResult(
      names: names,
      failCount: items.length - names.length,
      errors: errors,
    );
  }

  Future<String?> _fetchScript(String url, {bool Function()? cancelled}) =>
      fetchPluginScriptWithRetry(url, cancelled: cancelled);

  Future<void> toggleEnabled(String id) async {
    final engine = await _getEngine();
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = _extState.sources.map((s) {
      if (s.id == id) {
        return s.copyWith(enabled: !s.enabled, enabledUpdatedAt: now);
      }
      return s;
    }).toList();
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);

    final source = list.firstWhere((s) => s.id == id);
    if (!source.enabled) {
      await engine.destroy(id);
    }
    bakaManager.clearCache(id);
    SyncTrigger.markDirty(const {SyncTrigger.plugins});
  }

  Future<void> setUpdateAvailable(String id, bool value) async {
    final changed = _extState.sources
        .where((s) => s.id == id && s.updateAvailable != value)
        .toList();
    if (changed.isEmpty) return;
    final engine = await _getEngine();
    final list = _extState.sources
        .map((s) => s.id == id ? s.copyWith(updateAvailable: value) : s)
        .toList();
    await engine.store.saveSources(list);
    _extState = _extState.copyWith(sources: list);
  }
}
