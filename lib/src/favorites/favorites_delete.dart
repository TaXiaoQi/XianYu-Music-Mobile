import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/account_api.dart';
import '../i18n/i18n.dart';
import '../core/favorites_sync_state.dart';
import '../ui/app_toast.dart';
import '../ui/delete_scope_sheet.dart';

Future<bool> shouldAskFavoriteDeleteScope(
  WidgetRef ref,
  List<String> paths,
) async {
  final api = ref.read(accountApiProvider);
  final loggedIn = (api.ciyuanxiId ?? '').isNotEmpty;
  if (!loggedIn || paths.isEmpty) return false;
  final prefs = await SharedPreferences.getInstance();
  final synced =
      prefs.getStringList('synced_favorites_paths') ?? const <String>[];
  return paths.any(synced.contains);
}

Future<String?> resolveFavoriteDeleteScope(
  BuildContext context,
  WidgetRef ref,
  List<String> paths,
) async {
  if (!await shouldAskFavoriteDeleteScope(ref, paths)) return null;
  if (!context.mounted) return null;
  final scope = await showDeleteScopeSheet(
    context,
    tr('收藏已同步到云端'),
    tr('请选择删除范围'),
    true,
  );
  return scope;
}

Future<void> applyFavoriteDeleteScope(
  BuildContext context,
  WidgetRef ref,
  String scope,
  List<String> paths, {
  required Future<void> Function() onLocalRemove,
}) async {
  switch (scope) {
    case 'local':
      await FavoritesSyncState.addCloudKeepPaths(paths);
      await onLocalRemove();
    case 'all':
      await onLocalRemove();
    default:
      final ok = await _deleteCloud(context, ref, paths);
      if (ok) await FavoritesSyncState.addLocalOnlyPaths(paths);
  }
}

Future<bool> _deleteCloud(
  BuildContext context,
  WidgetRef ref,
  List<String> paths,
) async {
  try {
    await ref
        .read(accountApiProvider)
        .uploadFavorites(const <Map<String, dynamic>>[], deletePaths: paths);
    return true;
  } catch (_) {
    if (context.mounted) {
      showXianYuToast(context, tr('云端删除失败，请稍后重试'));
    }
    return false;
  }
}
