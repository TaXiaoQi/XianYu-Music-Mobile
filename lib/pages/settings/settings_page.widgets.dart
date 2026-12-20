part of 'settings_page.dart';

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider({required this.onDragUpdate});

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

class _CategoryEntry {
  const _CategoryEntry(this.title, this.icon, this.subtitle, this.path);
  final String title;
  final IconData icon;
  final String subtitle;
  final String path;
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.entry,
    this.onTapOverride,
    this.selected = false,
    this.compact = false,
  });

  final _CategoryEntry entry;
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

class _CardGroup extends ConsumerWidget {
  const _CardGroup({required this.children});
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

class _SearchItem {
  const _SearchItem({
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

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.item,
    this.compact = false,
    this.onTapOverride,
  });

  final _SearchItem item;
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

const _settingsSearchItems = <_SearchItem>[
  ..._settingsSearchItemsPart1,
  ..._settingsSearchItemsPart2,
  ..._settingsSearchItemsPart3,
];
