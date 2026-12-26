// Presentation only. Selecting a saved place must still resolve the current
// provider/recorded-shop identity and show the ordinary route preview.
import 'package:flutter/material.dart';

import '../ui/app_theme.dart';

class NavigationEntry extends StatelessWidget {
  const NavigationEntry({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.emphasis = false,
  });
  final IconData icon;
  final String label, subtitle;
  final VoidCallback? onTap;
  final bool emphasis;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textOnly =
        MediaQuery.sizeOf(context).width < 375 &&
        MediaQuery.textScalerOf(context).scale(16) > 20;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      hint: subtitle,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Material(
          color: emphasis ? const Color(0xff13303e) : AppColors.surfaceRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: emphasis ? AppColors.primary : AppColors.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 108),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    if (!textOnly)
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: emphasis
                            ? AppColors.primary
                            : const Color(0xff10303c),
                        foregroundColor: emphasis
                            ? AppColors.onPrimary
                            : AppColors.primary,
                        child: Icon(icon, size: 29),
                      ),
                    if (!textOnly) const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            label,
                            style: const TextStyle(
                              color: AppColors.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 20,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!textOnly) const SizedBox(width: 6),
                    if (!textOnly)
                      Icon(
                        Icons.chevron_right,
                        color: onTap != null
                            ? AppColors.textMuted
                            : scheme.outline,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef DestinationShortcut = ({
  String name,
  String kind,
  bool favourite,
  VoidCallback? select,
});

class DestinationShortcuts extends StatelessWidget {
  const DestinationShortcuts({
    super.key,
    required this.title,
    required this.moreLabel,
    required this.favouriteLabel,
    required this.recentLabel,
    required this.emptyLabel,
    required this.items,
    required this.onMore,
  });
  final String title, moreLabel, favouriteLabel, recentLabel, emptyLabel;
  final List<DestinationShortcut> items;
  final VoidCallback onMore;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          TextButton(onPressed: onMore, child: Text(moreLabel)),
        ],
      ),
      if (items.isEmpty)
        Text(emptyLabel)
      else
        LayoutBuilder(
          builder: (c, b) {
            final big = MediaQuery.textScalerOf(c).scale(16) > 20;
            final n = (big || b.maxWidth < 330) ? 2 : 4;
            final w = (b.maxWidth - 8 * (n - 1)) / n;
            return Wrap(
              spacing: 8,
              runSpacing: 12,
              children: [
                for (final (i, item) in items.take(4).indexed)
                  Semantics(
                    key: ValueKey('destination-shortcut-$i'),
                    button: true,
                    enabled: item.select != null,
                    label: item.name,
                    hint:
                        '${item.favourite ? favouriteLabel : recentLabel} · ${item.kind}',
                    onTap: item.select,
                    excludeSemantics: true,
                    child: SizedBox(
                      width: w,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: item.select,
                        child: Column(
                          children: [
                            Container(
                              key: ValueKey('destination-circle-$i'),
                              width: 64,
                              height: 64,
                              decoration: const BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                item.favourite
                                    ? Icons.star_border_rounded
                                    : Icons.schedule_rounded,
                                color: AppColors.onPrimary,
                                size: 30,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              item.name,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              item.favourite ? favouriteLabel : recentLabel,
                              textAlign: TextAlign.center,
                              style: Theme.of(c).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
    ],
  );
}

/// Mount the finite form (including its search-result focus target) even
/// when large text or keyboard changes put it outside the cache window.
/// Destination matches and route details remain virtualized row by row.
class DestinationScroll extends StatelessWidget {
  const DestinationScroll({
    super.key,
    required this.header,
    required this.rows,
    this.controller,
  });
  final List<Widget> header, rows;
  final ScrollController? controller;
  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: controller,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: header,
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        sliver: SliverList.list(children: rows),
      ),
    ],
  );
}
