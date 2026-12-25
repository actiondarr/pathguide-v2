import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../settings/app_settings.dart';
import '../ui/guide_design.dart';
import '../ui/app_theme.dart';
import 'navigation_models.dart';
import 'navigation_services.dart';

class NavigationHubPage extends StatelessWidget {
  const NavigationHubPage({
    super.key,
    required this.settings,
    required this.onOutdoor,
    required this.onIndoor,
    required this.onBack,
    this.onManage,
    this.onFamiliar,
    this.favouriteShortcuts,
    this.mapFavouriteShortcuts,
  });

  final AppSettings settings;
  final VoidCallback onOutdoor, onBack;
  final VoidCallback? onIndoor, onManage, onFamiliar;
  final Widget? favouriteShortcuts, mapFavouriteShortcuts;

  String t(String zh, String en) =>
      settings.language == AppLanguage.english ? en : zh;

  Widget _caption(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: AppColors.textMuted, fontWeight: FontWeight.w600),
    ),
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, viewport) {
        final roomy =
            viewport.maxHeight >= 700 &&
            MediaQuery.textScalerOf(context).scale(16) <= 19;
        final h = viewport.maxHeight;
        return ListView(
          key: const ValueKey('navigation-hub'),
          padding: EdgeInsets.fromLTRB(24, roomy ? h * .067 : 12, 24, 24),
          children: [
            Row(
              children: [
                IconButton.filled(
                  onPressed: onBack,
                  tooltip: t('返回首頁', 'Back to home'),
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    backgroundColor: AppColors.surfaceRaised,
                    foregroundColor: AppColors.text,
                  ),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Semantics(
                      header: true,
                      child: Text(
                        t('路線導航', 'Navigation'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
            if (onFamiliar != null) ...[
              const SizedBox(height: 24),
              Card(
                color: AppColors.surfaceRaised,
                child: GuideManagementEntry(
                  emphasized: true,
                  icon: Icons.directions_walk_rounded,
                  title: t('照熟路行', 'Follow a familiar route'),
                  subtitle: t(
                    '直接揀已錄戶外路線，核對起點後再開始。',
                    'Choose a recorded outdoor walk; check the start before beginning.',
                  ),
                  onPressed: onFamiliar,
                ),
              ),
              ?favouriteShortcuts,
            ],
            ?mapFavouriteShortcuts,
            SizedBox(
              height: onFamiliar != null
                  ? 24
                  : roomy
                  ? h * .106
                  : 20,
            ),
            GuideRoundAction(
              icon: Icons.search_rounded,
              size: roomy ? GuideActionSize.hubSearch : GuideActionSize.primary,
              boldLabel: true,
              label: t('搜尋目的地', 'Search destination'),
              onPressed: onOutdoor,
            ),
            _caption(
              context,
              onFamiliar == null
                  ? t(
                      '地點、店舖、已錄戶外路線',
                      'Places, shops and recorded outdoor routes',
                    )
                  : t(
                      '地點、店舖、收藏及最近目的地，重新規劃路線。',
                      'Places, shops, favourites and recent destinations; plan a route again.',
                    ),
            ),
            SizedBox(
              height: onFamiliar != null
                  ? 24
                  : roomy
                  ? h * .092
                  : 24,
            ),
            GuideRoundAction(
              icon: Icons.apartment_rounded,
              size: roomy ? GuideActionSize.hubIndoor : GuideActionSize.primary,
              tone: GuideTone.green,
              boldLabel: true,
              label: t('室內導航', 'Indoor navigation'),
              onPressed: onIndoor,
            ),
            _caption(
              context,
              onIndoor == null
                  ? t(
                      '室內導航目前先支援 iPhone。',
                      'Indoor navigation is available on iPhone.',
                    )
                  : t('已經喺商場？由呢度出發。', 'Already inside a mall? Start here.'),
            ),
            if (onManage != null) ...[
              SizedBox(
                height: onFamiliar != null
                    ? 20
                    : roomy
                    ? h * .08
                    : 20,
              ),
              const Divider(color: AppColors.border),
              GuideManagementEntry(
                emphasized: true,
                icon: Icons.route_rounded,
                title: t('錄製路線及管理', 'Record and manage routes'),
                onPressed: onManage,
              ),
            ],
          ],
        );
      },
    ),
  );
}

/// Ordinary map favourites are distinct from recorded walks. An explicit tap
/// opens the normal map route preview, with a fresh resolve and confirmation.
class MapFavouriteShortcuts extends StatefulWidget {
  const MapFavouriteShortcuts({
    super.key,
    required this.settings,
    required this.store,
    required this.provider,
    required this.onSelected,
  });
  final AppSettings settings;
  final DestinationStore store;
  final MapProvider provider;
  final ValueChanged<SavedDestination> onSelected;

  @override
  State<MapFavouriteShortcuts> createState() => _MapFavouriteShortcutsState();
}

class _MapFavouriteShortcutsState extends State<MapFavouriteShortcuts>
    with WidgetsBindingObserver {
  List<SavedDestination> _items = const [];
  bool _busy = true;
  String? _notice;

  String tr(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  List<SavedDestination> _favourites(List<SavedDestination> all) {
    final ids = <String>{};
    return all
        .where(
          (item) =>
              item.provider == widget.provider &&
              item.id.isNotEmpty &&
              !item.id.startsWith('mall/') &&
              !item.id.startsWith('entrance/') &&
              item.label.trim().isNotEmpty &&
              ids.add(item.id),
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _load();
  }

  Future<void> _load() async {
    if (!_busy) setState(() => _busy = true);
    try {
      final all = await widget.store.load();
      if (mounted) {
        setState(() => _items = _favourites(all.favorites).take(2).toList());
      }
    } catch (_) {
      // Normal search remains available even when local favourites are locked.
      if (mounted) setState(() => _items = const []);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(SavedDestination selected) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    SavedDestination? verified;
    try {
      final all = _favourites((await widget.store.load()).favorites);
      final current = all.where((item) => item.id == selected.id).firstOrNull;
      if (current != null &&
          jsonEncode(current.toMap()) == jsonEncode(selected.toMap())) {
        verified = current;
      }
      if (mounted) setState(() => _items = all.take(2).toList());
    } catch (_) {
      if (mounted) setState(() => _items = const []);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (verified == null) {
      setState(
        () => _notice = tr(
          '地圖收藏已變更，請重新選擇。',
          'Map favourite changed. Choose again.',
        ),
      );
      return;
    }
    widget.onSelected(verified);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty && _notice == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
        if (_items.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              header: true,
              child: Text(
                tr('地圖收藏 · 重新規劃', 'Map favourites · Plan again'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          for (final item in _items)
            GuideManagementEntry(
              title: item.label,
              icon: Icons.star_outline,
              subtitle: tr('重新規劃步行路線', 'Plan a new walking route'),
              onPressed: _busy ? null : () => _choose(item),
            ),
        ],
      ],
    );
  }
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
