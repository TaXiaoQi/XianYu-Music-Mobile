import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import 'press_scale.dart';
import 'sheet_dialog.dart';

/// Shared cloud-synced delete-scope chooser: returns 'local', 'all', or 'cloud'.
Future<String?> showDeleteScopeSheet(
  BuildContext context,
  String heading,
  String subtitle,
  bool wrapScale,
) {
  final scheme = Theme.of(context).colorScheme;
  Widget tile(
    BuildContext navCtx,
    IconData icon,
    Color color,
    String title,
    String sub,
    String val,
  ) {
    final t = ListTile(
      leading: Icon(icon, color: color, size: 22),
      title: Text(title),
      subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
      onTap: () => Navigator.pop(navCtx, val),
    );
    return wrapScale ? PressableScale(child: t) : t;
  }

  return showSheetDialog<String>(
    context,
    (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
              child: Column(
                children: [
                  Text(
                    heading,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            tile(
              ctx,
              Icons.devices_other_outlined,
              scheme.onSurfaceVariant,
              tr('删除本地（云端保留）'),
              tr('仅删除本机，云端与其他设备保留'),
              'local',
            ),
            tile(
              ctx,
              Icons.delete_forever_outlined,
              scheme.error,
              tr('删除全部'),
              tr('本机、云端、其他设备一起删除'),
              'all',
            ),
            tile(
              ctx,
              Icons.cloud_off_outlined,
              scheme.error,
              tr('仅保留本地'),
              tr('云端与其他设备删除，本机保留'),
              'cloud',
            ),
          ],
        ),
      ),
    ),
  );
}
