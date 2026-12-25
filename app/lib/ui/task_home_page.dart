import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import 'app_theme.dart';
import 'guide_design.dart';

class TaskHomePage extends StatelessWidget {
  const TaskHomePage({
    super.key,
    required this.onExplore,
    required this.onNavigation,
    required this.onSettings,
    required this.onMenu,
    required this.onHelp,
  });

  final VoidCallback onExplore, onNavigation, onSettings, onMenu, onHelp;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, viewport) {
        final spacious =
            viewport.maxHeight >= 700 &&
            viewport.maxWidth >= 375 &&
            MediaQuery.textScalerOf(context).scale(16) <= 19;
        final height = viewport.maxHeight;
        return ListView(
          key: const ValueKey('task-home'),
          padding: EdgeInsets.fromLTRB(
            spacious ? 28 : 16,
            spacious ? height * .074 : 8,
            spacious ? 28 : 16,
            16,
          ),
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: CircleAvatar(
                    radius: spacious ? 27 : 21,
                    foregroundColor: AppColors.onPrimary,
                    backgroundColor: AppColors.primary,
                    child: Icon(
                      Icons.navigation_rounded,
                      size: spacious ? 30 : 24,
                    ),
                  ),
                ),
                SizedBox(width: spacious ? 16 : 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(
                          '領路通',
                          style: spacious
                              ? Theme.of(context).textTheme.headlineMedium
                              : Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontSize: 16),
                        ),
                        if (context.tr('領路通') != 'PathGuide')
                          const Text(
                            'PathGuide',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                IconButton.filled(
                  tooltip: context.tr('設定與使用教學'),
                  onPressed: onSettings,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(52),
                    backgroundColor: AppColors.surfaceRaised,
                    foregroundColor: AppColors.text,
                  ),
                  icon: const Icon(Icons.settings),
                ),
              ],
            ),
            SizedBox(height: spacious ? height * .113 : 8),
            GuideRoundAction(
              size: spacious ? GuideActionSize.hero : GuideActionSize.primary,
              icon: Icons.crop_free_rounded,
              overlayIcon: Icons.visibility_rounded,
              label: context.tr('即時物件辨識'),
              labelFontSize: spacious ? null : 14,
              onPressed: onExplore,
              boldLabel: true,
            ),
            SizedBox(height: spacious ? height * .151 : 10),
            if (spacious)
              GuideActionGrid(
                maxColumns: 2,
                minCellWidth: math.min(140, (viewport.maxWidth - 66) / 2),
                children: [
                  GuideRoundAction(
                    size: GuideActionSize.homeSecondary,
                    tone: GuideTone.green,
                    icon: Icons.navigation_rounded,
                    label: context.tr('路線導航'),
                    onPressed: onNavigation,
                    boldLabel: true,
                  ),
                  GuideRoundAction(
                    size: GuideActionSize.homeSecondary,
                    tone: GuideTone.yellow,
                    icon: Icons.document_scanner_rounded,
                    label: context.tr('AI智能助手'),
                    onPressed: onMenu,
                    boldLabel: true,
                  ),
                ],
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: GuideRoundAction(
                      size: GuideActionSize.camera,
                      tone: GuideTone.green,
                      icon: Icons.navigation_rounded,
                      label: context.tr('路線導航'),
                      labelFontSize: 13,
                      onPressed: onNavigation,
                      boldLabel: true,
                    ),
                  ),
                  Expanded(
                    child: GuideRoundAction(
                      size: GuideActionSize.camera,
                      tone: GuideTone.yellow,
                      icon: Icons.document_scanner_rounded,
                      label: context.tr('AI智能助手'),
                      labelFontSize: 13,
                      onPressed: onMenu,
                      boldLabel: true,
                    ),
                  ),
                ],
              ),
            SizedBox(height: spacious ? height * .065 : 8),
            Center(
              child: TextButton(
                onPressed: onHelp,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textMuted,
                  minimumSize: const Size(48, 48),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                child: AppText(
                  '使用教學',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: AppColors.textMuted,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
