import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

enum GuideActionSize {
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
  danger(AppColors.danger);

  const GuideTone(this.background);
  final Color background;
  Color get foreground =>
      this == GuideTone.secondary ? AppColors.text : AppColors.onPrimary;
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
  });

  final IconData icon;
  final String label;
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
              icon: Icon(icon, size: diameter * .39),
              style: IconButton.styleFrom(
                minimumSize: Size.square(diameter),
                maximumSize: Size.square(diameter),
                tapTargetSize: MaterialTapTargetSize.padded,
                backgroundColor: tone.background,
                foregroundColor: tone.foreground,
                disabledBackgroundColor: AppColors.surfaceRaised,
                disabledForegroundColor: AppColors.textMuted,
                shape: const CircleBorder(),
              ),
            ),
            const SizedBox(height: 6),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPressed,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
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
  });

  final String message;
  final IconData icon;
  final GuideTone tone;
  final bool announce;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: announce,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, color: tone.background)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.titleMedium,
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

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, limits) {
        final visibleTitle = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Align(alignment: Alignment.topLeft, child: end),
            ),
            Expanded(flex: 2, child: Center(child: title)),
            if (help != null)
              Flexible(
                child: Align(alignment: Alignment.topRight, child: help!),
              )
            else
              const Spacer(),
          ],
        );
        final bottom = Row(
          key: const ValueKey('guide-primary-controls'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final control in [repeat, pause, more])
              Expanded(child: Center(child: control)),
          ],
        );
        final sides = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (question != null)
              Expanded(
                child: Align(alignment: Alignment.topLeft, child: question!),
              )
            else
              const Spacer(),
            if (scene != null)
              Expanded(
                child: Align(alignment: Alignment.topRight, child: scene!),
              ),
          ],
        );
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
        if (!limits.hasBoundedHeight || limits.maxHeight < 580 || largeText) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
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
                        guidance!,
                      ],
                      const SizedBox(height: 8),
                      AspectRatio(aspectRatio: 1, child: preview),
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
            preview,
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
              top: 8,
              left: 12,
              right: 12,
              child: Column(
                children: [
                  visibleTitle,
                  if (guidance != null) ...[
                    const SizedBox(height: 8),
                    guidance!,
                  ],
                ],
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: math.max(120, limits.maxHeight * .22),
              child: sides,
            ),
            Positioned(left: 12, right: 12, bottom: 8, child: bottom),
          ],
        );
      },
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
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 56,
    enabled: onPressed != null,
    onTap: onPressed,
    leading: ExcludeSemantics(child: Icon(icon, color: AppColors.primary)),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
  );
}
