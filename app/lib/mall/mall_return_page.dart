import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show setEquals;

import '../navigation/destination_store.dart';
import '../navigation/navigation_models.dart';
import '../navigation/navigation_page.dart';
import '../navigation/navigation_services.dart';
import '../outdoor_routes/outdoor_replay.dart';
import '../outdoor_routes/outdoor_replay_page.dart';
import '../outdoor_routes/outdoor_route_store.dart';
import '../outdoor_routes/outdoor_track.dart';
import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import '../ui/guide_start_action.dart';
import 'mall_guidance_page.dart';
import 'mall_camera.dart';
import 'mall_map.dart';
import 'mall_recording.dart';
import 'mall_store.dart';

/// The user selects a final destination once. A mall exit is only a transfer
/// point; neither its coordinate nor the current indoor pose is a final place.
class MallReturnTarget {
  const MallReturnTarget.map(this.label, Place destination)
    : place = destination,
      entry = null,
      snapshot = null;
  const MallReturnTarget.recorded(
    this.label,
    RouteLibraryEntry routeEntry,
    RouteSnapshot routeSnapshot,
  ) : entry = routeEntry,
      snapshot = routeSnapshot,
      place = null;

  final String label;
  final Place? place;
  final RouteLibraryEntry? entry;
  final RouteSnapshot? snapshot;
  bool get recorded => snapshot != null;

  /// Full linked trips must have a checked first and final segment. Partial
  /// reverse walks remain available independently in the familiar-route list.
  bool acceptsGate(MallGate gate) {
    if (place != null) return place!.coordinate.valid;
    final saved = snapshot;
    if (saved == null || !saved.canReplayReverse) return false;
    final replay = OutdoorReplay.forDirection(
      saved,
      OutdoorReplayDirection.reverse,
    );
    return !replay.partial &&
        !replay.inGap &&
        replay.startCoordinate.distanceTo(gate.coordinate) <=
            const NavigationRules().linkedEntranceRadius;
  }

  /// Reopen the very same reviewed version, not a newly repaired or renamed
  /// route or replacement approval selected by another action.
  Future<RouteSnapshot?> refresh(OutdoorRouteStore store) async {
    final selected = entry, evidence = snapshot;
    if (selected == null || evidence == null) return null;
    final matches = (await store.list()).routes.where(
      (e) => e.id == selected.id,
    );
    if (matches.length != 1) return null;
    final current = matches.single;
    if (current.problem != null ||
        current.revision != selected.revision ||
        current.activeVersion != evidence.version) {
      return null;
    }
    final actual = await store.store.read(
      current.id,
      version: evidence.version,
    );
    if (!actual.canReplayReverse ||
        actual.version != evidence.version ||
        actual.manifestSha != evidence.manifestSha ||
        actual.reverseApproval?.confirmedAt !=
            evidence.reverseApproval?.confirmedAt ||
        !setEquals(
          actual.reverseApproval?.verifiedSegments,
          evidence.reverseApproval?.verifiedSegments,
        )) {
      return null;
    }
    return actual;
  }
}

typedef MallReturnPath = ({String startId, MallExit exit, int segments});

List<MallReturnPath> mallReturnPaths(
  MallMap map,
  String shopId,
  MallReturnTarget target,
) {
  final paths = <MallReturnPath>[];
  for (final start in map.returnStarts(shopId)) {
    for (final exit in map.exits.values) {
      final gate = map.gates[exit.gateStartId];
      final route = map.routeToExit(start, exit.id);
      if (gate != null &&
          route != null &&
          route.isNotEmpty &&
          target.acceptsGate(gate)) {
        paths.add((startId: start, exit: exit, segments: route.length));
      }
    }
  }
  paths.sort((a, b) {
    final ga = map.gates[a.exit.gateStartId]!,
        gb = map.gates[b.exit.gateStartId]!;
    final stepFree = (ga.stepFree ? 0 : 1).compareTo(gb.stepFree ? 0 : 1);
    if (stepFree != 0) return stepFree;
    final count = a.segments.compareTo(b.segments);
    if (count != 0) return count;
    final accuracy = ga.accuracy.compareTo(gb.accuracy);
    if (accuracy != 0) return accuracy;
    final gate = a.exit.id.compareTo(b.exit.id);
    return gate != 0 ? gate : a.startId.compareTo(b.startId);
  });
  return paths;
}

bool mallHasReturnFrom(MallMap map, String shopId) => map
    .returnStarts(shopId)
    .any(
      (start) => map.exits.values.any(
        (exit) => map.routeToExit(start, exit.id)?.isNotEmpty == true,
      ),
    );

enum MallReturnAvailability { ready, closed, incomplete, unrecorded }

/// Only the independently recorded outward graph can qualify a return.
MallReturnAvailability mallReturnAvailability(MallMap map, String shopId) {
  if (mallHasReturnFrom(map, shopId)) return MallReturnAvailability.ready;
  final starts = map.returnStarts(shopId).toList();
  if (starts.isEmpty) return MallReturnAvailability.unrecorded;
  for (final start in starts) {
    for (final exit in map.exits.values) {
      if (map.routeToExit(start, exit.id, includeBlocked: true)?.isNotEmpty ==
          true) {
        return MallReturnAvailability.closed;
      }
    }
  }
  return MallReturnAvailability.incomplete;
}

/// A single in-memory linked return selection. The normal exit handoff is
/// automatic after MallGuidancePage's verified new camera evidence and safe
/// stop, then the normal outdoor engine acquires its own fresh GPS/heading.
class MallReturnPage extends StatefulWidget {
  const MallReturnPage({
    super.key,
    required this.settings,
    required this.store,
    required this.saved,
    this.initialShopId,
    this.parentAccountScope,
    this.onFinished,
    this.previewBuilder,
    this.destinationStore,
    this.openOutdoorStore,
    this.mapPageBuilder,
    this.recordedPageBuilder,
    this.exitCameraFactory,
  });

  final AppSettings settings;
  final MallStore store;
  final MallSavedMap saved;
  final String? initialShopId;
  // Borrow the active guidance presentation's cloud account generation. It
  // belongs to that presentation and must not be disposed by the picker.
  final MallCloudAccountScope? parentAccountScope;
  final VoidCallback? onFinished;
  final WidgetBuilder? previewBuilder;
  final DestinationStore? destinationStore;
  final Future<OutdoorRouteStore> Function()? openOutdoorStore;
  // Test seam: control the same real exit camera clock without a second lease.
  final MallCamera Function()? exitCameraFactory;
  // Test/host seams retain explicit selection and finish contracts.
  final Widget Function(
    Place place,
    VoidCallback finished,
    VoidCallback cancelled,
  )?
  mapPageBuilder;
  final Widget Function(
    RouteSnapshot,
    Future<RouteSnapshot?> Function(),
    VoidCallback,
  )?
  recordedPageBuilder;

  @override
  State<MallReturnPage> createState() => _MallReturnPageState();
}

class _MallReturnPageState extends State<MallReturnPage>
    with WidgetsBindingObserver {
  late final List<MallShop> _shops = widget.saved.map.shops.values
      .where((shop) => mallHasReturnFrom(widget.saved.map, shop.id))
      .toList();
  String? _shopId;
  MallReturnTarget? _target;
  MallReturnPath? _path;
  List<MallReturnTarget> _targets = [];
  bool _loading = true, _busy = false;
  bool _targetsComplete = false, _allowAutoTarget = true;
  String? _notice;
  int _loadEpoch = 0;
  OutdoorRouteStore? _outdoor;
  MallCloudAccountScope? _accountScope;
  bool _pickerInvalid = false, _guidanceOpen = false;
  int _presentationEpoch = 0;
  bool get _shared => widget.saved.shareOrigin?.isCloud == true;
  bool get _canBrowse =>
      !_shared ||
      (!_pickerInvalid &&
          _accountScope?.valid == true &&
          widget.parentAccountScope?.valid != false &&
          widget.store.sameCloudReader(widget.saved));
  bool _current(int epoch) =>
      mounted &&
      _canBrowse &&
      _presentationEpoch == epoch &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  void _identityChanged() {
    if (!_canBrowse) _invalidatePicker();
  }

  void _invalidatePicker() {
    if (!mounted || _pickerInvalid) return;
    setState(() {
      _pickerInvalid = true;
      _presentationEpoch++;
      _loadEpoch++;
      _shopId = null;
      _target = null;
      _path = null;
      _targets = [];
      _outdoor = null;
      _loading = false;
      _targetsComplete = false;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_shared || state == AppLifecycleState.resumed) return;
    _presentationEpoch++;
    // A return selection awaiting a response cannot survive a background
    // round trip. Once actually walking, the guidance page owns recovery;
    // retain the account generation but invalidate any in-flight transfer.
    if (!_guidanceOpen) _invalidatePicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.parentAccountScope?.removeListener(_identityChanged);
    _accountScope?.removeListener(_identityChanged);
    _accountScope?.dispose();
    _loadEpoch++;
    _presentationEpoch++;
    super.dispose();
  }

  String t(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  @override
  void initState() {
    super.initState();
    if (_shared) {
      WidgetsBinding.instance.addObserver(this);
      _accountScope = widget.store.cloudAccountScope()
        ..addListener(_identityChanged);
      widget.parentAccountScope?.addListener(_identityChanged);
      if (!_canBrowse) {
        _invalidatePicker();
        return;
      }
    }
    _shopId = _shops.any((s) => s.id == widget.initialShopId)
        ? widget.initialShopId
        : null;
    _loadTargets();
  }

  Future<void> _loadTargets() async {
    final epoch = ++_loadEpoch;
    bool current() => mounted && _canBrowse && epoch == _loadEpoch;
    if (!current()) return;
    final targets = <MallReturnTarget>[];
    bool unavailable = false;
    try {
      final saved = await (widget.destinationStore ?? SecureDestinationStore())
          .load();
      if (!current()) return;
      final seen = <String>{};
      for (final d in [...saved.favorites, ...saved.recent]) {
        final place = d.applePlace;
        if (d.provider != MapProvider.apple ||
            place == null ||
            place.provider != d.provider ||
            place.id != d.id ||
            !place.coordinate.valid ||
            !seen.add(d.id)) {
          continue;
        }
        targets.add(MallReturnTarget.map(d.label, place));
      }
    } catch (_) {
      unavailable = true;
    }
    try {
      if (!current()) return;
      final outdoor =
          await (widget.openOutdoorStore ?? OutdoorRouteStore.open)();
      if (!current()) return;
      _outdoor = outdoor;
      final listed = await outdoor.list();
      if (!current()) return;
      for (final entry in listed.routes) {
        if (entry.problem != null || entry.activeVersion == null) continue;
        try {
          final snapshot = await outdoor.store.read(
            entry.id,
            version: entry.activeVersion,
          );
          if (!current()) return;
          final track = snapshot.document.outdoor;
          if (track != null && track.replayable) {
            final originalStart = track.segments.first.first;
            if (originalStart.accuracy <= 10 &&
                originalStart.coordinate.valid) {
              final label = t(
                '${snapshot.displayName} · 原錄製起點',
                '${snapshot.displayName} · recorded start',
              );
              targets.add(
                MallReturnTarget.map(
                  label,
                  Place(
                    provider: MapProvider.apple,
                    id: 'recorded-start/${entry.id}/${snapshot.version}',
                    name: label,
                    address: t(
                      '按已錄起點座標重新規劃地圖步行',
                      'Recalculate walking route to the recorded start coordinate',
                    ),
                    coordinate: originalStart.coordinate,
                  ),
                ),
              );
            }
          }
          if (!snapshot.canReplayReverse) continue;
          final replay = OutdoorReplay.forDirection(
            snapshot,
            OutdoorReplayDirection.reverse,
          );
          if (replay.partial || replay.inGap) continue;
          targets.add(
            MallReturnTarget.recorded(snapshot.displayName, entry, snapshot),
          );
        } catch (_) {
          // A read failure may conceal another destination: do not assume
          // the remaining list is unique.
          unavailable = true;
        }
      }
    } catch (_) {
      unavailable = true;
    }
    if (!current()) return;
    setState(() {
      _targets = targets;
      _targetsComplete = !unavailable;
      _loading = false;
      _reconcileSelection();
      _notice = unavailable
          ? t(
              '部分本機收藏未能讀取。可重試。',
              'Some local destinations could not be loaded. Retry.',
            )
          : null;
    });
  }

  List<MallReturnTarget> _availableTargets() {
    final possibleShops = _shopId == null
        ? _shops
        : _shops.where((s) => s.id == _shopId);
    return _targets
        .where(
          (target) => possibleShops.any(
            (shop) =>
                mallReturnPaths(widget.saved.map, shop.id, target).isNotEmpty,
          ),
        )
        .toList();
  }

  // Preselection is a review shortcut, not permission to move. Never rank or
  // infer a person's home, and never infer uniqueness from a partial load.
  void _reconcileSelection() {
    if (_shopId == null) {
      _path = null;
      return;
    }
    final eligible = _availableTargets();
    if (_target != null && !eligible.contains(_target)) _target = null;
    if (_target == null &&
        _allowAutoTarget &&
        !_loading &&
        _targetsComplete &&
        eligible.length == 1) {
      _target = eligible.single;
    }
    final target = _target;
    final paths = target == null
        ? <MallReturnPath>[]
        : mallReturnPaths(widget.saved.map, _shopId!, target);
    if (!paths.contains(_path)) _path = null;
    if (paths.length == 1) _path = paths.single;
  }

  void _selectTarget(MallReturnTarget target) {
    setState(() {
      _target = target;
      _path = null;
      _notice = null;
      _reconcileSelection();
    });
  }

  Future<void> _startReturn() async {
    final selected = _target, path = _path, shop = _shopId;
    if (!_canBrowse ||
        _busy ||
        selected == null ||
        path == null ||
        shop == null) {
      return;
    }
    final epoch = _presentationEpoch;
    bool current() =>
        _current(epoch) && ModalRoute.of(context)?.isCurrent == true;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final saved = await widget.store.readCurrent(
        widget.saved.map.id,
        accountScope: _accountScope,
      );
      if (!current()) return;
      if (saved.revision != widget.saved.revision ||
          saved.version != widget.saved.version ||
          !mallReturnPaths(saved.map, shop, selected).any(
            (p) => p.startId == path.startId && p.exit.id == path.exit.id,
          )) {
        throw StateError('Recorded return route changed');
      }
      if (selected.recorded &&
          (_outdoor == null || await selected.refresh(_outdoor!) == null)) {
        throw StateError('Return approval changed');
      }
      if (!current()) return;
      if (_shared) {
        // The approved recorded return might have taken time to load.
        // Recheck the exact shared map once at this explicit transition.
        await widget.store.recheckSharedTrip(saved, stillCurrent: current);
      }
      if (!mounted || !current()) return;
      final outdoorStore = _outdoor;
      var completed = false;
      bool? launchAllowed;
      _guidanceOpen = true;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          // Recheck even at route construction: account or foreground can
          // change between push and the first build. Once built, the actual
          // guidance page owns pause/recovery rather than rebuilding a trip.
          builder: (_) => !(launchAllowed ??= _current(epoch))
              ? _unavailable()
              : MallGuidancePage(
                  parentAccountScope:
                      widget.parentAccountScope ?? _accountScope,
                  settings: widget.settings,
                  store: widget.store,
                  saved: saved,
                  startId: path.startId,
                  exitId: path.exit.id,
                  previewBuilder: widget.previewBuilder,
                  sharedCamera: widget.exitCameraFactory?.call(),
                  onExitVerified: (exitContext, actual, claimTransfer) async {
                    if (completed) return;
                    final transferEpoch = _presentationEpoch;
                    bool transferCurrent() =>
                        _current(transferEpoch) &&
                        exitContext.mounted &&
                        ModalRoute.of(exitContext)?.isCurrent == true;
                    if (!transferCurrent()) {
                      throw StateError('Shared return selection expired');
                    }
                    if (actual.id != path.exit.id ||
                        actual.gateStartId != path.exit.gateStartId ||
                        actual.arrivalSegmentId != path.exit.arrivalSegmentId ||
                        !exitContext.mounted ||
                        ModalRoute.of(exitContext)?.isCurrent != true) {
                      throw StateError('Verified exit changed');
                    }
                    final gate = saved.map.gates[actual.gateStartId]!;
                    if (!await widget.store.isCurrent(saved)) {
                      throw StateError(
                        'Mall exit changed before outdoor launch',
                      );
                    }
                    RouteSnapshot? actualRoute;
                    if (selected.recorded) {
                      actualRoute = await selected.refresh(outdoorStore!);
                      if (actualRoute == null || !selected.acceptsGate(gate)) {
                        throw StateError('Outdoor return changed');
                      }
                      // File reads for the linked recording may take time. The
                      // mall's path-scoped synchronous invalidations withdraw the
                      // exit proof; read the authenticated active mall again last.
                      if (!await widget.store.isCurrent(saved)) {
                        throw StateError(
                          'Mall exit changed during return read',
                        );
                      }
                      // OutdoorReplayPage independently reopens this exact reverse
                      // approval before GPS can start, so no old track directs.
                    }
                    if (!exitContext.mounted ||
                        !transferCurrent() ||
                        !claimTransfer()) {
                      throw StateError(
                        'Exit proof expired before outdoor launch',
                      );
                    }
                    // No await between claiming the original exit proof and push.
                    // The next phase still has to acquire and verify fresh GPS.
                    var finalArrival = false;
                    if (actualRoute != null) {
                      final snapshot = actualRoute;
                      Future<RouteSnapshot?> refresh() =>
                          selected.refresh(outdoorStore!);
                      await Navigator.of(exitContext).push<void>(
                        MaterialPageRoute(
                          builder: (_) =>
                              widget.recordedPageBuilder?.call(
                                snapshot,
                                refresh,
                                () => finalArrival = true,
                              ) ??
                              OutdoorReplayPage(
                                settings: widget.settings,
                                snapshot: snapshot,
                                coveredStore: outdoorStore,
                                direction: OutdoorReplayDirection.reverse,
                                startImmediately: true,
                                refreshReverseApproval: refresh,
                                onFinished: () => finalArrival = true,
                              ),
                        ),
                      );
                    } else {
                      final place = selected.place!;
                      await Navigator.of(exitContext).push<void>(
                        MaterialPageRoute(
                          builder: (outdoorContext) {
                            void finish() {
                              finalArrival = true;
                              Navigator.of(outdoorContext).pop();
                            }

                            void cancel() {
                              Navigator.of(outdoorContext).pop();
                            }

                            return widget.mapPageBuilder?.call(
                                  place,
                                  finish,
                                  cancel,
                                ) ??
                                Scaffold(
                                  body: NavigationPage(
                                    settings: widget.settings,
                                    initialDestination: place,
                                    returnNavigation: true,
                                    onFinished: finish,
                                    onReturnCancelled: cancel,
                                    onBack: cancel,
                                  ),
                                );
                          },
                        ),
                      );
                    }
                    if (finalArrival && !completed && mounted) {
                      completed = true;
                      // Only the confirmed final outdoor arrival completes the whole trip.
                      widget.onFinished?.call();
                    }
                  },
                ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice = t(
            '返程路線或核對資料已改變，請重新開啟商場。',
            'Return route or verification changed. Reopen the mall.',
          ),
        );
      }
    } finally {
      _guidanceOpen = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _unavailable() => Scaffold(
    appBar: AppBar(title: Text(t('商場返程', 'Mall return'))),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          liveRegion: true,
          child: Text(
            t(
              '共享帳號或返程核對已改變。請返回商場列表再核對。',
              'The sharing account or return verification changed. Reopen the mall to check again.',
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!_canBrowse) return _unavailable();
    final map = widget.saved.map;
    final paths = _shopId == null || _target == null
        ? <MallReturnPath>[]
        : mallReturnPaths(map, _shopId!, _target!);
    final availableTargets = _availableTargets();
    return Scaffold(
      appBar: AppBar(
        title: Text(t('離開商場，去下一個地方', 'Leave the mall for another destination')),
      ),
      bottomNavigationBar:
          _shopId != null && _target != null && paths.contains(_path)
          ? GuideStartAction(
              key: const ValueKey('indoor-return-start'),
              onPressed: _busy ? null : _startReturn,
              label: Text(t('開始離開商場', 'Start leaving the mall')),
            )
          : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_notice != null)
              Semantics(liveRegion: true, child: Text(_notice!)),
            if (_shops.isEmpty)
              Text(
                t(
                  '未有已記錄離店方向及戶外出口。請同行者補錄所需路段。',
                  'No recorded departure and outdoor exit path. Ask a companion to record the missing sections.',
                ),
              )
            else ...[
              Text(t('你由邊間店離開？', 'Which shop are you leaving?')),
              for (final shop in _shops)
                if (_shopId == null || _shopId == shop.id)
                  ListTile(
                    title: Text(shop.name),
                    selected: _shopId == shop.id,
                    subtitle: Text(map.floors[shop.floorId]!.label),
                    trailing: _shopId == shop.id
                        ? const Icon(Icons.check)
                        : null,
                    onTap: _busy
                        ? null
                        : () => setState(() {
                            _shopId = shop.id;
                            _path = null;
                            _reconcileSelection();
                          }),
                  ),
              if (_shopId != null)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _shopId = null;
                          _path = null;
                          _target = null;
                          _allowAutoTarget = false;
                        }),
                  child: Text(t('更改出發店舖', 'Change departure shop')),
                ),
              if (_loading)
                Text(t('讀取已儲存的目的地…', 'Loading saved destinations…'))
              else if (_target == null) ...[
                Text(
                  t(
                    '你離開商場後想去邊度？',
                    'Where would you like to go after leaving the mall?',
                  ),
                ),
                for (final target in availableTargets)
                  ListTile(
                    title: Text(target.label),
                    subtitle: Text(
                      target.recorded
                          ? t('已核對完整熟路回程', 'Verified full recorded return')
                          : t('地圖重新規劃返程', 'Calculate a map walking route'),
                    ),
                    onTap: _busy ? null : () => _selectTarget(target),
                  ),
                if (availableTargets.isEmpty)
                  Text(
                    t(
                      '未有可由此店舖接續嘅已收藏地圖目的地或已核對完整回程。部分熟路仍可由「熟悉路線」使用。',
                      'No saved map destination or verified full return connects from this shop. Partial recorded walks remain in familiar routes.',
                    ),
                  ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() => _loading = true);
                          _loadTargets();
                        },
                  child: Text(t('重新讀取目的地', 'Reload destinations')),
                ),
              ] else ...[
                Text(
                  t(
                    '最終目的地：${_target!.label}',
                    'Final destination: ${_target!.label}',
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _target = null;
                          _path = null;
                          _allowAutoTarget = false;
                        }),
                  child: Text(t('更改下一個目的地', 'Change next destination')),
                ),
              ],
              if (_shopId != null && _target != null) ...[
                Text(t('核對離店方向及出口', 'Check departure facing and exit')),
                if (paths.isEmpty)
                  Text(
                    t(
                      '沒有已核對室內出口路線可接續此目的地。可更改目的地或請同行者補錄所需路段。',
                      'No verified indoor exit path connects to this destination. Change destination or ask a companion to record missing sections.',
                    ),
                  ),
                for (final p in paths)
                  ListTile(
                    selected: _path == p,
                    title: Text(
                      '${map.anchorNode(p.startId)!.name} · ${map.starts[p.startId]!.facing}',
                    ),
                    subtitle: Text(
                      '${map.exitName(p.exit.id)} · ${map.gates[p.exit.gateStartId]!.stepFree ? t('已核對無梯級', 'Verified step-free') : t('未核對無梯級', 'Step-free not verified')}',
                    ),
                    trailing: _path == p ? const Icon(Icons.check) : null,
                    onTap: _busy ? null : () => setState(() => _path = p),
                  ),
                if (_path != null) ...[
                  Text(
                    t(
                      '已選離店方向及出口：${map.starts[_path!.startId]!.facing}，${map.exitName(_path!.exit.id)}。開始後會重新核對位置及面向。',
                      'Selected departure facing and exit: ${map.starts[_path!.startId]!.facing}, ${map.exitName(_path!.exit.id)}. Starting will verify your position and facing again.',
                    ),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}
