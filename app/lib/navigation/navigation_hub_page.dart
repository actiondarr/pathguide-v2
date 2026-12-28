import 'dart:convert';

import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import '../ui/guide_design.dart';
import 'navigation_models.dart';
import 'navigation_services.dart';
import 'destination_widgets.dart';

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

  Widget _hub(BuildContext context) {
    final entries = [
      if (onFamiliar != null)
        NavigationEntry(
          key: const ValueKey('nav-entry-familiar'),
          icon: Icons.directions_walk_rounded,
          label: t('熟悉路線', 'Familiar Routes'),
          subtitle: t(
            '選擇已錄路線，先核對起點。',
            'Choose a recorded walk and check its start.',
          ),
          onTap: onFamiliar,
          emphasis: true,
        ),
      NavigationEntry(
        key: const ValueKey('nav-entry-search'),
        icon: Icons.search_rounded,
        label: t('搜尋目的地', 'Search Destination'),
        subtitle: t('搜尋香港地點或已錄店舖。', 'Find a Hong Kong place or recorded shop.'),
        onTap: onOutdoor,
      ),
      NavigationEntry(
        key: const ValueKey('nav-entry-mall'),
        icon: Icons.apartment_rounded,
        label: t('商場導航', 'Mall Navigation'),
        subtitle: onIndoor == null
            ? t('商場導航目前先支援 iPhone。', 'Mall navigation is available on iPhone.')
            : t('已在商場內，選擇店舖。', 'Already inside a mall? Choose a shop.'),
        onTap: onIndoor,
      ),
    ];
    // The finite action/shortcut list must remain mounted while users
    // scroll at larger font sizes, including authenticated route loading.
    return SingleChildScrollView(
      key: const ValueKey('navigation-hub-favourites-scroll'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton.filled(
                onPressed: onBack,
                tooltip: t('返回首頁', 'Back to home'),
                icon: const Icon(Icons.chevron_left),
                style: IconButton.styleFrom(minimumSize: const Size.square(48)),
              ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    t('路線導航', 'Navigation'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              t('開始導航', 'Start navigation'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          // Allow content to grow with the font. At regular size the three rows
          // share one height. At large sizes users can scroll, not lose controls.
          for (final entry in entries)
            Padding(padding: const EdgeInsets.only(top: 10), child: entry),
          if (onManage != null) ...[
            const SizedBox(height: 14),
            const Divider(),
            Semantics(
              header: true,
              child: Text(
                t('同行者工具', 'Companion tools'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            _managementEntry(),
          ],
          ?favouriteShortcuts, ?mapFavouriteShortcuts,
        ],
      ),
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
  Widget build(BuildContext context) =>
      SafeArea(key: const ValueKey('navigation-hub'), child: _hub(context));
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

typedef CompanionDraftCounts = ({int indoor, int outdoor});

class RouteManagementPage extends StatefulWidget {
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
    this.onAddDestination,
    this.onCheckMall,
    this.onUpdateMall,
    this.onShareMall,
    this.loadDrafts,
  });
  final AppSettings settings;
  final VoidCallback onRecordOutdoor,
      onRecordIndoor,
      onManageOutdoor,
      onManageMall,
      onManageFloorLift,
      onOutdoorDrafts,
      onIndoorDrafts;
  final VoidCallback? onAddDestination, onCheckMall, onUpdateMall, onShareMall;
  final Future<CompanionDraftCounts> Function()? loadDrafts;
  @override
  State<RouteManagementPage> createState() => _RouteManagementPageState();
}

class _RouteManagementPageState extends State<RouteManagementPage> {
  Future<CompanionDraftCounts>? _drafts;
  int? _expanded;
  bool _active = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = ModalRoute.isCurrentOf(context) ?? true;
    if (active && !_active) _drafts = widget.loadDrafts?.call();
    _active = active;
  }

  String t(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;
  Widget task(
    int index,
    String zh,
    String en,
    IconData icon,
    List<(String, String, VoidCallback)> choices,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GuideManagementEntry(
          title: t(zh, en),
          subtitle: switch (index) {
            0 => t(
              '第一次記錄一條戶外或商場路線。',
              'Record an outdoor or mall route for the first time.',
            ),
            1 => t(
              '由已錄商場加入新店或其他目的地。',
              'Add a shop or destination to a recorded mall.',
            ),
            2 => t('接續已保存嘅未完成錄製。', 'Continue an unfinished saved recording.'),
            3 => t(
              '處理封路、搬舖或者缺少嘅路段。',
              'Update closed passages, moved shops or missing recordings.',
            ),
            4 => t(
              '核對去程同回程，準備實地試行。',
              'Check outbound and return routes before a field walk.',
            ),
            _ =>
              widget.onShareMall != null
                  ? t(
                      '分享或接收路網，管理已有紀錄。',
                      'Share or receive maps and manage recordings.',
                    )
                  : t(
                      '管理樓層、升降機、草稿同已錄路網。',
                      'Manage floors, lifts, drafts and saved routes.',
                    ),
          },
          icon: icon,
          onPressed: () {
            if (choices.length == 1) {
              choices.single.$3();
              return;
            }
            setState(() => _expanded = _expanded == index ? null : index);
          },
        ),
        if (_expanded == index)
          for (final choice in choices)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16),
              child: ListTile(
                title: Text(t(choice.$1, choice.$2)),
                trailing: const Icon(Icons.chevron_right),
                onTap: choice.$3,
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: MediaQuery.textScalerOf(context).scale(16) > 24 ? 100 : 64,
      title: Semantics(
        header: true,
        label: t('錄路及管理（同行者）', 'Record & manage routes (companion)'),
        excludeSemantics: true,
        child: Text(
          MediaQuery.textScalerOf(context).scale(16) > 24
              ? t('同行者路線管理', 'Companion routes')
              : t('錄路及管理（同行者）', 'Record & manage routes (companion)'),
          maxLines: 2,
        ),
      ),
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            task(0, '錄製新路線', 'Record a new route', Icons.add_road, [
              ('錄製戶外路線', 'Record outdoor route', widget.onRecordOutdoor),
              ('錄製商場路線', 'Record a mall route', widget.onRecordIndoor),
              (
                '接續已錄商場入口',
                'Extend a recorded mall entrance',
                widget.onAddDestination ?? widget.onManageMall,
              ),
            ]),
            task(
              1,
              '加入新目的地',
              'Add a destination',
              Icons.add_location_alt_outlined,
              [
                (
                  '選擇已有商場',
                  'Choose a recorded mall',
                  widget.onAddDestination ?? widget.onManageMall,
                ),
              ],
            ),
            if (_drafts != null)
              FutureBuilder<CompanionDraftCounts>(
                future: _drafts,
                builder: (context, state) {
                  if (state.hasError) {
                    return TextButton(
                      onPressed: () =>
                          setState(() => _drafts = widget.loadDrafts?.call()),
                      child: Text(
                        t('未能查閱草稿，重試', 'Could not check drafts. Retry'),
                      ),
                    );
                  }
                  final c = state.data;
                  if (c == null || (c.indoor == 0 && c.outdoor == 0)) {
                    return const SizedBox.shrink();
                  }
                  return task(
                    2,
                    '繼續未完成錄製',
                    'Resume unfinished recording',
                    Icons.play_arrow,
                    [
                      if (c.indoor > 0)
                        (
                          '室內草稿（${c.indoor}）',
                          'Indoor drafts (${c.indoor})',
                          widget.onIndoorDrafts,
                        ),
                      if (c.outdoor > 0)
                        (
                          '戶外草稿（${c.outdoor}）',
                          'Outdoor drafts (${c.outdoor})',
                          widget.onOutdoorDrafts,
                        ),
                    ],
                  );
                },
              ),
            task(3, '更新已有路線', 'Update a recorded route', Icons.edit_road, [
              (
                '商場封路、搬舖或補錄',
                'Mall closure, moved shop or repair',
                widget.onUpdateMall ?? widget.onManageMall,
              ),
              (
                '更新或補錄戶外路線',
                'Update or repair an outdoor route',
                widget.onManageOutdoor,
              ),
            ]),
            task(
              4,
              '檢查已錄路線',
              'Check a recorded route',
              Icons.fact_check_outlined,
              [
                (
                  '商場目的地及去回程',
                  'Mall destinations and directions',
                  widget.onCheckMall ?? widget.onManageMall,
                ),
                ('已錄戶外路線', 'Recorded outdoor routes', widget.onManageOutdoor),
              ],
            ),
            task(
              5,
              widget.onShareMall == null ? '進階管理' : '分享與管理路網',
              widget.onShareMall == null
                  ? 'Advanced tools'
                  : 'Share and manage maps',
              Icons.tune,
              [
                if (widget.onShareMall case final share?)
                  ('分享與接收路網', 'Share and receive maps', share),
                ('商場路網管理', 'Manage mall maps', widget.onManageMall),
                (
                  '樓層及升降機管理',
                  'Manage floors and lifts',
                  widget.onManageFloorLift,
                ),
                ('戶外草稿', 'Outdoor drafts', widget.onOutdoorDrafts),
                ('室內草稿', 'Indoor drafts', widget.onIndoorDrafts),
                ('已錄戶外路線', 'Recorded outdoor routes', widget.onManageOutdoor),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
