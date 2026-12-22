import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import 'settings_page.widgets.settingsSearchItems1.dart';
import 'settings_page.widgets.settingsSearchItems2.dart';
import 'settings_page.widgets.settingsSearchItems3.dart';

class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key, required this.onDragUpdate});

  final ValueChanged<double> onDragUpdate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onDragUpdate(d.delta.dx),
      child: SizedBox(
        width: kLandscapeSettingsDividerWidth,
        child: Center(
          child: Container(
            width: 1,
            height: 56,
            color: scheme.onSurface.withValues(alpha: 0.16),
          ),
        ),
      ),
    );
  }
}

class CategoryEntry {
  const CategoryEntry(this.title, this.icon, this.subtitle, this.path);
  final String title;
  final IconData icon;
  final String subtitle;
  final String path;
}

class CategoryTile extends StatelessWidget {
  const CategoryTile({
    super.key,
    required this.entry,
    this.onTapOverride,
    this.selected = false,
    this.compact = false,
  });

  final CategoryEntry entry;
  final VoidCallback? onTapOverride;
  final bool selected;

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        dense: !compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 12)
            : null,
        selected: selected,
        selectedTileColor: scheme.primary.withValues(alpha: 0.10),
        selectedColor: scheme.primary,
        leading: Icon(entry.icon, color: selected ? scheme.primary : null),
        title: Text(entry.title, style: const TextStyle(fontSize: 15)),
        subtitle: compact
            ? null
            : Text(
                entry.subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        onTap: onTapOverride ?? () => context.push(entry.path),
      ),
    );
  }
}

class CardGroup extends ConsumerWidget {
  const CardGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i != children.length - 1) {
        items.add(
          Divider(
            height: 1,
            indent: 52,
            endIndent: 16,
            thickness: 0.5,
            color: scheme.onSurface.withValues(alpha: 0.08),
          ),
        );
      }
    }

    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      themeSlot: 'settings.group',
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none,
        ),
        child: Column(children: items),
      ),
    );
  }
}

class SearchItem {
  const SearchItem({
    required this.label,
    required this.section,
    required this.path,
    required this.categoryName,
    this.keywords = '',
    this.isCategory = false,
  });

  final String label;
  final String section;
  final String path;
  final String categoryName;
  final String keywords;
  final bool isCategory;
}

class SearchResultTile extends StatelessWidget {
  const SearchResultTile({
    super.key,
    required this.item,
    this.compact = false,
    this.onTapOverride,
  });

  final SearchItem item;
  final bool compact;
  final VoidCallback? onTapOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        dense: compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 12)
            : null,
        leading: Icon(
          item.isCategory ? Icons.category_outlined : Icons.settings_outlined,
          size: 20,
          color: scheme.primary,
        ),
        title: Text(tr(item.label), style: const TextStyle(fontSize: 15)),
        subtitle: Text(
          item.isCategory
              ? tr('设置分类')
              : '${tr(item.section)} · ${tr(item.categoryName)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        onTap: onTapOverride ?? () => context.push(item.path),
      ),
    );
  }
}

const settingsSearchItems = <SearchItem>[
  ...settingsSearchItemsPart1,
  ...settingsSearchItemsPart2,
  ...settingsSearchItemsPart3,
];
