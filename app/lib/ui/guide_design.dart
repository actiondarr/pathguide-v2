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

/// Compact camera controls reserve space for the fixed action dock without
/// overriding the system text scaler or changing any action semantics.
class _GuideControlDensity extends InheritedWidget {
  const _GuideControlDensity({required this.compact, required super.child});
  final bool compact;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_GuideControlDensity>()
          ?.compact ??
      false;

  @override
  bool updateShouldNotify(_GuideControlDensity oldWidget) =>
      compact != oldWidget.compact;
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
    this.semanticHint,
    this.boldLabel = false,
    this.labelPill = false,
    this.overlayIcon,
    this.labelFontSize,
  });

  final IconData icon;
  final IconData? overlayIcon;
  final String label;
  final String? visibleLabel, semanticHint;
  final bool boldLabel, labelPill;

  /// Optional smaller base label for a compact non-camera layout. System text
  /// scaling is still applied; the full action label remains in semantics.
  final double? labelFontSize;
  final VoidCallback? onPressed;
  final GuideActionSize size;
  final GuideTone tone;
  final bool? selected;
  final FocusNode? focusNode;

  // Short visible labels keep the dock readable on narrow screens at 2×.
  // The full label remains on the single button's tooltip and semantics.
  String _visible(bool compact) =>
      visibleLabel ??
      (compact
          ? switch (label) {
              'Confirm entrance and finish' ||
              'Confirm entrance and end' ||
              'End replay' => 'End',
              'Check entrance or finish' => 'Entry',
              'Repeat next instruction' || 'Repeat next step' => 'Repeat',
              'Repeat arrival message' => 'Repeat arrival',
              'Locate again and resume' ||
              'Recheck position and resume' ||
              'Recheck my location' => 'Locate',
              'Choose my known location' => 'My location',
              'AI Assistant' => 'AI',
              'AI 助手' => 'AI助手',
              'Ask about the view' => 'Ask',
              '問目前畫面' => '問畫面',
              '選擇我身處嘅位置' => '選擇位置',
              '暫停導航' || '暫停室內導航' => '暫停',
              '繼續導航' => '繼續',
              '更多操作' => '更多',
              '重新定位並繼續' => '定位',
              'Pause navigation' ||
              'Pause indoor navigation' ||
              'Pause recognition' => 'Pause',
              'Resume navigation' || 'Resume recognition' => 'Resume',
              'Scene descriptions' => 'Scene',
              'Retry scene descriptions' => 'Retry scene',
              '重試場景描述' => '重試描述',
              'Scene descriptions unavailable' => 'Not enabled',
              '場景描述未啟用' => '描述未啟用',
              'Scene descriptions not ready' => 'Not ready',
              '場景描述未就緒' => '描述未就緒',
              'Camera permission needed for descriptions' => 'Camera access',
              '場景描述需要相機權限' => '相機權限',
              'Scene description limit reached' => 'Limit reached',
              '場景描述已到用量上限' => '已到上限',
              'Scene usage not confirmed' => 'Check usage',
              'Scene service not authorised' => 'No access',
              'Scene connection failed' => 'No connection',
              'Scene service unavailable' => 'Unavailable',
              'Scene descriptions paused' => 'Paused',
              'Stop descriptions' => 'Stop scene',
              'More actions' => 'More',
              'Pause guidance and get help' => 'SOS',
              _ => label,
            }
          : label);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = _GuideControlDensity.of(context);
      final preferred = compact ? 48.0 : size.diameter;
      final diameter = constraints.hasBoundedWidth
          ? math.min(preferred, constraints.maxWidth)
          : preferred;
      return Semantics(
        button: true,
        label: label,
        hint: semanticHint,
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
            SizedBox(height: compact ? 3 : 6),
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
                  _visible(compact),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontWeight: boldLabel ? FontWeight.w800 : null,
                    fontSize:
                        labelFontSize ??
                        (compact
                            ? 12
                            : const {
                                GuideActionSize.hero,
                                GuideActionSize.homeSecondary,
                                GuideActionSize.hubSearch,
                                GuideActionSize.hubIndoor,
                              }.contains(size)
                            ? 21
                            : null),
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

/// The same primary repeat control is used by all three navigation modes.
class GuideRepeatAction extends StatelessWidget {
  const GuideRepeatAction({
    super.key,
    required this.english,
    required this.direction,
    required this.onPressed,
    this.arrival = false,
  });
  final bool english, direction, arrival;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => GuideRoundAction(
    key: const ValueKey('guide-repeat'),
    icon: Icons.volume_up_rounded,
    label: arrival
        ? (english ? 'Repeat arrival message' : '重聽到達提示')
        : direction
        ? (english ? 'Repeat next instruction' : '重聽下一步')
        : (english ? 'Repeat current status' : '重聽目前狀態'),
    visibleLabel: english ? 'Repeat' : '重聽',
    boldLabel: true,
    onPressed: onPressed,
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
    this.semanticMessage,
  });

  final String message;
  final IconData icon;
  final GuideTone tone;
  final bool announce, navigationCard;
  final String? semanticMessage;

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
          horizontal: navigationCard && !_GuideControlDensity.of(context)
              ? 22
              : 12,
          vertical: navigationCard && !_GuideControlDensity.of(context)
              ? 18
              : 12,
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                icon,
                color: tone.background,
                size: navigationCard && !_GuideControlDensity.of(context)
                    ? 37
                    : 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                semanticsLabel: semanticMessage,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: navigationCard
                      ? (_GuideControlDensity.of(context) ? 16 : 21)
                      : null,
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
          style: TextStyle(
            color: AppColors.text,
            fontSize: _GuideControlDensity.of(context) ? 13 : 24,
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
          style: TextStyle(
            color: AppColors.textMuted,
            fontWeight: FontWeight.w700,
            fontSize: _GuideControlDensity.of(context) ? 12 : 15,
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
    this.cameraStatusAction,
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
  // Optional real camera-owner retry remains outside the information scroll.
  final Widget? cameraStatusAction;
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
          final height = limits.hasBoundedHeight
              ? limits.maxHeight
              : MediaQuery.sizeOf(context).height;
          final compact =
              height < 580 ||
              limits.maxWidth < 350 ||
              MediaQuery.textScalerOf(context).scale(16) > 24;
          final horizontal = compact
              ? 8.0
              : navigationStyle
              ? 24.0
              : 12.0;

          // The title alone can scroll when the destination is lengthy.
          // End and help remain sibling fixed controls, never clipped by it.
          final visibleTitle = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: compact ? 2 : 1,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ordered(10, end),
                ),
              ),
              Expanded(
                flex: compact ? 5 : 2,
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: compact ? 100 : 132),
                    child: ordered(
                      0,
                      SingleChildScrollView(
                        key: const ValueKey('guide-title-scroll'),
                        primary: false,
                        child: DecoratedBox(
                          key: const ValueKey('guide-title-backplate'),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: title,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (help != null)
                Expanded(
                  flex: compact ? 3 : 1,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: ordered(navigationStyle ? 2.5 : 8, help!),
                  ),
                )
              else
                Spacer(flex: compact ? 2 : 1),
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
          final sides = Row(
            key: const ValueKey('guide-secondary-controls'),
            crossAxisAlignment: CrossAxisAlignment.start,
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
              // The status ribbon is bounded independently on normal screens.
              // At large text it belongs to the scrollable information region,
              // so its length cannot squeeze the two fixed side actions.
              if ((!compact && navigationStyle && statusRibbon != null) ||
                  cameraStatusAction != null)
                Flexible(
                  flex: 2,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compact && navigationStyle && statusRibbon != null)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 88,
                                ),
                                child: ordered(
                                  2,
                                  SingleChildScrollView(
                                    key: const ValueKey('guide-status-scroll'),
                                    primary: false,
                                    child: statusRibbon!,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (cameraStatusAction != null)
                          ordered(2.1, cameraStatusAction!),
                      ],
                    ),
                  ),
                ),
              if (scene != null)
                Expanded(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: ordered(6, scene!),
                  ),
                )
              else
                const Spacer(),
            ],
          );

          // All camera controls share a fixed foreground layout. Only
          // informational content can scroll, even if the guidance contains
          // a long translated message, a manual entry confirmation, or
          // feedback. The real preview remains mounted behind the viewport.
          return _GuideControlDensity(
            compact: compact,
            child: SizedBox(
              height: height,
              child: Stack(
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
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontal,
                      compact
                          ? 4
                          : navigationStyle
                          ? height * .065
                          : 8,
                      horizontal,
                      compact
                          ? 6
                          : navigationStyle
                          ? height * .10
                          : 8,
                    ),
                    child: Column(
                      children: [
                        visibleTitle,
                        Expanded(
                          child: ordered(
                            1,
                            SingleChildScrollView(
                              key: const ValueKey('guide-camera-scroll'),
                              primary: false,
                              padding: EdgeInsets.only(
                                top: compact
                                    ? 6
                                    : navigationStyle
                                    ? 30
                                    : 8,
                                bottom: 8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (guidance != null) ordered(1, guidance!),
                                  if ((compact || !navigationStyle) &&
                                      statusRibbon != null) ...[
                                    const SizedBox(height: 8),
                                    Center(
                                      child: ordered(
                                        2,
                                        DecoratedBox(
                                          key: const ValueKey(
                                            'guide-compact-status-backplate',
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.background,
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: statusRibbon!,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (feedback != null) ...[
                                    const SizedBox(height: 8),
                                    Center(child: ordered(9, feedback!)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (question != null ||
                            scene != null ||
                            cameraStatusAction != null ||
                            (!compact &&
                                navigationStyle &&
                                statusRibbon != null))
                          sides,
                        SizedBox(
                          height: compact
                              ? 6
                              : (height * (navigationStyle ? .167 : .22) - 112)
                                    .clamp(12.0, navigationStyle ? 45.0 : 78.0),
                        ),
                        primary,
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
        LayoutBuilder(
          builder: (context, bounds) {
            final heading = Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            );
            final more = onMore == null
                ? null
                : TextButton(onPressed: onMore, child: Text(moreLabel));
            if (bounds.maxWidth < 320 ||
                MediaQuery.textScalerOf(context).scale(16) > 24) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, ?more],
              );
            }
            return Row(
              children: [
                Expanded(child: heading),
                if (more != null) Flexible(child: more),
              ],
            );
          },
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
