import 'package:flutter/material.dart';
import './predictive_dialog_route.dart';
import './sheet_dialog.dart';
import '../i18n/i18n.dart';
import './press_scale.dart';

class ModernChoiceOption<T> {
  final String label;
  final String? subtitle;
  final T value;
  final IconData? icon;

  /// 自定义图标（优先于 [icon]）：需要表达具体形态时用（如导航栏位置示意）。
  final Widget? iconWidget;

  const ModernChoiceOption({
    required this.label,
    required this.value,
    this.subtitle,
    this.icon,
    this.iconWidget,
  });
}

Future<T?> showModernChoiceSheet<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<ModernChoiceOption<T>> options,
  T? currentValue,
}) {
  return showSheetDialog<T>(
    context,
    (ctx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
      ),
      child: SingleChildScrollView(
        child: _ModernChoiceList<T>(
          title: title,
          subtitle: subtitle,
          options: options,
          currentValue: currentValue,
          onSelected: (val) => Navigator.of(ctx).pop(val),
        ),
      ),
    ),
  );
}

Future<bool> showModernConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmText = '确定',
  String cancelText = '取消',
  bool isDanger = false,
  IconData? icon,
}) async {
  final res = await showPredictiveDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      final accentColor = isDanger ? scheme.error : scheme.primary;
      return ModernDialogCard(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: accentColor, size: 22),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                message,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  PressableScale(
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(tr(cancelText)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PressableScale(
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: accentColor,
                        foregroundColor: isDanger
                            ? scheme.onError
                            : scheme.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(tr(confirmText)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return res ?? false;
}

Future<String?> showModernInputDialog({
  required BuildContext context,
  required String title,
  String? subtitle,
  String initialValue = '',
  String? hintText,
  String confirmText = '确定',
  String cancelText = '取消',
  TextInputType keyboardType = TextInputType.text,
}) {
  return showPredictiveDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ModernInputDialog(
      title: title,
      subtitle: subtitle,
      initialValue: initialValue,
      hintText: hintText,
      confirmText: confirmText,
      cancelText: cancelText,
      keyboardType: keyboardType,
    ),
  );
}

/// 输入弹窗本体：controller 由 State 持有并在 dispose 释放。
/// 不能放在 show*Dialog 的 finally 里释放——路由 Future 在退场动画开始前
/// 已完成，提前 dispose 会让退场帧里的 TextField 访问已释放 controller。
class _ModernInputDialog extends StatefulWidget {
  const _ModernInputDialog({
    required this.title,
    this.subtitle,
    required this.initialValue,
    this.hintText,
    required this.confirmText,
    required this.cancelText,
    required this.keyboardType,
  });

  final String title;
  final String? subtitle;
  final String initialValue;
  final String? hintText;
  final String confirmText;
  final String cancelText;
  final TextInputType keyboardType;

  @override
  State<_ModernInputDialog> createState() => _ModernInputDialogState();
}

class _ModernInputDialogState extends State<_ModernInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = widget.subtitle;
    return ModernDialogCard(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.2,
              ),
            ),
            if (subtitle != null && subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: widget.keyboardType,
              decoration: InputDecoration(
                hintText: widget.hintText,
                filled: true,
                fillColor: scheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PressableScale(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(tr(widget.cancelText)),
                  ),
                ),
                const SizedBox(width: 8),
                PressableScale(
                  child: FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_controller.text.trim()),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(tr(widget.confirmText)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== 内部私有现代化组件 ====================

class ModernDialogCard extends StatelessWidget {
  const ModernDialogCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor =
        Theme.of(context).dialogTheme.backgroundColor ??
        (isDark ? scheme.surfaceContainerHigh : scheme.surface);

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        constraints: const BoxConstraints(maxWidth: 380),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.15),
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(color: Colors.transparent, child: child),
      ),
    );
  }
}

class _ModernChoiceList<T> extends StatelessWidget {
  const _ModernChoiceList({
    required this.title,
    this.subtitle,
    required this.options,
    this.currentValue,
    required this.onSelected,
  });

  final String title;
  final String? subtitle;
  final List<ModernChoiceOption<T>> options;
  final T? currentValue;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
          for (final opt in options) ...[
            ModernOptionTile<T>(
              option: opt,
              isSelected: currentValue == opt.value,
              onTap: () => onSelected(opt.value),
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}

class ModernOptionTile<T> extends StatelessWidget {
  const ModernOptionTile({
    super.key,
    required this.option,
    required this.isSelected,
    required this.onTap,
  });

  final ModernChoiceOption<T> option;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;

    return PressableScale(
      child: Material(
        color: isSelected
            ? primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                if (option.iconWidget != null) ...[
                  option.iconWidget!,
                  const SizedBox(width: 12),
                ] else if (option.icon != null) ...[
                  Icon(
                    option.icon,
                    size: 20,
                    color: isSelected ? primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        option.label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.w500,
                          color: isSelected ? primary : scheme.onSurface,
                        ),
                      ),
                      if (option.subtitle != null &&
                          option.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          option.subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: isSelected
                                ? primary.withValues(alpha: 0.8)
                                : scheme.onSurfaceVariant.withValues(
                                    alpha: 0.75,
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (isSelected)
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.check, size: 14, color: scheme.onPrimary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
