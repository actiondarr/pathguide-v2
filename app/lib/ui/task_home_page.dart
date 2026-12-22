import '../l10n/app_language.dart';
import 'guide_design.dart';

import 'package:flutter/material.dart';

class TaskHomePage extends StatelessWidget {
  const TaskHomePage({
    super.key,
    required this.onExplore,
    required this.onNavigation,
    required this.onSettings,
    required this.onMenu,
  });

  final VoidCallback onExplore;
  final VoidCallback onNavigation;
  final VoidCallback onSettings;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView(
      key: const ValueKey('task-home'),
      padding: const EdgeInsets.all(20),
      children: <Widget>[
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: AppText(
                  '領路通',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
            ),
            IconButton(
              tooltip: context.tr('設定與使用教學'),
              onPressed: onSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        const SizedBox(height: 24),
        GuideRoundAction(
          size: GuideActionSize.home,
          icon: Icons.visibility_rounded,
          label: context.tr('即時物件辨識'),
          onPressed: onExplore,
        ),
        const SizedBox(height: 22),
        GuideActionGrid(
          maxColumns: 2,
          minCellWidth: 124,
          children: [
            GuideRoundAction(
              size: GuideActionSize.primary,
              tone: GuideTone.green,
              icon: Icons.navigation_outlined,
              label: context.tr('路線導航'),
              onPressed: onNavigation,
            ),
            GuideRoundAction(
              size: GuideActionSize.primary,
              tone: GuideTone.yellow,
              icon: Icons.text_snippet_outlined,
              label: context.tr('AI 智能閱讀'),
              onPressed: onMenu,
            ),
          ],
        ),
      ],
    ),
  );
}
