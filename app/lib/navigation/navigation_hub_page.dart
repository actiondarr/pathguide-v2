import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../settings/app_settings.dart';
import '../ui/guide_design.dart';

class NavigationHubPage extends StatelessWidget {
  const NavigationHubPage({
    super.key,
    required this.settings,
    required this.onOutdoor,
    required this.onIndoor,
    required this.onBack,
    this.onManage,
  });

  final AppSettings settings;
  final VoidCallback onOutdoor, onBack;
  final VoidCallback? onIndoor, onManage;

  String t(String zh, String en) =>
      settings.language == AppLanguage.english ? en : zh;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView(
      key: const ValueKey('navigation-hub'),
      padding: const EdgeInsets.all(20),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            onPressed: onBack,
            tooltip: t('返回首頁', 'Back to home'),
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        Semantics(
          header: true,
          child: Text(
            t('路線導航', 'Navigation'),
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ),
        const SizedBox(height: 16),
        GuideActionGrid(
          children: [
            GuideRoundAction(
              icon: Icons.search,
              label: t('搜尋目的地', 'Search destination'),
              onPressed: onOutdoor,
            ),
            GuideRoundAction(
              icon: Icons.storefront_outlined,
              label: t('室內導航', 'Indoor navigation'),
              onPressed: onIndoor,
            ),
          ],
        ),
        if (onIndoor == null)
          Text(
            t('室內導航目前先支援 iPhone。', 'Indoor navigation is available on iPhone.'),
          ),
        if (onManage != null)
          GuideManagementEntry(
            icon: Icons.folder_outlined,
            title: t('錄製路線及管理', 'Record and manage routes'),
            onPressed: onManage,
          ),
      ],
    ),
  );
}

class RouteManagementPage extends StatelessWidget {
  const RouteManagementPage({
    super.key,
    required this.settings,
    required this.onRecordOutdoor,
    required this.onRecordIndoor,
    required this.onManageOutdoor,
  });

  final AppSettings settings;
  final VoidCallback onRecordOutdoor, onRecordIndoor, onManageOutdoor;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const AppText('錄製路線及管理')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          GuideManagementEntry(
            title: context.tr('錄製戶外路線'),
            icon: Icons.radio_button_checked,
            onPressed: onRecordOutdoor,
          ),
          GuideManagementEntry(
            title: settings.language == AppLanguage.english
                ? 'Record or manage mall maps'
                : '錄製及管理商場路網',
            icon: Icons.storefront_outlined,
            onPressed: onRecordIndoor,
          ),
          GuideManagementEntry(
            title: context.tr('已錄戶外路線'),
            icon: Icons.map_outlined,
            onPressed: onManageOutdoor,
          ),
        ],
      ),
    ),
  );
}
