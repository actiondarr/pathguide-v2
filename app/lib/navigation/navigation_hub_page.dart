import 'dart:convert';

import 'package:flutter/material.dart';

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

  Widget _familiarHub(BuildContext context, BoxConstraints viewport) {
    final compactLabels =
        viewport.maxWidth < 375 ||
        MediaQuery.textScalerOf(context).scale(16) > 19;
    final roomy = viewport.maxHeight >= 700 && !compactLabels;
    final english = settings.language == AppLanguage.english;
    final search = t('去目的地', 'Go to a destination');
    final indoor = t('我已在商場內', 'Already inside a mall');
    return Column(
      key: const ValueKey('navigation-hub'),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            roomy ? viewport.maxHeight * .067 : 8,
            16,
            4,
          ),
          child: Row(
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
                      style: roomy
                          ? Theme.of(context).textTheme.headlineMedium
                          : Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontSize: 16),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: const ValueKey('navigation-hub-favourites-scroll'),
            padding: EdgeInsets.fromLTRB(
              roomy ? 24 : 12,
              roomy ? 16 : 4,
              roomy ? 24 : 12,
              8,
            ),
            children: [
              ?favouriteShortcuts,
              ?mapFavouriteShortcuts,
              Card(
                color: AppColors.surfaceRaised,
                child: roomy
                    ? GuideManagementEntry(
                        emphasized: true,
                        icon: Icons.directions_walk_rounded,
                        title: t('照熟路行', 'Follow a familiar route'),
                        subtitle: t(
                          '直接揀已錄戶外路線，核對起點後再開始。',
                          'Choose a recorded outdoor walk; check the start before beginning.',
                        ),
                        onPressed: onFamiliar,
                      )
                    : Semantics(
                        button: true,
                        label: t('照熟路行', 'Follow a familiar route'),
                        hint: t(
                          '直接揀已錄戶外路線，核對起點後再開始。',
                          'Choose a recorded outdoor walk; check the start before beginning.',
                        ),
                        onTap: onFamiliar,
                        excludeSemantics: true,
                        child: ListTile(
                          onTap: onFamiliar,
                          leading: const Icon(
                            Icons.directions_walk_rounded,
                            color: AppColors.primary,
                          ),
                          title: Text(
                            t('照熟路行', 'Follow a familiar route'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(t('先核對起點', 'Check start first')),
                          trailing: const Icon(Icons.chevron_right),
                        ),
                      ),
              ),
            ],
          ),
        ),
        DecoratedBox(
          key: const ValueKey('navigation-hub-primary-dock'),
          decoration: const BoxDecoration(
            color: AppColors.background,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              roomy ? 12 : 8,
              12,
              roomy ? 16 : 8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: GuideRoundAction(
                        icon: Icons.search_rounded,
                        size: roomy
                            ? GuideActionSize.primary
                            : GuideActionSize.compact,
                        boldLabel: true,
                        label: search,
                        visibleLabel: compactLabels && english
                            ? 'Go to'
                            : search,
                        semanticHint: t(
                          '地點、店舖、收藏及最近目的地，重新規劃路線。',
                          'Places, shops, favourites and recent destinations; plan a route again.',
                        ),
                        onPressed: onOutdoor,
                      ),
                    ),
                    Expanded(
                      child: GuideRoundAction(
                        icon: Icons.apartment_rounded,
                        size: GuideActionSize.compact,
                        tone: GuideTone.secondary,
                        label: indoor,
                        visibleLabel: compactLabels
                            ? t('已在商場', 'In mall')
                            : indoor,
                        semanticHint: onIndoor == null
                            ? t(
                                '室內導航目前先支援 iPhone。',
                                'Indoor navigation is available on iPhone.',
                              )
                            : t(
                                '已經喺商場？由呢度出發。',
                                'Already inside a mall? Start here.',
                              ),
                        onPressed: onIndoor,
                      ),
                    ),
                  ],
                ),
                if (onManage != null) ...[
                  const Divider(color: AppColors.border),
                  _managementEntry(compact: compactLabels),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _managementEntry({bool compact = false}) {
    final label = t('錄路及管理（同行者）', 'Record & manage routes (companion)');
    return Semantics(
      button: true,
      label: label,
      enabled: onManage != null,
      onTap: onManage,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: compact
            ? TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: onManage,
                child: Text(
                  t('同行者管理', 'Companion routes'),
                  textAlign: TextAlign.center,
                ),
              )
            : GuideManagementEntry(
                icon: Icons.route_rounded,
                title: label,
                onPressed: onManage,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, viewport) {
        if (onFamiliar != null) return _familiarHub(context, viewport);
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
            ?mapFavouriteShortcuts,
            SizedBox(height: roomy ? h * .106 : 20),
            GuideRoundAction(
              icon: Icons.search_rounded,
              size: roomy ? GuideActionSize.hubSearch : GuideActionSize.primary,
              boldLabel: true,
              label: t('去目的地', 'Go to a destination'),
              onPressed: onOutdoor,
            ),
            _caption(
              context,
              t('地點、店舖、已錄戶外路線', 'Places, shops and recorded outdoor routes'),
            ),
            SizedBox(height: roomy ? h * .092 : 24),
            GuideRoundAction(
              icon: Icons.apartment_rounded,
              size: roomy ? GuideActionSize.hubIndoor : GuideActionSize.primary,
              tone: GuideTone.green,
              boldLabel: true,
              label: t('我已在商場內', 'Already inside a mall'),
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
              SizedBox(height: roomy ? h * .08 : 20),
              const Divider(color: AppColors.border),
              _managementEntry(),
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
    appBar: AppBar(
      toolbarHeight: MediaQuery.textScalerOf(context).scale(16) > 24 ? 100 : 64,
      title: Semantics(
        header: true,
        label: _language('錄路及管理（同行者）', 'Record & manage routes (companion)'),
        excludeSemantics: true,
        child: Text(
          MediaQuery.textScalerOf(context).scale(16) > 24
              ? _language('同行者路線管理', 'Companion routes')
              : _language('錄路及管理（同行者）', 'Record & manage routes (companion)'),
          maxLines: 2,
          overflow: TextOverflow.clip,
        ),
      ),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _section('新增及補錄', 'Record and extend'),
          GuideManagementEntry(
            title: _language('錄製／補錄商場路網', 'Record or extend mall maps'),
            icon: Icons.photo_camera_outlined,
            onPressed: onRecordIndoor,
          ),
          GuideManagementEntry(
            title: _language('錄製戶外路線', 'Record outdoor route'),
            icon: Icons.radio_button_checked,
            onPressed: onRecordOutdoor,
          ),
          _section('已錄路線及路網', 'Recorded routes and maps'),
          GuideManagementEntry(
            title: _language('已錄戶外路線', 'Recorded outdoor routes'),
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
