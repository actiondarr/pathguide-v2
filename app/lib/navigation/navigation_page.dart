import '../ui/screen_reader.dart';
import '../l10n/app_language.dart';
import '../l10n/navigation_text.dart';
import '../feedback/feedback_page.dart';
import '../feedback/feedback_trace.dart';

import 'dart:async';
import 'dart:convert';

import '../ui/guide_live_question.dart';
import '../ui/guide_scene_action.dart';
import '../ui/guide_scene_copy.dart';
import '../scene/scene_backend.dart' show SceneBackend;
import '../ui/app_theme.dart';
import '../ui/guide_design.dart';
import '../ui/guide_recognition_settings.dart';
import '../ui/guide_start_action.dart';
import '../ui/guide_recognition_status.dart';
import '../ui/guide_reading.dart';

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../route_memory/route_observation_source.dart' show RouteCaptureStatus;
import '../route_memory/route_audio_note_dialog.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_package.dart' show RoutePoint;
import '../outdoor_routes/outdoor_route_store.dart';
import '../outdoor_routes/outdoor_recorder.dart';
import '../outdoor_routes/outdoor_track.dart';
import 'familiar_walk_review.dart';
import '../mall/mall_camera.dart';
import '../mall/mall_store.dart';
import '../mall/mall_map.dart';
import '../mall/mall_recording.dart';
import '../mall/mall_destination.dart';
import '../mall/mall_guidance_page.dart';
import '../mall/mall_widgets.dart';
import '../mall/mall_page.dart' show MallPlan;
import '../menu/menu_reader.dart';
import '../settings/app_settings.dart';
import '../tts/announcer.dart';
import '../tts/flutter_tts_speaker.dart';
import '../tts/speech_coordinator.dart';
import '../vision/recognition_session.dart';
import '../vision/vision_source.dart';
import '../vision/platform_vision.dart';
import 'navigation_camera_preview.dart';
import '../vision/result_summary.dart';
import 'destination_store.dart';
import 'destination_input.dart';
import 'destination_widgets.dart';

import 'package:flutter/semantics.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../mall/mall_gate_witness.dart';
import 'navigation_controller.dart';
import 'navigation_presentation.dart';
import 'navigation_models.dart';
import 'navigation_help.dart';
import 'navigation_services.dart';
import 'platform_navigation.dart';

enum _EndChoice { finish, indoor, review }

typedef _VerifiedOutdoorCue = ({
  NavigationSession session,
  int receipt,
  int step,
  bool arrival,
  RecordedMallArrival? offer,
  AppLanguage language,
  String displayed,
  String repeat,
});

// One automatic turn may be waiting for TTS setup or for a native stop.
// Before its actual submission, newer verified distance information on the
// same turn and the same advance/near phase may replace the pending words.
// After submission it becomes the same exact evidence-bound cue as replay.
enum _TurnOutputState {
  eligible,
  pending,
  preparing,
  submitted,
  accepted,
  completed,
  cancelled,
  superseded,
  failed,
}

typedef _TurnIdentity = ({
  NavigationSession session,
  int step,
  int? run,
  bool near,
  bool atTurn,
  AppLanguage language,
});

class _AutomaticTurnOutput {
  _AutomaticTurnOutput(
    this.resolve, {
    required this.identity,
    this.failureRetries = 0,
  });
  final _TurnIdentity identity;
  final int failureRetries;
  var state = _TurnOutputState.eligible;
  bool get sent => _submitted != null;
  final _VerifiedOutdoorCue? Function() resolve;
  _VerifiedOutdoorCue? _submitted;
  String prefix = '';

  _VerifiedOutdoorCue? get _eligible => resolve();
  bool get current =>
      _submitted == null ? _eligible != null : _eligible == _submitted;
  String? latestText() {
    final cue = _eligible;
    return cue == null ? null : '$prefix${cue.displayed}';
  }

  void submitted() {
    _submitted = _eligible;
    state = _TurnOutputState.submitted;
  }

  void end(_TurnOutputState terminal) {
    if (state == _TurnOutputState.completed ||
        state == _TurnOutputState.failed ||
        state == _TurnOutputState.cancelled ||
        state == _TurnOutputState.superseded) {
      return;
    }
    state = terminal;
  }

  void playback(TtsPlaybackEvent event) {
    if (state != _TurnOutputState.submitted &&
        state != _TurnOutputState.accepted) {
      return;
    }
    switch (event) {
      case TtsPlaybackEvent.completed:
        end(_TurnOutputState.completed);
      case TtsPlaybackEvent.cancelled:
        end(_TurnOutputState.cancelled);
      case TtsPlaybackEvent.failed:
        end(_TurnOutputState.failed);
      case TtsPlaybackEvent.started:
        // Native playback started: stronger evidence than merely submitting.
        state = _TurnOutputState.accepted;
    }
  }
}

class NavigationPage extends StatefulWidget {
  const NavigationPage({
    super.key,
    required this.settings,
    this.controller,
    this.openMallStore,
    this.routePreview,
    this.speech,
    this.speaker,
    this.mapBuilder,
    this.onTaskChanged,
    this.chooseIndoor,
    this.onIndoor,
    this.visionFactory,
    this.sceneBackend,
    this.speechSuspended = false,
    this.onBack,
    this.onRecordedRoutes,
    this.onFinished,
    this.openOutdoorStore,
    this.initialDestination,
    this.initialSavedDestination,
    this.destinationStore,
    this.returnNavigation = false,
    this.onReturnCancelled,
  });
  final Place? initialDestination;
  final SavedDestination? initialSavedDestination;
  final DestinationStore? destinationStore;
  final bool returnNavigation;
  final VoidCallback? onReturnCancelled;
  final VoidCallback? onBack, onRecordedRoutes, onFinished;
  final Future<OutdoorRouteStore> Function()? openOutdoorStore;
  final Future<MallPlan?> Function()? chooseIndoor;
  final FutureOr<void> Function(MallPlan?, bool recognize)? onIndoor;
  final AppSettings settings;
  final NavigationController? controller;
  final Future<MallStore> Function()? openMallStore;
  final WidgetBuilder? routePreview;
  final SpeechInputService? speech;
  final Speaker? speaker;
  final Widget Function(WalkingRoute?, Place?)? mapBuilder;
  final ValueChanged<bool>? onTaskChanged;
  final VisionSource Function()? visionFactory;
  final SceneBackend? sceneBackend;
  final bool speechSuspended;
  @override
  State<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends State<NavigationPage>
    with WidgetsBindingObserver {
  late final _platform = NavigationPlatform.create();
  late final _nav =
      widget.controller ??
      NavigationController(
        searchService: _platform.services,
        routeService: _platform.services,
        location: _platform.services,
        store: widget.destinationStore ?? SecureDestinationStore(),
        clock: navigationNow,
      );
  late final _speech = widget.speech ?? _platform.speech;
  late final Speaker _speaker =
      widget.speaker ??
      FlutterTtsSpeaker(
        speechRate: widget.settings.speechSpeed.rate,
        onPlaybackEvent: (event) {
          _feedback.playback(event);
          _submittedNativeTurn?.playback(event);
          if (event != TtsPlaybackEvent.started) _submittedNativeTurn = null;
        },
      );
  late final _feedback = FeedbackTrace(widget.settings, 'outdoorNavigation');
  final _query = TextEditingController();
  final _destinationScroll = ScrollController();
  bool _previouslySelected = false;
  final _resultFocus = FocusNode(debugLabel: 'Destination search results');
  final _resultHeading = GlobalKey();
  final _currentGuideCard = GlobalKey();
  bool _submittedSearch = false;
  void _focusSearchResult(int ticket) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_foreground ||
          _searchTicket != ticket ||
          _nav.hasTask ||
          _nav.destination != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final heading = _resultHeading.currentContext;
      if (heading == null || !_resultFocus.canRequestFocus) return;
      _resultFocus.requestFocus();
      // If the heading is already visible, do not hide the query above it.
      final target = heading.findRenderObject();
      if (target is RenderBox) {
        final RenderObject? viewport = RenderAbstractViewport.maybeOf(target);
        if (viewport is RenderBox) {
          final top = target.localToGlobal(Offset.zero, ancestor: viewport).dy;
          if (top < 0 || top + target.size.height > viewport.size.height) {
            Scrollable.ensureVisible(heading, alignment: 0.08);
          }
        }
      }
      if (MediaQuery.accessibleNavigationOf(context)) {
        heading.findRenderObject()?.sendSemanticsEvent(
          const FocusSemanticEvent(),
        );
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  int _outputGeneration = 0, _voiceGeneration = 0, _lastAnnouncement = 0;
  int _backendGeneration = 0;
  Place? _announcedTrip;
  String? _pendingStartSpeech;
  NavigationSession? _approachNotifiedSession;
  ({int attempt, AppLanguage language})? _submittedReplanCause;

  String? _liveStartPrefix;
  int? _liveStartReceipt;
  bool Function()? _liveStartProof;
  // The app checks this at the last moment as well as when queuing. Native
  // voice setup can finish after a fix expires, even before the next timer.
  bool Function()? _navigationOutputCurrent;
  bool Function()? _locationCueCurrent;
  _AutomaticTurnOutput? _pendingAutomaticTurn, _submittedNativeTurn;
  final _submittedTurnIdentities = <_TurnIdentity>{};
  // Only retained on an explicitly withdrawn, not-yet-delivered offer.
  // Keep its proof supplier, never its old text or a permission to move.
  ({_AutomaticTurnOutput prior, LocationFix? failedFix})? _retryableTurn;
  bool get _canRepeatCue =>
      !_blocked &&
      !_stationaryScene &&
      (_nav.isNearDestination ||
          _nav.state == NavigationState.navigating && _nav.hasDirection);
  bool _foreground = true, _listening = false;
  bool _confirmingEnd = false;
  MallPlan? _indoor;
  Place? _plannedFor;
  List<MallDestination> _shops = const [];
  String? _shopSearchNotice;
  final _recoveryFocus = FocusNode(debugLabel: 'outdoor guidance recovery');
  MallDestination? _target;
  MallGate? _gate;
  bool get _entranceOnly => _via != null && _target == null;
  bool get _manualIndoorAvailable => !_entranceOnly && widget.onIndoor != null;
  Place? _via;
  bool _crossing = false, _choosing = false;
  int _searchTicket = 0;
  String? _linkNotice;
  MallCamera? _walkingCamera;
  String _text(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;
  Future<MallStore> _openMall() =>
      widget.openMallStore?.call() ?? MallStore.open();

  String _linkedKey(MallDestination target) =>
      jsonEncode([target.map.id, target.shop.id]);
  List<MallDestination> _savedLinked = const [];
  int _linkedSavedTicket = 0;
  List<MallDestination> _linkedSavedFor(List<String> keys) {
    final available = {
      for (final value in _savedLinked) _linkedKey(value): value,
    };
    return [for (final key in keys) ?available[key]];
  }

  Future<void> _refreshLinkedSaved() async {
    final ticket = ++_linkedSavedTicket;
    final keys = {
      ...widget.settings.linkedFavorites,
      ...widget.settings.linkedRecent,
    };
    if (keys.isEmpty || (widget.openMallStore == null && !Platform.isIOS)) {
      if (_savedLinked.isNotEmpty && mounted) {
        setState(() => _savedLinked = const []);
      }
      return;
    }
    final loaded = <MallDestination>[];
    final maps = <String, MallSavedMap?>{};
    try {
      final store = await _openMall();
      for (final key in keys) {
        try {
          final ids = jsonDecode(key);
          if (ids case [final String mapId, final String shopId]) {
            if (!maps.containsKey(mapId)) {
              maps[mapId] = await store.readCurrent(mapId);
            }
            final map = maps[mapId];
            final shop = map?.map.shops[shopId];
            if (map != null &&
                shop != null &&
                map.map.gates.values.any(
                  (gate) => map.map.route(gate.startId, shopId) != null,
                )) {
              loaded.add(MallDestination(map, shop));
            }
          }
        } catch (_) {
          // Skip stale map or destination IDs; never use stored gate coordinates.
        }
      }
    } catch (_) {
      // Search and normal map favourites can still work.
    }
    if (mounted && ticket == _linkedSavedTicket) {
      setState(() => _savedLinked = loaded);
    }
  }

  Future<void> _selectLinkedSaved(MallDestination target) async {
    try {
      final store = await _openMall();
      final saved = await store.readCurrent(target.map.id);
      final shop = saved.map.shops[target.shop.id];
      if (!mounted) return;
      if (shop != null &&
          saved.map.gates.values.any(
            (gate) => saved.map.route(gate.startId, shop.id) != null,
          )) {
        await _chooseShop(MallDestination(saved, shop));
        return;
      }
    } catch (_) {
      // A stale shortcut cannot substitute an entrance without user confirmation.
    }
    if (mounted) {
      setState(
        () => _linkNotice = _text(
          '店舖或到店路線已改變，請重新搜尋。',
          'This shop or its verified path changed. Search again.',
        ),
      );
      await _refreshLinkedSaved();
    }
  }

  Future<void> _startLinkedTrip() async {
    final target = _target;
    await _nav.start();
    if (!mounted ||
        target == null ||
        !identical(target, _target) ||
        !_nav.walkingTask ||
        _nav.session == null ||
        !identical(_nav.session!.destination, _via)) {
      return;
    }
    // A started session records a recently used destination, not a verified
    // physical position. Directions still need two new matching samples.
    await widget.settings.rememberLinkedDestination(
      _linkedKey(target),
      favorite: false,
    );
    await _refreshLinkedSaved();
  }

  Future<int> _findShops(String query, int ticket) async {
    if (query.isEmpty || (widget.openMallStore == null && !Platform.isIOS)) {
      return 0;
    }
    try {
      final store = await _openMall();
      final active = await store.activeIds();
      final matches = await searchMallShops(store, query, mapIds: active);
      if (!mounted || ticket != _searchTicket || _nav.destination != null) {
        return 0;
      }
      setState(() {
        _shops = matches;
        if (active.isEmpty) {
          _shopSearchNotice = _text(
            '呢部手機未有商場路網。可用地圖搜尋戶外目的地，或請同行者錄路。',
            'No mall maps on this phone. Search the map for an outdoor destination, or ask a companion to record a route.',
          );
        }
      });
      return matches.length;
    } catch (_) {
      if (mounted && ticket == _searchTicket) {
        setState(
          () => _shopSearchNotice = _text(
            '暫時未能讀取本機商場路網。',
            'Local mall maps unavailable.',
          ),
        );
      }
      return 0;
    }
  }

  String _shopCoverage(MallDestination target) {
    final gates = target.map.gates.values;
    if (gates.isEmpty) {
      return _text(
        '只能由室內開始。未有已錄戶外入口；請使用商場導航。',
        'Indoor start only. No recorded outdoor entrance; use Mall navigation.',
      );
    }
    if (!gates.any(target.reachable)) {
      return _text(
        '戶外只可到商場入口。未有接續到店路線。',
        'Outdoor route to mall entrance only. No connected route to the shop.',
      );
    }
    return _text(
      '可由戶外接續至店門。已錄入口及室內路線，入口仍需核對。',
      'Can continue from outdoors to the shop door. Recorded entrance and indoor route; entrance check still required.',
    );
  }

  NavigationSession? _arrivalSession;
  RecordedMallArrival? _arrivalOffer, _selectedArrival;
  bool _arrivalRead = false,
      _arrivalNotified = false,
      _pickingArrival = false,
      _arrivalRetry = false;
  StreamSubscription<void>? _arrivalWatch;
  final _arrivalEvents = ValueNotifier<int>(0);
  bool get _canRetryArrival =>
      _arrivalRetry &&
      !_blocked &&
      !_pickingArrival &&
      _nav.canCheckRecordedEntrance &&
      _target == null &&
      _via == null;

  List<MallDestination> _rankArrivalShops(RecordedMallArrival offer) {
    final byKey = {for (final item in offer.shops) _linkedKey(item): item};
    final order = {
      ...widget.settings.linkedFavorites,
      ...widget.settings.indoorFavorites,
      ...widget.settings.linkedRecent,
      ...widget.settings.indoorRecent,
      ...byKey.keys,
    };
    return [for (final key in order) ?byKey[key]];
  }

  bool _gateSamplesValid(MallGate gate, List<LocationFix> samples) {
    if (samples.length != 2) return false;
    final previous = samples.first.sampledAt, latest = samples.last.sampledAt;
    // iOS may redeliver the same CLLocation at a later receipt time. A second
    // delivery is not a second physical observation. Older providers without
    // timestamps still pass through RouteProgress's strict observation order.
    if ((previous == null) != (latest == null) ||
        (previous != null && latest != null && !latest.isAfter(previous))) {
      return false;
    }
    final rules = _nav.rules;
    return samples.every(
      (sample) =>
          _nav.isCurrentPositionEvidence(sample) &&
          sample.accuracy > 0 &&
          sample.accuracy <= rules.linkedEntranceAccuracy &&
          sample.coordinate.distanceTo(gate.coordinate) <=
              rules.linkedEntranceRadius,
    );
  }

  bool _readyForArrival(RecordedMallArrival offer) =>
      offer.stillCurrent &&
      identical(offer, _arrivalOffer) &&
      !_blocked &&
      !_familiarDialog &&
      !widget.returnNavigation &&
      _target == null &&
      _via == null &&
      _indoor == null &&
      _nav.canCheckRecordedEntrance &&
      identical(_arrivalSession, _nav.session) &&
      (_nav.progress?.remaining ?? double.infinity) <=
          _nav.rules.linkedEntranceRadius &&
      _gateSamplesValid(offer.gate, _nav.entranceFixes);

  RecordedMallArrival? get _currentArrival {
    final offer = _arrivalOffer;
    return offer != null && _readyForArrival(offer) ? offer : null;
  }

  RecordedMallArrival? _visualOffer;
  MallGateWitness? _entranceWitness;
  Timer? _gateSampleTimer, _gateDeadline, _gateProofExpiry;
  bool _gateRetry = false, _shownVerified = false;
  bool _gateRouteUnavailable = false;
  MallGateCheckStatus? _shownGateStatus;
  final _explainedGateStatuses = <MallGateCheckStatus>{};
  int _visualEpoch = 0;

  bool _gateCurrentlyVerified(RecordedMallArrival offer) =>
      identical(_visualOffer, offer) &&
      _readyForArrival(offer) &&
      _entranceWitness?.current == true;

  void _forgetGateScan({bool keepCamera = false}) {
    ++_visualEpoch;
    _gateSampleTimer?.cancel();
    _gateProofExpiry?.cancel();
    _gateDeadline?.cancel();
    _entranceWitness?.reset();
    _entranceWitness = null;
    final owned = _visualOffer != null;
    _visualOffer = null;
    _shownVerified = _gateRetry = false;
    _gateRouteUnavailable = false;
    _shownGateStatus = null;
    _explainedGateStatuses.clear();
    if (owned && !keepCamera) _releaseWalkingCamera();
  }

  Future<void> _startGateScan(RecordedMallArrival offer) async {
    if (!_readyForArrival(offer) ||
        _pickingArrival ||
        (identical(_visualOffer, offer) && !_gateRetry)) {
      return;
    }
    final reuse = identical(_visualOffer, offer);
    _forgetGateScan(keepCamera: reuse);
    final ticket = _visualEpoch;
    _visualOffer = offer;
    bool valid() =>
        mounted &&
        ticket == _visualEpoch &&
        identical(_visualOffer, offer) &&
        _readyForArrival(offer);
    void expired() {
      if (!valid()) return;
      // Invalidate pending reads, including a late camera-start completion.
      ++_visualEpoch;
      _gateSampleTimer?.cancel();
      _entranceWitness?.reset();
      _shownVerified = false;
      _gateRetry = true;
      _arrivalNotified = false;
      _arrivalEvents.value++;
      setState(() {});
      _announceArrivalIfReady();
    }

    _gateDeadline = Timer(const Duration(seconds: 30), expired);
    // Stop the independent recognition source BEFORE borrowing the route
    // camera. The saved recognition preference is never changed.
    try {
      await _recognition.setRunning(false);
      if (!valid()) return;
      final store = await _openMall();
      if (!valid()) return;
      final saved = await store.readCurrent(offer.map.id);
      if (!valid() ||
          saved.version != offer.version ||
          saved.revision != offer.revision) {
        if (valid()) {
          _gateRouteUnavailable = true;
          expired();
        }
        return;
      }
      final camera =
          _walkingCamera ?? (MallCamera()..addListener(_cameraState));
      _walkingCamera = camera;
      if (!camera.running) {
        await camera.start(
          saved.map.id,
          saved.version,
          walking: true,
          monitorHealth: true,
        );
      }
      if (!valid()) return;
      if (!camera.running) {
        expired();
        return;
      }
      _syncRecognition();
      final witness = MallGateWitness(
        saved: saved,
        startId: offer.gate.startId,
        camera: camera,
        contextCurrent: valid,
      );
      _entranceWitness = witness;
      var busy = false;
      void refreshProof() {
        if (!valid()) return;
        _gateProofExpiry?.cancel();
        final remaining = witness.remainingValidity;
        final verified = remaining != null;
        if (remaining != null) {
          _gateProofExpiry = Timer(
            remaining + const Duration(microseconds: 1),
            refreshProof,
          );
        }
        if (verified == _shownVerified) {
          final status = witness.status;
          if (verified || status == _shownGateStatus) return;
          _shownGateStatus = status;
          _arrivalEvents.value++;
          setState(() {});
          // Announce a changed, specific cause once per attempt. A transient
          // missing frame must not restart the retry timer or repeatedly
          // interrupt the same instruction.
          if ((status == MallGateCheckStatus.floorConflict ||
                  status == MallGateCheckStatus.entranceUnverified) &&
              _explainedGateStatuses.add(status)) {
            _arrivalNotified = false;
            _announceArrivalIfReady();
          }
          return;
        }
        _shownGateStatus = witness.status;
        _shownVerified = verified;
        _gateDeadline?.cancel();
        // The retry window bounds a missing proof, not a continuously renewed one.
        if (!verified) {
          _gateDeadline = Timer(const Duration(seconds: 30), expired);
        }
        _arrivalNotified = false;
        _arrivalEvents.value++;
        setState(() {});
        _announceArrivalIfReady();
      }

      Future<void> sample() async {
        if (!valid() || busy) return;
        busy = true;
        try {
          await witness.sample();
          refreshProof();
        } finally {
          busy = false;
        }
      }

      _gateSampleTimer = Timer.periodic(
        const Duration(milliseconds: 400),
        (_) => unawaited(sample()),
      );
      await sample();
    } catch (_) {
      if (valid()) expired();
    }
  }

  String _arrivalWords(RecordedMallArrival offer) {
    if (_gateCurrentlyVerified(offer)) {
      return _text(
        '已確認 ${offer.map.name} 入口。可以揀店舖，或者完成導航。',
        'Entrance to ${offer.map.name} confirmed. Choose a shop or finish guidance.',
      );
    }
    if (_gateRouteUnavailable) {
      return _text(
        '請企定。室內路線需要重新核對，尚未確認商場入口。',
        'Stand still. The indoor route needs rechecking. Mall entrance not verified.',
      );
    }
    if (_gateRetry) {
      return _text(
        '未能確認商場入口。請保持原位。可以再核對入口、請同行者協助或完成戶外導航。',
        'Entrance not confirmed. Stay where you are. Retry the entrance check, ask a companion for help, or finish outdoor guidance.',
      );
    }
    if (_shownGateStatus == MallGateCheckStatus.floorConflict) {
      return _text(
        '請企定。樓層牌同錄製入口唔一致，請同行者核對樓層。',
        'Stand still. The floor sign differs from the recorded entrance. Ask a companion to check the floor.',
      );
    }
    if (_shownGateStatus == MallGateCheckStatus.entranceUnverified) {
      return _text(
        '未能核實係指定入口。請企定，保持鏡頭向前。',
        'The specified entrance is unverified. Stand still with the camera facing forward.',
      );
    }
    return _text(
      '請企定，保持鏡頭向前。正在確認 ${offer.map.name} 入口。',
      'Stand still with the camera facing forward. Checking the entrance to ${offer.map.name}.',
    );
  }

  void _updateArrivalOffer() {
    final session = _nav.session;
    if (!identical(session, _arrivalSession)) {
      _forgetGateScan();
      _arrivalSession = session;
      unawaited(_arrivalWatch?.cancel());
      _arrivalWatch = null;
      _arrivalRetry = false;
      _arrivalRead = false;
      _arrivalOffer = null;
      _arrivalNotified = false;
    }
    if (session == null ||
        !_nav.canCheckRecordedEntrance ||
        _blocked ||
        _target != null ||
        _via != null ||
        _indoor != null ||
        widget.returnNavigation ||
        (widget.openMallStore == null && !Platform.isIOS) ||
        !MallGate.validVenueId(session.destination.appleVenueId)) {
      return;
    }
    if (!_arrivalRead) {
      _arrivalRead = true;
      unawaited(_loadArrivalOffer(session));
    }
    _announceArrivalIfReady();
  }

  Future<void> _loadArrivalOffer(NavigationSession session) async {
    RecordedMallArrival? offer;
    var unavailable = false;
    try {
      offer = await matchRecordedMallArrival(
        await _openMall(),
        session.destination,
        session.route,
        _nav.rules,
      );
    } catch (_) {
      unavailable =
          true; // Never silently equate a failed read with no recorded mall.
    }
    if (!mounted || !identical(session, _nav.session)) return;
    if (offer != null && !offer.stillCurrent) {
      offer = null;
      unavailable = true;
    }
    setState(() {
      _arrivalOffer = offer;
      _arrivalRetry = unavailable;
    });
    unawaited(_arrivalWatch?.cancel());
    _arrivalWatch = null;
    if (offer != null) {
      final observed = offer;
      _arrivalWatch = observed.invalidations.listen((_) {
        if (!mounted ||
            !identical(_arrivalOffer, observed) ||
            !identical(session, _nav.session)) {
          return;
        }
        setState(() {
          _forgetGateScan();
          _arrivalOffer = null;
          _arrivalRetry = true;
          _arrivalNotified = false;
        });
        _withdrawStaleCue();
        _arrivalEvents.value++;
      });
    }
    _announceArrivalIfReady();
  }

  void _announceArrivalIfReady() {
    final offer = _currentArrival;
    if (offer == null ||
        _arrivalNotified ||
        _pickingArrival ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _arrivalNotified = true;
    final words = _arrivalWords(offer);
    if (_visualOffer == null) unawaited(_startGateScan(offer));
    if (!context.needsLiveRegion) {
      unawaited(
        _say(
          words,
          proof: () => _readyForArrival(offer) && words == _arrivalWords(offer),
        ),
      );
    }
  }

  Future<void> _chooseArrivalShop(RecordedMallArrival offered) async {
    final session = _nav.session;
    if (session == null ||
        _pickingArrival ||
        !_gateCurrentlyVerified(offered)) {
      return;
    }
    _pickingArrival = true;
    bool valid() =>
        mounted &&
        identical(session, _nav.session) &&
        _readyForArrival(offered);
    String? chosen;
    try {
      final store = await _openMall();
      Future<RecordedMallArrival?> recheck() async {
        final current = await matchRecordedMallArrival(
          store,
          session.destination,
          session.route,
          _nav.rules,
        );
        return current != null && offered.sameRevision(current)
            ? current
            : null;
      }

      final current = await recheck();
      if (!valid() || current == null || !_gateCurrentlyVerified(offered)) {
        throw const FormatException();
      }
      if (!mounted) return;
      chosen = await showDialog<String>(
        context: context,
        builder: (dialog) => ListenableBuilder(
          listenable: Listenable.merge([_nav, _arrivalEvents]),
          builder: (context, _) => AlertDialog(
            scrollable: true,
            title: Text(
              _text(
                '揀 ${current.map.name} 嘅店舖',
                'Choose a shop in ${current.map.name}',
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    valid()
                        ? _gateCurrentlyVerified(offered)
                              ? _text(
                                  '揀店舖後，會再核對入口同面向。',
                                  'After you choose a shop, the entrance and facing will be checked again.',
                                )
                              : _text(
                                  '入口暫時未能確認。可以先揀店舖；重新核對前唔會指路。',
                                  'The entrance is no longer confirmed. You can choose a shop; directions wait for a new check.',
                                )
                        : !identical(offered, _arrivalOffer)
                        ? _text(
                            '商場路網已更改。返回戶外導航，再按「重新檢查已錄商場」。',
                            'The mall map changed. Return to outdoor navigation and choose Retry recorded mall check.',
                          )
                        : _text(
                            '入口位置未能核對。返回戶外導航，等新定位再試。',
                            'Entrance position is not confirmed. Return to outdoor navigation and wait for a new position.',
                          ),
                  ),
                ),
                if (valid())
                  for (final item in _rankArrivalShops(current))
                    ListTile(
                      title: Text(item.shop.name),
                      subtitle: Text(
                        [
                          item.map.floors[item.shop.floorId]!.label,
                          if (item.shop.detail.isNotEmpty) item.shop.detail,
                        ].join(' · '),
                      ),
                      onTap: () => Navigator.pop(dialog, item.shop.id),
                    ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(_text('返回戶外導航', 'Back to outdoor navigation')),
              ),
            ],
          ),
        ),
      );
      if (chosen == null) return;
      final latest = await recheck();
      if (!valid() || latest == null) throw const FormatException();
      final target = latest.shops.where((s) => s.shop.id == chosen).firstOrNull;
      if (target == null) throw const FormatException();
      // No second outdoor route and no substitution of the map destination.
      // Release the current detector before the existing indoor camera starts.
      // Shop selection is intent, never walking authority. The indoor
      // controller must still obtain fresh entrance/facing proof for this shop.
      _forgetGateScan(keepCamera: true);
      _selectedArrival = latest;
      _via = session.destination;
      _gate = latest.gate;
      _target = target;
      await _checkGate(target, latest.gate, arrivalProof: _nav.entranceFixes);
    } catch (_) {
      if (mounted && identical(session, _nav.session)) {
        setState(() {
          _forgetGateScan();
          _arrivalOffer = null;
          _arrivalRetry = true;
          _linkNotice = _text(
            '未能重新核對入口或路網。已保留戶外目的地；冇開始室內導航。',
            'The entrance or map could not be rechecked. Your outdoor destination was kept. Indoor guidance did not start.',
          );
        });
        await _say(_linkNotice!);
      }
    } finally {
      _pickingArrival = false;
    }
  }

  Future<void> _chooseShop(MallDestination target) async {
    if (_choosing || _nav.hasTask) return;
    final ticket = ++_searchTicket;
    setState(() {
      _choosing = true;
      _linkNotice = null;
    });
    bool valid() =>
        mounted && _foreground && ticket == _searchTicket && !_nav.hasTask;
    try {
      final gates = target.map.gates.values;
      if (gates.isEmpty) {
        setState(
          () => _linkNotice = _text(
            '未有已核對嘅戶外入口。可揀地圖地點，只提供戶外導航。',
            'No verified entrance. Map results offer outdoor guidance only.',
          ),
        );
        return;
      }
      final distances = <String, double>{};
      if (gates.length == 1) {
        distances[gates.single.startId] = 0;
      } else {
        final origin = await _nav.location.current();
        if (!valid()) return;
        if (!origin.usable(_nav.clock(), _nav.rules)) {
          throw const FormatException();
        }
        for (final g in gates) {
          try {
            final route = await _nav.routeService.calculate(
              origin.coordinate,
              target.place(g),
            );
            if (route.polyline.last.distanceTo(g.coordinate) <=
                _nav.rules.arrivalRadius) {
              distances[g.startId] = route.distance;
            }
          } on NavigationFailure {
            // A failed walking route is not a usable entry candidate.
          }
          if (!valid()) return;
        }
      }
      final gate = target.ranked(distances).first;
      final complete = target.reachable(gate);
      if (!mounted) return;
      if (!complete) {
        final answer = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(_text('只可導航至商場入口', 'Guidance to entrance only')),
            content: Text(
              _text(
                '未有已核對路線去 ${target.label}。只行到 ${target.place(gate).address}？',
                'No verified indoor path to ${target.label}. Walk only to ${target.place(gate).address}?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_text('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_text('只去入口', 'Entrance only')),
              ),
            ],
          ),
        );
        if (answer != true || !valid()) return;
      }
      final place = target.place(gate);
      _via = complete
          ? place
          : Place(
              provider: place.provider,
              id: 'entrance/${gate.startId}',
              name: place.address,
              address: _text(
                '只到入口，未有室內路線。',
                'Entrance only. Indoor route unavailable.',
              ),
              coordinate: place.coordinate,
            );
      _target = complete ? target : null;
      _gate = complete ? gate : null;
      _shops = const [];
      await _nav.select(_via!);
    } catch (_) {
      if (valid()) {
        setState(
          () => _linkNotice = _text(
            '未能核對入口步行路線，請重試。',
            'Cannot verify walking routes to the entrances. Retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  void _releaseWalkingCamera() {
    final camera = _walkingCamera;
    _walkingCamera = null;
    camera?.removeListener(_cameraState);
    camera?.dispose();
  }

  void _cameraState() {
    if (!mounted || _crossing) return;
    final camera = _walkingCamera;
    if (camera == null) return;
    unawaited(
      _recognition.setRunning(
        camera.running &&
            _recognize &&
            !_blocked &&
            (_nav.walkingTask || _stationaryScene),
      ),
    );
    setState(() {});
  }

  bool get _canManuallyCheckGate =>
      !_stationaryScene &&
      _target != null &&
      _gate != null &&
      _nav.hasTask &&
      identical(_nav.destination, _via) &&
      !_blocked &&
      !_familiarDialog;

  Future<void> _checkGate(
    MallDestination target,
    MallGate gate, {
    bool manual = false,
    List<LocationFix>? arrivalProof,
  }) async {
    if (!_canManuallyCheckGate ||
        !identical(_target, target) ||
        !identical(_gate, gate) ||
        ModalRoute.of(context)?.isCurrent != true ||
        (!manual && !_nav.canCheckRecordedEntranceAt(gate.coordinate))) {
      return;
    }
    final paired = _selectedArrival;
    final outdoorSession = _nav.session;
    // A manual request for an already chosen shop only opens the camera
    // check; it never confirms the gate or permits a direction. Do not
    // require GPS indoors when the user explicitly starts that check.
    final proof = arrivalProof ?? (!manual ? _nav.entranceFixes : null);
    if ((paired != null && outdoorSession == null) ||
        (proof != null && !_gateSamplesValid(gate, proof))) {
      return;
    }
    _crossing = true;
    _linkNotice = null;
    final destination = _nav.destination;
    String? verificationFailure;
    final ticket = ++_searchTicket;
    bool valid() =>
        mounted &&
        _foreground &&
        ticket == _searchTicket &&
        identical(destination, _nav.destination) &&
        !widget.speechSuspended &&
        !_confirmingEnd &&
        ModalRoute.of(context)?.isCurrent == true &&
        _nav.state == NavigationState.paused;
    try {
      await Future.wait([
        _nav.pause(),
        _stop(),
        _recognition.setRunning(false),
      ]);
      if (!valid()) return;
      final store = await _openMall();
      if (paired != null && outdoorSession != null) {
        final current = await matchRecordedMallArrival(
          store,
          outdoorSession.destination,
          outdoorSession.route,
          _nav.rules,
        );
        if (!valid()) return;
        if (current == null || !current.sameRevision(paired)) {
          throw const FormatException();
        }
      }
      final saved = await target.reload(store, gate);
      if (!valid()) return;
      if (!mounted) return;
      if (saved == null || (paired != null && !paired.stillCurrent)) {
        throw const FormatException();
      }
      if (proof != null && !_gateSamplesValid(gate, proof)) {
        verificationFailure = _text(
          '入口定位已過期，未開始室內導航。保留目的地；請繼續導航重新核對位置。',
          'The entrance position expired. Indoor navigation did not start. Your destination was kept; resume to check your position again.',
        );
        throw const FormatException();
      }
      // A frozen outdoor proof must remain current until both live camera
      // observations have independently verified the specified entrance.
      // The intentional pause releases GPS; it cannot renew the proof.
      bool entryProofCurrent() =>
          mounted &&
          _foreground &&
          ticket == _searchTicket &&
          identical(destination, _nav.destination) &&
          identical(outdoorSession, _nav.session) &&
          _nav.state == NavigationState.paused &&
          (paired?.stillCurrent ?? true) &&
          (proof == null || _gateSamplesValid(gate, proof));
      final camera = _walkingCamera;
      camera?.removeListener(_cameraState);
      _walkingCamera = null;
      var entered = false;
      await Navigator.of(context).push<MallSavedMap>(
        MaterialPageRoute(
          builder: (_) => MallGuidancePage(
            settings: widget.settings,
            store: store,
            saved: saved,
            arrivalCatalogGeneration: paired?.catalogGeneration,
            entranceProofCurrent: proof == null ? null : entryProofCurrent,
            manualEntranceCheck: manual,
            startId: gate.startId,
            shopId: target.shop.id,
            sharedCamera: camera,
            previewBuilder: widget.routePreview,
            visionFactory: widget.visionFactory == null
                ? null
                : (_) => widget.visionFactory!(),
            onFinished: widget.onFinished,
            onEntranceVerified: () {
              if (!mounted ||
                  entered ||
                  !identical(_nav.destination, destination)) {
                return;
              }
              entered = true;
              unawaited(_nav.end());
            },
          ),
        ),
      );
      if (mounted && !entered && identical(destination, _nav.destination)) {
        setState(
          () => _linkNotice = _text(
            '保留目的地。按繼續導航重新核對戶外位置。',
            'Destination retained. Resume to recheck your outdoor position.',
          ),
        );
      }
    } catch (_) {
      if (valid()) {
        setState(
          () => _linkNotice =
              verificationFailure ??
              _text(
                '入口路線已改變或無法讀取，已暫停。請重新規劃。',
                'Entrance route changed or unavailable. Guidance paused. Replan.',
              ),
        );
      }
    } finally {
      _crossing = false;
      if (mounted) {
        _releaseWalkingCamera();
        _syncRecognition();
        setState(() {});
        if (_linkNotice != null && identical(destination, _nav.destination)) {
          focusGuidanceRecovery(_recoveryFocus);
          unawaited(_say(_linkNotice!));
        }
      }
    }
  }

  bool get _recognize => widget.settings.navigationRecognition;
  late final SpeechCoordinator _voiceOutput;
  late final RecognitionSession _recognition;
  String? _speechStatus;
  @override
  void initState() {
    super.initState();
    _nav.detailedGuidance = widget.settings.detailedNavigation;
    unawaited(_refreshLinkedSaved());
    WidgetsBinding.instance.addObserver(this);
    _voiceOutput = SpeechCoordinator(_NavigationOutput(this));
    _recognition = RecognitionSession(
      speakObjects: () =>
          widget.settings.objectSpeech && _allowSceneObjectSpeech,
      createSource:
          widget.visionFactory ??
          () => PlatformVision(routeFeed: _walkingCamera?.objectFeed()),
      announcer: Announcer(
        speaker: _voiceOutput.channel(SpeechChannel.environment),
        minSpeakScore: widget.settings.speakThreshold,
        allowsRoutine: () => _allowsRoutineObjects,
      ),
    )..addListener(_visionChanged);
    _previouslySelected = _nav.destination != null;
    _nav.addListener(_changed);
    widget.settings.addListener(_settingsChanged);
    _syncRecognition();
    unawaited(_initializeDestination());
  }

  Future<void> _initializeDestination() async {
    await _nav.initialize();
    final initial = widget.initialDestination;
    if (mounted &&
        _foreground &&
        initial != null &&
        _nav.destination == null &&
        _nav.state == NavigationState.idle) {
      await _nav.select(initial);
    } else if (mounted &&
        _foreground &&
        initial == null &&
        widget.initialSavedDestination != null &&
        _nav.destination == null &&
        _nav.state == NavigationState.idle) {
      // A hub favourite always goes through the existing fresh place resolve
      // and route preview. Do not start navigation or use a stale favourite.
      final selected = widget.initialSavedDestination!;
      final current = _nav.favorites
          .where(
            (item) =>
                item.provider == selected.provider && item.id == selected.id,
          )
          .firstOrNull;
      if (current == null ||
          current.provider != _nav.searchService.provider ||
          current.id.startsWith('mall/') ||
          current.id.startsWith('entrance/') ||
          jsonEncode(current.toMap()) != jsonEncode(selected.toMap())) {
        await _nav.rejectDestinationInput(
          _text(
            '地圖收藏已變更，請重新選擇目的地。',
            'Map favourite changed. Choose a destination again.',
          ),
        );
      } else {
        await _nav.selectSaved(current);
      }
    }
  }

  String? _cameraNotice;
  void _visionChanged() {
    if (!mounted) return;
    _feedback.cameraState(_recognition.diagnosticCameraState);
    _cameraNotice =
        _recognition.cameraHealthNotice ?? _recognition.failureNotice;
    _announceCameraNotice();
    setState(() {});
  }

  void _announceCameraNotice() {
    final notice = _cameraNotice;
    if (notice == null ||
        _blocked ||
        _nav.state != NavigationState.navigating ||
        _nav.progress?.turnPrompt != null ||
        _voiceOutput.owner == SpeechChannel.navigation) {
      return;
    }
    _cameraNotice = null;
    unawaited(
      _voiceOutput.speakStatus(
        notice,
        isCurrent: () =>
            mounted &&
            !_blocked &&
            _nav.state == NavigationState.navigating &&
            _nav.progress?.turnPrompt == null &&
            (_recognition.cameraHealthNotice ?? _recognition.failureNotice) ==
                notice,
      ),
    );
  }

  bool get _blocked =>
      _crossing ||
      !_foreground ||
      _listening ||
      _confirmingEnd ||
      widget.speechSuspended;
  bool get _allowsRoutineObjects =>
      mounted &&
      !_blocked &&
      !_stationaryScene &&
      _nav.state == NavigationState.navigating &&
      _nav.hasDirection &&
      _nav.progress?.turnPrompt == null;

  void _syncRecognition() {
    _recognition.announcer.recheckRoutinePermission();
    unawaited(_voiceOutput.suspend(_blocked));
    if (_stationaryScene && !_blocked && _nav.hasTask && _recognize) {
      // Do not acquire a different camera or restart a detector here.
      return;
    }
    if (_visualOffer case final offer?) {
      if (_readyForArrival(offer)) {
        unawaited(
          _recognition.setRunning(
            _recognize && _walkingCamera?.running == true,
          ),
        );
        return;
      }
      _forgetGateScan();
      _arrivalNotified = false;
    }
    final running =
        _recognize &&
        !_blocked &&
        _nav.walkingTask &&
        (widget.visionFactory != null ||
            (!kIsWeb && (Platform.isIOS || Platform.isAndroid)));
    final target = _target;
    if (target != null && _nav.walkingTask && !_blocked) {
      if (running && _walkingCamera == null) {
        final camera = MallCamera()..addListener(_cameraState);
        _walkingCamera = camera;
        unawaited(camera.start(target.map.id, target.version, walking: true));
      }
      unawaited(
        _recognition.setRunning(running && _walkingCamera?.running == true),
      );
      return;
    }
    unawaited(_recognition.setRunning(running));
    if (!_crossing && (!_nav.walkingTask || target == null)) {
      _releaseWalkingCamera();
    }
  }

  @override
  void didUpdateWidget(covariant NavigationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.speechSuspended != widget.speechSuspended) {
      ++_outputGeneration;
      _syncRecognition();
    }
  }

  void _settingsChanged() {
    _nav.detailedGuidance = widget.settings.detailedNavigation;
    _recognition.announcer.minSpeakScore = widget.settings.speakThreshold;
    if (!widget.settings.objectSpeech) {
      _recognition.announcer.enabled = false;
      unawaited(_voiceOutput.stopOwned(SpeechChannel.environment));
    }
    if (mounted) setState(() {});
  }

  void _withdrawStaleCue() {
    // Losing a position/route witness withdraws an already queued or playing
    // direction. Do not stop a healthy camera, detector or unrelated speech.
    final oldCue = _locationCueCurrent;
    if (oldCue != null && !oldCue()) {
      final old = _pendingAutomaticTurn;
      if (old != null) {
        if (!old.sent && old.state != _TurnOutputState.failed) {
          _retryableTurn = (prior: old, failedFix: null);
        }
        old.end(_TurnOutputState.cancelled);
      }
      _locationCueCurrent = null;
      _navigationOutputCurrent = null;
      _pendingAutomaticTurn = null;
      _pendingStartSpeech = null;
      ++_outputGeneration;
      unawaited(_voiceOutput.stopOwned(SpeechChannel.navigation));
    }
  }

  void _changed() {
    if (!mounted) return;
    _withdrawStaleCue();
    final selected = _nav.destination != null;
    if (_previouslySelected && !selected && !widget.returnNavigation) {
      // The old preview may have been scrolled down to its final controls.
      // Return to the destination chooser, but never jump over a new lookup.
      final ticket = _searchTicket;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_foreground ||
            ticket != _searchTicket ||
            _submittedSearch ||
            _nav.destination != null ||
            _nav.hasTask ||
            ModalRoute.of(context)?.isCurrent != true ||
            !_destinationScroll.hasClients) {
          return;
        }
        _destinationScroll.jumpTo(_destinationScroll.position.minScrollExtent);
      });
    }
    _previouslySelected = selected;
    if (!_nav.hasTask || !identical(_announcedTrip, _nav.destination)) {
      _announcedTrip = null;
    }
    if (!identical(_nav.destination, _via)) {
      _target = null;
      _selectedArrival = null;
      _gate = null;
      _via = null;
    }
    if (_nav.destination != null) {
      _shops = const [];
      _submittedSearch = false;
    }
    if (!identical(_nav.destination, _plannedFor)) {
      _plannedFor = null;
      _indoor = null;
    }
    if (widget.settings.feedbackEnabled && _nav.hasTask) {
      final fix = _nav.fix;
      _feedback.context = {
        if (fix != null &&
            fix.usable(navigationNow(), const NavigationRules())) ...{
          'accuracy': fix.accuracy,
        },
        'state': _nav.state.name,
        'camera': _recognition.diagnosticCameraState,
        if (_nav.state == NavigationState.navigating)
          'segment': _nav.progress?.stepIndex,
      };
      _feedback.event('navigation');
    }
    widget.onTaskChanged?.call(_nav.hasTask);
    if (!_blocked &&
        _nav.canCheckRecordedEntrance &&
        _target != null &&
        _gate != null) {
      unawaited(_checkGate(_target!, _gate!));
    }
    _syncRecognition();
    if (_lastAnnouncement != _nav.announcementId) {
      // A new controller receipt withdraws the old *words*, not a pending
      // turn's eligibility. Facing loss may publish a new stop receipt on
      // the same matched leg. Retain only the unsubmitted maneuver identity.
      _discardOutdatedRetry();
      _discardOutdatedSubmittedTurns();
      _pendingAutomaticTurn?.end(_TurnOutputState.superseded);
      _lastAnnouncement = _nav.announcementId;
      final text = _nav.announcement;
      if (text == null) {
        ++_outputGeneration;
        _locationCueCurrent = null;
        _navigationOutputCurrent = null;
        _pendingAutomaticTurn = null;
        _pendingStartSpeech = null;
        unawaited(_voiceOutput.stopOwned(SpeechChannel.navigation));
      } else if (!_blocked) {
        final arrival = _nav.isNearDestination;
        final guiding = _nav.hasDirection;
        final session = _nav.session;
        final receipt = _lastAnnouncement;
        final inGuide = _nav.hasTask;
        final view = _presentation;
        final holdReason = _nav.holdReason;
        final lang = widget.settings.language;
        final checkingPosition = inGuide && !guiding && !arrival;
        bool sameReceipt() =>
            identical(session, _nav.session) && receipt == _nav.announcementId;
        final translated = checkingPosition
            ? _statusMessage(view)
            : guiding && _nav.nextInstruction() == text
            ? _withLinkedApproach(
                _nav.describeTransition(
                  _nav.nextInstruction(language: lang, automatic: true),
                  lang,
                ),
              )
            : guiding && _nav.progress?.turnPrompt == text
            ? _nav.progress?.turnPromptFor(lang) ?? text
            : text;
        final cue = guiding || arrival ? _verifiedCue : null;
        final automaticTurn =
            cue != null &&
                !arrival &&
                (_nav.progress?.turnPrompt == text ||
                    _nav.nextInstruction() == text) &&
                _nav.progress?.turnPromptFor(cue.language) == cue.displayed
            ? _pendingTurnFor(cue)
            : null;
        final alreadySubmitted =
            automaticTurn != null &&
            _submittedTurnIdentities.contains(automaticTurn.identity);
        // A cached speaker request cannot use the current permission to speak
        // words derived from an older position, step or mall catalogue.
        final alreadySubmittedReplan =
            checkingPosition &&
            _nav.recalculatingAfterMismatch &&
            _submittedReplanCause ==
                (attempt: _nav.replanAttemptId, language: lang);
        if (!alreadySubmitted && !alreadySubmittedReplan) {
          unawaited(
            _say(
              arrival ? _entrancePrompt() : translated,
              startCue: guiding || checkingPosition || arrival,
              priority: checkingPosition
                  ? (_nav.announcementIsStatus
                        ? NavigationSpeechPriority.status
                        : NavigationSpeechPriority.safety)
                  : NavigationSpeechPriority.maneuver,
              automaticTurn: automaticTurn,
              proof: guiding || arrival
                  ? () =>
                        automaticTurn?.current ??
                        (cue != null && sameReceipt() && _verifiedCue == cue)
                  : checkingPosition
                  ? () =>
                        sameReceipt() &&
                        _nav.hasTask &&
                        view.phase == _presentation.phase &&
                        !_nav.hasDirection &&
                        !_nav.isNearDestination &&
                        lang == widget.settings.language &&
                        holdReason == _nav.holdReason &&
                        _statusMessage(_presentation) == translated
                  : null,
              visibleLiveCue: inGuide,
            ),
          );
        }
      }
    }
    _tryPendingTurn();
    _updateArrivalOffer();
    _announceLinkedApproach();
    setState(() {});
  }

  void _discardOutdatedSubmittedTurns() {
    _submittedTurnIdentities.removeWhere(
      (identity) =>
          !identical(identity.session, _nav.session) ||
          identity.step != _nav.progress?.stepIndex ||
          identity.run != _nav.progress?.confirmedRun ||
          identity.language != widget.settings.language,
    );
  }

  void _discardOutdatedRetry() {
    final retry = _retryableTurn;
    if (retry == null) return;
    final id = retry.prior.identity, progress = _nav.progress;
    if (!identical(id.session, _nav.session) ||
        progress == null ||
        id.step != progress.stepIndex ||
        id.run != progress.confirmedRun ||
        id.language != widget.settings.language ||
        id.atTurn != (progress.nextDistance == 0) ||
        (!id.near && progress.nextDistance <= _nav.rules.nearNotice)) {
      _retryableTurn = null;
    }
  }

  void _tryPendingTurn() {
    _discardOutdatedRetry();
    final retry = _retryableTurn, cue = _verifiedCue, progress = _nav.progress;
    if (_blocked ||
        retry == null ||
        _submittedTurnIdentities.contains(retry.prior.identity) ||
        cue == null ||
        cue.arrival ||
        progress == null ||
        (progress.nextDistance <= _nav.rules.nearNotice) !=
            retry.prior.identity.near ||
        (progress.nextDistance == 0) != retry.prior.identity.atTurn ||
        progress.turnPromptFor(cue.language) != cue.displayed ||
        !_voiceOutput.canSpeakNavigation(NavigationSpeechPriority.maneuver) ||
        (retry.failedFix != null && !_hasNewTurnFix(retry.failedFix!))) {
      return;
    }
    _retryableTurn = null;
    // A fresh verified cue owns a new receipt, no reuse of the old phrase.
    final turn = _pendingTurnFor(
      cue,
      failureRetries:
          retry.prior.failureRetries + (retry.failedFix != null ? 1 : 0),
    );
    unawaited(
      _say(
        cue.displayed,
        startCue: true,
        proof: () => turn.current,
        automaticTurn: turn,
        priority: NavigationSpeechPriority.maneuver,
        visibleLiveCue: true,
      ),
    );
  }

  // An object rebuilt from the same native sample is not a new opportunity.
  bool _hasNewTurnFix(LocationFix previous) {
    final latest = _nav.fix;
    if (latest == null) return false;
    final sample = latest.sampledAt;
    final oldSample = previous.sampledAt;
    return sample != null && oldSample != null
        ? sample.isAfter(oldSample)
        : latest.receivedAt > previous.receivedAt;
  }

  Future<void> _stop() async {
    _retryableTurn = null;
    if (!_nav.hasTask || _nav.state == NavigationState.paused) {
      _submittedTurnIdentities.clear();
    }
    _pendingAutomaticTurn?.end(_TurnOutputState.cancelled);
    ++_outputGeneration;
    _locationCueCurrent = null;
    _navigationOutputCurrent = null;
    _pendingAutomaticTurn = null;
    _pendingStartSpeech = null;
    await _voiceOutput.stop();
  }

  Future<void> _say(
    String text, {
    bool startCue = false,
    bool Function()? proof,
    bool visibleLiveCue = false,
    _AutomaticTurnOutput? automaticTurn,
    NavigationSpeechPriority priority = NavigationSpeechPriority.request,
  }) async {
    if (!mounted ||
        _blocked ||
        proof?.call() == false ||
        !_voiceOutput.canSpeakNavigation(priority)) {
      return;
    }
    // Without announcement support the visible guidance is a live region.
    // Do not also queue an unsupported system announcement (or parallel TTS).
    final useLiveRegion = visibleLiveCue && context.needsLiveRegion;
    final trip = _nav.destination;
    if (startCue && trip != null && !identical(_announcedTrip, trip)) {
      final target = _target;
      final label = target == null
          ? trip.name
          : '${target.shop.name} · ${target.map.name}';
      final floor = target?.map.floors[target.shop.floorId]?.label;
      final prefix = navigationStartText(
        label,
        floor: floor,
        language: widget.settings.language,
      );
      if (useLiveRegion) {
        // The first current task card includes the destination and, when
        // unverified, the waiting message, never an old movement instruction.
        // Don't submit a competing announcement on an unsupported platform.
        _liveStartPrefix = prefix;
        _liveStartReceipt = _nav.announcementId;
        _liveStartProof = proof;
        _announcedTrip = trip;
        return;
      }
      text = '$prefix ${appText(text, widget.settings.language)}';
      if (automaticTurn != null) automaticTurn.prefix = '$prefix ';
      _pendingStartSpeech = text;
    } else {
      _pendingStartSpeech = null;
    }
    if (useLiveRegion) return;
    _feedback.queue(_pendingStartSpeech == text ? text : context.tr(text));
    final generation = ++_outputGeneration;
    bool current() =>
        mounted &&
        !_blocked &&
        generation == _outputGeneration &&
        (proof?.call() ?? true);
    _locationCueCurrent = proof;
    _navigationOutputCurrent = current;
    if (!identical(_pendingAutomaticTurn, automaticTurn)) {
      _pendingAutomaticTurn?.end(_TurnOutputState.superseded);
    }
    // A new authorized automatic cue supersedes a pending offer. An
    // intervening stop/status announcement must not erase eligibility.
    if (automaticTurn != null) _retryableTurn = null;
    _pendingAutomaticTurn = automaticTurn;
    if (automaticTurn != null) automaticTurn.state = _TurnOutputState.pending;
    await _voiceOutput.speakNavigation(
      text,
      isCurrent: current,
      priority: priority,
    );
    // Native setup may give up on expired evidence between controller ticks.
    // Keep the offer eligible, but never carry the old words across that wait.
    if (mounted &&
        automaticTurn != null &&
        identical(_pendingAutomaticTurn, automaticTurn) &&
        !automaticTurn.sent &&
        (automaticTurn.state == _TurnOutputState.pending ||
            automaticTurn.state == _TurnOutputState.preparing)) {
      automaticTurn.end(_TurnOutputState.cancelled);
      _retryableTurn = (prior: automaticTurn, failedFix: null);
    }
    if (mounted) _announceCameraNotice();
  }

  Future<void> _outputSpeak(
    String text, {
    required bool Function() publicationCurrent,
    required void Function(bool) onReceipt,
  }) async {
    if (!mounted || _blocked || !publicationCurrent()) return;
    final outputLanguage = widget.settings.language;
    final replanCause =
        _voiceOutput.owner == SpeechChannel.navigation &&
            _nav.recalculatingAfterMismatch &&
            text.contains(_statusMessage(_presentation))
        ? (attempt: _nav.replanAttemptId, language: outputLanguage)
        : null;

    final generation = _backendGeneration;
    final navigationCurrent = _voiceOutput.owner == SpeechChannel.navigation
        ? _navigationOutputCurrent
        : null;
    final automaticTurn = _voiceOutput.owner == SpeechChannel.navigation
        ? _pendingAutomaticTurn
        : null;
    if (automaticTurn != null) automaticTurn.state = _TurnOutputState.preparing;
    final trip = _nav.destination;
    final start =
        _voiceOutput.owner == SpeechChannel.navigation &&
        _pendingStartSpeech == text &&
        trip != null;
    final readerAtStart = MediaQuery.accessibleNavigationOf(context);
    bool taskCurrent() =>
        mounted &&
        generation == _backendGeneration &&
        publicationCurrent() &&
        widget.settings.language == outputLanguage &&
        (navigationCurrent?.call() ?? true) &&
        !_blocked &&
        // A starting prefix names the selected destination, not a verified
        // position. The per-utterance proof above governs movement cues.
        (!start || (identical(trip, _nav.destination) && _nav.hasTask));
    bool current() =>
        taskCurrent() &&
        readerAtStart == MediaQuery.accessibleNavigationOf(context);
    var didSubmit = false;
    void submitted(bool voiceOver, String actualText) {
      didSubmit = true;
      onReceipt(true);
      if (replanCause != null) _submittedReplanCause = replanCause;
      automaticTurn?.submitted();
      if (automaticTurn != null && automaticTurn.sent) {
        _submittedTurnIdentities.add(automaticTurn.identity);
      }
      if (!voiceOver) _submittedNativeTurn = automaticTurn;
      if (start) _announcedTrip = trip;
      final approach = _linkedApproachWords;
      if (approach != null && actualText.contains(approach)) {
        _approachNotifiedSession = _nav.session;
      }
      _feedback.submitted(actualText, voiceOver: voiceOver);
    }

    String? latestWords() =>
        automaticTurn == null ? text : automaticTurn.latestText();

    // A completed search already has a visible live result message on
    // systems without announce support. Do not also send an unsupported
    // system announcement or speak over that result with app TTS.
    if (_submittedSearch &&
        !_nav.hasTask &&
        _nav.destination == null &&
        text == _nav.announcement &&
        context.needsLiveRegion) {
      return;
    }
    if (!start) text = context.tr(text);
    try {
      if (MediaQuery.accessibleNavigationOf(context)) {
        if (context.needsLiveRegion || !current()) return;
        final latest = latestWords();
        if (latest == null || !current()) return;
        _voiceOutput.protectScreenReaderCue(latest);
        submitted(true, latest);
        await context.announceToScreenReader(latest);
      } else {
        final tts = _speaker;
        if (tts is FlutterTtsSpeaker) {
          if (!current()) return;
          await tts.setSpeechRate(widget.settings.speechSpeed.rate);
          if (!current()) return;
          await tts.setAppLanguage(widget.settings.language);
          if (!current()) return;
          await tts.initialize();
          if (!current()) {
            return;
          }
          if (tts.resolvedLanguage == null) throw StateError('tts unavailable');
          if (widget.settings.language == AppLanguage.chinese &&
              !tts.isCantonese) {
            setState(() => _speechStatus = '此裝置未提供粵語，正使用其他中文語音。');
          }
        }
        if (!current()) return;
        if (tts is FlutterTtsSpeaker && automaticTurn != null) {
          await tts.speakLatestIfCurrent(
            latestWords,
            isCurrent: current,
            onSubmit: (actual) => submitted(false, actual),
          );
        } else if (tts is FlutterTtsSpeaker) {
          await tts.speakIfCurrent(
            text,
            isCurrent: current,
            onSubmit: () => submitted(false, text),
          );
        } else {
          final latest = latestWords();
          if (latest == null || !current()) return;
          submitted(false, latest);
          await tts.speak(latest);
          automaticTurn?.end(_TurnOutputState.completed);
        }
      }
    } catch (error) {
      if (error is TtsSubmissionRejected) {
        onReceipt(false);
        if (replanCause != null && _submittedReplanCause == replanCause) {
          _submittedReplanCause = null;
        }
      }
      if (automaticTurn != null &&
          identical(_pendingAutomaticTurn, automaticTurn)) {
        automaticTurn.end(_TurnOutputState.failed);
        if (error is TtsSubmissionRejected) {
          _submittedTurnIdentities.remove(automaticTurn.identity);
        }
        // A definite native refusal or setup failure may retry once, on fresh
        // evidence. An ambiguous error after submission must not double-speak.
        if (automaticTurn.failureRetries == 0 &&
            (!automaticTurn.sent || error is TtsSubmissionRejected) &&
            automaticTurn.resolve() != null &&
            _nav.fix != null) {
          _retryableTurn = (prior: automaticTurn, failedFix: _nav.fix);
        }
      }
      if (mounted) setState(() => _speechStatus = '未能朗讀，可用讀屏或畫面查看指示。');
    } finally {
      // A valid navigation cue must not disappear if VoiceOver switches on
      // while the TTS plugin awaits the native audio session. If TTS already
      // submitted, never duplicate it (even when playback isn't acknowledged).
      if (!didSubmit &&
          !readerAtStart &&
          navigationCurrent != null &&
          taskCurrent() &&
          mounted &&
          MediaQuery.accessibleNavigationOf(context)) {
        final latest = latestWords();
        if (latest != null && taskCurrent()) {
          if (!context.needsLiveRegion) {
            _voiceOutput.protectScreenReaderCue(latest);
            submitted(true, latest);
            await context.announceToScreenReader(latest);
          } else {
            // A visible live card is the single source on platforms without
            // announce support. It is already updated by the MediaQuery change.
            // Announcing that card again would speak over the screen reader.
            if (start) {
              final target = _target;
              final label = target == null
                  ? trip.name
                  : '${target.shop.name} · ${target.map.name}';
              final floor = target?.map.floors[target.shop.floorId]?.label;
              setState(() {
                _liveStartPrefix = navigationStartText(
                  label,
                  floor: floor,
                  language: widget.settings.language,
                );
                _liveStartReceipt = _nav.announcementId;
                _liveStartProof = navigationCurrent;
                _announcedTrip = trip;
              });
            }
            automaticTurn?.end(_TurnOutputState.completed);
          }
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A system permission sheet also makes the app inactive.
    if (state == AppLifecycleState.inactive) return;
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) ++_searchTicket;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _feedback.clear();
    }
    _syncRecognition();
    if (state == AppLifecycleState.resumed) {
      _nav.foreground();
    } else {
      unawaited(_stop());
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.detached) {
        ++_voiceGeneration;
        _listening = false;
        unawaited(_speech.cancel());
        unawaited(_nav.pause(background: true));
      }
    }
  }

  Future<void> _voice({bool allowNetwork = false}) async {
    final generation = ++_voiceGeneration;
    await _stop();
    if (!mounted || generation != _voiceGeneration) return;
    setState(() {
      _listening = true;
      _speechStatus = '正在準備咪高峰，震動後請講出目的地。';
    });
    _syncRecognition();
    try {
      final result = await _speech.listen(
        allowNetwork: allowNetwork,
        onPartial: (text) {
          if (mounted && generation == _voiceGeneration) {
            setState(() => _query.text = text);
          }
        },
        onPhase: (phase) {
          if (mounted && generation == _voiceGeneration) {
            setState(
              () => _speechStatus = switch (phase) {
                MenuSpeechPhase.preparing => '正在準備咪高峰。',
                MenuSpeechPhase.listening => '正在聆聽，講完稍停便會搜尋。',
                MenuSpeechPhase.finishing => '正在整理語音。',
              },
            );
          }
        },
      );
      if (!mounted || generation != _voiceGeneration) return;
      setState(() => _listening = false);
      _syncRecognition();
      if (result.outcome == MenuSpeechOutcome.cancelled) return;
      if (result.text.trim().isEmpty) {
        await _say('未聽清楚，請重試或輸入目的地。');
        return;
      }
      _query.text = destinationQuery(result.text);
      await _search(_query.text);
    } on MenuFailure catch (e) {
      if (!mounted || generation != _voiceGeneration) return;
      setState(() {
        _listening = false;
        _speechStatus = e.message;
      });
      // Keep recognition silent while the online-speech consent is shown.
      if (e.code == 'offline_speech_unavailable') {
        final agreed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const AppText('使用線上語音辨識？'),
            content: const AppText(
              '此裝置未提供可確認的離線粵語收音。系統語音服務可能經網絡處理你的聲音；也可以用文字搜尋。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const AppText('使用文字'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const AppText('同意這次使用'),
              ),
            ],
          ),
        );
        _syncRecognition();
        if (agreed == true && mounted && generation == _voiceGeneration) {
          await _voice(allowNetwork: true);
        }
      } else {
        _syncRecognition();
        await _say(e.message);
      }
    } catch (_) {
      if (mounted && generation == _voiceGeneration) {
        setState(() {
          _listening = false;
          _speechStatus = '未能收音，請用文字搜尋。';
        });
        _syncRecognition();
      }
    }
  }

  Future<String?> _name(String initial) async {
    var name = initial;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const AppText('收藏名稱'),
        content: TextFormField(
          initialValue: initial,
          onChanged: (value) => name = value,
          maxLength: 80,
          decoration: InputDecoration(labelText: context.tr('請輸入收藏名稱')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const AppText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name),
            child: const AppText('儲存'),
          ),
        ],
      ),
    );
    return result;
  }

  String _entrancePrompt() {
    if (_currentArrival case final offer?) return _arrivalWords(offer);
    if (_target case final target?) {
      final gate = _gate;
      if (gate != null &&
          _nav.canCheckRecordedEntranceAt(gate.coordinate) &&
          _gateSamplesValid(gate, _nav.entranceFixes)) {
        return _text(
          '請企定，保持鏡頭向前。正在確認 ${target.map.name} 入口。',
          'Stand still with the camera facing forward. Checking the recorded entrance to ${target.map.name}.',
        );
      }
      return _text(
        '請企定，正在確認入口位置。請稍等，尚未核實商場入口。',
        'Stand still while checking the entrance location. The mall entrance is not verified yet.',
      );
    }
    return _text(
      '已接近地圖目的地，實際入口尚未核對。請自行核對位置；可以完成戶外導航。',
      'Near the map destination. Actual entrance not checked. Check your position; you can finish outdoor guidance.',
    );
  }

  NavigationPresentation get _presentation => NavigationPresentation.derive(
    state: _nav.state,
    hasTask: _nav.hasTask,
    hasRouteMatch: _nav.hasRouteMatch,
    hasDirection: _nav.hasDirection,
    nearTurn: _nav.progress?.turnPrompt != null,
    canCheckRecordedEntrance: _nav.canCheckRecordedEntrance,
    checkingEntrance: _crossing,
    blocked: _blocked || _stationaryScene,
    recovering: _nav.hasEverGuided,
    recoveryTimedOut: _nav.recoveryTimedOut,
  );

  bool get _canExplainPostTurn =>
      !_blocked && !_stationaryScene && _nav.canOfferPostTurnCompanion;

  String _statusMessage(NavigationPresentation view) {
    final language = widget.settings.language;
    if (_stationaryScene) {
      return guideSceneHoldMessage(language == AppLanguage.english);
    }
    if (_canExplainPostTurn) {
      return _text(
        '轉彎後路段未核對。App未提供任何行走方向。如果有同行者，請同行者先核對現場安全，安全先由佢帶你行。冇同行者請企定，需要時按求助。',
        'New section is not yet verified after the turn. The app has not authorized a direction. If accompanied, ask your companion to check the surroundings first and lead you only if safe. If alone, stand still and use Help if needed.',
      );
    }
    if (view.phase == NavigationUserPhase.confirmingDirection) {
      return _nav.facingHoldTextFor(language, companionOption: true);
    }
    if (view.phase == NavigationUserPhase.nearbyUnverified) {
      return _entrancePrompt();
    }
    if (_nav.recalculatingAfterMismatch) {
      return _text(
        '請停低。定位持續未對上原路線。正在重新計算路線。',
        'Stop. GPS consistently does not match the old route. Recalculating.',
      );
    }
    if (_nav.checkingReplannedRoute &&
        !_nav.recoveryTimedOut &&
        !_nav.checkingLocationAgain) {
      return _text(
        '新路線已準備好。請企定，正在確認位置。',
        'New route ready. Stand still while your location is checked.',
      );
    }
    if (_nav.checkingLocationAgain) {
      return _text(
        '請停低。仍未能確認位置，正在再試。',
        'Stop. Location is still unconfirmed. Checking again.',
      );
    }
    final hold = _nav.holdTextFor(language);
    if (hold != null &&
        (view.phase == NavigationUserPhase.locationUnstable ||
            view.phase == NavigationUserPhase.recoveringLocation ||
            view.phase == NavigationUserPhase.needsAssistance)) {
      final initial =
          !_nav.hasEverGuided &&
          (_nav.holdReason == NavigationHoldReason.waiting ||
              _nav.holdReason == NavigationHoldReason.firstMatch);
      final main = initial
          ? (language == AppLanguage.english
                ? 'Stand still. Checking your location.'
                : '請企定。正在確認你嘅位置。')
          : view.status(language);
      // Initial status already contains the action. Keep the more specific
      // first-match, poor-quality and rerouting explanations, not a duplicate
      // sentence about waiting for the first position.
      if (initial && _nav.holdReason == NavigationHoldReason.waiting) {
        return _text(
          '請企定，等緊新定位。',
          'Stand still. Waiting for a new GPS reading.',
        );
      }
      return '$main $hold';
    }
    return view.status(language);
  }

  Future<void> _repeatCurrent() async {
    if (!mounted || _blocked || !_nav.hasTask) return;
    if (context.needsLiveRegion) {
      // No unsupported announcement or competing TTS. Directly focus the
      // current live card that was already bound to the safety gate.
      _currentGuideCard.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
      return;
    }
    final cue = _verifiedCue;
    if (cue != null) {
      await _say(
        cue.repeat,
        proof: () => _verifiedCue == cue,
        priority: NavigationSpeechPriority.request,
      );
      return;
    }
    final trip = _nav.destination, session = _nav.session;
    final phase = _presentation.phase, reason = _nav.holdReason;
    final language = widget.settings.language;
    final text = _statusMessage(_presentation);
    await _say(
      text,
      proof: () =>
          _nav.hasTask &&
          identical(trip, _nav.destination) &&
          identical(session, _nav.session) &&
          phase == _presentation.phase &&
          reason == _nav.holdReason &&
          language == widget.settings.language &&
          _verifiedCue == null &&
          _statusMessage(_presentation) == text,
      priority: NavigationSpeechPriority.request,
    );
  }

  // An approach message is a supplement to the currently verified walking
  // cue, not an inferred entrance identity. Use the original route arrival
  // distance envelope and current matched position and travel direction.
  String? get _linkedApproachWords {
    final target = _target, gate = _gate, fix = _nav.fix;
    if (_blocked ||
        _stationaryScene ||
        target == null ||
        gate == null ||
        fix == null ||
        !identical(_via, _nav.destination) ||
        _nav.state != NavigationState.navigating ||
        !_nav.hasDirection ||
        _nav.progress?.turnPrompt != null ||
        !_nav.isCurrentPositionEvidence(fix) ||
        (_nav.progress?.remaining ?? double.infinity) >
            _nav.rules.arrivalRemaining ||
        fix.coordinate.distanceTo(gate.coordinate) > _nav.rules.arrivalRadius) {
      return null;
    }
    return _text(
      '就到 ${target.map.name} 入口，請留意入口位置。',
      'Approaching the recorded entrance to ${target.map.name}. Be aware of the entrance.',
    );
  }

  void _announceLinkedApproach() {
    final session = _nav.session, words = _linkedApproachWords;
    if (!mounted ||
        session == null ||
        words == null ||
        identical(_approachNotifiedSession, session) ||
        _voiceOutput.owner != null ||
        !_voiceOutput.canSpeakNavigation(NavigationSpeechPriority.status)) {
      return;
    }
    _approachNotifiedSession = session;
    // A newer position, turn, pause or another itinerary revokes the notice
    // at the same publication boundary as every other navigation cue.
    unawaited(
      _say(
        words,
        priority: NavigationSpeechPriority.status,
        visibleLiveCue: true,
        proof: () =>
            identical(_nav.session, session) && _linkedApproachWords == words,
      ),
    );
  }

  String _withLinkedApproach(String instruction) {
    final approach = _linkedApproachWords;
    return approach == null ? instruction : '$instruction $approach';
  }

  String _repeatInstruction() => _nav.isNearDestination
      ? _entrancePrompt()
      : _withLinkedApproach(
          _nav.nextInstruction(language: widget.settings.language),
        );

  /// Immutable publication witness shared by the displayed turn and every
  /// app-owned automatic/replay output. It describes what the evidence says,
  /// not just how recently the output queue was touched. Identical fresh
  /// observations may keep it valid. A changed instruction cannot.
  _VerifiedOutdoorCue? get _verifiedCue {
    final session = _nav.session, progress = _nav.progress;
    if (!_canRepeatCue || session == null || progress == null) return null;
    final language = widget.settings.language;
    final arrival = _nav.isNearDestination;
    return (
      session: session,
      receipt: _nav.announcementId,
      step: progress.stepIndex,
      arrival: arrival,
      offer: arrival ? _currentArrival : null,
      language: language,
      displayed: arrival
          ? _repeatInstruction()
          : progress.turnPromptFor(language) ??
                _withLinkedApproach(progress.guidanceFor(language)),
      repeat: _repeatInstruction(),
    );
  }

  _AutomaticTurnOutput _pendingTurnFor(
    _VerifiedOutdoorCue original, {
    int failureRetries = 0,
  }) {
    final near = _nav.progress!.nextDistance <= _nav.rules.nearNotice;
    final identity = (
      session: original.session,
      step: original.step,
      run: _nav.progress!.confirmedRun,
      near: near,
      atTurn: _nav.progress!.nextDistance == 0,
      language: original.language,
    );
    return _AutomaticTurnOutput(
      () {
        final cue = _verifiedCue, progress = _nav.progress;
        if (cue == null ||
            progress == null ||
            cue.arrival ||
            !identical(cue.session, original.session) ||
            cue.receipt != original.receipt ||
            cue.step != original.step ||
            progress.confirmedRun != identity.run ||
            cue.language != original.language ||
            (progress.nextDistance <= _nav.rules.nearNotice) != near ||
            (progress.nextDistance == 0) != identity.atTurn ||
            progress.turnPromptFor(cue.language) != cue.displayed) {
          return null;
        }
        return cue;
      },
      identity: identity,
      failureRetries: failureRetries,
    );
  }

  Future<void> _planIndoor() async {
    final place = _nav.destination;
    if (place == null || _nav.state != NavigationState.preview) return;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(_stop());
    final plan = await widget.chooseIndoor!();
    if (!mounted || plan == null || !identical(_nav.destination, place)) return;
    setState(() {
      _plannedFor = place;
      _indoor = plan;
    });
  }

  bool get _familiarAvailable =>
      widget.onRecordedRoutes != null || widget.openOutdoorStore != null;
  bool _familiarDialog = false;

  Future<void> _familiarStatus(String message) async {
    if (!mounted || !_foreground) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
    if (!MediaQuery.accessibleNavigationOf(context)) {
      await _voiceOutput.speakStatus(
        message,
        isCurrent: () => mounted && _foreground && !_blocked,
      );
    }
  }

  void _familiarClosed() {
    _familiarDialog = false;
    // Closing an optional dialog must not leave an otherwise verified
    // automatic mall transfer waiting for user intervention.
    if (mounted && _nav.isNearDestination) _changed();
  }

  Future<void> _startFamiliar() async {
    if (_familiarDialog || _crossing || !_nav.walkingTask) return;
    _familiarDialog = true;
    try {
      final allowed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_text('記住今次熟路？', 'Remember this walk?')),
          content: Text(
            _text(
              '同意後先喺手機記憶體暫存實際戶外 GPS 軌跡。唔會上傳，唔會自動保存。可自行覆核另存；完成或略過會清除未保存暫存。商場入口唔等於店門。',
              'After consent, actual outdoor GPS is kept temporarily in phone memory. Nothing is uploaded or saved automatically. Review to save; finishing or skipping discards unsaved data. A mall entrance is not the shop door.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_text('唔記錄', 'Do not record')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_text('同意暫存熟路', 'Agree to temporary recording')),
            ),
          ],
        ),
      );
      if (allowed == true && mounted && _foreground && !_crossing) {
        _nav.startFamiliar();
      }
    } finally {
      _familiarClosed();
    }
  }

  Future<void> _familiarMark(OutdoorMarkKind kind) async {
    final recorder = _nav.familiarRecorder;
    if (recorder == null || _familiarDialog || _crossing) return;
    final position = recorder.makeMark(kind, _nav.clock());
    if (position == null) {
      await _familiarStatus(
        _text(
          '未能標記位置，請等候精確定位再試。',
          'Could not mark the position. Wait for a precise fix and retry.',
        ),
      );
      return;
    }
    _familiarDialog = true;
    try {
      if (!mounted ||
          !_foreground ||
          !identical(_nav.familiarRecorder, recorder)) {
        return;
      }
      String? note;
      RouteAudioNote? audio;
      if (kind == OutdoorMarkKind.audio) {
        await showDialog<void>(
          context: context,
          builder: (_) => RouteAudioNoteDialog(
            markName: _text('目前位置', 'Current position'),
            initial: null,
            translate: _text,
            apply: (clip) {
              if (clip == null) return false;
              audio = clip;
              return true;
            },
          ),
        );
        if (audio == null) return;
      } else {
        var text = '';
        note = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(_text('文字備註', 'Text note')),
            scrollable: true,
            content: TextField(
              autofocus: true,
              maxLength: RoutePoint.maxTextNoteLength,
              maxLines: 3,
              onChanged: (value) => text = value,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(_text('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, text.trim()),
                child: Text(_text('加文字路標', 'Add text landmark')),
              ),
            ],
          ),
        );
        if (note == null) return;
      }
      if (!mounted ||
          !_foreground ||
          _crossing ||
          !identical(_nav.familiarRecorder, recorder)) {
        return;
      }
      final result = recorder.addMark(
        position,
        _nav.clock(),
        text: note,
        audio: audio,
      );
      await _familiarStatus(
        result == OutdoorMarkResult.added
            ? _text('已加私人路標。', 'Private landmark added.')
            : _text(
                '未能加路標，請核對定位同內容後再試。',
                'Could not add landmark. Check location and content, then retry.',
              ),
      );
    } finally {
      _familiarClosed();
    }
  }

  Future<void> _reviewFamiliar() async {
    if (_familiarDialog || _crossing) return;
    _familiarDialog = true;
    try {
      final track = _nav.takeFamiliarForReview();
      if (track == null) return;
      if (!mounted || !_foreground) return;
      final result = await showDialog<String>(
        barrierDismissible: false,
        context: context,
        builder: (_) => FamiliarWalkReview(
          track: track,
          english: widget.settings.language == AppLanguage.english,
          openStore: widget.openOutdoorStore ?? OutdoorRouteStore.open,
        ),
      );
      if (mounted && _foreground && result != null) {
        await _familiarStatus(
          result == 'ready'
              ? _text(
                  '已另存熟路，仍待實地驗證。',
                  'Familiar walk saved. Field verification pending.',
                )
              : result == 'partial'
              ? _text(
                  '已另存可用實錄路段，缺口可選擇補錄。',
                  'Recorded sections saved for replay; gap repair is optional.',
                )
              : _text(
                  '已另存草稿，未有足夠實錄路段重行。',
                  'Saved with insufficient recorded evidence for replay.',
                ),
        );
      }
    } finally {
      _familiarClosed();
    }
  }

  bool get _ordinaryFinish => _nav.isNearDestination && _target == null;

  Future<void> _end({bool manualTransfer = false}) async {
    if (_confirmingEnd) return;
    if (_crossing) ++_searchTicket;
    final pairedArrival = _currentArrival != null;
    final originalDestination = _nav.destination;
    _confirmingEnd = true;
    _syncRecognition();
    unawaited(_stop());
    final session = _nav.session;
    final confirmingArrival = _nav.isNearDestination;
    bool arrivalStillVerified() =>
        _nav.isNearDestination && identical(session, _nav.session);
    final offerIndoor =
        _target == null &&
        !pairedArrival &&
        (_indoor != null || manualTransfer) &&
        _manualIndoorAvailable &&
        _nav.isNearDestination;
    bool validEntrance() =>
        offerIndoor &&
        identical(session, _nav.session) &&
        _nav.isNearDestination;
    final choice = await showDialog<_EndChoice>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: _nav,
        builder: (context, _) => AlertDialog(
          scrollable: true,
          title: Text(
            offerIndoor
                ? _text('手動選擇室內路線？', 'Choose an indoor route manually?')
                : (_ordinaryFinish
                      ? _text('完成戶外導航？', 'Finish outdoor navigation?')
                      : context.tr('結束導航？')),
          ),
          content: !offerIndoor
              ? (confirmingArrival && _target == null
                    ? Semantics(
                        liveRegion: true,
                        child: Text(
                          arrivalStillVerified()
                              ? _text(
                                  '已接近地圖目的地，實際入口未核對。完成只代表結束今次導航。',
                                  'Near the map destination. Actual entrance not verified. Finishing only ends this trip.',
                                )
                              : _text(
                                  '定位已失效，現時未能確認接近目的地。可繼續定位或結束今次導航。',
                                  'Position evidence expired. Proximity is no longer confirmed. Keep checking or end this trip.',
                                ),
                        ),
                      )
                    : null)
              : Semantics(
                  liveRegion: true,
                  child: validEntrance()
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _text(
                                '實際入口尚未核對。手動選擇室內路線後會核對位置同面向；原戶外目的地保留。',
                                'Actual entrance not verified. Choosing a separate indoor route checks position and facing. The outdoor destination is retained.',
                              ),
                            ),
                            if (_indoor case final plan?) Text(plan.summary),
                          ],
                        )
                      : Text(
                          _text(
                            '未能確認仍在商場入口附近，暫時不能繼續去店舖。',
                            'The mall entrance is not confirmed nearby. Guidance to the shop is unavailable for now.',
                          ),
                        ),
                ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: const AppText('繼續導航'),
            ),
            if (validEntrance())
              FilledButton(
                onPressed: () => Navigator.pop(context, _EndChoice.indoor),
                child: Text(_text('手動選擇室內路線', 'Choose indoor route manually')),
              ),
            if (_nav.familiarRecorder != null)
              TextButton(
                onPressed: () => Navigator.pop(context, _EndChoice.review),
                child: Text(_text('覆核並另存熟路', 'Review and save familiar walk')),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _EndChoice.finish),
              child: Text(
                confirmingArrival && arrivalStillVerified()
                    ? _text('完成導航', 'Finish navigation')
                    : context.tr('確認結束'),
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    final indoor = choice == _EndChoice.indoor;
    final plan = _indoor;
    final recognize = _recognize;
    var verifiedFinal = false;
    var finished = false;
    try {
      if (choice == _EndChoice.review) {
        await _reviewFamiliar();
      }
      if (indoor && _foreground && validEntrance()) {
        // Independent user-selected mall trip, never an asserted linked arrival.
        // Freeze and retain the original task while the user chooses/reviews.
        final manualTicket = ++_searchTicket;
        await Future.wait([
          _stop(),
          _recognition.setRunning(false),
          _nav.pause(),
        ]);
        if (mounted &&
            _foreground &&
            manualTicket == _searchTicket &&
            identical(originalDestination, _nav.destination) &&
            _nav.state == NavigationState.paused &&
            ModalRoute.of(context)?.isCurrent == true) {
          await widget.onIndoor?.call(plan, recognize);
          if (mounted && identical(originalDestination, _nav.destination)) {
            setState(
              () => _linkNotice = _text(
                '原戶外目的地已保留。可繼續導航重新核對位置。',
                'Original outdoor destination retained. Resume navigation to recheck your position.',
              ),
            );
          }
        }
      } else if (choice != null && !indoor) {
        verifiedFinal =
            _target == null &&
            confirmingArrival &&
            _foreground &&
            arrivalStillVerified();
        // Keep recognition suspended through teardown. Cancelling is the only
        // path that may resume the outdoor camera.
        await Future.wait([
          _stop(),
          _recognition.setRunning(false),
          _nav.end(),
        ]);
        finished = true;
      }
    } finally {
      _confirmingEnd = false;
      if (mounted) _syncRecognition();
    }
    if (!mounted || !_foreground) return;
    if (finished) {
      if (verifiedFinal) {
        final completedText = _text(
          '戶外導航已結束。實際入口未經 App 核實。',
          'Outdoor navigation ended. The actual entrance was not verified by the app.',
        );
        await _say(
          completedText,
          proof: () => mounted && _foreground && !_nav.hasTask,
        );
        if (mounted && _foreground) widget.onFinished?.call();
      } else if (widget.returnNavigation) {
        widget.onReturnCancelled?.call();
      }
    } else if (_nav.hasTask) {
      focusGuidanceRecovery(_recoveryFocus);
      await _repeatCurrent();
    }
  }

  Future<void> _privacy() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const AppText('導航服務說明'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppText(
              '搜尋及路線查詢會把查詢字詞、起點和目的地傳送至 Apple 或 Google。Android 路線會經本專案的代理服務；不保存行走軌跡。收藏只保存在此手機。步行路線的樓梯、升降機及入口未經實地核實。',
            ),
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse('https://maps.google.com/help/terms_maps/'),
              ),
              child: const AppText('Google Maps 使用條款'),
            ),
            TextButton(
              onPressed: () =>
                  launchUrl(Uri.parse('https://policies.google.com/privacy')),
              child: const AppText('Google 私隱政策'),
            ),
            if (const String.fromEnvironment('NAVIGATION_PRIVACY_URL')
                .isNotEmpty)
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                    const String.fromEnvironment('NAVIGATION_PRIVACY_URL'),
                  ),
                ),
                child: const AppText('領路通導航私隱政策'),
              ),
            if (const String.fromEnvironment('NAVIGATION_TERMS_URL').isNotEmpty)
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                    const String.fromEnvironment('NAVIGATION_TERMS_URL'),
                  ),
                ),
                child: const AppText('領路通導航使用條款'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const AppText('關閉'),
        ),
      ],
    ),
  );
  @override
  void dispose() {
    widget.settings.removeListener(_settingsChanged);
    unawaited(_arrivalWatch?.cancel());
    _forgetGateScan();
    _arrivalEvents.dispose();
    _feedback.dispose();
    WidgetsBinding.instance.removeObserver(this);
    ++_voiceGeneration;
    _nav.removeListener(_changed);
    _recognition.removeListener(_visionChanged);
    _recognition.dispose();
    _releaseWalkingCamera();
    _nav.dispose();
    unawaited(_stop());
    unawaited(_speech.cancel());
    _speech.dispose();
    _query.dispose();
    _destinationScroll.dispose();
    _recoveryFocus.dispose();
    _resultFocus.dispose();
    super.dispose();
  }

  Widget _button(
    String text,
    VoidCallback? action, {
    bool primary = false,
    FocusNode? focusNode,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: primary
        ? FilledButton(
            focusNode: focusNode,
            onPressed: action,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            child: AppText(text),
          )
        : OutlinedButton(
            onPressed: action,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            child: AppText(text),
          ),
  );

  bool get _canChooseDestination =>
      !_nav.busy && !_listening && !_choosing && !_crossing;

  VoidCallback? _destinationTap(VoidCallback select) {
    if (!_canChooseDestination) return null;
    return () {
      FocusManager.instance.primaryFocus?.unfocus();
      select();
    };
  }

  List<SavedDestination> _uniqueSaved() {
    final unique = <SavedDestination>[];
    for (final saved in [..._nav.favorites, ..._nav.recent]) {
      if (!unique.any(saved.matchesSaved)) unique.add(saved);
    }
    return unique;
  }

  Future<void> _showSavedDestinations() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => FractionallySizedBox(
      heightFactor: .8,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Semantics(header: true, child: const AppText('此手機收藏')),
          for (final saved in _nav.favorites)
            _moreSaved(sheet, saved, favorite: true),
          for (final item in _linkedSavedFor(widget.settings.linkedFavorites))
            _linkedSavedTile(sheet, item, favorite: true),
          if (_uniqueSaved().any((row) => !_nav.favorites.contains(row)) ||
              _linkedSavedFor(
                widget.settings.linkedRecent
                    .where(
                      (key) => !widget.settings.linkedFavorites.contains(key),
                    )
                    .toList(),
              ).isNotEmpty)
            Semantics(header: true, child: const AppText('最近使用'))
          else
            Text(_text('未有其他最近目的地。', 'No other recent destinations.')),
          for (final saved in _uniqueSaved().where(
            (row) => !_nav.favorites.contains(row),
          ))
            _moreSaved(sheet, saved, favorite: false),
          for (final item in _linkedSavedFor(
            widget.settings.linkedRecent
                .where((key) => !widget.settings.linkedFavorites.contains(key))
                .toList(),
          ))
            _linkedSavedTile(sheet, item, favorite: false),
          if (_nav.favorites.isNotEmpty ||
              _nav.recent.isNotEmpty ||
              widget.settings.linkedFavorites.isNotEmpty ||
              widget.settings.linkedRecent.isNotEmpty)
            TextButton(
              onPressed: () {
                Navigator.of(sheet).pop();
                _confirmClearSaved();
              },
              child: const AppText('清除收藏及最近使用'),
            ),
        ],
      ),
    ),
  );

  Widget _moreSaved(
    BuildContext sheet,
    SavedDestination saved, {
    required bool favorite,
  }) => ListTile(
    title: Text(saved.label),
    onTap: _destinationTap(() {
      Navigator.of(sheet).pop();
      _nav.selectSaved(saved);
    }),
    trailing: favorite
        ? PopupMenuButton<String>(
            tooltip: _text('管理 ${saved.label}', 'Manage ${saved.label}'),
            onSelected: (action) async {
              Navigator.of(sheet).pop();
              if (action == 'delete') {
                await _nav.removeFavorite(saved);
              } else {
                final name = await _name(saved.label);
                if (mounted && name != null) {
                  await _nav.renameFavorite(saved, name);
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: AppText('改名')),
              PopupMenuItem(value: 'delete', child: AppText('刪除')),
            ],
          )
        : null,
  );

  Future<void> _confirmClearSaved() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const AppText('清除收藏及最近使用？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const AppText('確認清除'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) {
      await _nav.clearSaved();
      await widget.settings.clearLinkedDestinations();
      await _refreshLinkedSaved();
    }
  }

  Widget _linkedSavedTile(
    BuildContext sheet,
    MallDestination item, {
    required bool favorite,
  }) => ListTile(
    title: Text(item.label),
    subtitle: Text(_shopCoverage(item)),
    onTap: _destinationTap(() {
      Navigator.of(sheet).pop();
      _selectLinkedSaved(item);
    }),
    trailing: favorite
        ? IconButton(
            tooltip: _text(
              '取消收藏 ${item.label}',
              'Remove favourite ${item.label}',
            ),
            icon: const Icon(Icons.star),
            onPressed: () async {
              Navigator.of(sheet).pop();
              await widget.settings.forgetLinkedFavorite(_linkedKey(item));
              await _refreshLinkedSaved();
            },
          )
        : null,
  );

  Widget _savedShortcuts() {
    final saved = _uniqueSaved();
    final favorites = widget.settings.linkedFavorites.toSet();
    final linkedFavorites = _linkedSavedFor(widget.settings.linkedFavorites);
    final linkedRecent = _linkedSavedFor(
      widget.settings.linkedRecent
          .where((key) => !favorites.contains(key))
          .toList(),
    );
    DestinationShortcut outdoor(SavedDestination d, bool favourite) => (
      name: d.label,
      kind: _text('地圖地點，重新規劃戶外路線', 'Map place; plan an outdoor route again'),
      favourite: favourite,
      select: _destinationTap(() => _nav.selectSaved(d)),
    );
    DestinationShortcut linked(MallDestination d, bool favourite) => (
      name: d.label,
      kind: _shopCoverage(d),
      favourite: favourite,
      select: _destinationTap(() => _selectLinkedSaved(d)),
    );
    return DestinationShortcuts(
      title: _text('收藏及最近目的地', 'Favourites and recent destinations'),
      moreLabel: _text('更多目的地', 'More destinations'),
      recentLabel: _text('最近使用', 'Recent'),
      favouriteLabel: _text('收藏', 'Favourite'),
      emptyLabel: _text(
        '未有收藏或最近目的地。',
        'No favourites or recent destinations yet.',
      ),
      onMore: _showSavedDestinations,
      items: [
        for (final item in saved.where(_nav.favorites.contains))
          outdoor(item, true),
        for (final item in linkedFavorites) linked(item, true),
        for (final item in saved.where((row) => !_nav.favorites.contains(row)))
          outdoor(item, false),
        for (final item in linkedRecent) linked(item, false),
      ],
    );
  }

  Future<void> _search(String text) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_choosing || _nav.hasTask) return;
    if (text.trim().isEmpty) return;
    final input = DestinationInput.parse(text);
    final ticket = ++_searchTicket;
    setState(() {
      _submittedSearch = true;
      _shops = const [];
      _shopSearchNotice = null;
      _linkNotice = null;
    });
    switch (input) {
      case DestinationQuery(:final text):
        if (text.isEmpty) return;
        await _nav.search(text, localMatches: _findShops(text, ticket));
      case DestinationCoordinate(:final coordinate):
        if (_nav.searchService.provider != MapProvider.apple) {
          await _nav.rejectDestinationInput(
            _text(
              '此地圖服務需要地點資料，請貼上地址或名稱搜尋。',
              'This map provider requires a place. Paste its address or name to search.',
            ),
          );
          break;
        }
        final lat = coordinate.latitude.toStringAsFixed(6);
        final lng = coordinate.longitude.toStringAsFixed(6);
        await _nav.select(
          Place(
            provider: MapProvider.apple,
            id: 'coordinate/$lat,$lng',
            name: _text(
              '地圖座標（未核實地名）',
              'Map coordinate (place name unverified)',
            ),
            address: '$lat, $lng',
            coordinate: coordinate,
          ),
        );
      case DestinationRejected(:final issue):
        await _nav.rejectDestinationInput(switch (issue) {
          DestinationInputIssue.shortLink => _text(
            '無法直接讀取短連結，請貼上完整地圖連結或地址。',
            'Cannot read a shortened link directly. Paste the full map link or address.',
          ),
          DestinationInputIssue.outsidePilot => _text(
            '座標超出香港試行範圍，請核對目的地。',
            'Coordinate is outside the Hong Kong pilot area. Check the destination.',
          ),
          DestinationInputIssue.invalid => _text(
            '目的地資料無效或不完整，請核對後再搜尋。',
            'Destination data is invalid or incomplete. Check it and search again.',
          ),
          DestinationInputIssue.unsupportedLink => _text(
            '此連結未提供可核對目的地，請貼上地址或名稱。',
            'This link does not supply a verifiable destination. Paste the address or name.',
          ),
        });
    }
    if (mounted && ticket == _searchTicket && _nav.destination == null) {
      setState(() {});
      _focusSearchResult(ticket);
    }
  }

  Widget _routeComparison(WalkingRoute selected) {
    final choices = _nav.routeCandidates;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(_text('比較候選路線', 'Compare walking routes')),
        ),
        Text(
          _text(
            '只比較步行距離同時間；無障礙狀態未經核實。',
            'Compare distance and time only. Accessibility is unverified.',
          ),
        ),
        for (var i = 0; i < choices.length; i++)
          Semantics(
            selected: identical(choices[i], selected),
            child: ListTile(
              leading: Icon(
                identical(choices[i], selected)
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(
                _text(
                  '路線 ${i + 1}${i == 0 ? '（建議）' : ''}',
                  'Route ${i + 1}${i == 0 ? ' (suggested)' : ''}',
                ),
              ),
              subtitle: Text(
                _text(
                  '${choices[i].distance.round()} 米 · ${(choices[i].duration / 60).ceil()} 分鐘${identical(choices[i], selected) ? ' · 已選擇' : ''}',
                  '${choices[i].distance.round()} m · ${(choices[i].duration / 60).ceil()} min${identical(choices[i], selected) ? ' · selected' : ''}',
                ),
              ),
              onTap: () {
                unawaited(_stop());
                _nav.selectRouteCandidate(i);
              },
            ),
          ),
      ],
    );
  }

  ({LocationFix fix, String words})? _positionReadout;
  Future<void> _position() async {
    final generation = _outputGeneration;
    final text = await _nav.currentPosition(language: widget.settings.language);
    if (mounted && generation == _outputGeneration && !_blocked) {
      final session = _nav.session;
      final disclosedFix = _nav.fix;
      final wasVerified = _nav.hasDirection;
      final reportsUsableFix = _nav.hasCurrentPosition;
      if (reportsUsableFix && disclosedFix != null) {
        setState(() => _positionReadout = (fix: disclosedFix, words: text));
      }
      // The status can describe an unverified fix, but an old position or
      // remaining distance must not leave a delayed speech queue.
      await _say(
        text,
        proof: () =>
            identical(session, _nav.session) &&
            identical(disclosedFix, _nav.fix) &&
            (!reportsUsableFix || _nav.hasCurrentPosition) &&
            (!wasVerified || _nav.hasDirection),
      );
    }
  }

  void _pauseForHelp() {
    ++_searchTicket;
    unawaited(_stop());
    unawaited(_nav.pause());
  }

  Future<void> _pause() async {
    await Future.wait([_stop(), _nav.pause()]);
  }

  bool _reading = false;
  Future<void> _readDuringTrip() async {
    if (_reading || _crossing || !_nav.hasTask) return;
    _reading = true;
    try {
      await openReadingDuringGuidance(
        context: context,
        settings: widget.settings,
        prepare: () async {
          if (_crossing || !_nav.hasTask) return false;
          final camera = _walkingCamera;
          final stopped = camera?.stop();
          await _pause();
          await _recognition.setRunning(false);
          return stopped == null || await stopped;
        },
        onReturn: () => focusGuidanceRecovery(_recoveryFocus),
      );
    } finally {
      _reading = false;
    }
  }

  Future<void> _retryGuidance() async {
    if (mounted && _foreground && !_stationaryScene) {
      setState(() => _linkNotice = null);
      await _nav.start();
    }
  }

  bool _allowSceneObjectSpeech = true;
  bool _stationaryScene = false;
  void _setStationaryScene(bool holding) {
    if (!mounted || _stationaryScene == holding) return;
    _stationaryScene = holding;
    if (holding) {
      // Keep only the currently borrowed camera alive. pause() immediately
      // invalidates the old route generation and gateway GPS witnesses.
      _guideAnswer = null;
      unawaited(_pause());
    } else {
      // Do not call start() here: existing Continue checks fresh GPS first.
      _syncRecognition();
      focusGuidanceRecovery(_recoveryFocus);
      setState(() {});
    }
  }

  GuideSceneInput? get _guideSceneInput {
    final camera = _walkingCamera;
    if (camera != null) {
      final feed = camera.sceneFeed();
      return feed == null ? null : guideRouteScene(feed);
    }
    final source = _recognition.source;
    return source is PlatformVision && _recognition.ready
        ? guidePlatformScene(source)
        : null;
  }

  bool _guideQuestionOpen = false;
  GuideQuestionAnswer? _guideAnswer;
  bool get _canAskGuide => guideQuestionReady(
    _recognition,
    taskCurrent:
        mounted && _foreground && _nav.walkingTask && !_crossing && !_blocked,
  );
  Future<void> _askGuide() async {
    if (_guideQuestionOpen || !_canAskGuide) return;
    _guideQuestionOpen = true;
    final cueEpoch = _outputGeneration;
    try {
      final answer = await askLiveGuideQuestion(
        context,
        session: _recognition,
        settings: widget.settings,
        voiceAvailable: Theme.of(context).platform == TargetPlatform.iOS,
        taskCurrent: () =>
            mounted &&
            _foreground &&
            _nav.walkingTask &&
            cueEpoch == _outputGeneration &&
            !_crossing &&
            !_blocked,
      );
      if (!mounted || answer == null || !answer.isCurrent()) return;
      setState(() => _guideAnswer = answer);
      await _voiceOutput
          .channel(SpeechChannel.environment)
          .trySpeak(answer.text, isCurrent: answer.isCurrent);
    } finally {
      _guideQuestionOpen = false;
    }
  }

  Widget _activeGuide() {
    final nav = _nav;
    final paused = nav.state == NavigationState.paused;
    final view = _presentation;
    final cue = _verifiedCue;
    final nearby = cue?.arrival == true;
    final guiding = view.canRepeatWalkingDirection && cue != null;
    final recovery = !guiding && !nearby;
    final hold = nav.holdTextFor(AppLanguage.chinese);
    final instruction = guiding ? cue.displayed : _statusMessage(view);
    final camera = _walkingCamera;
    final revealCamera =
        camera?.running == true || (camera == null && _recognition.ready);
    final icon = recovery
        ? Icons.location_searching
        : guiding &&
              nav.progress!.turnPrompt != null &&
              RegExp(
                r'左轉|轉左|turn left|bear left',
                caseSensitive: false,
              ).hasMatch(instruction)
        ? Icons.turn_left_rounded
        : guiding &&
              nav.progress!.turnPrompt != null &&
              RegExp(
                r'右轉|轉右|turn right|bear right',
                caseSensitive: false,
              ).hasMatch(instruction)
        ? Icons.turn_right_rounded
        : guiding &&
              (instruction.contains('沿目前路線前進') || instruction.contains('直行'))
        ? Icons.arrow_upward_rounded
        : guiding
        ? Icons.directions_walk
        : nearby
        ? Icons.place_outlined
        : Icons.info_outline;
    final location = Text(
      nav.locationStatusFor(
        widget.settings.language,
        includeHoldReason: hold == null || nav.message != hold,
      ),
      key: const ValueKey('navigation-location-status'),
      textAlign: TextAlign.center,
    );
    final result = _recognition.ready ? _recognition.frame : null;
    final taskActive = (nav.walkingTask || _stationaryScene) && !_blocked;
    final cameraStarting =
        camera != null &&
        [
          RouteCaptureStatus.starting,
          RouteCaptureStatus.stopping,
        ].contains(camera.status);
    final cameraStatus = camera == null
        ? null
        : mallCameraStatus(widget.settings, camera.status);
    final cameraFailure = camera != null && !camera.running && !cameraStarting
        ? cameraStatus ??
              _text('未能開啟相機，請重試。', 'Cannot start the camera. Retry.')
        : null;
    final phase = guideRecognitionPhase(
      _recognition,
      enabled: _recognize,
      taskActive: taskActive,
      supported:
          widget.visionFactory != null ||
          (!kIsWeb && (Platform.isIOS || Platform.isAndroid)),
      routeViewBlocked: camera?.viewBlocked == true,
      routeCameraStarting: cameraStarting,
      routeCameraFailure: cameraFailure,
    );
    final canRetryCamera =
        taskActive &&
        camera != null &&
        !camera.running &&
        !cameraStarting &&
        _target != null;
    final fullInstruction =
        context.needsLiveRegion &&
            _liveStartPrefix != null &&
            _liveStartReceipt == nav.announcementId &&
            _liveStartProof?.call() == true
        ? '$_liveStartPrefix ${appText(instruction, widget.settings.language)}'
        : appText(instruction, widget.settings.language);
    final narrowLargeText =
        MediaQuery.sizeOf(context).width < 350 &&
        MediaQuery.textScalerOf(context).scale(16) > 24;
    // The stop warning must fit above the fixed camera actions without
    // scrolling. Keep the matched-position and optical details immediately
    // beneath it, and retain the same full spoken/accessible instruction.
    final compactFacing = view.phase == NavigationUserPhase.confirmingDirection;
    // At 320pt and 2x type the complete ordinary-arrival paragraph exceeds
    // the fixed controls. Keep the entire safety fact in the main card and
    // preserve its full speech/AX label plus the visible secondary action.
    final compactMapArrival =
        narrowLargeText && nearby && _currentArrival == null && _target == null;
    final compactPostTurn = _canExplainPostTurn;
    final visibleInstruction = compactPostTurn
        ? _text(
            '轉後路段未核對。冇同行者請企定。',
            'New section unverified. If alone, stay still.',
          )
        : compactFacing
        ? _text('方向未確認。冇同行者請企定。', 'Direction unknown. If alone, stay still.')
        : compactMapArrival
        ? _text('接近地圖目的地。入口未核對。', 'Near map destination. Entrance not checked.')
        : guiding &&
              widget.settings.language == AppLanguage.english &&
              narrowLargeText
        ? fullInstruction.replaceFirstMapped(
            RegExp(r'^(?:Prepare\. )?In about ([0-9]+) metres?, '),
            (m) => '≈${m[1]} m\n',
          )
        : fullInstruction;
    return GuideCameraStage(
      feedback: widget.settings.feedbackEnabled
          ? CaptureFeedbackButton(trace: _feedback)
          : null,
      navigationStyle: true,
      title: GuideRouteHeading(
        title: _text('戶外導航', 'Outdoor guidance'),
        destination: nav.destination?.name,
      ),
      statusRibbon: GuideRecognitionStatus(
        phase: phase,
        language: widget.settings.language,
        sharedRouteCameraRunning: camera?.running == true,
        detail:
            cameraFailure ??
            cameraStatus ??
            (_recognition.cameraHealthNotice == null
                ? (_recognition.modelControlNotice == null ? null : appText(_recognition.modelControlNotice!, widget.settings.language))
                : appText(
                    _recognition.cameraHealthNotice!,
                    widget.settings.language,
                  )),
        summary: result == null
            ? null
            : appText(
                resultSummary(
                  result.detections,
                  minScore: widget.settings.speakThreshold,
                  modelMode: result.modelMode,
                ),
                widget.settings.language,
              ),
      ),
      cameraStatusAction: canRetryCamera
          ? guideCameraRetryButton(
              language: widget.settings.language,
              camera: true,
              stop: camera.status == RouteCaptureStatus.stopUnconfirmed,
              onPressed: () {
                if (camera.status == RouteCaptureStatus.stopUnconfirmed) {
                  unawaited(camera.stop());
                } else if (_target case final target?) {
                  unawaited(
                    camera.start(target.map.id, target.version, walking: true),
                  );
                }
              },
            )
          : guideRecognitionRetry(
              session: _recognition,
              enabled: _recognize,
              taskActive: taskActive,
              language: widget.settings.language,
            ),
      preview: revealCamera
          ? ExcludeSemantics(
              child: ListenableBuilder(
                listenable: _recognition,
                builder: (_, _) => NavigationCameraPreview(
                  session: _recognition,
                  preview: camera != null
                      ? MallPreview(
                          builder: widget.routePreview,
                          height: double.infinity,
                        )
                      : null,
                ),
              ),
            )
          : const ColoredBox(color: AppColors.background),
      guidance: Column(
        children: [
          GuideStatus(
            key: _currentGuideCard,
            message: visibleInstruction,
            semanticMessage: fullInstruction,
            icon: icon,
            navigationCard: true,
            tone: !guiding ? GuideTone.yellow : GuideTone.green,
            announce: context.needsLiveRegion,
          ),
          if (compactFacing || compactPostTurn) ...[
            const SizedBox(height: 8),
            // The primary card already contains the full screen-reader label.
            // Do not create a second accessibility announcement.
            ExcludeSemantics(
              child: Text(
                compactPostTurn
                    ? instruction
                    : nav.facingHoldTextFor(
                        widget.settings.language,
                        companionOption: true,
                      ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
          if (compactMapArrival)
            ExcludeSemantics(
              child: Text(
                _text(
                  '請自行核對位置；可以完成戶外導航。',
                  'Check your position; you can finish outdoor guidance.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          if (_canRetryArrival)
            OutlinedButton(
              key: const ValueKey('retry-mall-pairing'),
              onPressed: () {
                setState(() {
                  _arrivalRead = false;
                  _arrivalRetry = false;
                });
                _updateArrivalOffer();
              },
              child: Text(_text('重新檢查已錄商場', 'Retry recorded mall check')),
            ),
          if (_canManuallyCheckGate) ...[
            OutlinedButton(
              key: const ValueKey('manual-entrance-check'),
              onPressed: () => _checkGate(_target!, _gate!, manual: true),
              child: Text(_text('我已到達入口', 'I am at the entrance')),
            ),
            Text(
              _text(
                '只開始入口核對，未確認不會提供室內方向。',
                'Starts the entrance check only. Indoor directions require verification.',
              ),
            ),
          ],
          if (location.data?.isNotEmpty == true) location,
          if (nav.progress case final progress? when guiding)
            Text(
              _text(
                '路線剩餘約 ${progress.remaining.round()} 米。',
                'About ${progress.remaining.round()} metres remaining.',
              ),
              key: const ValueKey('outdoor-current-remaining'),
              textAlign: TextAlign.center,
            ),
          if (_positionReadout case final readout?
              when guiding &&
                  nav.hasCurrentPosition &&
                  identical(readout.fix, nav.fix))
            Text(
              readout.words,
              key: const ValueKey('outdoor-current-address'),
              textAlign: TextAlign.center,
            ),
          if (_linkNotice != null)
            Semantics(liveRegion: true, child: Text(_linkNotice!)),
          if (_familiarAvailable &&
              _nav.walkingTask &&
              !_crossing &&
              _nav.familiarRecorder == null)
            Text(
              _text(
                '想保留今次路線？喺「更多操作」揀「記住今次熟路」。',
                'To keep this walk, open More actions and choose Remember this walk.',
              ),
            ),
          if (_nav.familiarRecorder case final recorder?)
            Semantics(
              liveRegion: true,
              child: Text(
                recorder.hasGap
                    ? _text(
                        '熟路暫存中：有未核對缺口，完成後可覆核並保存可用路段。',
                        'Temporary walk: unverified gap. Review and save usable sections when finished.',
                      )
                    : _text('熟路暫存中（未保存）', 'Temporary walk (not saved)'),
              ),
            ),
          if (_guideAnswer case final answer? when answer.isCurrent())
            Semantics(liveRegion: true, child: Text(answer.text)),
        ],
      ),
      end: GuideRoundAction(
        icon: Icons.close,
        label: _ordinaryFinish
            ? _text('完成戶外導航', 'Finish outdoor navigation')
            : context.tr(nearby && _target == null ? '完成導航' : '結束導航'),
        size: GuideActionSize.compact,
        visibleLabel: _ordinaryFinish
            ? (narrowLargeText ? _text('完成', 'End') : _text('完成戶外', 'Finish'))
            : nearby
            ? null
            : _text('結束', 'End'),
        boldLabel: true,
        tone: GuideTone.secondary,
        onPressed: _end,
      ),
      help: NavigationHelpButton(
        onCameraStage: true,
        pause: _pauseForHelp,
        onClose: () {
          if (mounted && _foreground) {
            focusGuidanceRecovery(_recoveryFocus);
          }
        },
        resumeHint: '關閉求助後，按「繼續導航」重新定位。',
      ),
      question: GuideRoundAction(
        key: const ValueKey('guide-ai-assistant'),
        icon: Icons.auto_awesome,
        label: _text('AI 助手', 'AI Assistant'),
        size: GuideActionSize.camera,
        labelPill: true,
        boldLabel: true,
        onPressed: !_blocked && !_crossing && _nav.hasTask
            ? _readDuringTrip
            : null,
      ),
      scene: GuideSceneAction(
        onCameraStage: true,
        input: _guideSceneInput,
        backend: widget.sceneBackend,
        onStationaryChanged: _setStationaryScene,
        cameraPermissionDenied: guidePermissionFailure(
          _recognition.failureNotice ?? '',
        ),
        settings: widget.settings,
        voice: _voiceOutput,
        taskCurrent: () =>
            mounted &&
            _foreground &&
            (_nav.walkingTask || _stationaryScene && _nav.hasTask) &&
            !_crossing &&
            !_blocked,
        allowObjects: (allow) {
          _allowSceneObjectSpeech = allow;
          if (!allow && mounted) {
            unawaited(_recognition.announcer.cancel());
          }
        },
      ),
      repeat: GuideRepeatAction(
        english: widget.settings.language == AppLanguage.english,
        direction: guiding,
        arrival: nearby,
        onPressed: _blocked ? null : _repeatCurrent,
      ),
      pause: _currentArrival != null
          ? GuideRoundAction(
              key: const ValueKey('continue-recorded-mall'),
              icon: Icons.storefront_rounded,
              label: _gateCurrentlyVerified(_currentArrival!)
                  ? _text('選擇店舖', 'Choose a shop')
                  : _text('核對商場入口', 'Check mall entrance'),
              visibleLabel: _gateCurrentlyVerified(_currentArrival!)
                  ? _text('揀店', 'Shops')
                  : _text('入口', 'Entry'),
              boldLabel: true,
              tone: GuideTone.blue,
              focusNode: _recoveryFocus,
              onPressed: () {
                final offer = _currentArrival;
                if (offer != null) {
                  if (_gateCurrentlyVerified(offer)) {
                    unawaited(_chooseArrivalShop(offer));
                  } else {
                    unawaited(_startGateScan(offer));
                  }
                }
              },
            )
          : GuideRoundAction(
              boldLabel: true,
              focusNode: _recoveryFocus,
              icon: recovery ? Icons.my_location : Icons.pause,
              visibleLabel: !paused && recovery
                  ? (view.phase == NavigationUserPhase.confirmingDirection
                        ? _text('核對', 'Check')
                        : _text('定位', 'Locate'))
                  : null,
              label: paused
                  ? context.tr('繼續導航')
                  : view.phase == NavigationUserPhase.confirmingDirection
                  ? _text('核對鏡頭朝向', 'Check camera direction')
                  : recovery
                  ? _text('重新定位', 'Recheck location')
                  : context.tr('暫停導航'),
              tone: recovery ? GuideTone.yellow : GuideTone.blue,
              onPressed: nav.busy || _crossing || _stationaryScene
                  ? null
                  : recovery
                  ? (view.phase == NavigationUserPhase.confirmingDirection
                        ? _nav.requestFacingCheck
                        : _retryGuidance)
                  : _pause,
            ),
      more: GuideRoundAction(
        icon: Icons.more_horiz,
        label: _text('更多操作', 'More actions'),
        tone: GuideTone.guideMore,
        boldLabel: true,
        onPressed: _showActiveOptions,
      ),
    );
  }

  Future<void> _showActiveOptions() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          ListenableBuilder(
            listenable: _recognition,
            builder: (_, _) => OutlinedButton(
              key: const ValueKey('ask-guide-view'),
              onPressed: _canAskGuide
                  ? () {
                      Navigator.pop(sheetContext);
                      unawaited(_askGuide());
                    }
                  : null,
              child: Text(_text('問目前畫面', 'Ask about the view')),
            ),
          ),
          GuideRecognitionSettingsAction(
            asMenuItem: true,
            settings: widget.settings,
            sceneConfigured:
                Theme.of(context).platform == TargetPlatform.iOS &&
                const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
            tripRecognition: () => _recognize,
            onTripRecognitionChanged: _syncRecognition,
          ),
          if (_familiarAvailable && !_crossing) ...[
            Semantics(
              header: true,
              child: Text(
                _text('熟悉路線工具', 'Familiar route tools'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (_nav.familiarRecorder == null)
              _button(
                _text('記住今次熟路', 'Remember this walk'),
                !_nav.walkingTask || _nav.session == null
                    ? null
                    : () {
                        Navigator.pop(sheetContext);
                        unawaited(_startFamiliar());
                      },
              )
            else ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  _text(
                    '熟路暫存中（只喺手機記憶體）',
                    'Temporary familiar walk (phone memory only)',
                  ),
                ),
              ),
              _button(_text('加文字路標', 'Add text landmark'), () {
                Navigator.pop(sheetContext);
                unawaited(_familiarMark(OutdoorMarkKind.text));
              }),
              if (RouteNoteAudio.supported)
                _button(_text('加錄音路標', 'Add audio landmark'), () {
                  Navigator.pop(sheetContext);
                  unawaited(_familiarMark(OutdoorMarkKind.audio));
                }),
              _button(
                _text('撤銷上個路標', 'Undo last landmark'),
                _nav.familiarRecorder!.markCount == 0
                    ? null
                    : () {
                        Navigator.pop(sheetContext);
                        final removed = _nav.familiarRecorder?.undo();
                        if (removed != null) {
                          unawaited(
                            _familiarStatus(
                              _text('已撤銷上個路標。', 'Last landmark removed.'),
                            ),
                          );
                        }
                      },
              ),
              _button(_text('覆核並另存熟路', 'Review and save familiar walk'), () {
                Navigator.pop(sheetContext);
                unawaited(_reviewFamiliar());
              }),
              _button(_text('略過並清除暫存', 'Skip and discard temporary walk'), () {
                Navigator.pop(sheetContext);
                _nav.discardFamiliar();
              }),
            ],
          ],
          ListenableBuilder(
            listenable: _nav,
            builder: (_, _) =>
                _nav.state != NavigationState.paused &&
                    (_currentArrival != null ||
                        (!_nav.hasDirection && !_nav.isNearDestination))
                ? OutlinedButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _pause();
                    },
                    child: Text(_text('暫停導航', 'Pause navigation')),
                  )
                : const SizedBox.shrink(),
          ),
          ListenableBuilder(
            listenable: widget.settings,
            builder: (_, _) => WalkingRecognitionControls(
              session: _recognition,
              settings: widget.settings,
              enabled: _recognize,
              onChanged: (_) => _syncRecognition(),
            ),
          ),
          ListenableBuilder(
            listenable: _nav,
            builder: (_, _) => _ordinaryFinish && _currentArrival == null
                ? OutlinedButton(
                    onPressed: () {
                      if (!_ordinaryFinish || _currentArrival != null) return;
                      Navigator.pop(sheetContext);
                      unawaited(_end(manualTransfer: true));
                    },
                    child: Text(
                      _text(
                        '手動選擇室內路線（未確認入口）',
                        'Choose indoor route manually (entrance not verified)',
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          NavigationDetailControl(settings: widget.settings),
          if (widget.settings.feedbackEnabled)
            CaptureFeedbackButton(trace: _feedback),
          if (_walkingCamera case final camera? when !camera.running) ...[
            if (mallCameraStatus(widget.settings, camera.status)
                case final status?)
              Text(status),
            if (_target != null &&
                !_blocked &&
                camera.status != RouteCaptureStatus.starting &&
                camera.status != RouteCaptureStatus.stopping)
              _button(
                camera.status == RouteCaptureStatus.stopUnconfirmed
                    ? '重試停止相機'
                    : '重試開相機',
                camera.status == RouteCaptureStatus.stopUnconfirmed
                    ? camera.stop
                    : () {
                        final target = _target;
                        if (target != null) {
                          unawaited(
                            camera.start(
                              target.map.id,
                              target.version,
                              walking: true,
                            ),
                          );
                        }
                      },
              ),
          ],
          if (_nav.destination?.address case final address?
              when address.trim().isNotEmpty)
            Text(
              _text('目的地地址：$address', 'Destination address: $address'),
              key: const ValueKey('outdoor-destination-address'),
            ),
          _button(
            '目前位置',
            _nav.busy
                ? null
                : () {
                    Navigator.pop(sheetContext);
                    unawaited(_position());
                  },
          ),
          _button('關閉', () => Navigator.of(sheetContext).pop()),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final nav = _nav, route = nav.route, place = nav.destination;
    final hasTask = nav.hasTask;
    final savedPlace = nav.favorites
        .where((p) => place != null && p.matchesPlace(place))
        .firstOrNull;
    if (hasTask) {
      if (!widget.returnNavigation) return _activeGuide();
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_end());
        },
        child: _activeGuide(),
      );
    }
    final previewReady = nav.state == NavigationState.preview && route != null;
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: DestinationScroll(
              key: const ValueKey('navigation-home'),
              controller: _destinationScroll,
              header: [
                if (widget.onBack != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back),
                      label: widget.returnNavigation
                          ? Text(_text('返回室內行程', 'Return to indoor trip'))
                          : const AppText('返回路線導航'),
                    ),
                  ),
                Semantics(
                  header: true,
                  child: Text(
                    widget.returnNavigation
                        ? _text(
                            '繼續去戶外目的地',
                            'Continue to the outdoor destination',
                          )
                        : _text('搜尋目的地', 'Search Destination'),
                    style:
                        MediaQuery.sizeOf(context).width < 375 &&
                            MediaQuery.textScalerOf(context).scale(16) > 20
                        ? Theme.of(context).textTheme.titleLarge
                        : Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: 12),
                // The field and focus target must share a mounted child: at
                // 2× type a lazy ListView might never create the heading it
                // is trying to bring into view. Result rows below stay lazy.
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Show known destinations before entry only. A submitted
                    // query replaces that space with results instead of pushing
                    // the matches below the fold.
                    if (place == null &&
                        !widget.returnNavigation &&
                        !_submittedSearch)
                      _savedShortcuts(),
                    if ((place != null || widget.returnNavigation) &&
                        (_target == null || !nav.isNearDestination))
                      AppText(nav.message),
                    if (place != null && _linkNotice != null)
                      Semantics(liveRegion: true, child: Text(_linkNotice!)),
                    if (place != null && nav.busy)
                      const LinearProgressIndicator(),
                    if (widget.returnNavigation &&
                        place == null &&
                        !nav.busy &&
                        widget.initialDestination != null)
                      _button(
                        _text('重新取得返程路線', 'Retry return route'),
                        () => nav.select(widget.initialDestination!),
                        primary: true,
                      ),
                    if (place == null &&
                        !hasTask &&
                        !widget.returnNavigation) ...[
                      TextField(
                        controller: _query,
                        enabled: _canChooseDestination,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: AppColors.surface,
                          prefixIcon: const Icon(Icons.search_rounded),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          labelText: _text(
                            '輸入地點或已錄店舖',
                            'Enter a place or recorded shop',
                          ),
                          hintText: _text(
                            '輸入地點、地址、已錄店名或貼上地圖連結',
                            'Enter a place, address, recorded shop or paste a map link',
                          ),
                        ),
                        textInputAction: TextInputAction.search,
                        onSubmitted: _search,
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (ctx, box) {
                          final search = FilledButton(
                            onPressed: _canChooseDestination
                                ? () => _search(_query.text)
                                : null,
                            child: const AppText('搜尋'),
                          );
                          final voice = OutlinedButton.icon(
                            icon: Icon(
                              _listening ? Icons.stop : Icons.mic_none,
                            ),
                            onPressed: nav.busy
                                ? null
                                : _listening
                                ? () async {
                                    ++_voiceGeneration;
                                    await _speech.cancel();
                                    if (mounted) {
                                      setState(() => _listening = false);
                                    }
                                    _syncRecognition();
                                  }
                                : _voice,
                            label: AppText(_listening ? '取消收音' : '講出目的地'),
                          );
                          if (MediaQuery.textScalerOf(ctx).scale(16) > 20 ||
                              box.maxWidth < 300) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                search,
                                const SizedBox(height: 6),
                                voice,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: search),
                              const SizedBox(width: 8),
                              Expanded(child: voice),
                            ],
                          );
                        },
                      ),
                      if (nav.busy) ...[
                        const LinearProgressIndicator(),
                        _button('取消查詢', () {
                          ++_searchTicket;
                          setState(() {
                            _submittedSearch = false;
                            _shops = const [];
                            _shopSearchNotice = null;
                          });
                          nav.end();
                        }),
                      ],
                      if (_listening && _speechStatus != null)
                        AppText(_speechStatus!),
                      if (_submittedSearch && !nav.busy) ...[
                        const SizedBox(height: 16),
                        Focus(
                          key: const ValueKey('destination-results-focus'),
                          focusNode: _resultFocus,
                          child: Semantics(
                            key: _resultHeading,
                            header: true,
                            container: true,
                            child: Text(
                              _text('搜尋結果', 'Search results'),
                              key: const ValueKey('destination-results'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                        ),
                        // The focal heading is separate from the count so moving
                        // the screen-reader cursor does not repeat the count.
                        Semantics(
                          liveRegion: context.needsLiveRegion,
                          child: AppText(nav.message),
                        ),
                      ],
                    ],
                  ],
                ),
              ],
              rows: [
                if (place == null && !hasTask && !widget.returnNavigation) ...[
                  if (_shops.isNotEmpty)
                    Semantics(
                      header: true,
                      child: Text(
                        _text('已錄店舖', 'Recorded shops'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  for (final target in _shops)
                    Card(
                      child: ListTile(
                        title: Text(target.label),
                        subtitle: Text(_shopCoverage(target)),
                        enabled: target.map.gates.isNotEmpty,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: target.map.gates.isEmpty
                            ? null
                            : _destinationTap(() => _chooseShop(target)),
                      ),
                    ),
                  if (nav.results.isNotEmpty && _submittedSearch)
                    Semantics(
                      header: true,
                      child: Text(
                        _text('地圖地點 · 戶外步行', 'Map places · Outdoor walking'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  if (_submittedSearch)
                    for (final result in nav.results)
                      Card(
                        color: AppColors.surfaceRaised,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: AppColors.primary),
                        ),
                        child: ListTile(
                          title: Text(
                            result.name,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                result.address.isNotEmpty
                                    ? result.address
                                    : _text(
                                        '未提供地址。請先核對地點。',
                                        'No address provided. Check the place before starting.',
                                      ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _text('選擇及核對路線', 'Select and review route'),
                                style: const TextStyle(
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _destinationTap(() => nav.select(result)),
                        ),
                      ),
                  if (_shopSearchNotice != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(_shopSearchNotice!),
                    ),
                  if (_linkNotice != null)
                    Semantics(liveRegion: true, child: Text(_linkNotice!)),
                  if (_choosing)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _text('正核對入口路線。', 'Checking routes to entrances.'),
                      ),
                    ),
                  if (!_submittedSearch && nav.message != '搜尋香港目的地，或選取此手機收藏。')
                    AppText(nav.message),
                  if (!_listening && _speechStatus != null)
                    AppText(_speechStatus!),
                  if (_submittedSearch)
                    TextButton.icon(
                      onPressed: _showSavedDestinations,
                      icon: const Icon(Icons.star_border),
                      label: Text(
                        _text('收藏及最近目的地', 'Favourites and recent destinations'),
                      ),
                    ),
                ],
                if (nav.searchService.provider == MapProvider.google) ...[
                  const AppText('搜尋資料：Google Maps'),
                  const AppText('Google Maps 步行路線仍屬測試功能，可能缺少行人路或步行通道資料。'),
                ],
                if (place == null) ...[
                  const SizedBox(height: 12),
                  const Divider(),
                  Text(
                    _text(
                      '戶外路線重新規劃，未經實地核對。',
                      'Outdoor routes are recalculated, not field verified.',
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Icons.info_outline),
                      onPressed: _privacy,
                      label: const AppText('導航服務及私隱說明'),
                    ),
                  ),
                ],
                if (place != null) ...[
                  Semantics(
                    header: true,
                    child: AppText(
                      place.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Text(place.address),
                  TextButton(
                    onPressed: _privacy,
                    child: const AppText('導航服務及私隱說明'),
                  ),
                  // Once selected, keep the review focused on this exact
                  // destination. The existing modification action returns to
                  // the search page; route cancellation remains available.
                  if (nav.busy && !widget.returnNavigation)
                    _button('取消查詢', () => nav.end()),
                  if (_target case final target?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        target.map
                                    .itinerary(_gate!.startId, target.shop.id)
                                    ?.lift ==
                                null
                            ? _text(
                                '到商場入口會自動核對位置及面向，再繼續去店舖。',
                                'Your position and facing will be checked at the mall entrance before continuing to the shop.',
                              )
                            : _text(
                                '到入口核對後繼續去店舖，途中需乘搭升降機；目標店舖位於 ${target.map.floors[target.shop.floorId]!.label}。',
                                'Continue after the entrance check. The journey uses lifts; the destination shop is on ${target.map.floors[target.shop.floorId]!.label}.',
                              ),
                      ),
                    ),
                  if (_indoor case final plan?) ...[
                    Semantics(liveRegion: true, child: Text(plan.summary)),
                    const AppText('室內路線由你選擇，請核對戶外目的地是否對應商場入口。'),
                    if (!hasTask)
                      _button(
                        '取消預選室內路線',
                        () => setState(() {
                          _plannedFor = null;
                          _indoor = null;
                        }),
                      ),
                  ],
                  if (route != null) ...[
                    if (previewReady && nav.routeCandidates.length > 1)
                      _routeComparison(route),
                    if (_target != null)
                      Text(
                        _text(
                          '戶外到入口約 ${route.distance.round()} 米，預計 ${(route.duration / 60).ceil()} 分鐘。未計室內路程。',
                          'About ${route.distance.round()} metres and ${(route.duration / 60).ceil()} minutes to the entrance, excluding the indoor walk.',
                        ),
                      )
                    else
                      AppText(
                        navigationEstimateText(
                          route.distance.round(),
                          (route.duration / 60).ceil(),
                          widget.settings.language,
                        ),
                      ),
                    for (final notice in route.notices) Text(notice),
                    (widget.mapBuilder ?? _platform.map)(route, place),
                    if (nav.progress != null && hasTask) ...[
                      AppText(
                        nav.state == NavigationState.navigating &&
                                nav.hasDirection
                            ? nav.progress!.instruction
                            : nav.message,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ],
                    if (!hasTask)
                      ExpansionTile(
                        title: const AppText('路線詳情'),
                        children: [
                          for (final (index, step) in route.steps.indexed)
                            if (step.instructions.trim().isNotEmpty)
                              ListTile(
                                title: Text(
                                  navigationMapInstruction(
                                    step.instructions,
                                    widget.settings.language,
                                  ),
                                ),
                                subtitle: step.notice.isEmpty
                                    ? null
                                    : Text(step.notice),
                                trailing:
                                    previewReady &&
                                        nav.routeCandidates.length > 1
                                    ? IconButton(
                                        tooltip: _text(
                                          '試聽第 ${index + 1} 步',
                                          'Listen to step ${index + 1}',
                                        ),
                                        icon: const Icon(Icons.volume_up),
                                        onPressed: () => _say(
                                          [
                                            navigationMapInstruction(
                                              step.instructions,
                                              widget.settings.language,
                                            ),
                                            if (step.notice.isNotEmpty)
                                              step.notice,
                                          ].join('。'),
                                          proof: () =>
                                              nav.state ==
                                                  NavigationState.preview &&
                                              !nav.hasTask &&
                                              identical(nav.route, route),
                                        ),
                                      )
                                    : null,
                              ),
                        ],
                      ),
                  ],
                  if (_via == null &&
                      widget.chooseIndoor != null &&
                      nav.state == NavigationState.preview)
                    ExpansionTile(
                      key: ValueKey(('manual-indoor', place.id)),
                      title: Text(
                        _text(
                          '其他選項：手動接續室內',
                          'Other options: choose an indoor route manually',
                        ),
                      ),
                      children: [
                        _button(
                          _indoor == null ? '預選室內路線' : '更改室內路線',
                          _listening ? null : _planIndoor,
                        ),
                      ],
                    ),
                  if (_target case final linked?)
                    TextButton(
                      onPressed: () async {
                        final key = _linkedKey(linked);
                        if (widget.settings.linkedFavorites.contains(key)) {
                          await widget.settings.forgetLinkedFavorite(key);
                        } else {
                          await widget.settings.rememberLinkedDestination(
                            key,
                            favorite: true,
                          );
                        }
                        await _refreshLinkedSaved();
                        if (mounted) setState(() {});
                      },
                      child: Text(
                        widget.settings.linkedFavorites.contains(
                              _linkedKey(linked),
                            )
                            ? _text('取消收藏已連接店舖', 'Remove linked shop favourite')
                            : _text('收藏已連接店舖', 'Favourite linked shop'),
                      ),
                    ),
                  if (_via == null && !widget.returnNavigation)
                    _button(
                      savedPlace == null
                          ? '收藏目的地'
                          : _text('已收藏 · 取消收藏', 'Saved · Remove favourite'),
                      nav.busy
                          ? null
                          : () async {
                              if (savedPlace != null) {
                                await nav.removeFavorite(savedPlace);
                                return;
                              }
                              final label = await _name(
                                nav.searchService.provider == MapProvider.google
                                    ? ''
                                    : place.name,
                              );
                              if (label != null) await nav.favorite(label);
                            },
                    ),
                  if (!hasTask && !widget.returnNavigation)
                    _button('修改目的地', () {
                      ++_searchTicket;
                      setState(() {
                        _submittedSearch = false;
                        _shops = const [];
                        _shopSearchNotice = null;
                      });
                      nav.end();
                    }),
                ],
                if (place == null && widget.onRecordedRoutes != null)
                  GuideManagementEntry(
                    title: _text('改用熟悉路線', 'Use Familiar Routes'),
                    subtitle: _text(
                      '選擇已錄路線，先核對起點。',
                      'Choose a recorded walk and check its start.',
                    ),
                    icon: Icons.map_outlined,
                    onPressed: widget.onRecordedRoutes,
                  ),
              ],
            ),
          ),
          if (place != null && !hasTask)
            GuideStartAction(
              key: const ValueKey('outdoor-preview-start'),
              label: AppText(previewReady ? '開始導航' : '重新取得路線'),
              onPressed: !_canChooseDestination
                  ? null
                  : previewReady
                  ? _startLinkedTrip
                  : nav.retryPreview,
            ),
        ],
      ),
    );
  }
}

class _NavigationOutput implements CoordinatedSpeaker {
  _NavigationOutput(this.page);
  final _NavigationPageState page;
  @override
  Future<void> speak(String text) async {
    final proof = page._voiceOutput.currentPublicationProof;
    if (proof != null) await trySpeak(text, isCurrent: proof);
  }

  @override
  Future<bool> trySpeak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    var accepted = false;
    await page._outputSpeak(
      text,
      publicationCurrent: isCurrent,
      onReceipt: (value) => accepted = value,
    );
    return accepted;
  }

  @override
  Future<void> stop() {
    ++page._backendGeneration;
    return page._speaker.stop();
  }

  @override
  Future<List<String>> languages() => page._speaker.languages();
}
