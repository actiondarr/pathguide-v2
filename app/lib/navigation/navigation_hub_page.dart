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
    required this.onManageMall,
    required this.onManageFloorLift,
    required this.onOutdoorDrafts,
    required this.onIndoorDrafts,
  });

  final AppSettings settings;
  final VoidCallback onRecordOutdoor,
      onRecordIndoor,
      onManageOutdoor,
      onManageMall,
      onManageFloorLift,
      onOutdoorDrafts,
      onIndoorDrafts;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const AppText('錄製路線及管理')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _section('新增及補錄', 'Record and extend'),
          GuideManagementEntry(
            title: context.tr('錄製戶外路線'),
            icon: Icons.radio_button_checked,
            onPressed: onRecordOutdoor,
          ),
          GuideManagementEntry(
            title: _language('錄製或補錄室內路線', 'Record or extend indoor routes'),
            icon: Icons.photo_camera_outlined,
            onPressed: onRecordIndoor,
          ),
          _section('已錄路線及路網', 'Recorded routes and maps'),
          GuideManagementEntry(
            title: context.tr('已錄戶外路線'),
            icon: Icons.map_outlined,
            onPressed: onManageOutdoor,
          ),
          GuideManagementEntry(
            title: _language('商場路網管理', 'Manage mall maps'),
            icon: Icons.storefront_outlined,
            onPressed: onManageMall,
          ),
          GuideManagementEntry(
            title: _language('樓層及升降機管理', 'Manage floors and lifts'),
            icon: Icons.elevator_outlined,
            onPressed: onManageFloorLift,
          ),
          _section('草稿及恢復', 'Drafts and recovery'),
          GuideManagementEntry(
            title: _language('戶外草稿', 'Outdoor drafts'),
            icon: Icons.folder_open,
            onPressed: onOutdoorDrafts,
          ),
          GuideManagementEntry(
            title: _language('室內草稿', 'Indoor drafts'),
            icon: Icons.folder_open,
            onPressed: onIndoorDrafts,
          ),
        ],
      ),
    ),
  );

  String _language(String zh, String en) =>
      settings.language == AppLanguage.english ? en : zh;

  Widget _section(String zh, String en) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Semantics(header: true, child: Text(_language(zh, en))),
  );
}
