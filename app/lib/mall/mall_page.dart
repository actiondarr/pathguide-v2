import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../ui/guide_design.dart';
import '../ui/guide_start_action.dart';
import '../ui/saved_route_actions.dart';

import '../route_memory/route_package.dart';
import '../route_memory/route_repair_analysis.dart';
import '../settings/app_settings.dart';
import 'mall_guidance_page.dart';
import 'mall_draft_journal.dart';
import 'mall_guided_session.dart';
import 'mall_map.dart';
import 'mall_record_page.dart';
import 'mall_return_page.dart';
import 'mall_recording.dart';
import 'mall_repair_review.dart';
import 'mall_repair_history.dart';
import 'mall_store.dart';
import 'mall_share_page.dart';
import 'mall_share_cloud.dart' show MallSnapshotAccess;
import 'mall_topology_page.dart';
import 'mall_widgets.dart';

/// In-memory selection for one outdoor trip. No camera data or GPS coordinates.
typedef MallPlan = ({
  String mapId,
  int version,
  int revision,
  String startId,
  String shopId,
  String summary,
});

enum MallCompanionTask { extend, update, check }

enum MallManagementFocus { all, floorsAndLifts, drafts }

enum MallManagementHeading { record, maps, floorsAndLifts, drafts }

class MallPage extends StatefulWidget {
  const MallPage({
    super.key,
    required this.settings,
    this.openStore,
    this.openJournal,
    this.planning = false,
    this.management = true,
    this.managementFocus = MallManagementFocus.all,
    this.managementHeading,
    this.companionTask,
    this.offerNewRecording = false,
    this.fromOutdoor = false,
    this.recognize = true,
    this.initialPlan,
    this.previewBuilder,
    this.onFinished,
  });

  final AppSettings settings;
  final Future<MallStore> Function()? openStore;
  final Future<MallDraftJournal> Function()? openJournal;
  final bool planning, management;
  final MallManagementFocus managementFocus;
  final MallManagementHeading? managementHeading;
  final MallCompanionTask? companionTask;
  // Only the specifically chosen New > Record a mall route entry requests this.
  final bool offerNewRecording;
  final bool fromOutdoor, recognize;
  final MallPlan? initialPlan;
  final WidgetBuilder? previewBuilder;
  final VoidCallback? onFinished;

  @override
  State<MallPage> createState() => _MallPageState();
}

String _shopKey(String map, String shop) => jsonEncode([map, shop]);

typedef _LocalShop = ({
  RouteLibraryEntry entry,
  MallShop shop,
  String floor,
  bool available,
  MallCloudAccountScope? accountScope,
});

// Presentation-only familiar destinations: stable IDs are resolved against the
// current recorded map before any item reaches this widget. Full-width rows at
// narrow/large text avoid cramped labels and preserve linear screen-reader order.
typedef _IndoorShortcut = ({
  String label,
  String visibleLabel,
  bool favorite,
  VoidCallback? select,
});

class _IndoorShortcutSection extends StatelessWidget {
  const _IndoorShortcutSection({
    required this.title,
    required this.moreLabel,
    required this.items,
    required this.onMore,
  });
  final String title, moreLabel;
  final List<_IndoorShortcut> items;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < 330 ||
            MediaQuery.textScalerOf(context).scale(16) > 24;
        if (!compact) {
          return GuideShortcutBar(
            title: title,
            moreLabel: moreLabel,
            onMore: items.length > 3 ? onMore : null,
            items: [
              for (final item in items.take(3))
                GuideRoundAction(
                  icon: item.favorite ? Icons.star_outline : Icons.history,
                  label: item.label,
                  visibleLabel: item.visibleLabel,
                  onPressed: item.select,
                ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final item in items.take(3))
              Semantics(
                container: true,
                button: true,
                label: item.label,
                enabled: item.select != null,
                onTap: item.select,
                excludeSemantics: true,
                child: ListTile(
                  minTileHeight: 56,
                  leading: Icon(
                    item.favorite ? Icons.star_outline : Icons.history,
                  ),
                  title: Text(item.visibleLabel),
                  onTap: item.select,
                ),
              ),
            if (items.length > 3)
              TextButton(onPressed: onMore, child: Text(moreLabel)),
          ],
        );
      },
    );
  }
}

// Retain the original browsing account generation across asynchronous reads,
// route animation and displayed map contents. Never reveal a decrypted shop
// or topology from an earlier presentation after an identity change.
Widget _sharedBrowse(
  MallCloudAccountScope? scope,
  AppSettings settings,
  Widget Function() content,
) {
  if (scope == null) return content();
  return ListenableBuilder(
    listenable: scope,
    builder: (context, _) {
      if (scope.valid) return content();
      return Scaffold(
        appBar: AppBar(title: Text(mallText(settings, '商場路網', 'Mall map'))),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Semantics(
              liveRegion: true,
              child: Text(
                mallText(
                  settings,
                  '共享帳號已更改。請返回商場列表，重新核對共享路網。',
                  'The sharing account changed. Return to the mall list and verify the shared map again.',
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MallPageState extends State<MallPage> {
  Future<List<_LocalShop>>? _matches, _shortcuts;
  String _query = '';
  MallCloudAccountScope? _browseScope;
  bool _visibleShop(_LocalShop result) => result.accountScope?.valid != false;
  void _browseAccountChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _browseScope?.removeListener(_browseAccountChanged);
    _browseScope?.dispose();
    super.dispose();
  }

  bool get _regularSearch =>
      !widget.planning && !widget.management && !widget.fromOutdoor;

  Future<List<_LocalShop>> _searchShops(
    MallStore store,
    List<RouteLibraryEntry> entries,
    String query,
  ) async {
    final savedKeys = {
      ...widget.settings.indoorFavorites,
      ...widget.settings.indoorRecent,
    };
    if (query.isEmpty && savedKeys.isEmpty) return [];
    final results = <_LocalShop>[];
    final originalScope = _browseScope;
    for (final entry in entries.where((row) => row.problem == null)) {
      try {
        final scope = entry.isCloudShare ? originalScope : null;
        if (entry.isCloudShare && scope?.valid != true) continue;
        final saved = await store.read(entry, accountScope: scope);
        if (scope?.valid == false) continue;
        final map = saved.map;
        for (final shop in map.search(query, includeMallOnly: true)) {
          if (query.isEmpty && !savedKeys.contains(_shopKey(map.id, shop.id))) {
            continue;
          }
          results.add((
            entry: entry,
            shop: shop,
            floor: map.floors[shop.floorId]!.label,
            accountScope: scope,
            available: map.startingApproaches.any(
              (start) => map.route(start, shop.id) != null,
            ),
          ));
        }
      } catch (_) {
        // One unreadable map must not block the other local results.
      }
    }
    return results.where(_visibleShop).toList();
  }

  String _label(_LocalShop result) =>
      [result.shop.name, result.entry.name, result.floor].join(' · ');

  List<_LocalShop> _orderedShortcuts(List<_LocalShop> results) {
    final byKey = {
      for (final result in results.where(_visibleShop))
        _shopKey(result.entry.id, result.shop.id): result,
    };
    final keys = <String>{
      ...widget.settings.indoorFavorites,
      ...widget.settings.indoorRecent,
    };
    return [
      for (final key in keys)
        if (byKey[key] case final result? when result.available) result,
    ];
  }

  void _moreIndoor(MallStore store, List<_LocalShop> items) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _browseScope == null
          ? const SizedBox()
          : ListenableBuilder(
              listenable: _browseScope!,
              builder: (_, _) => FractionallySizedBox(
                heightFactor: .75,
                child: ListView(
                  children: [
                    for (final result in items.where(_visibleShop))
                      _shopTile(store, result, sheet: sheetContext),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _shopTile(MallStore store, _LocalShop result, {BuildContext? sheet}) =>
      !_visibleShop(result)
      ? const SizedBox.shrink()
      : ListTile(
          title: Text(_label(result)),
          subtitle: result.available
              ? null
              : Text(t('未有已核實開放路線。', 'No verified open route.')),
          onTap: !_opening && result.available
              ? () {
                  if (!_visibleShop(result)) return;
                  if (sheet != null) Navigator.of(sheet).pop();
                  _open(store, result.entry, shopId: result.shop.id);
                }
              : null,
        );

  late Future<(MallStore, List<RouteLibraryEntry>, RouteLibraryEntry?)>
  _library = _load();
  late MallPlan? _pending = widget.initialPlan;
  late bool _handoffPending = widget.fromOutdoor;
  bool _opening = false, _offeredNewRecording = false;
  // Only the first indoor walk continues the incoming trip. Browsing maps
  // or revisiting a search result must not consume or reuse its preference.
  late bool _nextRecognition = widget.recognize;
  bool _takeRecognitionPreference() {
    final choice = _nextRecognition;
    _nextRecognition = true;
    return widget.settings.recognitionForTrip(choice);
  }

  String? _notice;
  ({String id, int version, int revision})? _publishedReceipt;
  void _rememberPublication(MallSavedMap? map) {
    if (mounted && map != null) {
      setState(
        () => _publishedReceipt = (
          id: map.map.id,
          version: map.version,
          revision: map.revision,
        ),
      );
    }
  }

  String t(String zh, String en) => mallText(widget.settings, zh, en);
  Future<MallDraftJournal> Function()? get _journalOpener =>
      widget.management && !widget.planning
      ? widget.openJournal ??
            (widget.openStore == null ? MallDraftJournal.open : null)
      : null;
  Future<(MallDraftJournal, List<MallDraftEntry>)>? _drafts;
  Future<(MallDraftJournal, List<MallDraftEntry>)> _loadDrafts() async {
    final journal = await _journalOpener!();
    return (journal, await journal.listForReview());
  }

  void _refreshDrafts() {
    if (_journalOpener != null &&
        widget.managementFocus != MallManagementFocus.floorsAndLifts) {
      _drafts = _loadDrafts();
    }
  }

  Future<void> _beginGuided(
    MallStore store,
    List<RouteLibraryEntry> entries,
  ) async {
    if (_opening || _journalOpener == null) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      final (journal, drafts) = await _loadDrafts();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final published = await _record(
        context,
        widget.settings,
        store,
        widget.previewBuilder,
        journal: journal,
        existingNames: [
          for (final item in entries) item.name,
          for (final d in drafts) d.name,
        ],
      );
      _rememberPublication(published);
    } catch (_) {
      if (mounted) {
        _notice = t(
          '未能開啟智能錄路草稿。原有路網不變，請重試。',
          'Could not open guided recording. Existing maps are unchanged. Retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _refreshLibrary();
      }
    }
  }

  Widget _afterPublication(MallStore store, RouteLibraryEntry entry) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            t(
              '路線已儲存。建議由另一位組員試行一次。請有人陪同。',
              'Route saved. Ask another team member to walk-test it with a companion.',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        ExpansionTile(
          key: const ValueKey('mall-after-publication'),
          initiallyExpanded:
              widget.managementFocus == MallManagementFocus.drafts,
          title: Text(
            t('已儲存「${entry.name}」：下一步', '“${entry.name}” saved: next steps'),
          ),
          children: [
            Text(
              t(
                '已儲存唔等於已實地驗證。查看圖係資料覆核，唔會開相機、模擬導航或者開始實地測試。',
                'Saving is not field verification. Preview inspects recorded data; it does not start the camera, simulate navigation or begin a field walk.',
              ),
            ),
            OutlinedButton(
              onPressed: _opening ? null : () => _previewTopology(store, entry),
              child: Text(
                t(
                  '檢查去程、回程同未完成位置',
                  'Review outbound, return and unfinished recordings',
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _opening
                  ? null
                  : () async {
                      setState(() => _opening = true);
                      try {
                        final saved = await store.read(entry);
                        if (!mounted) return;
                        await _trialRecorded(context, store, saved);
                      } catch (_) {
                        if (mounted) {
                          _notice = t(
                            '未能核實路網，請重開。',
                            'Could not verify the map. Reopen it.',
                          );
                        }
                      } finally {
                        if (mounted) {
                          setState(() => _opening = false);
                          _refreshLibrary();
                        }
                      }
                    },
              child: Text(t('試行已錄路線', 'Walk-test a recorded route')),
            ),
            if (_journalOpener != null)
              TextButton(
                onPressed: _opening
                    ? null
                    : () async {
                        setState(() => _opening = true);
                        try {
                          final current = await store.readCurrent(entry.id),
                              journal = await _journalOpener!();
                          if (!mounted) return;
                          if (current.version != entry.activeVersion ||
                              current.revision != entry.revision ||
                              !await store.isCurrent(current)) {
                            throw const RouteStoreFailure(
                              RouteProblem.conflict,
                            );
                          }
                          if (!mounted) return;
                          final added = await _record(
                            context,
                            widget.settings,
                            store,
                            widget.previewBuilder,
                            existing: current,
                            journal: journal,
                          );
                          _rememberPublication(added);
                        } catch (_) {
                          if (mounted) {
                            _notice = t(
                              '未能核對同一版本。請重新開啟商場。',
                              'The recording version could not be verified. Reopen the mall.',
                            );
                          }
                        } finally {
                          if (mounted) {
                            setState(() => _opening = false);
                            _refreshLibrary();
                          }
                        }
                      },
                child: Text(
                  t('繼續錄製，加入另一間店', 'Continue recording and add another shop'),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _guidedDialogLabel(String zh, String en, String shortEnglish) {
    final compactEnglish =
        widget.settings.language == AppLanguage.english &&
        (MediaQuery.sizeOf(context).width < 360 ||
            MediaQuery.textScalerOf(context).scale(16) > 22);
    final label = t(zh, en);
    return Text(compactEnglish ? shortEnglish : label, semanticsLabel: label);
  }

  Future<void> _resumeGuided(
    MallStore store,
    MallDraftJournal journal,
    MallDraftEntry entry,
  ) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      MallGuidedSession? session;
      try {
        session = await MallGuidedSession.restore(entry, store, journal);
      } on RouteStoreFailure catch (failure) {
        if (failure.problem != RouteProblem.conflict) rethrow;
        final published = await MallGuidedSession.reconcilePublished(
          entry,
          store,
          journal,
        );
        if (!mounted) return;
        if (published == null) {
          final keep = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              scrollable: true,
              title: Text(t('呢份草稿係舊路網', 'Draft belongs to an earlier map')),
              content: Text(
                t(
                  '草稿與目前路網不符，不能續錄或導航。可以保留原相片和記錄作唯讀副本，再從目前路網重新錄製。唔會自動合併。',
                  'This draft no longer matches the current map. It cannot be resumed or used for navigation. Keep the original photos and recording as a review-only copy, then record against the current map. Nothing is merged.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(t('保留現狀', 'Keep as is')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(
                    t('保留唯讀副本，騰出草稿位置', 'Keep review copy and free draft slot'),
                  ),
                ),
              ],
            ),
          );
          if (keep == true) {
            try {
              await journal.keepForReview(entry);
            } on RouteStoreFailure catch (failure) {
              if (failure.problem != RouteProblem.capacity) rethrow;
              if (mounted) {
                _notice = t(
                  '已達唯讀副本上限。原草稿與所有副本仍保留，未開始新錄製。',
                  'Review-copy limit reached. The original draft and all review copies are kept; no new recording started.',
                );
              }
              return;
            }
            if (mounted) {
              _notice = t(
                '原草稿已保留作唯讀核對。可由目前路網重新補錄。',
                'Original draft retained for review. Start a new recording from the current map.',
              );
            }
            return;
          }
          _notice = t(
            '正式路網已更改，未能安全續錄。草稿保留，請先核對路網。',
            'The published map changed. Cannot safely resume; draft retained. Check the map first.',
          );
          return;
        }
        final clean = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: _guidedDialogLabel(
              '路線已儲存',
              'Map already published',
              'Map saved',
            ),
            content: Text(
              t(
                '已核對係同一份路網。只清理已完成嘅錄路草稿？',
                'Verified this is the same published map. Clear only its finished recording draft?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('保留', 'Keep')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: _guidedDialogLabel(
                  '清理已完成草稿',
                  'Clear finished draft',
                  'Clear draft',
                ),
              ),
            ],
          ),
        );
        if (clean == true) await journal.discard(entry);
        return;
      }
      if (!mounted) return;
      final resumed = session;
      MallMap? baseline;
      if (entry.baseVersion > 0) {
        final source = await store.readCurrent(entry.mapId);
        if (source.version != entry.baseVersion ||
            source.revision != entry.baseRevision) {
          throw StateError('Draft source revision changed');
        }
        baseline = source.map;
      }
      if (!mounted) return;
      final published = await Navigator.of(context).push<MallSavedMap>(
        MaterialPageRoute(
          builder: (_) => MallRecordPage(
            settings: widget.settings,
            recording: resumed.recording,
            store: store,
            previewBuilder: widget.previewBuilder,
            guidedSession: resumed,
            repairDescription:
                baseline == null ||
                    (resumed.recording.repairSegmentId == null &&
                        resumed.recording.repairShopIds.isEmpty)
                ? null
                : _repairHint(
                    baseline,
                    resumed.recording.repairSegmentId,
                    resumed.recording.repairShopIds,
                  ),
            repairBaseline: baseline,
          ),
        ),
      );
      _rememberPublication(published);
    } catch (_) {
      if (mounted) {
        _notice = t(
          '未能核對智能錄路草稿，未有更改任何路網。',
          'Could not verify the recording draft. No map was changed.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _refreshLibrary();
      }
    }
  }

  Future<void> _discardGuidedDraft(
    MallDraftJournal journal,
    MallDraftEntry entry,
  ) async {
    if (_opening) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          t(
            '放棄「${entry.name}」錄路草稿？',
            'Discard recording draft “${entry.name}”?',
          ),
        ),
        content: Text(
          t(
            '只會刪除呢份未完成錄路草稿；已發布嘅正式路網、舊版本及其他錄路唔會刪除。',
            'Only this unfinished recording draft will be discarded. Published maps, previous versions, and other recordings are retained.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: _guidedDialogLabel(
              '放棄呢份錄路草稿',
              'Discard this recording draft',
              'Discard draft',
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _opening) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      await journal.discard(entry);
    } on RouteStoreFailure {
      if (mounted) {
        _notice = t(
          '未能確認放棄草稿結果，請重新核對。正式路網不受影響。',
          'Could not confirm draft discard. Check again. Published maps are unaffected.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _refreshLibrary();
      }
    }
  }

  Future<void> _inspectReviewCopy(
    MallDraftJournal journal,
    MallDraftEntry e,
  ) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final copy = (await journal.readReviewCopy(e)).snapshot;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(t('唯讀核對：${copy.name}', 'Review only: ${copy.name}')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t(
                  '原第 ${copy.baseVersion} 版。樓層：${copy.floor.label}。草稿及 ${copy.views.length} 張已錄參照保留，未套用至目前路網。',
                  'Based on version ${copy.baseVersion}. Floor: ${copy.floor.label}. Draft and ${copy.views.length} recorded references retained, not applied to the current map.',
                ),
              ),
              if (copy.map case final map?) ...[
                for (final shop in map.shops.values)
                  Text(mallRepairShop(widget.settings, map, shop)),
                for (final edge in map.segments.values)
                  Text(mallRepairAnchor(widget.settings, map, edge.id)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t('返回', 'Back')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice = t(
            '唯讀副本未能核對。原記錄保留。',
            'Could not verify the review copy. Its recording is retained.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  String _savedTime(BuildContext context, DateTime utc) {
    final at = utc.toLocal(), locale = MaterialLocalizations.of(context);
    return '${locale.formatShortDate(at)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(at))}';
  }

  Future<void> _draftSummary(
    MallDraftJournal journal,
    MallDraftEntry entry,
  ) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final saved = await journal.read(
        entry.mapId,
        expectedDraftId: entry.draftId,
        expectedDraftRevision: entry.revision,
      );
      if (!mounted || saved == null) return;
      final data = saved.snapshot, map = data.map;
      final wait = map?.anchorNode(data.pendingLiftWaitId ?? '')?.name;
      final last = map?.anchorNode(data.lastRecordedAnchorId ?? '')?.name;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(entry.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t(
                  '上次儲存：${_savedTime(ctx, entry.updatedAtUtc)}',
                  'Last saved: ${_savedTime(ctx, entry.updatedAtUtc)}',
                ),
              ),
              Text(
                t(
                  '已儲存：${data.floor.label}，${map?.segments.length ?? 0} 段路、${map?.shops.length ?? 0} 個目的地。',
                  'Saved: ${data.floor.label}, ${map?.segments.length ?? 0} passages and ${map?.shops.length ?? 0} destinations.',
                ),
              ),
              if (last != null)
                Text(
                  t(
                    '上次記錄位置：$last（唔代表目前位置）',
                    'Last recorded place: $last (not your current position)',
                  ),
                ),
              Text(
                wait != null
                    ? t(
                        '已錄候梯點：$wait。仍須親自核對出口、樓層及面向。',
                        'Recorded lift wait: $wait. Verify the actual exit, floor and facing.',
                      )
                    : t(
                        '草稿冇保存你目前位置。繼續時要先核對現場位置同面向。',
                        'The draft does not store your current position. Verify your place and facing when you resume.',
                      ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('返回', 'Back')),
            ),
          ],
        ),
      );
    } on RouteStoreFailure {
      if (mounted) {
        _notice = t(
          '草稿已更改或未能讀取，請重新載入。',
          'The draft changed or could not be read. Reload and check again.',
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _guidedDraftSection(MallStore store) => FutureBuilder(
    future: _drafts ??= _loadDrafts(),
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final result = snapshot.data;
      if (result == null) {
        return TextButton(
          onPressed: _refreshLibrary,
          child: Text(
            t('智能錄路草稿未能讀取，重試', 'Could not read guided drafts. Retry.'),
          ),
        );
      }
      final (journal, drafts) = result;
      if (drafts.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(t('未完成智能錄路', 'Unfinished guided recordings')),
          ),
          for (final d in drafts)
            if (d.isArchived)
              ListTile(
                leading: const Icon(Icons.history),
                title: Text(
                  t('唯讀草稿副本：${d.name}', 'Review-only draft: ${d.name}'),
                ),
                subtitle: Text(
                  t('唔會用嚟導航或發布。', 'Never used for navigation or publication.'),
                ),
                onTap: _opening ? null : () => _inspectReviewCopy(journal, d),
              )
            else
              ListTile(
                leading: const Icon(Icons.edit_location_alt_outlined),
                title: Text(
                  t('繼續智能錄路草稿：${d.name}', 'Resume guided recording: ${d.name}'),
                ),
                subtitle: Text(
                  t(
                    '上次儲存：${_savedTime(context, d.updatedAtUtc)} · 未發布',
                    'Last saved: ${_savedTime(context, d.updatedAtUtc)} · Unpublished',
                  ),
                ),
                trailing: Wrap(
                  children: [
                    IconButton(
                      tooltip: t(
                        '查看草稿進度：${d.name}',
                        'View draft progress: ${d.name}',
                      ),
                      onPressed: _opening
                          ? null
                          : () => _draftSummary(journal, d),
                      icon: const Icon(Icons.info_outline),
                    ),
                    IconButton(
                      tooltip: t(
                        '放棄呢份錄路草稿：${d.name}',
                        'Discard recording draft: ${d.name}',
                      ),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _opening
                          ? null
                          : () => _discardGuidedDraft(journal, d),
                    ),
                  ],
                ),
                enabled: !_opening,
                onTap: _opening ? null : () => _resumeGuided(store, journal, d),
              ),
        ],
      );
    },
  );

  Future<(MallStore, List<RouteLibraryEntry>, RouteLibraryEntry?)>
  _load() async {
    final store = await (widget.openStore?.call() ?? MallStore.open());
    if (mounted) {
      _browseScope?.removeListener(_browseAccountChanged);
      _browseScope?.dispose();
      _browseScope = store.cloudAccountScope()
        ..addListener(_browseAccountChanged);
    }
    final listed = await store.list();
    // A completed guided draft disappears from the unfinished-only list.
    // Keep its exact authenticated publication receipt separate from that
    // filter; never present a saved map as another unfinished recording.
    final receipt = _publishedReceipt;
    RouteLibraryEntry? published;
    if (receipt != null && widget.management && !widget.planning) {
      final match = listed
          .where(
            (entry) =>
                entry.id == receipt.id &&
                entry.activeVersion == receipt.version &&
                entry.revision == receipt.revision &&
                entry.problem == null &&
                !entry.isCloudShare &&
                !entry.sharedUnavailable,
          )
          .firstOrNull;
      if (match != null) {
        try {
          final saved = await store.read(match);
          if (saved.map.id == receipt.id &&
              saved.version == receipt.version &&
              saved.revision == receipt.revision &&
              await store.isCurrent(saved)) {
            published = match;
          }
        } catch (_) {
          /* Do not claim that the published receipt is still current. */
        }
      }
    }
    final entries = <RouteLibraryEntry>[];
    for (final entry in listed) {
      if (widget.management &&
          widget.managementFocus == MallManagementFocus.drafts) {
        try {
          final saved = entry.problem == null ? await store.read(entry) : null;
          if (saved == null || saved.map.unfinished.isEmpty) continue;
        } catch (_) {
          continue;
        }
      }
      entries.add(entry);
    }
    if (_regularSearch) {
      _shortcuts = _searchShops(store, entries, '');
      _matches = _query.isEmpty
          ? Future.value([])
          : _searchShops(store, entries, _query);
    }
    final plan = _pending;
    if (plan != null && mounted) {
      _pending = null;
      final entry = entries
          .where((e) => e.id == plan.mapId && e.problem == null)
          .firstOrNull;
      if (entry == null) {
        _notice = t(
          '未能核對預選商場，請重新選擇。',
          'Could not verify your selected mall. Choose again.',
        );
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            _open(store, entry, plan: plan);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
    return (store, entries, published);
  }

  String _shareUnavailable(MallSharedAccessFailure e) => switch (e.access) {
    MallSnapshotAccess.noAccess => t(
      '你而家冇呢份共享路網嘅使用權。請核對登入帳號，或者請同行者重新分享。',
      'You do not currently have access to this shared map. Check your account or ask the companion to share it again.',
    ),
    MallSnapshotAccess.newerVersion => t(
      '共享路網已有新版本。請由「接收商場路網」下載更新。',
      'This shared map has been updated. Receive the latest copy before using it.',
    ),
    _ => t(
      '未能連線核對呢份共享路網。請檢查網絡同登入帳號，再重試。未有開始導航。',
      'Could not verify this shared map online. Check your connection and account, then retry. Navigation has not started.',
    ),
  };
  Future<void> _manage(
    MallStore store,
    RouteLibraryEntry entry,
    SavedRouteAction action,
  ) async {
    if (_opening || entry.problem != null) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      if (action == SavedRouteAction.rename) {
        final name = await askSavedRouteName(context, entry.name, t);
        if (name != null && mounted) await store.rename(entry, name);
      } else if (entry.isCloudShare || entry.sharedUnavailable) {
        // The local encrypted catalogue still identifies the downloaded row,
        // even when online access is gone. No network/media read or owner-side
        // deletion is needed. delete() retains the name/revision CAS guard.
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            scrollable: true,
            title: Text(
              t(
                '只刪除呢部手機嘅「${entry.name}」副本？',
                'Remove “${entry.name}” from this iPhone?',
              ),
            ),
            content: Text(
              t(
                '呢個動作唔會刪除同行者嘅原路網，亦唔會改其他組員嘅權限。',
                'This does not delete the original map or change anyone else’s access.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: Text(t('刪除本機副本', 'Remove local copy')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) await store.delete(entry);
      } else {
        final saved = await store.read(entry);
        if (!mounted) return;
        if (saved.revision != entry.revision || saved.map.name != entry.name) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        final map = saved.map;
        final uses = <String, int>{};
        for (final start in map.starts.keys) {
          for (final shop in map.shops.values) {
            final path = map.route(start, shop.id, includeBlocked: true);
            for (final id
                in (path ?? const <MallSegment>[]).map((s) => s.id).toSet()) {
              uses[id] = (uses[id] ?? 0) + 1;
            }
          }
        }
        final shared = uses.values.where((count) => count > 1).length;
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              t(
                '刪除整個商場「${entry.name}」？',
                'Delete entire mall "${entry.name}"?',
              ),
            ),
            content: Text(
              t(
                '會永久刪除此商場嘅 ${map.starts.length} 個起點、${map.shops.length} 間店舖、${map.segments.length} 段定向路段（其中 $shared 段由多條起點至店舖路線共用）、相片、樓層及升降機連接，以及 ${entry.versions.length} 個已保存版本。其他商場不受影響。',
                'Permanently delete ${map.starts.length} starts, ${map.shops.length} shops, ${map.segments.length} directed passages ($shared shared by multiple start-to-shop routes), photos, floors, lift links and ${entry.versions.length} saved versions. Other malls are unaffected.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(t('刪除整個商場', 'Delete entire mall')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) await store.delete(entry);
      }
    } catch (_) {
      if (mounted) {
        _notice = t(
          '暫時未能確認變更結果。請核對刷新後嘅列表。',
          'Could not confirm the change. Check the refreshed list.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _refreshLibrary();
      }
    }
  }

  void _refreshLibrary() {
    final next = _load();
    setState(() {
      _library = next;
      _refreshDrafts();
    });
  }

  Future<void> _open(
    MallStore store,
    RouteLibraryEntry entry, {
    MallPlan? plan,
    String? shopId,
  }) async {
    if (_opening) return;
    // A downloaded map cannot seed an editable local journal.
    if (entry.isCloudShare &&
        widget.management &&
        !widget.planning &&
        (widget.companionTask == MallCompanionTask.extend ||
            widget.companionTask == MallCompanionTask.update ||
            widget.managementFocus != MallManagementFocus.all)) {
      setState(
        () => _notice = t(
          '呢份係共享副本。請聯絡分享者更新路網。',
          'This shared copy is read-only. Ask the sender to update the map.',
        ),
      );
      return;
    }
    setState(() {
      _opening = true;
      _notice = null;
    });
    final scope = entry.isCloudShare ? store.cloudAccountScope() : null;
    try {
      final saved = await store.read(entry, accountScope: scope);
      scope?.require();
      if (!mounted) return;
      if (widget.management &&
          saved.shareOrigin?.isCloud != true &&
          widget.companionTask == MallCompanionTask.extend) {
        final journal = await _journalOpener?.call();
        if (!mounted || journal == null) return;
        final published = await _record(
          context,
          widget.settings,
          store,
          widget.previewBuilder,
          existing: saved,
          journal: journal,
        );
        _rememberPublication(published);
        if (mounted) _refreshLibrary();
        return;
      }
      if (widget.management &&
          saved.shareOrigin?.isCloud != true &&
          widget.managementFocus != MallManagementFocus.all) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _MallManagementDetails(
              settings: widget.settings,
              store: store,
              initial: saved,
              focus: widget.managementFocus,
              previewBuilder: widget.previewBuilder,
              openJournal: _journalOpener,
            ),
          ),
        );
        if (mounted) _refreshLibrary();
        return;
      }
      if (plan != null &&
          (saved.version != plan.version ||
              saved.revision != plan.revision ||
              !saved.map.startingApproaches.contains(plan.startId) ||
              saved.map.route(plan.startId, plan.shopId) == null)) {
        _notice = t(
          '商場路網已更改，請重新選擇起點及店舖。',
          'Mall map changed. Choose your start and shop again.',
        );
        return;
      }
      if (shopId != null &&
          (saved.map.shops[shopId] == null ||
              !saved.map.startingApproaches.any(
                (start) => saved.map.route(start, shopId) != null,
              ))) {
        _notice = t(
          '店舖或路網已更改，請重新搜尋。',
          'This shop or its map changed. Search again.',
        );
        return;
      }
      _handoffPending = false;
      final selection = await Navigator.of(context).push<MallPlan>(
        MaterialPageRoute(
          builder: (_) => _sharedBrowse(
            scope,
            widget.settings,
            () => _MallSearchPage(
              accountScope: scope,
              planning: widget.planning,
              takeRecognitionPreference: _takeRecognitionPreference,
              initialPlan: plan,
              preferredShopId: shopId,
              familiar: _regularSearch,
              changeOnly:
                  widget.management &&
                  !widget.planning &&
                  saved.shareOrigin?.isCloud != true &&
                  widget.companionTask == MallCompanionTask.update,
              management:
                  widget.management && saved.shareOrigin?.isCloud != true,
              settings: widget.settings,
              store: store,
              initial: saved,
              previewBuilder: widget.previewBuilder,
              openJournal: _journalOpener,
              onFinished: widget.onFinished,
            ),
          ),
        ),
      );
      if (!mounted) return;
      if (scope?.valid == false) {
        _refreshLibrary();
        return;
      }
      if (widget.planning && selection != null) {
        Navigator.of(context).pop(selection);
      } else {
        _refreshLibrary();
      }
    } on MallSharedAccessFailure catch (e) {
      if (mounted) _notice = _shareUnavailable(e);
    } catch (_) {
      if (mounted) {
        _notice = t(
          '未能開啟呢個商場嘅已錄路網。',
          'The recorded map for this mall could not be opened.',
        );
      }
    } finally {
      scope?.dispose();
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _trialRecorded(
    BuildContext requestContext,
    MallStore store,
    MallSavedMap expected, {
    MallCloudAccountScope? accountScope,
  }) async {
    bool active() =>
        mounted &&
        requestContext.mounted &&
        accountScope?.valid != false &&
        ModalRoute.of(requestContext)?.isCurrent == true;
    if (!requestContext.mounted || !active()) return;
    try {
      final current = await store.readCurrent(
        expected.map.id,
        accountScope: accountScope,
      );
      if (!requestContext.mounted || !active()) return;
      if (current.version != expected.version ||
          current.revision != expected.revision ||
          !await store.isCurrent(current)) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (!requestContext.mounted || !active()) return;
      await Navigator.of(requestContext).push<MallPlan>(
        MaterialPageRoute(
          builder: (_) => _sharedBrowse(
            accountScope,
            widget.settings,
            () => _MallSearchPage(
              accountScope: accountScope,
              planning: false,
              familiar: false,
              management: false,
              settings: widget.settings,
              takeRecognitionPreference: _takeRecognitionPreference,
              store: store,
              initial: current,
              previewBuilder: widget.previewBuilder,
              openJournal: _journalOpener,
            ),
          ),
        ),
      );
      // Merely opening or completing a navigation screen is not evidence of
      // an independent real-world walk. No field-tested flag is written.
    } catch (_) {
      if (requestContext.mounted && active()) {
        ScaffoldMessenger.of(requestContext).showSnackBar(
          SnackBar(
            content: Text(
              t(
                '路網已變更或未能核實。未有開始試行，請重新開啟檢查。',
                'The map changed or could not be verified. No trial started. Reopen the review.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _previewTopology(
    MallStore store,
    RouteLibraryEntry entry,
  ) async {
    if (_opening || entry.problem != null) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    final scope = entry.isCloudShare ? store.cloudAccountScope() : null;
    try {
      final saved = await store.read(entry, accountScope: scope);
      scope?.require();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (previewContext) => _sharedBrowse(
            scope,
            widget.settings,
            () => MallTopologyPage(
              map: saved.map,
              settings: widget.settings,
              verifiedViewIds: {for (final v in saved.views) v.viewId},
              version: saved.version,
              revision: saved.revision,
              snapshotInvalidated: store.invalidations(saved),
              onTrial: widget.management && !widget.planning
                  ? () => _trialRecorded(
                      previewContext,
                      store,
                      saved,
                      accountScope: scope,
                    )
                  : null,
              onRepairTarget:
                  widget.management &&
                      !widget.planning &&
                      !entry.isCloudShare &&
                      !entry.sharedUnavailable
                  ? (item) async {
                      final updated = await _recordTargeted(
                        previewContext,
                        widget.settings,
                        store,
                        widget.previewBuilder,
                        saved: saved,
                        item: item,
                        openJournal: _journalOpener,
                      );
                      if (updated != null && previewContext.mounted) {
                        Navigator.pop(previewContext);
                        if (mounted) _refreshLibrary();
                      }
                    }
                  : null,
            ),
          ),
        ),
      );
    } on MallSharedAccessFailure catch (e) {
      if (mounted) _notice = _shareUnavailable(e);
    } catch (_) {
      if (mounted) {
        _notice = t(
          '未能核對呢個商場嘅路網預覽。',
          'Could not verify the recorded mall map for preview.',
        );
      }
    } finally {
      scope?.dispose();
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _handoffNotice(String next) => Semantics(
    liveRegion: true,
    child: Text(
      t(
            '戶外導航已結束。室內導航未開始。',
            'Outdoor guidance ended. Indoor guidance has not started. ',
          ) +
          next,
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.planning
            ? t('預選室內路線', 'Plan indoor route')
            : widget.management
            ? switch (widget.managementHeading ??
                  switch (widget.managementFocus) {
                    MallManagementFocus.all => MallManagementHeading.maps,
                    MallManagementFocus.floorsAndLifts =>
                      MallManagementHeading.floorsAndLifts,
                    MallManagementFocus.drafts => MallManagementHeading.drafts,
                  }) {
                MallManagementHeading.record => t(
                  '錄製／補錄商場路網',
                  'Record or extend mall maps',
                ),
                MallManagementHeading.maps => t('商場路網管理', 'Manage mall maps'),
                MallManagementHeading.floorsAndLifts => t(
                  '樓層及升降機管理',
                  'Manage floors and lifts',
                ),
                MallManagementHeading.drafts => t(
                  '未完成錄路',
                  'Unfinished recordings',
                ),
              }
            : t('商場導航', 'Mall Navigation'),
      ),
    ),
    body: SafeArea(
      child: FutureBuilder(
        future: _library,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            if (_publishedReceipt != null &&
                widget.management &&
                !widget.planning) {
              // Saving may return before the encrypted catalogue and media
              // have been re-opened. The user must know why this page is
              // waiting without receiving an unverified success indication.
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          t(
                            '正在核對儲存結果，唔好重複儲存。',
                            'Checking the save result. Do not save again.',
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            return const Center(child: CircularProgressIndicator());
          }
          final library = snapshot.data;
          if (library == null) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_handoffPending)
                  _handoffNotice(
                    t(
                      '未能開啟本機商場路網。請重試或返回。',
                      'Could not open local mall maps. Retry or go back.',
                    ),
                  )
                else
                  Text(t('未能開啟本機商場路網。', 'Could not open local mall maps.')),
                OutlinedButton(
                  onPressed: _refreshLibrary,
                  child: Text(t('重試', 'Retry')),
                ),
              ],
            );
          }
          final (store, entries, published) = library;
          if (widget.offerNewRecording &&
              !_offeredNewRecording &&
              widget.management &&
              !widget.planning &&
              _journalOpener != null) {
            _offeredNewRecording = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && ModalRoute.of(context)?.isCurrent == true) {
                unawaited(_beginGuided(store, entries));
              }
            });
          }
          // A valid preselection gets its own handoff notice on the search page.
          final showHandoff =
              _handoffPending &&
              (widget.initialPlan == null || _notice != null);
          final usable = entries.any((entry) => entry.problem == null);
          final receipt = _publishedReceipt;
          final recent =
              receipt != null &&
                  published != null &&
                  published.id == receipt.id &&
                  published.activeVersion == receipt.version &&
                  published.revision == receipt.revision
              ? published
              : null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (recent != null && widget.management && !widget.planning)
                _afterPublication(store, recent)
              else if (receipt != null &&
                  widget.management &&
                  !widget.planning &&
                  widget.managementFocus == MallManagementFocus.drafts)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    t(
                      '未能重新核對已儲存版本。請返回商場路網管理核對；唔好重複儲存。',
                      'Could not recheck the saved version. Verify in Manage mall maps; do not save again.',
                    ),
                  ),
                ),
              if (widget.planning)
                Text(
                  t(
                    '請自行核對戶外目的地同商場入口。預選唔會啟動相機或更改戶外目的地。',
                    'Check the outdoor destination and mall entrance yourself. Planning will not start the camera or change your outdoor destination.',
                  ),
                ),
              if (showHandoff)
                _handoffNotice(
                  !usable
                      ? t(
                          '未有可用商場路網。請返回或請同行者錄路。',
                          'No usable mall map. Go back or ask a companion to record a route.',
                        )
                      : _notice ??
                            t(
                              '請揀商場，再核對樓層、起點同面向。',
                              'Choose a mall, then check the floor, start and facing.',
                            ),
                )
              else if (_notice != null)
                Semantics(liveRegion: true, child: Text(_notice!)),
              if (widget.companionTask != null)
                Text(switch (widget.companionTask!) {
                  MallCompanionTask.extend => t(
                    '揀已有商場，加入新目的地。',
                    'Choose a recorded mall to add a destination.',
                  ),
                  MallCompanionTask.update => t(
                    '揀要更新嘅商場，核對受影響嘅路段。',
                    'Choose a mall to review and repair a passage.',
                  ),
                  MallCompanionTask.check => t(
                    '揀商場，檢查已錄目的地、去程同回程。',
                    'Choose a mall to check its destinations and routes in each direction.',
                  ),
                }),
              if (widget.companionTask == null &&
                  _journalOpener != null &&
                  widget.managementFocus !=
                      MallManagementFocus.floorsAndLifts) ...[
                if (widget.managementFocus == MallManagementFocus.all)
                  FilledButton(
                    onPressed: _opening
                        ? null
                        : () => _beginGuided(store, entries),
                    child: Text(t('開始智能錄路', 'Start guided recording')),
                  ),
                _guidedDraftSection(store),
              ],
              if (_regularSearch) ...[
                FutureBuilder(
                  key: const ValueKey('indoor-familiar-shortcuts'),
                  future: _shortcuts,
                  builder: (context, results) {
                    if (results.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    final saved = _orderedShortcuts(
                      results.data ?? const <_LocalShop>[],
                    );
                    return _IndoorShortcutSection(
                      title: t('常去商場地點', 'Frequent mall destinations'),
                      moreLabel: t('更多室內目的地', 'More indoor destinations'),
                      onMore: () => _moreIndoor(store, saved),
                      items: [
                        for (final result in saved)
                          (
                            label:
                                widget.settings.indoorFavorites.contains(
                                  _shopKey(result.entry.id, result.shop.id),
                                )
                                ? t(
                                    '收藏：${_label(result)}',
                                    'Favourite: ${_label(result)}',
                                  )
                                : t(
                                    '最近：${_label(result)}',
                                    'Recent: ${_label(result)}',
                                  ),
                            visibleLabel: _label(result),
                            favorite: widget.settings.indoorFavorites.contains(
                              _shopKey(result.entry.id, result.shop.id),
                            ),
                            select: _opening
                                ? null
                                : () => _open(
                                    store,
                                    result.entry,
                                    shopId: result.shop.id,
                                  ),
                          ),
                      ],
                    );
                  },
                ),
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: t(
                      '搜尋商場、店名或舖號',
                      'Search malls, shops or unit numbers',
                    ),
                  ),
                  onChanged: (value) => setState(() {
                    _query = value.trim();
                    _matches = _query.isEmpty
                        ? Future.value([])
                        : _searchShops(store, entries, _query);
                  }),
                ),
                if (_query.isNotEmpty && entries.isNotEmpty)
                  FutureBuilder(
                    future: _matches,
                    builder: (context, results) {
                      if (results.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      final matches = (results.data ?? const <_LocalShop>[])
                          .where(_visibleShop)
                          .toList();
                      return Column(
                        children: [
                          if (matches.isEmpty)
                            Text(
                              t('搵唔到配對嘅商場或店舖。', 'No matching mall or shop.'),
                            ),
                          for (final result in matches)
                            _shopTile(store, result),
                        ],
                      );
                    },
                  ),
                if (entries.isNotEmpty)
                  Semantics(
                    header: true,
                    child: Text(t('已錄商場', 'Recorded malls')),
                  ),
              ],
              if (!widget.planning &&
                  !showHandoff &&
                  ((!widget.management) ||
                      (widget.management &&
                          widget.managementFocus == MallManagementFocus.all &&
                          (widget.managementHeading == null ||
                              widget.managementHeading ==
                                  MallManagementHeading.maps))))
                OutlinedButton.icon(
                  onPressed: _opening
                      ? null
                      : () async {
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => MallSharePage(
                                settings: widget.settings,
                                store: store,
                                entries: entries,
                                canPublish: widget.management,
                              ),
                            ),
                          );
                          if (mounted) _refreshLibrary();
                        },
                  icon: const Icon(Icons.folder_shared_outlined),
                  label: Text(
                    widget.management
                        ? t('分享與接收路網', 'Share and receive maps')
                        : t('接收商場路網', 'Receive a mall map'),
                  ),
                ),
              if (entries.isEmpty && !showHandoff && recent == null)
                Text(
                  widget.managementFocus == MallManagementFocus.drafts
                      ? t(
                          '未有手動錄路草稿。智能錄路草稿另列。',
                          'No manual recording drafts. Guided drafts are listed separately.',
                        )
                      : !widget.planning &&
                            widget.managementFocus == MallManagementFocus.all
                      ? t(
                          '呢部手機未有商場路網。可以接收同行者分享嘅路網，或者請同行者先錄路。',
                          'No mall map on this phone. Receive a map from a companion, or ask them to record one.',
                        )
                      : t(
                          '呢部手機未有商場路網。請同行者先錄一條商場路線，或返回揀戶外目的地。',
                          'No mall map on this phone. Ask a companion to record a mall route, or go back to choose an outdoor destination.',
                        ),
                ),
              for (final entry in entries)
                ListTile(
                  title: Text(entry.name),
                  subtitle: entry.problem != null
                      ? Text(t('資料未能核對', 'Map could not be verified'))
                      : entry.sharedUnavailable
                      ? Text(
                          t(
                            '舊副本或未有權限；開啟以重新核對。',
                            'Older copy or access unavailable. Open to check again.',
                          ),
                        )
                      : entry.isCloudShare
                      ? Text(
                          t(
                            '組員共享；開啟要連線核對。',
                            'Shared map. An online access check is required.',
                          ),
                        )
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: t(
                          '查看 ${entry.name} 路網示意圖',
                          'Preview ${entry.name} recorded map',
                        ),
                        onPressed: !_opening && entry.problem == null
                            ? () => _previewTopology(store, entry)
                            : null,
                        icon: const Icon(Icons.account_tree_outlined),
                      ),
                      SavedRouteActions(
                        mall: true,
                        localCopy:
                            entry.isCloudShare || entry.sharedUnavailable,
                        name: entry.name,
                        tr: t,
                        enabled: !_opening && entry.problem == null,
                        onSelected: (action) => _manage(store, entry, action),
                      ),
                    ],
                  ),
                  enabled: !_opening && entry.problem == null,
                  onTap: !_opening && entry.problem == null
                      ? () => (widget.companionTask == MallCompanionTask.check)
                            ? _previewTopology(store, entry)
                            : _open(store, entry)
                      : null,
                  onLongPress: !_opening && entry.problem == null
                      ? () => _previewTopology(store, entry)
                      : null,
                ),
              if (widget.companionTask == null &&
                  !widget.planning &&
                  widget.management &&
                  widget.managementFocus == MallManagementFocus.all)
                OutlinedButton(
                  onPressed: _opening
                      ? null
                      : () async {
                          final saved = await _record(
                            context,
                            widget.settings,
                            store,
                            widget.previewBuilder,
                            existingNames: entries.map((entry) => entry.name),
                          );
                          if (mounted && saved != null) _refreshLibrary();
                        },
                  child: Text(t('新增商場並錄路', 'Add mall and record')),
                ),
              if (widget.companionTask == null &&
                  _journalOpener != null &&
                  widget.managementFocus == MallManagementFocus.all)
                Text(
                  t(
                    '新增商場並錄路：手動錄製模式',
                    'Add mall and record: manual recording mode',
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class _MallManagementDetails extends StatefulWidget {
  const _MallManagementDetails({
    required this.settings,
    required this.store,
    required this.initial,
    required this.focus,
    this.previewBuilder,
    this.openJournal,
  });
  final AppSettings settings;
  final MallStore store;
  final MallSavedMap initial;
  final MallManagementFocus focus;
  final WidgetBuilder? previewBuilder;
  final Future<MallDraftJournal> Function()? openJournal;

  @override
  State<_MallManagementDetails> createState() => _MallManagementDetailsState();
}

class _MallManagementDetailsState extends State<_MallManagementDetails> {
  late MallSavedMap saved = widget.initial;
  bool _opening = false, _historyLocked = false;
  bool get _drafts => widget.focus == MallManagementFocus.drafts;
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  Future<void> _extend({bool guided = false}) async {
    if (_opening || _historyLocked) return;
    setState(() => _opening = true);
    try {
      // Backups and version checks continue through the original recorder.
      final refreshed = await widget.store.readCurrent(saved.map.id);
      final journal = guided ? await widget.openJournal!() : null;
      if (!mounted) return;
      final result = await _record(
        context,
        widget.settings,
        widget.store,
        widget.previewBuilder,
        existing: refreshed,
        journal: journal,
      );
      if (mounted) setState(() => saved = result ?? refreshed);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              '未能核對商場路網，未有開始補錄。',
              'The mall map could not be verified. Recording did not start.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final map = saved.map;
    return Scaffold(
      appBar: AppBar(title: Text(map.name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            MallRepairReviewPanel(
              key: ValueKey(
                'mall-repair-details-${saved.version}-${saved.revision}',
              ),
              map: map,
              settings: widget.settings,
              onRepairTarget: _opening || _historyLocked
                  ? null
                  : (item) async {
                      setState(() => _opening = true);
                      try {
                        final updated = await _recordTargeted(
                          context,
                          widget.settings,
                          widget.store,
                          widget.previewBuilder,
                          saved: saved,
                          item: item,
                          openJournal: widget.openJournal,
                        );
                        if (mounted && updated != null) {
                          setState(() => saved = updated);
                        }
                      } finally {
                        if (mounted) setState(() => _opening = false);
                      }
                    },
            ),
            if (!_opening)
              MallHistoryPanel(
                key: ValueKey(
                  'mall-repair-history-${saved.version}-${saved.revision}',
                ),
                current: saved,
                onMutationLock: (v) {
                  if (mounted && v != _historyLocked) {
                    setState(() => _historyLocked = v);
                  }
                },
                settings: widget.settings,
                store: widget.store,
                onChanged: (updated) {
                  if (mounted) setState(() => saved = updated);
                },
              ),
            if (_drafts) ...[
              Semantics(
                header: true,
                child: Text(t('未完成嘅室內路段', 'Incomplete indoor passages')),
              ),
              if (map.unfinished.isEmpty)
                Text(t('呢個商場未有未完成路段。', 'No unfinished passages in this mall.')),
              for (final item in map.unfinished.entries)
                ListTile(
                  title: Text(map.anchorNode(item.key)!.name),
                  subtitle: Text(mallDirection(widget.settings, item.value)),
                ),
              if (map.unfinished.isNotEmpty)
                FilledButton(
                  onPressed: _opening || _historyLocked ? null : _extend,
                  child: Text(
                    t('核對位置並補錄草稿', 'Verify position and extend the draft'),
                  ),
                ),
            ] else ...[
              Semantics(
                header: true,
                child: Text(t('已錄樓層', 'Recorded floors')),
              ),
              for (final floor in map.floors.values)
                ListTile(
                  leading: const Icon(Icons.layers_outlined),
                  title: Text(floor.label),
                ),
              Semantics(
                header: true,
                child: Text(t('升降機接駁', 'Lift connections')),
              ),
              if (map.lifts.isEmpty)
                Text(t('未記錄升降機接駁。', 'No lift connections recorded.')),
              for (final lift in map.lifts.values)
                ListTile(
                  title: Text(lift.group),
                  subtitle: Text(
                    lift.exitId == null
                        ? t(
                            '已錄候梯點，未配對出口。',
                            'Waiting point recorded; no paired exit.',
                          )
                        : map
                              .floors[map.anchorNode(lift.exitId!)!.floorId]!
                              .label,
                  ),
                ),
              if (widget.openJournal != null)
                FilledButton(
                  onPressed: _opening || _historyLocked
                      ? null
                      : () => _extend(guided: true),
                  child: Text(t('智能補錄樓層', 'Guided floor extension')),
                ),
              FilledButton(
                onPressed: _opening || _historyLocked ? null : _extend,
                child: Text(t('補錄樓層或配對升降機', 'Extend a floor or pair a lift')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Starts only the existing recording workflow, with a suggested floor label.
/// The companion must still verify actual position, facing and evidence. A
/// report or prior route cannot reopen a closed passage or publish a new edge.
String _repairHint(MallMap map, String? id, Set<String> shops) {
  final edge = map.segments[id];
  return [
    if (edge != null) ...[
      map.floors[map.nodes[edge.fromId]!.floorId]!.label,
      '${map.nodes[edge.fromId]!.name} → ${map.nodes[edge.toId]!.name}',
    ],
    for (final shop in shops.map((s) => map.shops[s]).nonNulls)
      '${map.floors[shop.floorId]!.label} · ${shop.name}',
  ].join(' · ');
}

Future<MallSavedMap?> _recordTargeted(
  BuildContext context,
  AppSettings settings,
  MallStore store,
  WidgetBuilder? previewBuilder, {
  required MallSavedMap saved,
  required RouteRepairItem item,
  Future<MallDraftJournal> Function()? openJournal,
}) async {
  String t(String zh, String en) => mallText(settings, zh, en);
  try {
    final actual = await store.readCurrent(saved.map.id);
    if (actual.version != saved.version ||
        actual.revision != saved.revision ||
        actual.map.name != saved.map.name ||
        jsonEncode(actual.map.toMap()) != jsonEncode(saved.map.toMap()) ||
        !await store.isCurrent(actual)) {
      throw StateError('The selected map changed');
    }
    if (!context.mounted) return null;
    final map = actual.map;
    final report = RouteRepairAnalysis.mall(
      map,
      reportedSegmentIds: item.kind == RepairIssueKind.reportedSegment
          ? {item.targetId}
          : const {},
      reportedShopIds: item.kind == RepairIssueKind.reportedShop
          ? {item.targetId}
          : const {},
    );
    final selected = report.items
        .where((entry) => entry.id == item.id)
        .firstOrNull;
    if (selected == null) throw StateError('Selected repair is unavailable');
    final floor = mallRepairFloor(map, selected);
    final title = [
      mallRepairTitle(settings, map, selected),
      if (map.segments.containsKey(selected.targetId))
        _repairHint(map, selected.targetId, {
          for (final j in selected.journeys) j.shopId,
        }),
    ].join(' · ');
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('補錄指定項目', 'Record a selected repair')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            if (floor != null)
              Text(
                t(
                  '建議樓層：${map.floors[floor]?.label ?? ""}（只供填表）',
                  'Suggested floor: ${map.floors[floor]?.label ?? ""} (form only)',
                ),
              ),
            Text(
              t(
                '請同行者先到現場核對位置、面向及出入口，再錄有問題嘅路段。',
                'The companion must independently verify the location, facing and entrances, then record the affected passage.',
              ),
            ),
            Text(
              t(
                '已錄資料會保留。如果原路段包含一組沿途地標，要完整重錄該組或另錄獨立路段；唔可以猜測中間定位。',
                'Existing data stays. If a passage contains an ordered set of landmarks, re-record the entire set or record an independent passage; never guess its intermediate location.',
              ),
            ),
            if (selected.kind == RepairIssueKind.blockedSegment ||
                selected.kind == RepairIssueKind.reportedSegment)
              Text(
                t(
                  '新錄路段唔會自動重開封閉路段。請用現有路段管理功能實地核實狀態。',
                  'A new recording never automatically reopens a closed passage. Use existing passage management to verify its status on site.',
                ),
              ),
            if (selected.kind == RepairIssueKind.reportedShop)
              Text(
                t(
                  '若店舖改咗位置，須錄實際新入口及命名；舊門口唔代表新入口。',
                  'For a moved shop, record and name its actual new entrance; the old doorway does not prove the new one.',
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('返回核對', 'Return to review')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('繼續補錄', 'Continue to recording')),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted) return null;
    // Guard the time spent reading and confirming.
    if (!await store.isCurrent(actual)) {
      throw StateError('Map changed while confirming');
    }
    final journal = openJournal == null ? null : await openJournal();
    if (!context.mounted) return null;
    return await _record(
      context,
      settings,
      store,
      previewBuilder,
      existing: actual,
      journal: journal,
      suggestedFloorId: floor,
      repairDescription: title,
      repairSegmentId: map.segments.containsKey(selected.targetId)
          ? selected.targetId
          : null,
      repairShopIds: {
        if (selected.kind == RepairIssueKind.reportedShop) selected.targetId,
        for (final j in selected.journeys) j.shopId,
      },
      repairBaseline: map,
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              '原路網已改動或暫時未能核對。請返列表重新開啟路網；未開始補錄。',
              'Source changed or could not be verified. Reopen the map; recording did not start.',
            ),
          ),
        ),
      );
    }
    return null;
  }
}

Future<MallSavedMap?> _record(
  BuildContext context,
  AppSettings settings,
  MallStore store,
  WidgetBuilder? previewBuilder, {
  MallSavedMap? existing,
  Iterable<String> existingNames = const [],
  MallDraftJournal? journal,
  String? suggestedFloorId,
  String? repairDescription,
  String? repairSegmentId,
  Set<String> repairShopIds = const {},
  MallMap? repairBaseline,
}) async {
  final draft = await showDialog<MallRecording>(
    context: context,
    builder: (_) => _MallSetupDialog(
      settings: settings,
      existing: existing,
      existingNames: existingNames,
      guided: journal != null,
      suggestedFloorId: suggestedFloorId,
      repairDescription: repairDescription,
    ),
  );
  if (!context.mounted || draft == null) return null;
  if (repairSegmentId != null || repairShopIds.isNotEmpty) {
    draft.describeRepair(repairSegmentId, repairShopIds);
  }
  if (repairBaseline != null &&
      existing != null &&
      !await store.isCurrent(existing)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mallText(
              settings,
              '原路網已改動；請重新開啟檢查，未開始補錄。',
              'The source changed. Reopen review; repair did not start.',
            ),
          ),
        ),
      );
    }
    return null;
  }
  MallGuidedSession? session;
  if (journal != null) {
    final draftId = MallRecording.newId();
    // If initial protected journal creation fails, retain validated form data
    // in the same draft while the user can retry. No camera has started.
    while (context.mounted) {
      try {
        session = await MallGuidedSession.begin(
          draft,
          store,
          journal,
          draftId: draftId,
        );
        break;
      } on RouteStoreFailure catch (error) {
        if (!context.mounted) return null;
        if (error.problem == RouteProblem.conflict) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(
                mallText(settings, '未開始新錄製', 'New recording not started'),
              ),
              content: Text(
                mallText(
                  settings,
                  '原有草稿或路網已改變。請返回錄路草稿核對；如舊草稿已不能續用，可先保留唯讀副本，再從目前路網開始。',
                  'The saved draft or map changed. Review recording drafts. If the original can no longer be resumed, keep it for review and start from the current map.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(mallText(settings, '返回核對', 'Return to review')),
                ),
              ],
            ),
          );
          return null;
        }
        // Keep the entered names in memory; failure may follow a committed
        // journal write. Retry with the SAME identity or inspect saved drafts.
      } catch (_) {
        if (!context.mounted) return null;
      }
      {
        if (!context.mounted) return null;
        final retry = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              mallText(settings, '未能儲存錄路草稿', 'Could not save recording draft'),
            ),
            content: Text(
              mallText(
                settings,
                '商場同樓層名稱仍保留喺今次設定。未開始錄製。可重試同一份草稿，或離開並在草稿列表核對結果。',
                'Mall and floor names remain in this setup. Recording has not started. Retry the same draft, or leave and check the draft list.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(
                  mallText(settings, '離開未儲存設定', 'Leave unsaved setup'),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(mallText(settings, '重試儲存草稿', 'Retry saving draft')),
              ),
            ],
          ),
        );
        if (retry != true) return null;
      }
    }
  }
  if (!context.mounted) return null;
  if (repairBaseline != null &&
      existing != null &&
      !await store.isCurrent(existing)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mallText(
              settings,
              '原路網已改動；請重新開啟檢查，未開始補錄。',
              'The source changed. Reopen review; repair did not start.',
            ),
          ),
        ),
      );
    }
    return null;
  }
  if (!context.mounted) return null;
  return Navigator.of(context).push<MallSavedMap>(
    MaterialPageRoute(
      builder: (_) => MallRecordPage(
        settings: settings,
        recording: draft,
        store: store,
        previewBuilder: previewBuilder,
        guidedSession: session,
        startImmediately: session != null,
        repairBaseline: repairBaseline,
        repairDescription: repairDescription,
      ),
    ),
  );
}

class _MallSetupDialog extends StatefulWidget {
  const _MallSetupDialog({
    required this.settings,
    required this.existingNames,
    this.existing,
    this.guided = false,
    this.suggestedFloorId,
    this.repairDescription,
  });
  final AppSettings settings;
  final String? suggestedFloorId, repairDescription;
  final MallSavedMap? existing;
  final Iterable<String> existingNames;
  final bool guided;

  @override
  State<_MallSetupDialog> createState() => _MallSetupDialogState();
}

class _MallSetupDialogState extends State<_MallSetupDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _floor = TextEditingController();
  late String? _floorId =
      widget.existing?.map.floors.containsKey(widget.suggestedFloorId) == true
      ? widget.suggestedFloorId
      : widget.existing?.map.floors.keys.first;
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  @override
  void dispose() {
    _name.dispose();
    _floor.dispose();
    super.dispose();
  }

  void _continue() {
    if (!_form.currentState!.validate()) return;
    final map = widget.existing?.map;
    final label = _floor.text.trim();
    final known = map?.floors.values
        .where((floor) => floor.label.toLowerCase() == label.toLowerCase())
        .firstOrNull;
    final floor =
        map?.floors[_floorId] ??
        known ??
        MallFloor(MallRecording.newId(), label);
    Navigator.of(context).pop(
      MallRecording(
        id: map?.id ?? MallRecording.newId(),
        name: map?.name ?? _name.text.trim(),
        floor: floor,
        existing: widget.existing,
      ),
    );
  }

  Widget _label(TextEditingController controller, String label) =>
      TextFormField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: controller != _floor
              ? null
              : MallLabelSuggestions(
                  label: t('揀常見樓層名稱', 'Choose a common floor label'),
                  options: [t('地下', 'G/F'), 'L1', 'L2', 'L3'],
                  onPick: (v) => controller.text = v,
                ),
        ),
        maxLength: 120,
        validator: (value) {
          final label = value!.trim();
          if (!MallMap.validLabel(label)) return t('請填寫', 'Required');
          if (controller == _name &&
              widget.existingNames.any(
                (name) => name.toLowerCase() == label.toLowerCase(),
              )) {
            return t(
              '請開返同名商場嘅路網補錄。',
              'Open the existing mall map to add recordings.',
            );
          }
          return null;
        },
      );

  @override
  Widget build(BuildContext context) {
    final map = widget.existing?.map;
    return AlertDialog(
      title: Text(t('商場同樓層', 'Mall and floor')),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.repairDescription != null)
              Text(widget.repairDescription!),
            if (map == null)
              _label(_name, t('商場名稱', 'Mall name'))
            else ...[
              Text(map.name),
              DropdownButtonFormField<String>(
                initialValue: _floorId ?? 'new',
                isExpanded: true,
                decoration: InputDecoration(labelText: t('樓層', 'Floor')),
                items: [
                  for (final floor in map.floors.values)
                    DropdownMenuItem(value: floor.id, child: Text(floor.label)),
                  DropdownMenuItem(
                    value: 'new',
                    child: Text(t('新增樓層', 'Add a floor')),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _floorId = value == 'new' ? null : value),
              ),
            ],
            if (_floorId == null) _label(_floor, t('樓層名稱', 'Floor name')),
            if (widget.guided) ...[
              Text(
                t(
                  '先填商場同樓層。開啟相機後，會引導你核對入口或室內起點，再確認起點名稱。',
                  'Enter the mall and floor first. When the camera opens, check the entrance or indoor start, then confirm its name.',
                ),
              ),
              Semantics(
                header: true,
                child: Text(t('開始錄路前', 'Before recording')),
              ),
              Text(
                t(
                  '由商場入口或室內固定位置開始，記錄通道、轉彎同店門。手機直放胸前。',
                  'Start at a mall entrance or fixed indoor place. Record passages, turns and shop doors. Hold the phone upright at your chest.',
                ),
              ),
              Text(t('1. 保持手機向前。', '1. Keep the phone facing forward.')),
              Text(t('2. 去到分叉先企定。', '2. Stop at a junction.')),
              Text(
                t('3. 記錄位置後先轉身。', '3. Turn only after recording the place.'),
              ),
            ],
            Text(
              t(
                '請對照現場樓層牌。揀名稱唔代表已定位。',
                'Check the floor sign here. Choosing a label does not locate you.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _continue,
          child: Text(
            widget.guided
                ? t('開始錄製', 'Start recording')
                : t('繼續錄路', 'Continue to recording'),
          ),
        ),
      ],
    );
  }
}

class _MallSearchPage extends StatefulWidget {
  const _MallSearchPage({
    required this.planning,
    this.accountScope,
    required this.familiar,
    this.changeOnly = false,
    required this.takeRecognitionPreference,
    this.initialPlan,
    this.preferredShopId,
    required this.management,
    required this.settings,
    required this.store,
    required this.initial,
    this.previewBuilder,
    this.openJournal,
    this.onFinished,
  });
  final AppSettings settings;
  final MallStore store;
  final MallCloudAccountScope? accountScope;
  final MallSavedMap initial;
  final bool planning, management, familiar, changeOnly;
  final String? preferredShopId;
  final bool Function() takeRecognitionPreference;
  final MallPlan? initialPlan;
  final WidgetBuilder? previewBuilder;
  final Future<MallDraftJournal> Function()? openJournal;
  final VoidCallback? onFinished;

  @override
  State<_MallSearchPage> createState() => _MallSearchPageState();
}

class _MallSearchPageState extends State<_MallSearchPage> {
  late MallSavedMap _saved = widget.initial;
  bool _guidedExtending = false,
      _historyLocked = false,
      _passageChanging = false;
  ({
    MallSavedMap saved,
    String segmentId,
    bool closed,
    String affected,
    String alternatives,
  })?
  _changeReceipt;
  bool get _managementBusy => _historyLocked || _passageChanging;
  late String? _shop = widget.initialPlan?.shopId ?? widget.preferredShopId;
  String? _deliberateStart;
  bool _changingStart = false;
  // Daily navigation normally verifies the actual recorded anchor after a
  // deliberate Start. The existing manual selection is an explicit fallback;
  // expanding its dropdown is a separate UI choice.
  bool _manualLocation = false;
  bool get _automaticAllowed => widget.familiar && widget.initialPlan == null;
  final _selectionScroll = ScrollController();
  final _manualStartFocus = FocusNode(
    debugLabel: 'Mall manual starting position',
  );
  final _manualStartPanel = GlobalKey();
  final _automaticStartPanel = GlobalKey();
  late String? _start = _initialStart();

  @override
  void dispose() {
    _selectionScroll.dispose();
    _manualStartFocus.dispose();
    super.dispose();
  }

  // An explicit switch replaces a fairly long auto/manual panel. On a small
  // screen the old scroll offset could otherwise leave the newly selected
  // control above the viewport. Reveal just the newly requested panel.
  void _revealLocationPanel(GlobalKey panel) {
    if (_selectionScroll.hasClients) {
      _selectionScroll.jumpTo(_selectionScroll.position.minScrollExtent);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = panel.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: .2,
          duration: Duration.zero,
        );
        if (identical(panel, _manualStartPanel) &&
            _manualStartFocus.context != null) {
          _manualStartFocus.requestFocus();
        }
      }
    });
  }

  String? _initialStart() {
    final plan = widget.initialPlan;
    if (plan != null) {
      _deliberateStart = plan.startId;
      return plan.startId;
    }
    final shop = _map.shops[_shop];
    return shop == null ? null : _chooseFamiliarStart(shop, _startsFor(shop));
  }

  // A unique recorded approach needs no second choice, but it is not proof
  // that the person is physically there. With several valid approaches, only
  // retain an explicit user choice that still belongs to the verified route.
  List<String> _walkingStarts(MallShop shop, List<String> available) =>
      available
          .where((id) => _map.route(id, shop.id)?.isNotEmpty == true)
          .toList();

  String? _chooseFamiliarStart(MallShop shop, List<String> available) {
    if (available.contains(_deliberateStart)) return _deliberateStart;
    final walking = _walkingStarts(shop, available);
    return walking.length == 1 ? walking.single : null;
  }

  String _query = '';
  String? _familiarNotice;
  bool _checkingMap = false, _mapUnavailable = false;
  MallMap get _map => _saved.map;
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  void _update(MallSavedMap? saved) {
    if (!mounted || saved == null) return;
    setState(() {
      _saved = saved;
      final shop = _map.shops[_shop];
      if (!_map.startingApproaches.contains(_deliberateStart)) {
        _deliberateStart = null;
      }
      _start = shop == null
          ? null
          : _chooseFamiliarStart(shop, _startsFor(shop));
    });
  }

  String _startLabel(String approachId) =>
      mallStartLabel(widget.settings, _map, approachId);

  String _shopLabel(MallShop shop) => [
    shop.name,
    _map.floors[shop.floorId]!.label,
    if (shop.detail.isNotEmpty) shop.detail,
  ].join(' · ');

  List<String> _startsFor(MallShop shop) => [
    for (final id in _map.startingApproaches)
      if (_map.route(id, shop.id) != null) id,
  ];

  void _selectShop(MallShop shop) {
    if (_mapUnavailable) return;
    final available = _startsFor(shop);
    if (available.isEmpty) return;
    setState(() {
      _shop = shop.id;
      _changingStart = false;
      _start = _chooseFamiliarStart(shop, available);
    });
  }

  // A shortcut must still point to the same verified active map. On a
  // changed revision ask the user to reselect rather than silently using a
  // different start/route (or starting the camera).
  Future<bool> _confirmCurrentMap() async {
    if (_checkingMap || _mapUnavailable || _managementBusy) return false;
    setState(() => _checkingMap = true);
    try {
      if (_saved.shareOrigin?.isCloud == true) {
        widget.accountScope?.require();
        await widget.store.recheckSharedTrip(
          _saved,
          stillCurrent: () => mounted && widget.accountScope?.valid != false,
        );
        widget.accountScope?.require();
        return mounted;
      }
      if (await widget.store.isCurrent(_saved)) return mounted;
      final latest = await widget.store.readCurrent(_saved.map.id);
      if (!mounted) return false;
      _update(latest);
      setState(() {
        _shop = null;
        _start = null;
        _deliberateStart = null;
        _changingStart = false;
        _manualLocation = false;
        _familiarNotice = t(
          '商場路網已更改，請重新選店舖及起點。',
          'Mall map changed. Choose your shop and start again.',
        );
      });
      return false;
    } catch (_) {
      if (mounted) {
        setState(() {
          _shop = null;
          _start = null;
          _deliberateStart = null;
          _changingStart = false;
          _manualLocation = false;
          _mapUnavailable = true;
          _familiarNotice = t(
            '未能核對現有商場路網。請返回商場列表再試。',
            'Cannot verify this mall map. Return to the mall list and retry.',
          );
        });
      }
      return false;
    } finally {
      if (mounted) setState(() => _checkingMap = false);
    }
  }

  Future<void> _selectFamiliarShop(MallShop shop) async {
    if (!await _confirmCurrentMap() || !mounted) return;
    final current = _map.shops[shop.id];
    if (current == null || _startsFor(current).isEmpty) {
      setState(
        () => _familiarNotice = t('未有已核實開放路線。', 'No verified open route.'),
      );
      return;
    }
    _selectShop(current);
  }

  List<MallShop> _familiarShops() {
    if (_mapUnavailable) return [];
    final keys = <String>{
      ...widget.settings.indoorFavorites,
      ...widget.settings.indoorRecent,
    };
    final available = {
      for (final shop in _map.shops.values)
        if (_startsFor(shop).isNotEmpty) _shopKey(_map.id, shop.id): shop,
    };
    return [for (final key in keys) ?available[key]];
  }

  bool _isFavourite(MallShop shop) =>
      widget.settings.indoorFavorites.contains(_shopKey(_map.id, shop.id));

  void _moreFamiliarShops(List<MallShop> shops) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .75,
        child: ListView(
          children: [
            for (final shop in shops)
              ListTile(
                leading: Icon(
                  _isFavourite(shop) ? Icons.star_outline : Icons.history,
                ),
                title: Text(_shopLabel(shop)),
                subtitle: Text(
                  _isFavourite(shop) ? t('收藏', 'Favourite') : t('最近', 'Recent'),
                ),
                onTap: () {
                  Navigator.of(sheet).pop();
                  _selectFamiliarShop(shop);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _mapFamiliarShortcuts() {
    final shops = _familiarShops();
    return _IndoorShortcutSection(
      title: t('常去商場地點', 'Frequent mall destinations'),
      moreLabel: t('更多室內目的地', 'More indoor destinations'),
      onMore: () => _moreFamiliarShops(shops),
      items: [
        for (final shop in shops)
          (
            label: _isFavourite(shop)
                ? t('收藏：${_shopLabel(shop)}', 'Favourite: ${_shopLabel(shop)}')
                : t('最近：${_shopLabel(shop)}', 'Recent: ${_shopLabel(shop)}'),
            visibleLabel: _isFavourite(shop)
                ? t('收藏：${_shopLabel(shop)}', 'Favourite: ${_shopLabel(shop)}')
                : t('最近：${_shopLabel(shop)}', 'Recent: ${_shopLabel(shop)}'),
            favorite: _isFavourite(shop),
            select: _checkingMap ? null : () => _selectFamiliarShop(shop),
          ),
      ],
    );
  }

  Widget _result(MallShop shop) {
    final available = _startsFor(shop);
    final walkingCount = _walkingStarts(shop, available).length;
    final hasDoorCheck = walkingCount < available.length;
    // A shop door can be verified without a walk. Do not count that check as
    // another recorded walking start, even outside the familiar route list.
    final coverage = available.isEmpty
        ? t('未有已核實開放路線。', 'No verified open route.')
        : [
            if (walkingCount > 0)
              t(
                '已錄製 $walkingCount 個可用起點',
                walkingCount == 1
                    ? '1 recorded starting point'
                    : '$walkingCount recorded starting points',
              ),
            if (hasDoorCheck)
              t('可核對店門', 'Shop entrance verification available'),
          ].join(' · ');
    return ListTile(
      title: Text(_shopLabel(shop)),
      subtitle: Text(coverage),
      selected: _shop == shop.id,
      onTap: available.isEmpty ? null : () => _selectShop(shop),
    );
  }

  Widget _favoriteButton(MallShop shop) => TextButton(
    onPressed: _managementBusy || _checkingMap || _mapUnavailable
        ? null
        : () async {
            final key = _shopKey(_map.id, shop.id);
            if (widget.settings.indoorFavorites.contains(key)) {
              await widget.settings.forgetIndoorFavorite(key);
            } else {
              await widget.settings.rememberIndoorDestination(
                key,
                favorite: true,
              );
            }
            if (mounted) setState(() {});
          },
    child: Text(
      widget.settings.indoorFavorites.contains(_shopKey(_map.id, shop.id))
          ? t('取消收藏室內目的地', 'Remove indoor favourite')
          : t('收藏室內目的地', 'Favourite indoor destination'),
    ),
  );

  String _liftDescription(MallLiftLeg leg) => t(
    '乘搭 ${leg.lift.group} 升降機到 ${_map.floors[leg.targetFloorId]!.label}，出𨋢後核對樓層同面向。',
    'Take lift ${leg.lift.group} to ${_map.floors[leg.targetFloorId]!.label}. Floor and facing will be checked at the exit.',
  );

  Future<void> _guide(MallShop shop, {bool automatic = false}) async {
    if (automatic && (!_automaticAllowed || _manualLocation)) return;
    // A nominal reachable start satisfies the existing constructor only. It
    // is neither shown nor treated as the person's position in auto mode.
    final start = automatic ? _startsFor(shop).firstOrNull : _start;
    if (start == null || !_startsFor(shop).contains(start)) return;
    if (_managementBusy) return;
    if (widget.planning) {
      if (!await _confirmCurrentMap() || !mounted || _managementBusy) return;
      final MallPlan plan = (
        mapId: _map.id,
        version: _saved.version,
        revision: _saved.revision,
        startId: start,
        shopId: shop.id,
        summary: t(
          '${_map.name}，起點：${_startLabel(start)}。目的地：${_shopLabel(shop)}。',
          '${_map.name}. Start: ${_startLabel(start)}. Destination: ${_shopLabel(shop)}.',
        ),
      );
      Navigator.of(context).pop(plan);
      return;
    }
    if (!await _confirmCurrentMap() || !mounted || _managementBusy) return;
    if ((!automatic && _start != start) ||
        (automatic && (!_automaticAllowed || _manualLocation)) ||
        _shop != shop.id ||
        !_startsFor(shop).contains(start)) {
      return;
    }
    widget.settings.rememberIndoorDestination(_shopKey(_map.id, shop.id));
    final recognize = widget.takeRecognitionPreference();
    String? invalidatedShop;
    final saved = await Navigator.of(context).push<MallSavedMap>(
      MaterialPageRoute(
        builder: (_) => MallGuidancePage(
          parentAccountScope: widget.accountScope,
          recognize: recognize,
          settings: widget.settings,
          store: widget.store,
          saved: _saved,
          startId: start,
          shopId: shop.id,
          automaticStart: automatic,
          onMapInvalidatedExit: (id) => invalidatedShop = id,
          previewBuilder: widget.previewBuilder,
          onFinished: widget.onFinished,
        ),
      ),
    );
    if (invalidatedShop == null) {
      _update(saved);
      return;
    }
    if (!mounted) return;
    final chosen = invalidatedShop!;
    setState(() {
      _checkingMap = true;
      _shop = _start = _deliberateStart = null;
      _changingStart = _manualLocation = false;
    });
    try {
      final newest = await widget.store.readCurrent(_saved.map.id);
      if (!mounted) return;
      final shop = newest.map.shops[chosen];
      final reachable =
          shop != null &&
          newest.map.startingApproaches.any(
            (start) => newest.map.route(start, chosen) != null,
          );
      setState(() {
        _saved = newest;
        _mapUnavailable = false;
        _shop = reachable ? chosen : null;
        _familiarNotice = reachable
            ? t(
                '已保留目的地：${shop.name}。請重新核對你嘅位置。',
                'Destination kept: ${shop.name}. Check your current position again.',
              )
            : t(
                '原先店舖已無可核實路線。請重新選擇目的地。',
                'No verified route to your previous shop. Choose another destination.',
              );
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _mapUnavailable = true;
          _familiarNotice = t(
            '未能核對現有商場路網。請返回商場列表再試。',
            'Cannot verify this mall map. Return to the mall list and retry.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _checkingMap = false);
    }
  }

  Future<void> _openChangeItem(RouteRepairItem item) async {
    if (_managementBusy ||
        _guidedExtending ||
        _checkingMap ||
        _mapUnavailable) {
      return;
    }
    setState(() => _guidedExtending = true);
    try {
      final changed = await _recordTargeted(
        context,
        widget.settings,
        widget.store,
        widget.previewBuilder,
        saved: _saved,
        item: item,
        openJournal: widget.openJournal,
      );
      if (mounted) _update(changed);
    } finally {
      if (mounted) setState(() => _guidedExtending = false);
    }
  }

  Future<void> _addShopForChange() async {
    if (_managementBusy ||
        _guidedExtending ||
        _checkingMap ||
        _mapUnavailable) {
      return;
    }
    final expected = _saved;
    setState(() => _guidedExtending = true);
    try {
      if (!await widget.store.isCurrent(expected)) {
        throw StateError('Changed map');
      }
      final journal = await widget.openJournal?.call();
      if (!mounted || !identical(expected, _saved)) return;
      final saved = await _record(
        context,
        widget.settings,
        widget.store,
        widget.previewBuilder,
        existing: expected,
        journal: journal,
      );
      if (mounted) _update(saved);
    } catch (_) {
      if (mounted) {
        setState(
          () => _familiarNotice = t(
            '未能核對店舖記錄。先返列表重新開啟商場，再決定下一步。',
            'Could not verify the shop record. Reopen this mall from the list before trying again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _guidedExtending = false);
    }
  }

  Widget _shopOrLiftChange({required bool lift}) {
    final busy =
        _managementBusy || _guidedExtending || _checkingMap || _mapUnavailable;
    if (lift) {
      return ExpansionTile(
        key: const ValueKey('mall-change-lift'),
        title: Text(t('升降機暫停使用', 'Lift out of service')),
        children: [
          Text(
            t(
              '逐一核對通往候梯位置嘅實錄方向。停用一個方向唔等於停用整組升降機。',
              'Check each recorded approach to its waiting point. Closing one approach does not disable the whole lift.',
            ),
          ),
          if (_map.lifts.isEmpty) Text(t('未錄有升降機。', 'No lift recorded.')),
          for (final lift in _map.lifts.values)
            if (_map.segments[lift.waitId] case final edge?)
              ListTile(
                title: Text(
                  '${lift.group} · ${_map.floors[_map.anchorNode(lift.waitId)!.floorId]!.label}',
                ),
                subtitle: Text(
                  '${_map.nodes[edge.fromId]!.name} → ${_map.nodes[edge.toId]!.name}',
                ),
                onTap: busy ? null : () => _managePassage(edge),
              ),
        ],
      );
    }
    return ExpansionTile(
      key: const ValueKey('mall-change-shop'),
      title: Text(t('店舖搬遷或結業', 'Shop moved or closed')),
      children: [
        Text(
          t(
            '搬遷要實錄新門口。結業可申報或逐一核對受影響路段；唔會因為同名而轉去其他店。',
            'Record the new entrance after a move. For a closure, report it or verify each affected passage. A matching name never substitutes another shop.',
          ),
        ),
        if (_map.shops.isEmpty) Text(t('未錄有店舖。', 'No shop recorded.')),
        for (final s in _map.shops.values)
          ExpansionTile(
            title: Text(_shopLabel(s)),
            children: [
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () {
                        final item =
                            RouteRepairAnalysis.mall(
                                  _map,
                                  reportedShopIds: {s.id},
                                ).items
                                .where(
                                  (it) =>
                                      it.kind == RepairIssueKind.reportedShop &&
                                      it.targetId == s.id,
                                )
                                .firstOrNull;
                        if (item != null) _openChangeItem(item);
                      },
                child: Text(t('核對及補錄呢間店', 'Review and record this shop')),
              ),
              for (final id in s.entrances.keys)
                if (_map.segments[id] case final edge?)
                  ListTile(
                    title: Text(
                      '${_map.nodes[edge.fromId]!.name} → ${_map.nodes[edge.toId]!.name}',
                    ),
                    subtitle: Text(
                      t(
                        '只處理呢一段路；請核對佢係咪仍然可通行。',
                        'This affects the entire recorded passage, not just the shop. Check whether the passage itself is walkable.',
                      ),
                    ),
                    onTap: busy ? null : () => _managePassage(edge),
                  ),
            ],
          ),
      ],
    );
  }

  Widget _passageActions() => ExpansionTile(
    title: Text(t('管理定向路段', 'Manage directed passages')),
    children: [
      if (_changeReceipt case final receipt?
          when identical(receipt.saved, _saved))
        Card(
          key: const ValueKey('mall-change-receipt'),
          child: Column(
            children: [
              Text(
                receipt.closed
                    ? t(
                        '已停止使用：${_map.nodes[_map.segments[receipt.segmentId]!.fromId]!.name} → ${_map.anchorNode(receipt.segmentId)!.name}',
                        'Closed: ${_map.nodes[_map.segments[receipt.segmentId]!.fromId]!.name} → ${_map.anchorNode(receipt.segmentId)!.name}',
                      )
                    : t(
                        '只記錄今次核對，未有停用路段。',
                        'Noted for this review only. The passage has not been closed.',
                      ),
              ),
              if (receipt.closed) ...[
                Text(
                  t(
                    '受影響店舖：${receipt.affected.isEmpty ? "未找到已錄行程" : receipt.affected}',
                    'Affected destinations: ${receipt.affected.isEmpty ? "no recorded journey found" : receipt.affected}',
                  ),
                ),
                Text(
                  t(
                    '另有已錄替代路線：${receipt.alternatives.isEmpty ? "未找到" : receipt.alternatives}',
                    'Destinations with recorded alternatives: ${receipt.alternatives.isEmpty ? "none found" : receipt.alternatives}',
                  ),
                ),
              ],
              if (receipt.closed)
                OutlinedButton(
                  key: const ValueKey('mall-closure-record-alternative'),
                  onPressed: _managementBusy || _guidedExtending
                      ? null
                      : () async {
                          final target =
                              RouteRepairAnalysis.mall(receipt.saved.map).items
                                  .where(
                                    (i) =>
                                        i.kind ==
                                            RepairIssueKind.blockedSegment &&
                                        i.targetId == receipt.segmentId,
                                  )
                                  .firstOrNull;
                          if (target == null) return;
                          setState(() => _guidedExtending = true);
                          try {
                            final changed = await _recordTargeted(
                              context,
                              widget.settings,
                              widget.store,
                              widget.previewBuilder,
                              saved: receipt.saved,
                              item: target,
                              openJournal: widget.openJournal,
                            );
                            if (mounted) _update(changed);
                          } finally {
                            if (mounted) {
                              setState(() => _guidedExtending = false);
                            }
                          }
                        },
                  child: Text(t('現在補錄替代路線', 'Record an alternative now')),
                ),
              TextButton(
                onPressed: () => setState(() => _changeReceipt = null),
                child: Text(t('稍後處理', 'Later')),
              ),
            ],
          ),
        ),
      for (final segment in _map.segments.values)
        ListTile(
          title: Text(
            '${_map.nodes[segment.fromId]!.name} → ${_map.nodes[segment.toId]!.name}',
          ),
          subtitle: Text(
            segment.blocked
                ? t('已封閉，核實後重新開放', 'Closed. Verify before reopening.')
                : t('已開放，核實後標為封閉', 'Open. Verify before closing.'),
          ),
          onTap: _managementBusy ? null : () => _managePassage(segment),
        ),
    ],
  );

  Future<void> _managePassage(MallSegment segment) async {
    if (_managementBusy || _checkingMap || _mapUnavailable) return;
    final expected = _saved;
    final blocked = !segment.blocked;
    final item =
        RouteRepairAnalysis.mall(expected.map, reportedSegmentIds: {segment.id})
            .items
            .where(
              (e) =>
                  e.targetId == segment.id &&
                  (e.kind == RepairIssueKind.reportedSegment ||
                      e.kind == RepairIssueKind.blockedSegment),
            )
            .firstOrNull;
    String affected(Iterable<RepairJourney> journeys) => journeys
        .map((j) => expected.map.shops[j.shopId]?.name)
        .nonNulls
        .toSet()
        .join('、');
    final impacts = item == null ? '' : affected(item.journeys);
    final alternatives = item == null ? '' : affected(item.alternativeJourneys);
    final confirmed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          blocked
              ? t(
                  '將呢個方向標為長期封閉？',
                  'Mark this direction closed for future trips?',
                )
              : t('重新開放呢個方向？', 'Reopen this direction?'),
        ),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (blocked) ...[
              Text(
                '${expected.map.nodes[segment.fromId]!.name} → ${expected.map.nodes[segment.toId]!.name}',
              ),
              Text(
                t(
                  '受影響店舖：${impacts.isEmpty ? "未找到已錄行程" : impacts}',
                  'Affected destinations: ${impacts.isEmpty ? "no recorded journey found" : impacts}',
                ),
              ),
              Text(
                t(
                  '另有可用已錄行程：${alternatives.isEmpty ? "未找到" : alternatives}',
                  'Destinations with recorded alternatives: ${alternatives.isEmpty ? "none found" : alternatives}',
                ),
              ),
            ],
            Text(
              blocked
                  ? t(
                      '請先到現場確認呢個方向唔可以通行。設定只影響呢個方向，並會保留到之後嘅行程。',
                      'Verify the closure on site. Only this direction will be excluded from future trips.',
                    )
                  : t(
                      '請先到現場核實由 ${_map.nodes[segment.fromId]!.name} 至 ${_map.nodes[segment.toId]!.name} 可以通行。',
                      'Verify on site that the passage from ${_map.nodes[segment.fromId]!.name} to ${_map.nodes[segment.toId]!.name} is open.',
                    ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('取消', 'Cancel')),
          ),
          if (blocked)
            TextButton(
              onPressed: () => Navigator.pop(context, 'report'),
              child: Text(t('只記錄問題（今次核對）', 'Note issue for this review only')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'apply'),
            child: Text(
              blocked
                  ? t('已核實封閉', 'Verified closed')
                  : t('已核實開放', 'Verified open'),
            ),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed == null ||
        _managementBusy ||
        _checkingMap ||
        _mapUnavailable) {
      return;
    }
    setState(() => _passageChanging = true);
    try {
      if (!await widget.store.isCurrent(expected)) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (!mounted) return;
      if (confirmed == 'report') {
        setState(
          () => _changeReceipt = (
            saved: expected,
            segmentId: segment.id,
            closed: false,
            affected: impacts,
            alternatives: alternatives,
          ),
        );
        return;
      }
      final updated = await widget.store.setPassageStatus(
        expected,
        segment.id,
        blocked: blocked,
      );
      if (!mounted) return;
      if (updated.version != expected.version ||
          updated.map.segments[segment.id]?.blocked != blocked) {
        throw const RouteStoreFailure(RouteProblem.outcomeUnknown);
      }
      _update(updated);
      if (blocked) {
        setState(
          () => _changeReceipt = (
            saved: updated,
            segmentId: segment.id,
            closed: true,
            affected: impacts,
            alternatives: alternatives,
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      try {
        final actual = await widget.store.readCurrent(expected.map.id);
        if (!mounted) return;
        _update(actual);
        setState(() {
          _shop = _deliberateStart = _start = null;
          _familiarNotice = t(
            '已重新讀取路網。請先核對路段狀態，再選擇起點。',
            'Map reloaded. Review the passage status before choosing a start.',
          );
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _mapUnavailable = true;
          _shop = _deliberateStart = _start = null;
          _familiarNotice = t(
            '未能核對封路設定。未開始導航。請返回商場列表再試。',
            'Cannot verify the passage status. Navigation has not started. Return to the mall list and retry.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _passageChanging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.changeOnly && widget.management && !widget.planning) {
      return Scaffold(
        appBar: AppBar(title: Text(t('商場環境有變', 'Changes in the mall'))),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(_map.name, style: Theme.of(context).textTheme.titleLarge),
              Text(
                t(
                  '路段封閉或重新開放：揀實際方向，再核對受影響店舖。',
                  'Passage closed or reopened: choose its recorded direction and check affected destinations.',
                ),
              ),
              _passageActions(),
              if (_familiarNotice case final notice?) Text(notice),
              _shopOrLiftChange(lift: false),
              _shopOrLiftChange(lift: true),
              OutlinedButton(
                onPressed: _managementBusy || _guidedExtending
                    ? null
                    : _addShopForChange,
                child: Text(t('加入新店舖', 'Record a new shop')),
              ),
              Text(
                t(
                  '路線指示有問題，或者有一段未錄完：展開下方核對。只申報唔會自行改路。',
                  'Wrong instruction or unfinished passage: expand the review below. A report alone never changes the route.',
                ),
              ),
              MallRepairReviewPanel(
                key: ValueKey(
                  'mall-change-review-${_saved.version}-${_saved.revision}',
                ),
                map: _map,
                settings: widget.settings,
                onRepairTarget: _managementBusy || _guidedExtending
                    ? null
                    : (item) async {
                        setState(() => _guidedExtending = true);
                        try {
                          final changed = await _recordTargeted(
                            context,
                            widget.settings,
                            widget.store,
                            widget.previewBuilder,
                            saved: _saved,
                            item: item,
                            openJournal: widget.openJournal,
                          );
                          if (mounted) _update(changed);
                        } finally {
                          if (mounted) setState(() => _guidedExtending = false);
                        }
                      },
              ),
              MallHistoryPanel(
                current: _saved,
                settings: widget.settings,
                store: widget.store,
                onChanged: _update,
                onMutationLock: (v) {
                  if (mounted) setState(() => _historyLocked = v);
                },
              ),
            ],
          ),
        ),
      );
    }
    final shop = _map.shops[_shop];
    final start = _start;
    final starts = shop == null ? <String>[] : _startsFor(shop);
    final walking = shop == null ? <String>[] : _walkingStarts(shop, starts);
    final autoReady =
        _automaticAllowed &&
        !_manualLocation &&
        shop != null &&
        starts.isNotEmpty;
    final uniqueWalking =
        !_changingStart && walking.length == 1 && start == walking.single;
    final doorCheck =
        start != null &&
        shop != null &&
        _map.route(start, shop.id)?.isEmpty == true;
    final itinerary = shop == null || start == null || autoReady
        ? null
        : _map.itinerary(start, shop.id);
    final route = itinerary?.walkingSegments;
    final results = _map.search(_query);
    return Scaffold(
      appBar: AppBar(title: Text(_map.name)),
      bottomNavigationBar:
          shop != null && (autoReady || (route != null && start != null))
          ? GuideStartAction(
              key: const ValueKey('indoor-preview-start'),
              onPressed: _managementBusy || _checkingMap || _mapUnavailable
                  ? null
                  : () => _guide(shop, automatic: autoReady),
              label: Text(
                widget.planning
                    ? t('選用這段室內路線', 'Use this indoor route')
                    : doorCheck && !autoReady
                    ? t('核對店門位置', 'Verify shop entrance')
                    : t('開始導航', 'Start guidance'),
              ),
            )
          : null,
      body: SafeArea(
        child: ListView(
          controller: _selectionScroll,
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.initialPlan != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  t(
                    '戶外導航已結束。請核對商場、樓層及起點。按開始導航後會重新確認位置同面向。',
                    'Outdoor guidance ended. Check the mall, floor and start. Start guidance to verify your position and facing again.',
                  ),
                ),
              ),
            if (_familiarNotice != null)
              Semantics(liveRegion: true, child: Text(_familiarNotice!)),
            if (widget.familiar && shop == null) _mapFamiliarShortcuts(),
            if (widget.familiar &&
                _map.shops.values.any((s) => mallHasReturnFrom(_map, s.id)))
              OutlinedButton(
                onPressed: _managementBusy || _checkingMap || _mapUnavailable
                    ? null
                    : () async {
                        if (!await _confirmCurrentMap() || !context.mounted) {
                          return;
                        }
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => _sharedBrowse(
                              widget.accountScope,
                              widget.settings,
                              () => MallReturnPage(
                                settings: widget.settings,
                                store: widget.store,
                                saved: _saved,
                                initialShopId: shop?.id,
                                previewBuilder: widget.previewBuilder,
                                onFinished: widget.onFinished,
                              ),
                            ),
                          ),
                        );
                      },
                child: Text(
                  t('離開商場，去下一個地方', 'Leave the mall for another destination'),
                ),
              ),
            TextField(
              decoration: InputDecoration(
                labelText: t(
                  '搜尋店名、別名或舖號',
                  'Search names, aliases or unit numbers',
                ),
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (value) => setState(() {
                _query = value;
                _shop = null;
              }),
            ),
            if (autoReady) ...[
              Semantics(
                key: _automaticStartPanel,
                header: true,
                child: Text(
                  t(
                    '目的地：${_shopLabel(shop)}',
                    'Destination: ${_shopLabel(shop)}',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Semantics(
                liveRegion: true,
                child: Text(
                  t(
                    '開始後先自動核對你嘅已錄位置同面向；未核實前唔會提供方向。',
                    'Guidance first checks your recorded location and facing. No directions before verification.',
                  ),
                ),
              ),
              TextButton(
                onPressed: _managementBusy || _checkingMap || _mapUnavailable
                    ? null
                    : () {
                        setState(() {
                          _manualLocation = true;
                          _changingStart = false;
                          _start = _chooseFamiliarStart(shop, starts);
                        });
                        _revealLocationPanel(_manualStartPanel);
                      },
                child: Text(t('選擇我身處嘅位置', 'Choose my known location')),
              ),
              _favoriteButton(shop),
            ] else if (_automaticAllowed && shop != null && starts.isNotEmpty)
              TextButton(
                onPressed: _managementBusy || _checkingMap || _mapUnavailable
                    ? null
                    : () {
                        setState(() {
                          _manualLocation = false;
                          _changingStart = false;
                          _deliberateStart = null;
                          _start = _chooseFamiliarStart(shop, starts);
                        });
                        _revealLocationPanel(_automaticStartPanel);
                      },
                child: Text(
                  t('改為自動核對位置', 'Switch to automatic location check'),
                ),
              ),
            if (!autoReady && uniqueWalking)
              Semantics(
                key: _manualStartPanel,
                liveRegion: true,
                container: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t('唯一已錄步行起點', 'Only recorded walking start')),
                    Text(
                      _startLabel(walking.single),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      t(
                        '請確認你喺呢個樓層及位置，按開始導航後再核對面向。',
                        'Check that you are on this floor at this location. Starting guidance will verify your position and facing.',
                      ),
                    ),
                    if (starts.length > 1)
                      TextButton(
                        onPressed:
                            _managementBusy || _checkingMap || _mapUnavailable
                            ? null
                            : () {
                                setState(() => _changingStart = true);
                                _revealLocationPanel(_manualStartPanel);
                              },
                        child: Text(
                          t(
                            '更改起點／已在店門',
                            'Change start / already at shop entrance',
                          ),
                        ),
                      ),
                  ],
                ),
              )
            else if (!autoReady && shop != null && starts.isNotEmpty)
              KeyedSubtree(
                key: _manualStartPanel,
                child: DropdownButtonFormField<String>(
                  key: ValueKey((shop.id, _start)),
                  focusNode: _manualStartFocus,
                  initialValue: starts.contains(start) ? start : null,
                  isExpanded: true,
                  hint: Text(
                    t('請選擇實際出發位置', 'Choose your actual starting position'),
                  ),
                  decoration: InputDecoration(
                    labelText: t('你由邊度出發？', 'Where will you start?'),
                  ),
                  selectedItemBuilder: (_) => [
                    for (final start in starts)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _startLabel(start),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  items: [
                    for (final start in starts)
                      DropdownMenuItem(
                        value: start,
                        child: Text(
                          _map.route(start, shop.id)?.isEmpty == true
                              ? t(
                                  '${_startLabel(start)}（已在店門，只核對位置）',
                                  '${_startLabel(start)} (already at entrance, verify location only)',
                                )
                              : _startLabel(start),
                        ),
                      ),
                  ],
                  onChanged: _checkingMap || _mapUnavailable
                      ? null
                      : (value) => setState(() {
                          _start = value;
                          _deliberateStart = value;
                        }),
                ),
              ),
            if (!autoReady &&
                shop != null &&
                starts.isNotEmpty &&
                start == null)
              Text(
                t(
                  walking.isEmpty
                      ? '只可核對已錄店門位置。請選擇實際所在位置及面向。'
                      : '有多個已錄可達起點。請選擇你實際所在位置及面向。',
                  walking.isEmpty
                      ? 'Only recorded shop entrance verification is available. Choose your actual location and facing.'
                      : 'There are several recorded reachable starts. Choose your actual location and facing.',
                ),
              ),
            const SizedBox(height: 12),
            if (!autoReady &&
                route != null &&
                shop != null &&
                start != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  doorCheck
                      ? t(
                          '已選擇店門位置。請重新核對實際位置及面向。',
                          'Shop entrance selected. Verify your actual position and facing.',
                        )
                      : t(
                          '去${shop.name}嘅路線已計好。',
                          'Route to ${shop.name} is ready.',
                        ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              for (final leg in itinerary!.liftLegs)
                Text(_liftDescription(leg)),
              if (!widget.planning && !widget.management) _favoriteButton(shop),
              ExpansionTile(
                key: ValueKey((shop.id, _start)),
                title: Text(t('路線詳情', 'Route details')),
                children: [
                  for (final leg in itinerary.legs)
                    switch (leg) {
                      MallWalkLeg(:final segment) => Text(
                        t(
                          '經 ${_map.nodes[segment.toId]!.name}',
                          'Via ${_map.nodes[segment.toId]!.name}',
                        ),
                      ),
                      MallLiftLeg() => Text(_liftDescription(leg)),
                    },
                ],
              ),
            ],
            if (results.isEmpty)
              Text(t('搵唔到符合嘅已錄店舖。', 'No recorded shops match.')),
            for (final result in results) _result(result),
            if (!widget.planning && widget.management)
              MallRepairReviewPanel(
                key: ValueKey(
                  'mall-repair-search-${_saved.version}-${_saved.revision}',
                ),
                map: _map,
                settings: widget.settings,
                onRepairTarget: _managementBusy || _guidedExtending
                    ? null
                    : (item) async {
                        setState(() => _guidedExtending = true);
                        try {
                          final updated = await _recordTargeted(
                            context,
                            widget.settings,
                            widget.store,
                            widget.previewBuilder,
                            saved: _saved,
                            item: item,
                            openJournal: widget.openJournal,
                          );
                          if (mounted) _update(updated);
                        } finally {
                          if (mounted) setState(() => _guidedExtending = false);
                        }
                      },
              ),
            if (!widget.planning && widget.management && !_guidedExtending)
              MallHistoryPanel(
                key: ValueKey(
                  'mall-repair-history-${_saved.version}-${_saved.revision}',
                ),
                current: _saved,
                onMutationLock: (v) {
                  if (mounted && v != _historyLocked) {
                    setState(() => _historyLocked = v);
                  }
                },
                settings: widget.settings,
                store: widget.store,
                onChanged: (updated) => _update(updated),
              ),
            if (!widget.planning &&
                widget.management &&
                widget.openJournal != null)
              FilledButton(
                onPressed: _managementBusy || _guidedExtending
                    ? null
                    : () async {
                        setState(() => _guidedExtending = true);
                        try {
                          final journal = await widget.openJournal!();
                          if (!context.mounted) return;
                          final saved = await _record(
                            context,
                            widget.settings,
                            widget.store,
                            widget.previewBuilder,
                            existing: _saved,
                            journal: journal,
                          );
                          if (mounted) _update(saved);
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  t(
                                    '未能開始智能補錄，原路網不變。',
                                    'Could not start guided extension; the existing map is unchanged.',
                                  ),
                                ),
                              ),
                            );
                          }
                        } finally {
                          if (mounted) setState(() => _guidedExtending = false);
                        }
                      },
                child: Text(t('智能補錄本商場', 'Guided extension of this mall')),
              ),
            if (!widget.planning && widget.management)
              OutlinedButton(
                onPressed: _managementBusy || _guidedExtending
                    ? null
                    : () async => _update(
                        await _record(
                          context,
                          widget.settings,
                          widget.store,
                          widget.previewBuilder,
                          existing: _saved,
                        ),
                      ),
                child: Text(t('補錄本商場', 'Extend this mall map')),
              ),
            if (!widget.planning && widget.management) _passageActions(),
          ],
        ),
      ),
    );
  }
}
