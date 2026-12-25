import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'app_theme.dart';

enum GuideActionSize {
  hero(156),
  homeSecondary(136),
  hubSearch(128),
  hubIndoor(116),
  home(132),
  primary(88),
  camera(68),
  compact(52);

  const GuideActionSize(this.diameter);
  final double diameter;
}

enum GuideTone {
  blue(AppColors.primary),
  green(AppColors.success),
  yellow(AppColors.warning),
  secondary(AppColors.surfaceRaised),
  danger(AppColors.danger),
  help(Color(0xFF622C34)),
  guideMore(Color(0xFF1A374A));

  const GuideTone(this.background);
  final Color background;
  Color get foreground => switch (this) {
    GuideTone.secondary || GuideTone.guideMore => AppColors.text,
    GuideTone.help => const Color(0xFFFFD3C7),
    _ => AppColors.onPrimary,
  };
}

/// A single accessible target for an icon and its visible label, not two
/// independently focusable controls. The label can grow below the circle.
class GuideRoundAction extends StatelessWidget {
  const GuideRoundAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.size = GuideActionSize.primary,
    this.tone = GuideTone.blue,
    this.selected,
    this.focusNode,
    this.visibleLabel,
    this.boldLabel = false,
    this.labelPill = false,
    this.overlayIcon,
  });

  final IconData icon;
  final IconData? overlayIcon;
  final String label;
  final String? visibleLabel;
  final bool boldLabel, labelPill;
  final VoidCallback? onPressed;
  final GuideActionSize size;
  final GuideTone tone;
  final bool? selected;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final diameter = constraints.hasBoundedWidth
          ? math.min(size.diameter, constraints.maxWidth)
          : size.diameter;
      return Semantics(
        button: true,
        label: label,
        enabled: onPressed != null,
        selected: selected,
        onTap: onPressed,
        excludeSemantics: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton.filled(
              tooltip: label,
              focusNode: focusNode,
              isSelected: selected,
              onPressed: onPressed,
              icon: overlayIcon == null
                  ? Icon(icon, size: diameter * .39)
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        Icon(icon, size: diameter * .49),
                        Icon(overlayIcon, size: diameter * .29),
                      ],
                    ),
              style: IconButton.styleFrom(
                minimumSize: Size.square(diameter),
                maximumSize: Size.square(diameter),
                tapTargetSize: MaterialTapTargetSize.padded,
                backgroundColor: tone.background,
                foregroundColor: tone.foreground,
                disabledBackgroundColor: AppColors.surfaceRaised,
                disabledForegroundColor: AppColors.textMuted,
                side: labelPill
                    ? const BorderSide(color: AppColors.background, width: 3)
                    : null,
                shape: const CircleBorder(),
              ),
            ),
            const SizedBox(height: 6),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPressed,
              child: Container(
                padding: labelPill
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 3)
                    : null,
                decoration: labelPill
                    ? BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(16),
                      )
                    : null,
                child: Text(
                  visibleLabel ?? label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontWeight: boldLabel ? FontWeight.w800 : null,
                    fontSize:
                        const {
                          GuideActionSize.hero,
                          GuideActionSize.homeSecondary,
                          GuideActionSize.hubSearch,
                          GuideActionSize.hubIndoor,
                        }.contains(size)
                        ? 21
                        : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class GuideStatus extends StatelessWidget {
  const GuideStatus({
    super.key,
    required this.message,
    required this.icon,
    this.tone = GuideTone.blue,
    this.announce = false,
    this.navigationCard = false,
  });

  final String message;
  final IconData icon;
  final GuideTone tone;
  final bool announce, navigationCard;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: announce,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: navigationCard ? const Color(0xFF0D3441) : AppColors.surface,
        borderRadius: BorderRadius.circular(navigationCard ? 23 : 16),
        border: navigationCard ? null : Border.all(color: AppColors.border),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: navigationCard ? 22 : 12,
          vertical: navigationCard ? 18 : 12,
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                icon,
                color: tone.background,
                size: navigationCard ? 37 : 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: navigationCard ? 21 : null,
                  fontWeight: navigationCard ? FontWeight.w800 : null,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Shortcuts and management actions keep their reading order when a large
/// text setting or small screen changes the number of columns.
class GuideActionGrid extends StatelessWidget {
  const GuideActionGrid({
    super.key,
    required this.children,
    this.maxColumns = 3,
    this.minCellWidth = 98,
  }) : assert(maxColumns > 0),
       assert(minCellWidth > 0);

  final List<Widget> children;
  final int maxColumns;
  final double minCellWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      if (!constraints.hasBoundedWidth) {
        return Wrap(spacing: gap, runSpacing: 14, children: children);
      }
      final scaled =
          minCellWidth * MediaQuery.textScalerOf(context).scale(16) / 16;
      final columns = ((constraints.maxWidth + gap) / (scaled + gap))
          .floor()
          .clamp(1, maxColumns);
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: 14,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

/// Presentation-only heading; does not determine navigation state.
class GuideRouteHeading extends StatelessWidget {
  const GuideRouteHeading({super.key, required this.title, this.destination});
  final String title;
  final String? destination;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        header: true,
        child: Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.text,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.12,
          ),
        ),
      ),
      if (destination case final name? when name.isNotEmpty) ...[
        const SizedBox(height: 5),
        Text(
          name,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.textMuted,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ],
    ],
  );
}

/// Layout only. Each feature retains its camera and navigation owner and
/// supplies the existing live preview and real callbacks.
class GuideCameraStage extends StatelessWidget {
  const GuideCameraStage({
    super.key,
    required this.preview,
    required this.title,
    required this.end,
    required this.repeat,
    required this.pause,
    required this.more,
    this.guidance,
    this.help,
    this.question,
    this.scene,
    this.navigationStyle = false,
    this.statusRibbon,
    this.feedback,
  });

  final Widget preview;
  final Widget title;
  final Widget? guidance;
  final Widget end;
  final Widget? help;
  final Widget? question;
  final Widget? scene;
  final Widget repeat;
  final Widget pause;
  final Widget more;
  final bool navigationStyle;
  final Widget? statusRibbon;
  final Widget? feedback;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: LayoutBuilder(
        builder: (context, limits) {
          // Preserve the visible design, but follow a task-first linear order
          // across the overlay and large-text layout.
          Widget ordered(double index, Widget widget) => Semantics(
            sortKey: OrdinalSortKey(index),
            container: true,
            child: FocusTraversalOrder(
              order: NumericFocusOrder(index),
              child: widget,
            ),
          );
          final visibleTitle = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ordered(10, end),
                ),
              ),
              Expanded(flex: 2, child: Center(child: ordered(0, title))),
              if (help != null)
                Flexible(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: ordered(8, help!),
                  ),
                )
              else
                const Spacer(),
            ],
          );
          final primary = Row(
            key: const ValueKey('guide-primary-controls'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Center(child: ordered(3, repeat))),
              Expanded(child: Center(child: ordered(4, pause))),
              Expanded(child: Center(child: ordered(7, more))),
            ],
          );
          final bottom = feedback == null
              ? primary
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(child: ordered(9, feedback!)),
                    primary,
                  ],
                );
          final sides = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (question != null)
                Expanded(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ordered(5, question!),
                  ),
                )
              else
                const Spacer(),
              if (navigationStyle && statusRibbon != null)
                Flexible(
                  flex: 2,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: ordered(2, statusRibbon!),
                      ),
                    ),
                  ),
                ),
              if (scene != null)
                Expanded(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: ordered(6, scene!),
                  ),
                ),
            ],
          );
          final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
          final horizontal = navigationStyle ? 24.0 : 12.0;
          if (!limits.hasBoundedHeight ||
              limits.maxHeight < 580 ||
              largeText ||
              feedback != null) {
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: visibleTitle,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('guide-camera-scroll'),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (guidance != null) ...[
                          const SizedBox(height: 8),
                          ordered(1, guidance!),
                        ],
                        const SizedBox(height: 8),
                        AspectRatio(
                          aspectRatio: 1,
                          child: ordered(11, preview),
                        ),
                        const SizedBox(height: 8),
                        sides,
                      ],
                    ),
                  ),
                ),
                Padding(padding: const EdgeInsets.all(8), child: bottom),
              ],
            );
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              ordered(11, preview),
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        AppColors.background,
                        Color(0x00071421),
                        AppColors.background,
                      ],
                      stops: [0, .51, 1],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: navigationStyle ? limits.maxHeight * .065 : 8,
                left: horizontal,
                right: horizontal,
                child: Column(
                  children: [
                    visibleTitle,
                    if (guidance != null) ...[
                      SizedBox(height: navigationStyle ? 30 : 8),
                      ordered(1, guidance!),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: horizontal,
                right: horizontal,
                bottom: math.max(
                  120,
                  limits.maxHeight * (navigationStyle ? .267 : .22),
                ),
                child: sides,
              ),
              Positioned(
                left: horizontal,
                right: horizontal,
                bottom: navigationStyle ? limits.maxHeight * .10 : 8,
                child: bottom,
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// The navigation screens supply de-duplicated, ordered destination widgets.
class GuideShortcutBar extends StatelessWidget {
  const GuideShortcutBar({
    super.key,
    required this.title,
    required this.moreLabel,
    required this.items,
    this.onMore,
  });

  final String title;
  final String moreLabel;
  final List<Widget> items;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            if (onMore != null)
              TextButton(onPressed: onMore, child: Text(moreLabel)),
          ],
        ),
        GuideActionGrid(
          minCellWidth: 88,
          children: items.take(3).toList(growable: false),
        ),
      ],
    );
  }
}

class GuideManagementEntry extends StatelessWidget {
  const GuideManagementEntry({
    super.key,
    required this.title,
    required this.icon,
    required this.onPressed,
    this.subtitle,
    this.emphasized = false,
  });

  final bool emphasized;
  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 56,
    enabled: onPressed != null,
    onTap: onPressed,
    leading: ExcludeSemantics(
      child: emphasized
          ? CircleAvatar(
              radius: 24,
              foregroundColor: AppColors.text,
              backgroundColor: GuideTone.guideMore.background,
              child: Icon(icon),
            )
          : Icon(icon, color: AppColors.primary),
    ),
    title: Text(
      title,
      style: emphasized
          ? const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)
          : null,
    ),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
  );
}
