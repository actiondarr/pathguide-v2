import 'dart:async';
import 'dart:convert';

import '../ui/guide_live_question.dart';
import '../ui/guide_scene_action.dart';
import '../ui/guide_scene_copy.dart';
import '../scene/scene_backend.dart' show SceneBackend;
import '../ui/app_theme.dart';
import '../ui/guide_design.dart';
import '../ui/guide_recognition_settings.dart';
import '../ui/guide_recognition_status.dart';
import '../ui/guide_reading.dart';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show mapEquals;

import '../ui/screen_reader.dart';
import '../l10n/app_language.dart';
import '../l10n/navigation_text.dart';
import '../navigation/navigation_camera_preview.dart';
import '../tts/announcer.dart';
import '../tts/speech_coordinator.dart';
import '../vision/platform_vision.dart';
import '../vision/camera_health.dart';
import '../vision/recognition_session.dart';
import '../vision/result_summary.dart';
import '../vision/vision_source.dart';
import '../route_memory/route_observation_source.dart';
import '../navigation/navigation_help.dart';
import '../navigation/route_speech.dart';
import '../settings/app_settings.dart';
import '../feedback/feedback_page.dart';
import '../feedback/feedback_trace.dart';
import '../tts/flutter_tts_speaker.dart';
import 'mall_camera.dart';
import 'mall_map.dart';
import 'mall_return_page.dart';
import 'mall_navigation.dart';
import 'mall_initial_localizer.dart';
import 'mall_recording.dart';
import 'mall_store.dart';
import 'mall_share_cloud.dart' show MallSnapshotAccess;
import 'mall_widgets.dart';

class MallGuidancePage extends StatefulWidget {
  const MallGuidancePage({
    super.key,
    required this.settings,
    required this.store,
    required this.saved,
    required this.startId,
    this.shopId,
    this.exitId,
    this.onExitVerified,
    this.previewBuilder,
    this.recognize = true,
    this.automaticStart = false,
    this.visionFactory,
    this.sharedCamera,
    this.sceneBackend,
    this.onEntranceVerified,
    this.arrivalCatalogGeneration,
    this.entranceProofCurrent,
    this.manualEntranceCheck = false,
    this.onMapInvalidatedExit,
    this.parentAccountScope,
    this.onFinished,
  }) : assert((shopId == null) != (exitId == null)),
       assert(exitId == null || onExitVerified != null),
       assert(
         !automaticStart ||
             (shopId != null && exitId == null && onEntranceVerified == null),
       );

  final AppSettings settings;
  final MallStore store;
  final MallSavedMap saved;
  // Keep the same account generation across a picker-to-guidance push. The
  // caller owns this optional scope; local routes never depend on it.
  final MallCloudAccountScope? parentAccountScope;
  final String startId;
  final String? shopId, exitId;

  /// Called only after a fresh distinct outward arrival and successful
  /// resource teardown. Immediately before pushing the next phase, consume
  /// the one-shot exit proof. Additional asynchronous reads may expire it.
  final Future<void> Function(
    BuildContext context,
    MallExit exit,
    bool Function() claimTransfer,
  )?
  onExitVerified;
  final WidgetBuilder? previewBuilder;
  final bool recognize;
  final bool automaticStart;
  final MallCamera? sharedCamera;
  final SceneBackend? sceneBackend;
  final VoidCallback? onEntranceVerified, onFinished;
  // Only applies until a shop selected at ordinary mall arrival physically
  // verifies the intended entrance. A preselected shop still uses its map.
  final int? arrivalCatalogGeneration;
  // An automatic outdoor check is a short-lived permission to examine this
  // entrance, not permission to present an indoor turn or declare arrival.
  // A user-requested manual camera check can omit the GPS witness.
  final bool Function()? entranceProofCurrent;
  final bool manualEntranceCheck;
  final ValueChanged<String>? onMapInvalidatedExit;
  final VisionSource Function(RouteObjectFeed)? visionFactory;

  @override
  State<MallGuidancePage> createState() => _MallGuidancePageState();
}

class _MallGuidancePageState extends State<MallGuidancePage>
    with WidgetsBindingObserver, RouteSpeech<MallGuidancePage> {
  late final MallSavedMap _saved = widget.saved;
  late MallNavigation _navigation = MallNavigation(
    _saved.map,
    startId: widget.startId,
    verifyEntrance: widget.onEntranceVerified != null,
    shopId: widget.shopId,
    exitId: widget.exitId,
  );
  late final _camera = widget.sharedCamera ?? MallCamera();
  late bool _autoSeeking = widget.automaticStart;
  MallInitialLocalizer? _initialLocator;
  String? _autoNotice, _replanNotice;
  bool _choosingAnchor = false, _choosingDestination = false;
  Route<dynamic>? _choiceRoute, _optionsRoute;

  void _dismissSharedChoices() {
    if (_saved.shareOrigin?.isCloud != true) return;
    final routes = [_optionsRoute, _choiceRoute];
    _optionsRoute = _choiceRoute = null;
    for (final route in routes) {
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    }
  }

  late final _feedback = FeedbackTrace(settings, 'indoorNavigation');
  bool _entered = false, _invalidRoute = false, _entryProofExpired = false;
  bool get _entranceProofCurrent =>
      _entered || widget.entranceProofCurrent?.call() != false;

  Future<bool> _verifyEntryProof() async {
    if (_entranceProofCurrent) return true;
    _entryProofExpired = true;
    await _stopForChangedMap();
    return false;
  }

  bool _startAnnounced = false;
  int _shareCheckTicket = 0;
  bool _shareReady = false;
  MallCloudAccountScope? _tripCloudAccount, _borrowedAccount;
  bool get _shareAccountCurrent =>
      _saved.shareOrigin?.isCloud != true ||
      (_tripCloudAccount?.valid == true &&
          _borrowedAccount?.valid != false &&
          widget.store.sameCloudReader(_saved));
  void _shareAccountChanged() {
    if (!_shareAccountCurrent) _loseShare();
  }

  String? _shareVerifiedUser, _shareCheckingUser;
  Duration? _shareVerifiedAt, _shareExpires;
  Duration? _shareCheckAt, _shareCheckExpires;
  Timer? _shareRenew, _shareDeadline, _shareTimeout;
  StreamSubscription<MallSnapshotAccess>? _shareSignals;
  Completer<bool>? _firstSignal;
  void _clearShareTimers() {
    _shareTimeout?.cancel();
    _shareRenew?.cancel();
    _shareDeadline?.cancel();
  }

  void _cancelShareCheck() {
    ++_shareCheckTicket;
    _clearShareTimers();
    _shareReady = false;
    _shareVerifiedUser = null;
    _shareVerifiedAt = _shareExpires = null;
    _clearShareAttempt();
    final pending = _firstSignal;
    _firstSignal = null;
    if (pending != null && !pending.isCompleted) pending.complete(false);
    final sub = _shareSignals;
    _shareSignals = null;
    if (sub != null) unawaited(sub.cancel());
  }

  void _loseShare([MallSnapshotAccess reason = MallSnapshotAccess.unverified]) {
    if (!mounted || _disposed || _invalidRoute) return;
    // Identity can change while the watch is deliberately paused in the
    // background. Permanently invalidate this trip now; speech waits until
    // the foreground again, and no restored UID can reopen an old snapshot.
    _shareStop = switch (reason) {
      MallSnapshotAccess.noAccess => t(
        '請停低。共享權限已失效，方向已停止。請聯絡分享者。',
        'Stop. Shared access is no longer valid. Directions stopped. Contact the sender.',
      ),
      MallSnapshotAccess.newerVersion => t(
        '請停低。路網已更新，方向已停止。請重新下載。',
        'Stop. This map changed. Directions stopped. Download the latest copy.',
      ),
      _ => t(
        '請停低。未能核對共享權限，方向已停止。請檢查網絡同帳戶。',
        'Stop. Cannot verify shared access. Directions stopped. Check your connection and account.',
      ),
    };
    unawaited(_stopForChangedMap());
  }

  // Timers schedule work but are NOT the authority. A native future can
  // complete before an already-due Timer callback is dispatched. The same
  // monotonic clock used by pose evidence fences that late receipt at every
  // real output/action boundary, even during a stalled event loop.
  bool _inShareWindow(Duration? start, Duration? end) {
    final now = _camera.now;
    return start != null && end != null && now >= start && now < end;
  }

  void _beginShareAttempt(String user, Duration limit) {
    _shareCheckingUser = user;
    _shareCheckAt = _camera.now;
    _shareCheckExpires = _shareCheckAt! + limit;
  }

  void _clearShareAttempt() {
    _shareCheckingUser = null;
    _shareCheckAt = _shareCheckExpires = null;
  }

  bool get _shareAttemptCurrent =>
      _shareAccountCurrent &&
      _shareCheckingUser != null &&
      _shareCheckingUser == widget.store.cloudUserId &&
      _inShareWindow(_shareCheckAt, _shareCheckExpires);

  bool get _shareSessionOK =>
      _saved.shareOrigin?.isCloud != true ||
      (_shareAccountCurrent &&
          _shareReady &&
          _shareVerifiedUser != null &&
          _shareVerifiedUser == widget.store.cloudUserId &&
          _inShareWindow(_shareVerifiedAt, _shareExpires) &&
          (_shareCheckExpires == null || _shareAttemptCurrent));

  bool get _shareNeedsStop =>
      _saved.shareOrigin?.isCloud == true &&
      !_invalidRoute &&
      (!_shareAccountCurrent ||
          (_shareReady && !_shareSessionOK) ||
          (_shareCheckExpires != null && !_shareAttemptCurrent));

  // An ordinary pending first verification is not a failed session, but an
  // expired/revoked receipt immediately stops it.
  bool _guardSharedAction() {
    if (_shareSessionOK) return true;
    if (_shareNeedsStop) _loseShare();
    return false;
  }

  void _armShareLease(int ticket) {
    _clearShareTimers();
    _clearShareAttempt();
    _shareVerifiedAt = _camera.now;
    _shareExpires = _shareVerifiedAt! + const Duration(seconds: 75);
    // Independent remote check once a minute while the foreground trip is
    // live. No late renewal can borrow the old grant or replace its end time.
    _shareRenew = Timer(const Duration(minutes: 1), () async {
      bool active() =>
          mounted &&
          !_disposed &&
          _foreground &&
          !_ending &&
          !_invalidRoute &&
          ticket == _shareCheckTicket;
      if (!active() || !_guardSharedAction()) return;
      final user = _shareVerifiedUser!;
      _beginShareAttempt(user, const Duration(seconds: 10));
      bool current() => active() && _shareSessionOK && _shareAttemptCurrent;
      try {
        _shareTimeout = Timer(const Duration(seconds: 10), () {
          if (active()) _loseShare();
        });
        await widget.store.recheckSharedTrip(_saved, stillCurrent: current);
        if (!current()) {
          if (active()) _loseShare();
          return;
        }
        _armShareLease(ticket);
      } catch (e) {
        if (active()) {
          _loseShare(
            e is MallSharedAccessFailure
                ? e.access
                : MallSnapshotAccess.unverified,
          );
        }
      }
    });
    _shareDeadline = Timer(const Duration(seconds: 75), () {
      if (ticket == _shareCheckTicket) _loseShare();
    });
  }

  String? _shareStop;
  String? _pendingStartSpeech;
  MallCue? _justEnteredWith, _justLeftLiftWith;
  String? _justLeftLiftFloor;
  String? _lastViewIssue;
  bool _viewBlocked = false;
  bool get _recognize => settings.recognitionForTrip(widget.recognize);
  bool _foreground = true;
  int _poseEpoch = 0, _arrivalEpoch = 0;
  late final StreamSubscription<void> _mapEvents;
  StreamSubscription<void>? _entryCatalogEvents;
  bool get _entryCatalogCurrent =>
      _entered ||
      widget.arrivalCatalogGeneration == null ||
      widget.arrivalCatalogGeneration == widget.store.catalogGeneration;
  final _pendingReads = <Completer<bool>, Timer>{};
  bool _disposed = false, _mapStopNeedsSpeech = false;
  late final SpeechCoordinator _voice = SpeechCoordinator(_IndoorOutput(this));
  late final _vision = RecognitionSession(
    createSource: () {
      final feed = _camera.objectFeed();
      return widget.visionFactory?.call(feed) ??
          PlatformVision(routeFeed: feed);
    },
    announcer: Announcer(
      speaker: _voice.channel(SpeechChannel.environment),
      minSpeakScore: settings.speakThreshold,
      allowsRoutine: () => _allowsRoutineObjects,
    ),
    speakObjects: () =>
        settings.objectSpeech && speechAllowed && _allowSceneObjectSpeech,
  );

  bool get _allowsRoutineObjects {
    if (!mounted ||
        !speechAllowed ||
        _invalidRoute ||
        !_shareSessionOK ||
        !_camera.running ||
        _viewBlocked ||
        _walkingWarning != null ||
        _stationaryScene ||
        _displayCue.hold != null) {
      return false;
    }
    return const {
          MallCueKind.located,
          MallCueKind.following,
          MallCueKind.recovered,
        }.contains(_displayCue.kind) &&
        _navigation.committedCueCurrentAt(_displayCue, _camera.now);
  }

  bool _allowSceneObjectSpeech = true;
  bool _stationaryScene = false;
  void _setStationaryScene(bool holding) {
    if (_disposed || !mounted || _ending || holding == _stationaryScene) return;
    _stationaryScene = holding;
    ++_guideCueEpoch;
    _guideAnswer = null;
    invalidateSpeech();
    unawaited(_voice.stopOwned(SpeechChannel.navigation));
    if (_invalidRoute) return; // a replaced map can never resume
    // Invalidate pending comparisons and all old pose votes. Keep the one
    // physical camera lease: it feeds the description, not walking decisions.
    _seekPosition();
    if (holding) {
      setState(() => _displayCue = _navigation.cue);
    } else if (_camera.running &&
        _foreground &&
        !_viewBlocked &&
        speechAllowed) {
      _refresh(force: true);
    } else {
      _navigation.cameraPaused();
      setState(() => _displayCue = _navigation.cue);
    }
  }

  bool _guideQuestionOpen = false;
  int _guideCueEpoch = 0;
  ({String text, bool Function() valid})? _routePublication;
  GuideQuestionAnswer? _guideAnswer;
  bool get _canAskGuide => guideQuestionReady(
    _vision,
    taskCurrent:
        !_invalidRoute &&
        !_stationaryScene &&
        _camera.running &&
        speechAllowed &&
        !_viewBlocked,
  );
  Future<void> _askGuide() async {
    if (_guideQuestionOpen || !_canAskGuide) return;
    _guideQuestionOpen = true;
    final cueEpoch = _guideCueEpoch;
    try {
      final answer = await askLiveGuideQuestion(
        context,
        session: _vision,
        settings: settings,
        voiceAvailable: Theme.of(context).platform == TargetPlatform.iOS,
        taskCurrent: () =>
            mounted &&
            _camera.running &&
            speechAllowed &&
            !_viewBlocked &&
            cueEpoch == _guideCueEpoch,
      );
      if (!mounted || answer == null || !answer.isCurrent()) return;
      setState(() => _guideAnswer = answer);
      await _voice
          .channel(SpeechChannel.environment)
          .trySpeak(answer.text, isCurrent: answer.isCurrent);
    } finally {
      _guideQuestionOpen = false;
    }
  }

  void _syncVision() {
    unawaited(
      _vision.setRunning(
        !_invalidRoute &&
            _recognize &&
            _camera.running &&
            speechAllowed &&
            !_viewBlocked,
      ),
    );
  }

  void _settingsChanged() {
    _vision.announcer.minSpeakScore = settings.speakThreshold;
    if (!settings.objectSpeech) {
      _vision.announcer.enabled = false;
      unawaited(_voice.stopOwned(SpeechChannel.environment));
    }
    setState(() {});
  }

  bool get _canAnnounceCameraNotice =>
      const {
        MallCueKind.located,
        MallCueKind.recovered,
        MallCueKind.checking,
      }.contains(_displayCue.kind) &&
      !_viewBlocked;

  String get _diagnosticCameraState =>
      _camera.viewIssue?.name ??
      (_camera.running && _vision.requested
          ? _vision.diagnosticCameraState
          : _camera.status.name);

  void _visionChanged() {
    if (mounted) _feedback.cameraState(_diagnosticCameraState);
    final notice = _vision.failureNotice;
    if (notice == null ||
        !speechAllowed ||
        !_camera.running ||
        !_canAnnounceCameraNotice) {
      return;
    }
    unawaited(
      _voice.speakStatus(
        appText(notice, settings.language),
        isCurrent: () =>
            mounted &&
            speechAllowed &&
            _camera.running &&
            _canAnnounceCameraNotice &&
            notice == _vision.failureNotice,
      ),
    );
  }

  @override
  Future<void> say(
    String message, {
    bool Function()? isCurrent,
    NavigationSpeechPriority priority = NavigationSpeechPriority.maneuver,
  }) async {
    if (!mounted || !speechAllowed || !_voice.canSpeakNavigation(priority)) {
      return;
    }
    final generation = ++_guideCueEpoch;
    final cue = _displayCue;
    final pose = _poseEpoch;
    final route = _saved.map.id, version = _saved.version;
    final invalidNotice = _invalidRoute && message == _invalidMessage;
    final actionable =
        cue.hold == MallHoldReason.verifiedOtherFloor ||
        const {
          MallCueKind.located,
          MallCueKind.following,
          MallCueKind.recovered,
          MallCueKind.lift,
          MallCueKind.arrived,
          MallCueKind.turn,
          MallCueKind.prepareTurn,
          MallCueKind.rerouted,
        }.contains(cue.kind);
    bool valid() =>
        mounted &&
        speechAllowed &&
        generation == _guideCueEpoch &&
        pose == _poseEpoch &&
        cue == _displayCue &&
        route == _saved.map.id &&
        version == _saved.version &&
        (invalidNotice ||
            (!_invalidRoute &&
                _entranceProofCurrent &&
                _entryCatalogCurrent &&
                (!actionable ||
                    (_entered &&
                        _camera.running &&
                        !_viewBlocked &&
                        _walkingWarning == null &&
                        _navigation.committedCueCurrentAt(
                          cue,
                          _camera.now,
                        ))))) &&
        (isCurrent?.call() ?? true);
    if (!valid()) return;
    _routePublication = (
      text: appText(message, settings.language),
      valid: valid,
    );
    await _voice.speakNavigation(message, priority: priority, isCurrent: valid);
  }

  bool _usingTts = false;
  Future<void> _stopOutput() async {
    if (!_usingTts) return;
    _usingTts = false;
    await stopSpeech();
  }

  @override
  void onSpeechSubmitted(String message, {required bool voiceOver}) {
    _usingTts = !voiceOver;
    if (voiceOver) _voice.protectScreenReaderCue(message);
    if (_pendingStartSpeech == message) _startAnnounced = true;
    _feedback.submitted(message, voiceOver: voiceOver);
  }

  void _sayCue(
    String message, {
    NavigationSpeechPriority priority = NavigationSpeechPriority.maneuver,
  }) {
    if (!_startAnnounced && _camera.running && !_invalidRoute) {
      final start = navigationStartText(
        _destinationName,
        floor: _saved.map.floors[_destinationFloor]?.label,
        language: settings.language,
        indoor: true,
        transfer: widget.onEntranceVerified != null,
      );
      message = '$start $message';
      _pendingStartSpeech = message;
    }
    unawaited(say(message, priority: priority));
  }

  Future<bool> _output(
    String text, {
    required bool Function() producerCurrent,
  }) async {
    // Capture the immutable producer/owner receipt before any asynchronous
    // native audio setup. A late object, scene or AI response must not borrow
    // authority from the current navigation or a newer producer.
    final producerProof = _voice.currentPublicationProof;
    if (producerProof == null || !mounted || !speechAllowed) return false;
    final navigationOutput = _voice.owner == SpeechChannel.navigation;
    final publication = navigationOutput ? _routePublication : null;
    final epoch = _poseEpoch;
    final invalid = _invalidRoute;
    bool valid() =>
        mounted &&
        speechAllowed &&
        producerProof() &&
        producerCurrent() &&
        epoch == _poseEpoch &&
        invalid == _invalidRoute &&
        (!_invalidRoute || text == _invalidMessage) &&
        (!navigationOutput ||
            (publication != null &&
                _voice.owner == SpeechChannel.navigation &&
                publication.text == text &&
                publication.valid()));
    if (!valid()) return false;
    _usingTts = !MediaQuery.accessibleNavigationOf(context);
    // Shared RouteSpeech rechecks this combined receipt at the actual
    // native TTS/VoiceOver boundary and reports whether it submitted.
    return speakBoundRouteMessage(text, isCurrent: valid);
  }

  late final Map<String, Uint8List> _references;
  late final Map<String, Uint8List> _entranceImages;
  @override
  late final FlutterTtsSpeaker routeSpeaker;
  late MallCue _displayCue;
  MallRecoveryStep _displayRecoveryStep = MallRecoveryStep.initial;
  late Timer _timer;
  bool _helpOpen = false;
  Future<bool>? _helpStop;
  final _recoveryFocus = FocusNode(debugLabel: 'indoor guidance recovery');
  bool _polling = false, _wasRunning = false, _ending = false, _reading = false;
  String? _walkingStatus;
  @override
  bool get speechAllowed =>
      (_shareSessionOK || _invalidRoute) &&
      !_helpOpen &&
      !_ending &&
      !_exitTransferring &&
      !_committingArrival &&
      !_choosingAnchor &&
      !_choosingDestination &&
      _foreground;
  AppSettings get settings => widget.settings;
  bool get _outward => _navigation.isOutward;
  MallExit? get _exit => _saved.map.exits[_navigation.exitId];
  String get _destinationName => !_shareSessionOK
      ? t('共享路網', 'Shared map')
      : _outward
      ? t(
          '出口：${_saved.map.exitName(_navigation.exitId!)!}',
          'Exit: ${_saved.map.exitName(_navigation.exitId!)!}',
        )
      : _saved.map.shops[_navigation.shopId]!.name;
  String get _destinationFloor => _outward
      ? _saved.map.anchorNode(_exit!.arrivalSegmentId)!.floorId
      : _saved.map.shops[_navigation.shopId]!.floorId;
  bool _exitTransferring = false;
  String? _exitNotice, _arrivalActionNotice;
  String t(String zh, String en) => mallText(settings, zh, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _displayCue = _navigation.cue;
    _mapEvents = widget.store
        .invalidations(_saved)
        .listen(
          (_) => unawaited(_stopForChangedMap()),
          onError: (Object _) => unawaited(_stopForChangedMap()),
        );
    if (widget.arrivalCatalogGeneration != null) {
      _entryCatalogEvents = widget.store.catalogChanges.listen((_) {
        if (!_entryCatalogCurrent) unawaited(_stopForChangedMap());
      });
    }
    final features = {
      for (final view in _saved.views) view.viewId: view.featureSha,
    };
    _references = {
      for (final id in _navigation.referenceIds)
        id: _saved.media[features[id]]!,
    };
    if (_autoSeeking) _initialLocator = MallInitialLocalizer(_saved.map);
    final doorViews = {
      for (final edge in _saved.map.segments.values) ...[
        edge.approachViewId,
        ...edge.intermediateViewIds,
      ],
      for (final anchor in {
        ..._saved.map.starts.keys,
        ..._saved.map.segments.keys,
      })
        _saved.map.anchorView(anchor)!,
      if (widget.onEntranceVerified != null || _outward)
        _saved.map.anchorView(widget.startId)!,
      for (final lift in _saved.map.lifts.values)
        if (lift.exitId != null) _saved.map.anchorView(lift.exitId!)!,
      if (_exit case final exit?)
        _saved.map.segments[exit.arrivalSegmentId]!.endViewId
      else
        for (final edgeId in _saved.map.shops[widget.shopId]!.entrances.keys)
          _saved.map.segments[edgeId]!.endViewId,
    };
    _entranceImages = {
      for (final v in _saved.views)
        if (doorViews.contains(v.viewId)) v.viewId: _saved.media[v.imageSha]!,
    };
    routeSpeaker = FlutterTtsSpeaker(
      cantoneseOnly: settings.language == AppLanguage.chinese,
      language: settings.language,
      speechRate: settings.speechSpeed.rate,
      onPlaybackEvent: _feedback.playback,
    );
    settings.addListener(_settingsChanged);
    _vision.addListener(_visionChanged);
    _camera.addListener(_cameraChanged);
    if (_saved.shareOrigin?.isCloud == true) {
      _tripCloudAccount = widget.store.cloudAccountScope()
        ..addListener(_shareAccountChanged);
      _borrowedAccount = widget.parentAccountScope;
      if (_borrowedAccount?.valid == true) {
        _borrowedAccount!.addListener(_shareAccountChanged);
      }
    }
    _timer = Timer.periodic(const Duration(milliseconds: 800), (_) => _poll());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void didUpdateWidget(MallGuidancePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.saved.map.id != _saved.map.id ||
        widget.saved.version != _saved.version ||
        widget.saved.revision != _saved.revision ||
        !mapEquals(widget.saved.catalogClosures, _saved.catalogClosures) ||
        !identical(oldWidget.store, widget.store) ||
        (_saved.shareOrigin?.isCloud == true &&
            !identical(
              oldWidget.parentAccountScope,
              widget.parentAccountScope,
            ))) {
      unawaited(_stopForChangedMap());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _borrowedAccount?.removeListener(_shareAccountChanged);
    _tripCloudAccount?.dispose();
    _cancelShareCheck();
    unawaited(_mapEvents.cancel());
    unawaited(_entryCatalogEvents?.cancel());
    for (final item in _pendingReads.entries) {
      item.value.cancel();
      if (!item.key.isCompleted) item.key.complete(false);
    }
    _pendingReads.clear();
    _feedback.dispose();
    _recoveryFocus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _timer.cancel();
    _ending = true;
    settings.removeListener(_settingsChanged);
    _vision.removeListener(_visionChanged);
    _vision.dispose();
    _camera.removeListener(_cameraChanged);
    _camera.dispose();
    unawaited(_voice.stop());
    super.dispose();
  }

  Future<bool> _recheckSharedTrip() async {
    if (_saved.shareOrigin?.isCloud != true) return true;
    if (!_foreground || _ending || _invalidRoute || _disposed) return false;
    if (!_shareAccountCurrent) {
      _loseShare();
      return false;
    }
    _cancelShareCheck();
    if (mounted) setState(() {});
    final ticket = _shareCheckTicket;
    final user = widget.store.cloudUserId;
    bool active() =>
        mounted &&
        !_disposed &&
        ticket == _shareCheckTicket &&
        _foreground &&
        !_invalidRoute;
    if (user == null) {
      _loseShare();
      return false;
    }
    _beginShareAttempt(user, const Duration(seconds: 12));
    bool current() => active() && !_ending && _shareAttemptCurrent;
    final ready = _firstSignal = Completer<bool>();
    void failed([Object? error]) {
      if (active()) _loseShare();
    }

    try {
      _shareSignals = widget.store
          .watchSharedTrip(_saved)
          .listen(
            (access) {
              if (!active()) return;
              if (access != MallSnapshotAccess.allowed ||
                  widget.store.cloudUserId != user) {
                _loseShare(
                  access == MallSnapshotAccess.allowed
                      ? MallSnapshotAccess.unverified
                      : access,
                );
              } else if (!ready.isCompleted) {
                if (!current()) {
                  if (!_ending) _loseShare();
                } else {
                  ready.complete(true);
                }
              } else if (_shareNeedsStop) {
                _loseShare();
              }
            },
            onDone: failed,
            onError: failed,
          );
      // Neither a local download nor the revision signal grants a trip.
      // Both checks must belong to this foreground attempt.
      _shareTimeout = Timer(const Duration(seconds: 12), failed);
      final verified = await Future.wait<bool>([
        ready.future,
        widget.store
            .recheckSharedTrip(_saved, stillCurrent: current)
            .then((_) => true),
      ], eagerError: true);
      if (!current() || !verified.every((v) => v)) {
        if (active() && !_ending) _loseShare();
        return false;
      }
    } catch (e) {
      if (active() && !_ending) {
        _loseShare(
          e is MallSharedAccessFailure
              ? e.access
              : MallSnapshotAccess.unverified,
        );
      }
      return false;
    }
    if (user != widget.store.cloudUserId) {
      _loseShare();
      return false;
    }
    _shareVerifiedUser = user;
    _shareReady = true;
    _armShareLease(ticket);
    if (mounted) setState(() {});
    return true;
  }

  Future<void> _start() async {
    if (_exitTransferring || _invalidRoute || _ending) return;
    if (_shareNeedsStop) {
      _loseShare();
      return;
    }
    if (_shareAttemptCurrent && !_shareReady) return;
    if (_saved.shareOrigin?.isCloud == true && !await _recheckSharedTrip()) {
      return;
    }
    if (!await _verifyEntryProof() || !_guardSharedAction()) return;
    _exitNotice = _arrivalActionNotice = null;
    await _camera.start(_saved.map.id, _saved.version, walking: true);
    if (!mounted ||
        _ending ||
        _invalidRoute ||
        !_shareSessionOK ||
        !await _verifyEntryProof() ||
        !_shareSessionOK) {
      if (_shareNeedsStop) _loseShare();
      return;
    }
    if (!_camera.running) {
      final status = mallCameraStatus(settings, _camera.status);
      if (status != null) await say(status);
      return;
    }
    _wasRunning = true;
    _syncVision();
    _seekPosition(restartCamera: true);
    _walkingStatus = null;
    _refresh(force: true);
  }

  void _seekPosition({bool restartCamera = false}) {
    if (!_guardSharedAction()) return;
    ++_poseEpoch;
    _initialLocator?.reset();
    _autoNotice = null;
    _navigation.seekPosition(restartCamera: restartCamera, now: _camera.now);
  }

  void _cameraChanged() {
    if (!mounted) return;
    if (_invalidRoute) {
      setState(() {});
      return;
    }
    _feedback.cameraState(_diagnosticCameraState);
    final previousIssue = _lastViewIssue;
    _lastViewIssue = _camera.viewIssue?.name;
    if (_wasRunning && !_camera.running && !_ending) {
      _initialLocator?.reset();
      _navigation.cameraPaused();
      _refresh();
    }
    if (_camera.running && _camera.viewBlocked && !_viewBlocked && !_ending) {
      _viewBlocked = true;
      _initialLocator?.reset();
      _navigation.cameraPaused();
      unawaited(_voice.stop());
      _refresh(force: true);
    } else if (_camera.running &&
        _viewBlocked &&
        _camera.viewBlocked &&
        !_ending &&
        previousIssue != _lastViewIssue) {
      _refresh(force: true);
    } else if (_camera.running &&
        !_camera.viewBlocked &&
        _viewBlocked &&
        !_ending) {
      _viewBlocked = false;
      // New position/facing evidence must be captured after this recovery.
      _seekPosition();
      _refresh(force: true);
    } else if (!_camera.running) {
      _viewBlocked = false;
    }
    _wasRunning = _camera.running;
    _syncVision();
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Even if iOS returns directly from inactive to resumed, an arrival
    // action started before the interruption cannot commit afterwards.
    if (state != AppLifecycleState.resumed) ++_arrivalEpoch;
    if (state == AppLifecycleState.inactive) return;
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _cancelShareCheck();
      _dismissSharedChoices();
      ++_poseEpoch;
      invalidateSpeech();
      _initialLocator?.reset();
      _navigation.cameraPaused();
      _refresh();
      unawaited(_voice.stop());
      _syncVision();
    }
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_checkOnResume());
    }
  }

  Future<void> _checkOnResume() async {
    if (_invalidRoute) {
      _announceMapStopIfReady();
      return;
    }
    if (_saved.shareOrigin?.isCloud == true && !await _recheckSharedTrip()) {
      return;
    }
    if (!await _verifyPublishedMap()) return;
    if (mounted &&
        _foreground &&
        _displayCue.kind == MallCueKind.cameraPaused) {
      focusGuidanceRecovery(_recoveryFocus);
      unawaited(say(_message(_displayCue)));
    }
  }

  String? get _walkingWarning => switch (_walkingStatus) {
    'denied' => t(
      '步行訊號未能使用，導航已暫停。請喺設定允許動作與健身，再重新確認位置，或返回。',
      'Guidance paused. Allow Motion & Fitness in Settings, then recheck your position, or go back.',
    ),
    'unavailable' => t(
      '步行訊號未能使用，導航已暫停。可暫停再開相機重試，或返回。',
      'Walking data unavailable. Guidance paused. Restart the camera to retry, or go back.',
    ),
    'pending' => t(
      '等候動作與健身授權，暫時未能導航。',
      'Waiting for Motion & Fitness permission. Guidance paused.',
    ),
    _ => null,
  };

  Future<void> _poll() async {
    if (_shareNeedsStop) {
      _loseShare();
      return;
    }
    if (mounted && !_invalidRoute && !_entranceProofCurrent) {
      await _verifyEntryProof();
      return;
    }
    if (!mounted ||
        _stationaryScene ||
        !_shareSessionOK ||
        !_foreground ||
        !_camera.running ||
        _ending ||
        _exitTransferring ||
        _choosingAnchor ||
        _choosingDestination ||
        _invalidRoute) {
      return;
    }
    if (_walkingWarning == null && !_viewBlocked) {
      _navigation.tick(_camera.now);
      _refresh();
    }
    if (_polling) return;
    _polling = true;
    final generation = _camera.generation;
    final epoch = _poseEpoch;
    bool active() =>
        mounted &&
        !_ending &&
        _foreground &&
        !_invalidRoute &&
        !_choosingAnchor &&
        !_choosingDestination &&
        !_helpOpen &&
        !_stationaryScene &&
        !_exitTransferring &&
        !_viewBlocked &&
        _camera.running &&
        generation == _camera.generation &&
        epoch == _poseEpoch &&
        _shareSessionOK;
    try {
      final result = await _camera.observe(
        _references,
        entranceImages: _entranceImages,
        hasSigns: _navigation.hasSigns,
        verifyingFloor: _navigation.requiresFloorText || _autoSeeking,
        rejectFloorEvidence: _autoSeeking
            ? null
            : _navigation.rejectsFloorEvidence,
      );
      if (!active()) return;
      // Check the current store even without an image while a cue can direct
      // the user, for unavailable storage or writers outside this isolate.
      if (result == null) {
        if (_displayCue.direction != null ||
            _displayCue.kind == MallCueKind.following ||
            _displayCue.hold == MallHoldReason.verifiedOtherFloor ||
            _displayCue.kind == MallCueKind.lift ||
            _displayCue.kind == MallCueKind.arrived) {
          await _verifyPublishedMap();
        }
        return;
      }
      final previousWarning = _walkingWarning;
      final status = switch (result.walkingStatus) {
        'available' || 'pending' || 'denied' => result.walkingStatus,
        _ => 'unavailable',
      };
      if (_walkingStatus != status) {
        setState(() => _walkingStatus = status);
      }
      if (_walkingWarning != previousWarning) {
        _seekPosition();
        _refresh(force: true);
        return;
      }
      if (_walkingWarning != null) return;
      // All real pose paths, including ordinary observation and recovery,
      // must use the active map. Recheck the actual frame after this await.
      if (!await _verifyPublishedMap() || !active()) return;
      if (!await _camera.observationStillCurrent(
            result.frame,
            result.observation.capturedAt,
          ) ||
          !active()) {
        return;
      }
      if (!_entranceProofCurrent) {
        await _verifyEntryProof();
        return;
      }
      if (!active()) return;
      if (_autoSeeking) {
        final located = _initialLocator?.observe(
          result.observation,
          now: _camera.now,
        );
        if (located == null) return;
        if (_camera.now - located.first.capturedAt >
            MallNavigation.maximumFrameAge) {
          return;
        }
        // Retain only verified legal routes; position is not the destination.
        if (_saved.map.itinerary(located.anchorId, _navigation.shopId!) ==
            null) {
          _autoNotice = t(
            '已辨認錄製位置，但未有通往目的地嘅已核對路線。可按「選擇我身處嘅位置」，或請同行者協助。',
            'Recorded position matched, but no verified route leads to the destination. Tap “Choose my known location” or ask a companion.',
          );
          _refresh(force: true);
          return;
        }
        final candidate = MallNavigation(
          _saved.map,
          startId: located.anchorId,
          shopId: _navigation.shopId,
          requireStationaryStart: true,
        );
        candidate.observe(located.first, now: _camera.now);
        candidate.observe(located.second, now: _camera.now);
        if (!candidate.confirmedStart) return;
        _navigation = candidate;
        _autoSeeking = false;
        _initialLocator = null;
        _autoNotice = null;
        _entered = true;
        _refresh(force: true);
        return;
      }
      final oldShop = _navigation.shopId;
      final liftFloor = _navigation.liftTargetFloorId;
      _navigation.observe(result.observation, now: _camera.now);
      if (liftFloor != null &&
          !_navigation.checkingLift &&
          _navigation.confirmedStart) {
        _justLeftLiftWith = _navigation.cue;
        _justLeftLiftFloor = _saved.map.floors[liftFloor]?.label;
      }
      if (!_navigation.requiresStationaryAnchor) _replanNotice = null;
      if (oldShop != _navigation.shopId) {
        _startAnnounced = false;
        _pendingStartSpeech = null;
        _replanNotice = null;
        if (_navigation.shopId case final shop?) {
          unawaited(
            settings.rememberIndoorDestination(
              jsonEncode([_saved.map.id, shop]),
            ),
          );
        }
      }
      if (!_entered && _navigation.confirmedStart) {
        if (!_entranceProofCurrent) {
          await _verifyEntryProof();
          return;
        }
        _entered = true;
        if (widget.onEntranceVerified != null) {
          _justEnteredWith = _navigation.cue;
        }
        widget.onEntranceVerified?.call();
      }
      _refresh();
      if (_exit case final exit?
          when result.observation.alignedEntranceView ==
                  _saved.map.segments[exit.arrivalSegmentId]!.endViewId &&
              _navigation.exitConfirmed(_camera.now)) {
        await _transferExit(result.frame, result.observation.capturedAt);
      }
    } finally {
      _polling = false;
    }
  }

  Future<bool> _mapStillCurrent() {
    if (!mounted || _disposed || _invalidRoute || !_shareSessionOK) {
      return Future.value(false);
    }
    final result = Completer<bool>();
    void finish(bool value) {
      _pendingReads.remove(result)?.cancel();
      if (!result.isCompleted) {
        result.complete(
          value &&
              _shareSessionOK &&
              !_invalidRoute &&
              !_disposed &&
              _entryCatalogCurrent,
        );
      }
    }

    _pendingReads[result] = Timer(
      MallNavigation.positionValidity,
      () => finish(false),
    );
    unawaited(
      Future.sync(() => widget.store.isCurrent(_saved))
          .then(finish, onError: (Object _) => finish(false)),
    );
    return result.future;
  }

  Future<bool> _verifyPublishedMap() async {
    if (!mounted || _invalidRoute || _ending || !await _verifyEntryProof()) {
      return false;
    }
    final current = await _mapStillCurrent();
    if (!mounted || _invalidRoute || _ending || !await _verifyEntryProof()) {
      return false;
    }
    if (current && _shareSessionOK) return true;
    if (_shareNeedsStop) {
      _loseShare();
      return false;
    }
    await _stopForChangedMap();
    return false;
  }

  void _announceMapStopIfReady() {
    if (!mounted || !_mapStopNeedsSpeech || !speechAllowed) return;
    _mapStopNeedsSpeech = false;
    unawaited(say(_invalidMessage));
  }

  Future<void> _stopForChangedMap() async {
    if (!mounted || _disposed) return;
    if (_invalidRoute) {
      _announceMapStopIfReady();
      return;
    }
    // Set the latch and withdraw every queued cue synchronously BEFORE
    // waiting for camera/voice teardown. A late good read cannot reopen it.
    ++_poseEpoch;
    invalidateSpeech();
    _invalidRoute = true;
    _cancelShareCheck();
    _dismissSharedChoices();
    _mapStopNeedsSpeech = true;
    if (_ending) return;
    _guideAnswer = null;
    _initialLocator?.reset();
    _navigation.cameraPaused();
    setState(() => _displayCue = _navigation.cue);
    ++_guideCueEpoch;
    final stoppedVoice = _voice.stop();
    final stoppedVision = _vision.setRunning(false);
    final stoppedCamera = _camera.stop();
    await stoppedVoice;
    _announceMapStopIfReady();
    await Future.wait([stoppedVision, stoppedCamera]);
  }

  Future<String?> _chooseRecordedLocation({
    required String title,
    required String explanation,
    required List<(String, String)> choices,
  }) async {
    if (!_guardSharedAction()) return null;
    final route = MaterialPageRoute<String>(
      fullscreenDialog: true,
      builder: (page) => Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(page).textTheme.headlineSmall,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(explanation),
                    for (final (id, label) in choices)
                      ListTile(
                        title: Text(label),
                        onTap: () {
                          if (_guardSharedAction()) Navigator.pop(page, id);
                        },
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(page),
                    child: Text(t('取消', 'Cancel')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    _choiceRoute = route;
    try {
      return await Navigator.of(context).push<String>(route);
    } finally {
      if (identical(_choiceRoute, route)) _choiceRoute = null;
    }
  }

  Future<void> _chooseKnownAnchor() async {
    if (!_guardSharedAction() ||
        !_autoSeeking ||
        _choosingAnchor ||
        _ending ||
        _invalidRoute ||
        _navigation.shopId == null ||
        _outward ||
        widget.onEntranceVerified != null) {
      return;
    }
    final destination = _navigation.shopId!;
    _initialLocator?.reset();
    setState(() => _choosingAnchor = true);
    await _voice.stop();
    if (!mounted) return;
    if (!_guardSharedAction()) {
      setState(() => _choosingAnchor = false);
      return;
    }
    final anchors = _saved.map.startingApproaches
        .where((anchor) => _saved.map.itinerary(anchor, destination) != null)
        .toList(growable: false);
    final chosen = await _chooseRecordedLocation(
      title: t('選擇我身處嘅位置', 'Choose my known location'),
      explanation: t(
        '請同行者核對實際位置同面向；選擇後仍需重新拍攝核對。',
        'Ask a companion to confirm the actual position and facing. Fresh images are still required.',
      ),
      choices: [
        for (final anchor in anchors)
          (anchor, mallStartLabel(settings, _saved.map, anchor)),
      ],
    );
    if (!mounted) return;
    final current = await _mapStillCurrent();
    if (!mounted) return;
    setState(() => _choosingAnchor = false);
    if (!current || _invalidRoute || !_guardSharedAction()) {
      await _stopForChangedMap();
      return;
    }
    if (chosen != null && anchors.contains(chosen) && !_ending && _foreground) {
      _navigation = MallNavigation(
        _saved.map,
        startId: chosen,
        shopId: destination,
        requireStationaryStart: true,
      );
      _autoSeeking = false;
      _initialLocator = null;
    }
    _seekPosition();
    _refresh(force: true);
  }

  bool get _canReplan =>
      _shareSessionOK &&
      _foreground &&
      !_outward &&
      widget.onEntranceVerified == null &&
      !_autoSeeking &&
      !_navigation.checkingLift &&
      _navigation.currentAnchorId != null &&
      !_ending &&
      !_invalidRoute &&
      !_choosingDestination &&
      !_choosingAnchor;

  Future<void> _changeDestination() async {
    if (!_guardSharedAction() ||
        !_canReplan ||
        _navigation.pendingShopId != null) {
      return;
    }
    final old = _navigation.shopId!;
    setState(() => _choosingDestination = true);
    _navigation.cameraPaused();
    _refresh(force: true);
    await _voice.stop();
    if (!mounted) return;
    if (!_guardSharedAction()) {
      setState(() => _choosingDestination = false);
      return;
    }
    final chosen = await _chooseRecordedLocation(
      title: t('更改目的地', 'Change destination'),
      explanation: t(
        '方向已暫停。揀新店舖後要重新核對目前位置；取消則保留原目的地。',
        'Directions paused. A new destination needs a fresh position check. Cancel to keep your original destination.',
      ),
      choices: [
        for (final shop in _saved.map.shops.values)
          if (shop.id != old)
            (
              shop.id,
              '${shop.name} · ${_saved.map.floors[shop.floorId]!.label}',
            ),
      ],
    );
    if (!mounted) return;
    final current = await _mapStillCurrent();
    if (!mounted) return;
    setState(() => _choosingDestination = false);
    if (!current || _invalidRoute || !_guardSharedAction()) {
      await _stopForChangedMap();
      return;
    }
    if (_ending ||
        !_foreground ||
        !_camera.running ||
        _viewBlocked ||
        chosen == null) {
      _navigation.cancelReplan(now: _camera.now);
      _replanNotice = null;
    } else if (!_navigation.beginReplan(
      _navigation.effectiveMap,
      destinationId: chosen,
      now: _camera.now,
    )) {
      _navigation.cancelReplan(now: _camera.now);
      _replanNotice = t(
        '未有去新目的地嘅已核實開放路線。保留原目的地，重新核對位置後先恢復。',
        'No verified open route to the new destination. Keeping the original destination; rechecking position before resuming.',
      );
    } else {
      _replanNotice = null;
    }
    _refresh(force: true);
  }

  Future<void> _transferExit(RouteKeyframe frame, Duration capturedAt) async {
    final exit = _exit;
    final callback = widget.onExitVerified;
    bool foregroundRoute() =>
        mounted &&
        _foreground &&
        !_ending &&
        !_invalidRoute &&
        _shareSessionOK &&
        !_helpOpen &&
        ModalRoute.of(context)?.isCurrent == true;
    if (exit == null ||
        callback == null ||
        _exitTransferring ||
        !foregroundRoute() ||
        !_camera.running ||
        _viewBlocked ||
        !_navigation.exitConfirmed(_camera.now)) {
      return;
    }
    final generation = _camera.generation, transferPose = _poseEpoch;
    bool currentBeforeStop() =>
        foregroundRoute() &&
        _camera.running &&
        !_viewBlocked &&
        generation == _camera.generation &&
        transferPose == _poseEpoch &&
        _navigation.exitConfirmed(_camera.now);
    setState(() => _exitTransferring = true);
    try {
      if (!await _verifyPublishedMap() || !foregroundRoute()) return;
      if (!currentBeforeStop() ||
          !await _camera.observationStillCurrent(frame, capturedAt) ||
          !currentBeforeStop()) {
        return;
      }

      // Release both shared frame consumer and speech before the camera lease.
      // If we cannot release any owner, never start the next phase.
      await Future.wait([_voice.stop(), _vision.setRunning(false)]);
      if (!currentBeforeStop() ||
          !await _camera.observationStillCurrent(frame, capturedAt) ||
          !currentBeforeStop()) {
        return;
      }
      _navigation.cameraPaused();
      _refresh();
      final stopped = await _camera.stop(reason: RouteCaptureStatus.paused);
      if (!stopped ||
          !foregroundRoute() ||
          _camera.running ||
          _camera.now < capturedAt ||
          _camera.now - capturedAt > MallNavigation.maximumFrameAge) {
        _exitNotice = t(
          '未能安全接續戶外。請重新定位並繼續。',
          'Outdoor transfer could not be verified. Recheck position and resume.',
        );
        return;
      }
      // A successful intentional stop changes the camera generation. Keep
      // that exact stopped generation; further restarts, pauses, a background
      // round trip or map invalidations cannot renew the original proof.
      final stoppedGeneration = _camera.generation;
      bool proofCurrent() =>
          foregroundRoute() &&
          transferPose == _poseEpoch &&
          stoppedGeneration == _camera.generation &&
          _camera.status == RouteCaptureStatus.paused &&
          !_camera.running &&
          _camera.now >= capturedAt &&
          _camera.now - capturedAt <= MallNavigation.maximumFrameAge;
      bool consumed = false;
      bool claimTransfer() {
        if (!_guardSharedAction() || consumed || !proofCurrent()) return false;
        consumed = true;
        return true;
      }

      // The map may have changed while waiting for resource release. Never
      // transfer a stale gate or blocked path, even if camera stop succeeded.
      if (!await _verifyPublishedMap()) return;
      if (!proofCurrent()) {
        _exitNotice = t(
          '出口核對已過期。請重新定位並繼續。',
          'Exit verification expired. Recheck position and resume.',
        );
        return;
      }
      // The return picker rechecks its actual map/recording on disk. It must
      // claim this original proof synchronously at its final Navigator.push,
      // not merely at the beginning of its asynchronous callback.
      if (!mounted) return;
      await callback(context, exit, claimTransfer);
      if (mounted) {
        _exitNotice = t(
          '已保留返程。請重新確認出口位置及面向，再接續戶外。',
          'Return trip retained. Recheck exit position and facing before continuing outdoors.',
        );
      }
    } catch (_) {
      if (mounted) {
        _navigation.cameraPaused();
        _refresh();
        await _camera.stop(reason: RouteCaptureStatus.paused);
        _exitNotice = t(
          '接續未完成。請重新定位並繼續。',
          'Transfer incomplete. Recheck position and resume.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _exitTransferring = false);
        _announceMapStopIfReady();
        if (_exitNotice != null && foregroundRoute()) {
          focusGuidanceRecovery(_recoveryFocus);
          unawaited(say(_exitNotice!));
        }
        _syncVision();
      }
    }
  }

  Future<void> _repeatGuidance() async {
    if (_ending) return;
    if (!_invalidRoute && !_guardSharedAction()) return;
    const request = NavigationSpeechPriority.request;
    if (_stationaryScene && !_invalidRoute) {
      await say(
        guideSceneHoldMessage(settings.language == AppLanguage.english),
        priority: request,
      );
      return;
    }
    if (_invalidRoute) {
      _mapStopNeedsSpeech = false;
      unawaited(
        say(_invalidMessage, priority: NavigationSpeechPriority.safety),
      );
      return;
    }
    if (_camera.running && (_viewBlocked || _walkingWarning != null)) {
      await say(_message(_displayCue), priority: request);
      return;
    }
    final epoch = _poseEpoch;
    // A stop/wait message is safe to repeat immediately. A location,
    // arrival, lift or walking instruction must verify the published map.
    const actionable = {
      MallCueKind.located,
      MallCueKind.following,
      MallCueKind.recovered,
      MallCueKind.lift,
      MallCueKind.arrived,
      MallCueKind.turn,
      MallCueKind.prepareTurn,
      MallCueKind.rerouted,
    };
    if ((actionable.contains(_displayCue.kind) ||
            _displayCue.hold == MallHoldReason.verifiedOtherFloor) &&
        (!await _verifyPublishedMap() ||
            !mounted ||
            epoch != _poseEpoch ||
            !speechAllowed)) {
      return;
    }
    String? status;
    if (_camera.running) {
      if (_walkingWarning == null && !_viewBlocked) {
        _navigation.tick(_camera.now);
      }
      if (_navigation.cue != _displayCue) {
        _refresh();
        return;
      }
    } else {
      status = _camera.status == RouteCaptureStatus.paused
          ? _pausedHint
          : mallCameraStatus(settings, _camera.status);
    }
    unawaited(say(status ?? _message(_displayCue), priority: request));
  }

  void _pauseForHelp() {
    _helpOpen = true;
    ++_poseEpoch;
    invalidateSpeech();
    unawaited(_voice.stop());
    _navigation.cameraPaused();
    _refresh();
    _helpStop = _camera.stop(reason: RouteCaptureStatus.paused);
  }

  String get _pausedHint => t(
    '相機已暫停。請停低，按「重新定位並繼續」重新核對位置同面向。',
    'Camera paused. Stop and tap “Recheck position and resume” to verify your position and facing.',
  );

  void _closeHelp() {
    _helpOpen = false;
    final ticket = speechEpoch;
    final stopped = _helpStop;
    _helpStop = null;
    // Let the underlying route regain focus and wait for the camera stop
    // acknowledgement. A newer interaction supersedes this announcement.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await stopped;
      if (!mounted ||
          _ending ||
          _helpOpen ||
          _camera.running ||
          ticket != speechEpoch ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      focusGuidanceRecovery(_recoveryFocus);
      _repeatGuidance();
    });
  }

  void _refresh({bool force = false}) {
    _vision.announcer.recheckRoutinePermission();
    final next = _navigation.cue;
    if (next != _justEnteredWith) _justEnteredWith = null;
    if (next != _justLeftLiftWith) _justLeftLiftWith = null;
    final wait = _navigation.recoveryStepAt(_camera.now);
    if (!mounted ||
        (!force && next == _displayCue && wait == _displayRecoveryStep)) {
      return;
    }
    _feedback.context = {
      'state': next.kind.name,
      'camera': _diagnosticCameraState,
      if (_navigation.passageToReport != null)
        'segment': _navigation.passageToReport,
    };
    _feedback.event('state');
    ++_guideCueEpoch;
    final oldCue = _displayCue;
    // The notice describes one cue only. Do not let a rechecked-door notice
    // survive another recheck, pause, or withdrawal into the accessible tree.
    if (oldCue != next) _arrivalActionNotice = null;
    if (oldCue.kind == MallCueKind.arrived && oldCue != next) ++_arrivalEpoch;
    final oldDirection = oldCue.direction;
    setState(() {
      _displayCue = next;
      _displayRecoveryStep = wait;
    });
    final withdrawn =
        (oldCue.kind == MallCueKind.arrived ||
            oldCue.kind == MallCueKind.following ||
            oldDirection != null) &&
        (next.kind == MallCueKind.lost ||
            next.kind == MallCueKind.checkExit ||
            next.kind == MallCueKind.checkingEntrance ||
            next.hold == MallHoldReason.floorConflict ||
            next.hold == MallHoldReason.rechecking);
    if (withdrawn) {
      // Reject an already queued native publication and interrupt previously
      // submitted navigation speech before announcing the new stop.
      invalidateSpeech();
      unawaited(_voice.stopOwned(SpeechChannel.navigation));
      _sayCue(_message(next), priority: NavigationSpeechPriority.safety);
    } else if (oldDirection != null && next.kind == MallCueKind.checking) {
      unawaited(say(_message(next), priority: NavigationSpeechPriority.safety));
    } else if (next.kind == MallCueKind.checking ||
        next.kind == MallCueKind.ended) {
      unawaited(_voice.stop());
    } else {
      final priority =
          _viewBlocked ||
              _walkingWarning != null ||
              next.kind == MallCueKind.lost ||
              next.kind == MallCueKind.passageClosed
          ? NavigationSpeechPriority.safety
          : const {
              MallCueKind.seeking,
              MallCueKind.alignmentHelp,
              MallCueKind.checkExit,
              MallCueKind.cameraPaused,
              MallCueKind.checkingEntrance,
            }.contains(next.kind)
          ? NavigationSpeechPriority.status
          : NavigationSpeechPriority.maneuver;
      _sayCue(_message(next), priority: priority);
    }
  }

  String get _invalidMessage =>
      _shareStop ??
      (_entryProofExpired
          ? t(
              '戶外入口定位已失效，未核對入口。已停方向；返回原本戶外路線重新核對。',
              'Outdoor entrance evidence expired. Entrance not verified. Directions stopped; return to your outdoor trip and recheck.',
            )
          : _outward
          ? t(
              '路網已改變或無法讀取，已停方向。請返回路線選擇再核對返程。',
              'Map changed or unavailable. Directions stopped. Return to route selection and check the return trip.',
            )
          : widget.onEntranceVerified != null
          ? t(
              '路網已改變或無法讀取，已停方向。請返回原本戶外路線重新規劃。',
              'Map changed or unavailable. Directions stopped. Return to the outdoor trip and replan.',
            )
          : t(
              '路網已改變或無法讀取，方向已停。原目的地係 $_destinationName。請返回商場導航核對；如果未有可用路線，再揀目的地。',
              'Map changed or unavailable. Directions stopped. Your destination was $_destinationName. Go back to mall navigation to check; choose another destination if no route is available.',
            ));

  // The complete message remains the authoritative spoken and accessible
  // instruction. On a short viewport at large text, display its essential
  // action first, so an entrance announcement or landmark name cannot push a
  // stop or turn below the fold. These are presentation-only projections of
  // the same current cue; they cannot grant or extend a navigation lease.
  String? _recoveryAdvice(MallCue cue) {
    if (cue.kind != MallCueKind.lost &&
        cue.kind != MallCueKind.seeking &&
        cue.hold != MallHoldReason.rechecking) {
      return null;
    }
    return switch (_displayRecoveryStep) {
      MallRecoveryStep.initial => null,
      MallRecoveryStep.clearCamera => t(
        '請停低。保持鏡頭向前，確認鏡頭冇遮擋。',
        'Stop. Keep the camera facing forward and uncover the lens.',
      ),
      MallRecoveryStep.retry => t(
        '請停低。未能確認位置，可以按「重新確認位置」。',
        'Stop. Position unconfirmed. You can tap “Recheck my location”.',
      ),
      MallRecoveryStep.askCompanion => t(
        '請停低。暫時未能恢復導航，請同行者協助。',
        'Stop. Guidance could not resume. Ask a companion for help.',
      ),
    };
  }

  String? _compactPrimary(MallCue cue) {
    if (_invalidRoute) {
      return _shareStop != null
          ? t('請停低。共享路網未能使用。', 'Stop. Shared map unavailable.')
          : t('請停低。路網已變更或無法讀取。', 'Stop. Map unavailable or changed.');
    }
    if (!_shareSessionOK) {
      return t('請停低。核對共享權限。', 'Stop. Checking shared access.');
    }
    if (_viewBlocked && _camera.running) {
      return switch (_camera.viewIssue) {
        CameraViewIssue.lowLight => t('請停低。畫面太暗。', 'Stop. View too dark.'),
        CameraViewIssue.lowDetail => t('請停低。檢查鏡頭。', 'Stop. Check the camera.'),
        CameraViewIssue.shake => t(
          '請停低。保持手機穩定。',
          'Stop. Keep the phone steady.',
        ),
        CameraViewIssue.deviation => t(
          '請停低。手機直放，鏡頭向前。',
          'Stop. Phone upright, camera forward.',
        ),
        _ => t('請停低。重新核對鏡頭。', 'Stop. Rechecking the camera.'),
      };
    }
    if (_camera.running && _walkingWarning != null) {
      return t('方向已停。步行訊號未能使用。', 'Guidance paused. Walking data unavailable.');
    }
    if (_stationaryScene) {
      return t('方向已停。請保持原位。', 'Directions paused. Stay still.');
    }
    if (_recoveryAdvice(cue) != null) {
      return switch (_displayRecoveryStep) {
        MallRecoveryStep.clearCamera => t(
          '請停低。檢查鏡頭。',
          'Stop. Check the camera.',
        ),
        MallRecoveryStep.retry => t('請停低。重新確認位置。', 'Stop. Recheck position.'),
        MallRecoveryStep.askCompanion => t(
          '請停低。請同行者協助。',
          'Stop. Ask for help.',
        ),
        MallRecoveryStep.initial => null,
      };
    }
    if (cue.hold == MallHoldReason.rechecking) {
      return t('請停低。保持鏡頭向前。', 'Stop. Face the camera forward.');
    }
    if (cue.hold == MallHoldReason.floorConflict) {
      return t('請停低。樓層牌唔一致。', 'Stop. Floor sign mismatch.');
    }
    if (cue.hold == MallHoldReason.revisitedAnchor) {
      return t('請停低。正核對之前嘅分叉。', 'Stop. Rechecking the previous junction.');
    }
    if (cue.hold == MallHoldReason.similarViews) {
      return t('請停低。附近位置相似。', 'Stop. Similar recorded views.');
    }
    if (_replanNotice != null && _navigation.requiresStationaryAnchor ||
        _navigation.pendingShopId != null &&
            cue.kind != MallCueKind.cameraPaused) {
      return t('請停低。正核對位置。', 'Stop. Checking your position.');
    }
    final turn = cue.direction == null
        ? ''
        : mallDirection(settings, cue.direction!);
    final englishTurn = turn.isEmpty
        ? 'Follow the passage'
        : turn[0].toUpperCase() + turn.substring(1);
    return switch (cue.kind) {
      MallCueKind.located => t('沿已錄通道直行。', 'Go straight along the passage.'),
      MallCueKind.following => t(
        '沿已錄通道繼續行。',
        'Continue along the recorded passage.',
      ),
      MallCueKind.prepareTurn => t('準備$turn。', 'Prepare to $turn.'),
      MallCueKind.turn ||
      MallCueKind.rerouted => t('喺呢度$turn。', '$englishTurn here.'),
      MallCueKind.lift when cue.hold == MallHoldReason.liftTransfer => null,
      MallCueKind.lift => t(
        '請等候。步行提示已停。',
        'Wait here. Walking directions paused.',
      ),
      MallCueKind.checkExit
          when cue.hold == MallHoldReason.verifiedOtherFloor =>
        t('請停低。已核對到其他樓層。', 'Stop. Confirmed on a different floor.'),
      MallCueKind.checkExit => t('請停低。對準樓層標示。', 'Stop. Face the floor sign.'),
      MallCueKind.cameraPaused => t(
        '方向已停。請重新定位。',
        'Directions paused. Recheck position.',
      ),
      MallCueKind.seeking || MallCueKind.alignmentHelp => t(
        '請停低。核對位置同面向。',
        'Stop. Checking position and facing.',
      ),
      MallCueKind.recovered => t(
        '已核對位置同面向。恢復導航。',
        'Position and facing confirmed. Guidance resumed.',
      ),
      MallCueKind.unmapped => t(
        '方向已停。路段未錄齊。',
        'Directions paused. Route incomplete.',
      ),
      MallCueKind.lost => t('請停低。保持鏡頭向前。', 'Stop. Keep the camera forward.'),
      MallCueKind.passageClosed => t('請停低。路段封閉。', 'Stop. Passage closed.'),
      MallCueKind.checkingEntrance => t(
        '請停低。核對入口同面向。',
        'Stop. Checking the entrance.',
      ),
      _ => null,
    };
  }

  String _message(MallCue cue) {
    if (_invalidRoute) return _invalidMessage;
    if (!_shareSessionOK) {
      return t(
        '請停低。正在核對共享權限。方向已停。',
        'Stop. Checking shared access. Directions paused.',
      );
    }
    if (_viewBlocked && _camera.running) {
      return t('方向提示已暫停。請停低。', 'Directions paused. Please stop. ') +
          appText(_camera.viewIssue!.message, settings.language);
    }
    if (_camera.running && _walkingWarning != null) {
      return _walkingWarning!;
    }
    if (_stationaryScene) {
      return guideSceneHoldMessage(settings.language == AppLanguage.english);
    }
    final point = cue.landmark;
    if (_recoveryAdvice(cue) case final advice?) return advice;
    if (cue.hold == MallHoldReason.rechecking) {
      return t(
        '方向提示已暫停。請企定，保持鏡頭向前，等候重新辨認。',
        'Directions paused. Stand still with the camera facing forward while your position is checked.',
      );
    }
    if (cue.hold == MallHoldReason.floorConflict && !_entered) {
      return t(
        '請停低。未能核對商場入口。樓層牌同錄製資料唔一致，請同行者核對。',
        'Stop. Mall entrance not verified. The floor sign differs from the recorded floor. Ask your companion to check.',
      );
    }
    if (cue.hold == MallHoldReason.floorConflict &&
        cue.kind == MallCueKind.lost) {
      return t(
        '請停低。樓層資料唔一致，正在重新確認。',
        'Stop. The floor signs conflict. Checking your floor again.',
      );
    }
    if (cue.hold == MallHoldReason.revisitedAnchor) {
      return t(
        '請停低。好似返到之前嘅分叉，正在核對位置同面向。',
        'Stop. The previous junction is in view. Checking your position and facing.',
      );
    }
    if (cue.hold == MallHoldReason.similarViews) {
      return t(
        '請停低。幾個已錄位置嘅畫面相似。請保持原位，等候重新辨認。',
        'Stop. Several recorded views look alike. Stay where you are while your position is checked.',
      );
    }
    String startLabel() =>
        mallStartLabel(settings, _saved.map, _navigation.startId);
    if (_autoSeeking &&
        (cue.kind == MallCueKind.seeking ||
            cue.kind == MallCueKind.alignmentHelp ||
            cue.kind == MallCueKind.unmapped)) {
      return _autoNotice ??
          (cue.kind == MallCueKind.alignmentHelp
              ? t(
                  '未核對到已錄位置。請企定、保持鏡頭向前，或者按「選擇我身處嘅位置」。',
                  'Recorded position is not confirmed. Stand still, face forward or tap “Choose my known location”.',
                )
              : t(
                  '正自動核對已錄位置同面向。請企定，保持鏡頭向前。',
                  'Checking your recorded position and facing. Stand still with the camera facing forward.',
                ));
    }
    if (_replanNotice != null && _navigation.requiresStationaryAnchor) {
      return _replanNotice!;
    }
    if (_navigation.pendingShopId case final pending?) {
      if (cue.kind != MallCueKind.cameraPaused) {
        final name = _saved.map.shops[pending]!.name;
        return t(
          '暫停方向，正重新核對位置去 $name；確認到可行路線先會更改。',
          'Directions paused. Rechecking position for $name. Destination changes only after a verified route.',
        );
      }
    }
    final liftFloor = _navigation.liftTargetFloorId;
    final liftLabel = liftFloor == null
        ? t('已錄目的層', 'recorded target floor')
        : _saved.map.floors[liftFloor]!.label;
    final turn = cue.direction == null
        ? ''
        : mallDirection(settings, cue.direction!);
    final returnStatus = !_outward && cue.kind == MallCueKind.arrived
        ? switch (mallReturnAvailability(_saved.map, _navigation.shopId!)) {
            MallReturnAvailability.ready => '',
            MallReturnAvailability.closed => t(
              '回程有路段封閉。方向提示已停。',
              ' The return route is closed. Directions stopped.',
            ),
            MallReturnAvailability.incomplete => t(
              '回程未錄齊。請同行者補錄。',
              ' The return route is incomplete. Ask your companion to record the missing part.',
            ),
            MallReturnAvailability.unrecorded => t(
              '呢度未有已錄回程。',
              ' No return route is recorded here.',
            ),
          }
        : '';
    final instruction = switch (cue.kind) {
      MallCueKind.lift when cue.hold == MallHoldReason.liftTransfer => t(
        '請搭 ${_navigation.liftGroup} 升降機去 $liftLabel。步行提示已停。',
        'Take lift ${_navigation.liftGroup} to $liftLabel. Walking directions paused.',
      ),
      MallCueKind.lift => t(
        '已到 ${_navigation.liftGroup} 組升降機等候位置。下一程：升降機去 $liftLabel。步行提示已停。',
        'At the waiting point for lift ${_navigation.liftGroup}. Next: lift to $liftLabel. Walking directions paused.',
      ),
      MallCueKind.checkExit
          when cue.hold == MallHoldReason.verifiedOtherFloor =>
        t(
          '請停低。已確認身處 $point，目的地樓層係 $liftLabel。方向提示已停。',
          'Stop. Confirmed on $point, not the required $liftLabel. Directions paused.',
        ),
      MallCueKind.checkExit when cue.hold == MallHoldReason.floorConflict => t(
        '請停低。樓層牌同 $liftLabel 唔一致。未確認身處邊層，方向提示已停。',
        'Stop. The floor sign differs from $liftLabel. Your floor is not verified. Directions paused.',
      ),
      MallCueKind.checkExit => t(
        '未確認 $liftLabel 嘅出口同面向。請對準出口樓層標示，方向提示已停。',
        'Exit and facing on $liftLabel unconfirmed. Face the floor sign. Directions paused.',
      ),
      MallCueKind.cameraPaused => t(
        '方向提示已暫停，相機已中斷。請停低，按「重新定位並繼續」重新開始核對。',
        'Directions paused. The camera was interrupted. Stop and tap “Recheck position and resume”.',
      ),
      MallCueKind.seeking when widget.onEntranceVerified != null && !_entered =>
        widget.manualEntranceCheck
            ? t(
                '請企定，保持鏡頭向前。手動核對入口：${startLabel()}。未確認位置前唔會提供方向。',
                'Stand still with the camera facing forward. Manual entrance check: ${startLabel()}. No directions until verified.',
              )
            : t(
                '請企定，保持鏡頭向前。正在確認 ${_saved.map.name} 入口：${startLabel()}。',
                'Stand still with the camera facing forward. Checking entrance to ${_saved.map.name}: ${startLabel()}.',
              ),
      MallCueKind.seeking =>
        point == null
            ? t(
                '正核對起點：${startLabel()}。請企定，保持鏡頭向前。',
                'Checking the recorded start: ${startLabel()}. Stand still with the camera facing forward.',
              )
            : t(
                '方向提示已暫停，正重新確認位置同面向。最近確認位置係 $point。',
                'Directions paused. Checking your position and facing. Last confirmed at $point.',
              ),
      MallCueKind.alignmentHelp =>
        widget.onEntranceVerified != null && !_entered
            ? t(
                '請企定。未能核實係指定入口：${startLabel()}。請同行者核對入口及樓層；保持鏡頭向前，再核對或返回戶外導航。',
                'Stand still. The specified entrance is unverified: ${startLabel()}. Ask a companion to check the entrance and floor. Face the camera forward, then retry or return to outdoor guidance.',
              )
            : t(
                '未認到起點。錄製資料係${startLabel()}。請停低，核對樓層同面向，確保鏡頭冇遮擋。可以按重新確認位置，或者返回再揀起點。',
                'Start not confirmed. Recorded start: ${startLabel()}. Stop, check the floor and facing, and uncover the camera. Recheck position or go back to choose another start.',
              ),
      MallCueKind.recovered =>
        settings.detailedNavigation
            ? t(
                '已重新確認 $point 同面向。恢復去 $_destinationName 嘅導航。',
                'Position and facing confirmed again at $point. Guidance to $_destinationName resumed.',
              )
            : t(
                '已重新確認 $point 同面向。恢復導航。',
                'Position and facing confirmed again at $point. Guidance resumed.',
              ),
      MallCueKind.located => t(
        '已確認 $point。沿已錄通道直行。',
        'Confirmed $point. Go straight along the recorded passage.',
      ),
      MallCueKind.following => t(
        '已核對沿途畫面。沿已錄通道繼續行。',
        'Recorded passage matched. Continue along the recorded passage.',
      ),
      MallCueKind.checking => t('正核對沿途畫面。', 'Checking the recorded views.'),
      MallCueKind.prepareTurn => t(
        '就到 $point，準備$turn。',
        'Approaching $point. Prepare to $turn.',
      ),
      MallCueKind.turn => t(
        '到 $point，喺呢度$turn。',
        'At $point. ${turn.isEmpty ? 'Follow the recorded passage' : turn.substring(0, 1).toUpperCase() + turn.substring(1)} here.',
      ),
      MallCueKind.rerouted =>
        settings.detailedNavigation
            ? t(
                '已確認 $point，改用另一條已錄路線去 $_destinationName。喺呢度$turn。',
                'Confirmed $point. Using another recorded route to $_destinationName. ${turn.isEmpty ? 'Follow the recorded passage' : turn.substring(0, 1).toUpperCase() + turn.substring(1)} here.',
              )
            : t(
                '已確認 $point，改用另一條已錄路線。喺呢度$turn。',
                'Confirmed $point. Using another recorded route. ${turn.isEmpty ? 'Follow the recorded passage' : turn.substring(0, 1).toUpperCase() + turn.substring(1)} here.',
              ),
      MallCueKind.unmapped =>
        point == null
            ? t(
                '由所揀起點去 $_destinationName 嘅路段未錄齊。',
                'The recorded route from this starting point to $_destinationName is incomplete.',
              )
            : t(
                '已確認 $point。由呢度去 $_destinationName 嘅後段未錄。方向提示已暫停。',
                'Confirmed $point. The rest of the route to $_destinationName is unrecorded. Directions paused.',
              ),
      MallCueKind.lost => t(
        '方向提示已暫停。請企定，確認鏡頭冇遮擋，向前等候重新辨認。如果仍然未認到，按「重新確認位置」，或請同行者協助。',
        'Directions paused. Stand still, uncover the camera and face forward while your position is checked. If it is still not confirmed, tap “Recheck my location” or ask your companion for help.',
      ),
      MallCueKind.passageClosed => t(
        '有路段封閉。方向提示已暫停，請停低重新確認位置。',
        'A passage is closed. Directions paused. Stop and recheck your position.',
      ),
      MallCueKind.arrived =>
        _outward
            ? t(
                '已核對 $_destinationName 嘅向外出口位置同面向。正準備接續戶外返程。',
                'Recorded outward exit at $_destinationName and facing confirmed. Preparing outdoor return.',
              )
            : t(
                '已到 $_destinationName。店門喺${mallSide(settings, cue.side!)}。$returnStatus',
                'You have reached the recorded entrance for $_destinationName. It is ${mallSide(settings, cue.side!)}.$returnStatus',
              ),
      MallCueKind.checkingEntrance
          when cue.hold == MallHoldReason.floorConflict =>
        t(
          '目的地入口未確認。樓層牌同記錄唔一致。請停低，核對樓層同入口。',
          'Destination entrance not confirmed. The floor sign does not match the recording. Stop and check the floor and entrance.',
        ),
      MallCueKind.checkingEntrance =>
        _outward
            ? t(
                '請停低，保持錄製出口時嘅向外面向，等候核對出口。',
                'Stop and face outward as recorded while the exit is checked.',
              )
            : t(
                '請停低，保持行近店門時嘅面向，等候核對入口。',
                'Stop and stay facing in the direction of approach while the entrance is checked.',
              ),
      MallCueKind.ended => t('導航已結束。', 'Guidance ended.'),
    };
    if (_justLeftLiftWith == cue && _justLeftLiftFloor != null) {
      return t(
            '已確認 $_justLeftLiftFloor 出口。',
            '$_justLeftLiftFloor exit confirmed. ',
          ) +
          instruction;
    }
    return _justEnteredWith == cue
        ? (widget.manualEntranceCheck
                  ? t(
                      '入口已核對，手動接續去 $_destinationName。',
                      'Entrance verified. Manually continuing to $_destinationName. ',
                    )
                  : t(
                      '已確認商場入口，繼續前往 $_destinationName。',
                      'Mall entrance confirmed. Continuing to $_destinationName. ',
                    )) +
              instruction
        : instruction;
  }

  void _block(String id) {
    if (!_guardSharedAction() ||
        _ending ||
        _invalidRoute ||
        _navigation.checkingLift ||
        _navigation.currentAnchorId == null ||
        _choosingDestination ||
        _choosingAnchor) {
      return;
    }
    // Revoke the old directional cue immediately. This is a trip-only,
    // conservative overlay; it never writes a map or authorizes a new turn.
    // The stationary recheck in _poll independently verifies the persisted
    // revision and fresh frame before any new route cue can be accepted.
    ++_poseEpoch;
    _navigation.blockPassage(id, now: _camera.now);
    _refresh(force: true);
  }

  Future<void> _readDuringTrip() async {
    if (!_guardSharedAction() || _reading || _ending) return;
    _reading = true;
    try {
      await openReadingDuringGuidance(
        context: context,
        settings: settings,
        prepare: () async {
          _pauseForHelp();
          await _voice.stop();
          await _vision.setRunning(false);
          return await _helpStop == true;
        },
        onReturn: _closeHelp,
      );
    } finally {
      _reading = false;
    }
  }

  Future<void> _back() async {
    if (_ending || _exitTransferring) return;
    if (_invalidRoute ||
        (!_outward && _displayCue.kind == MallCueKind.arrived)) {
      return _end();
    }
    _pauseForHelp();
    final end = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          t('結束去 $_destinationName 嘅導航？', 'End guidance to $_destinationName?'),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('保留行程', 'Keep trip')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('結束導航', 'End guidance')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (end == true) {
      await _end();
    } else {
      _closeHelp();
    }
  }

  bool _committingArrival = false;
  bool _shopArrivalCurrent(MallCue expected) =>
      mounted &&
      !_outward &&
      !_invalidRoute &&
      _shareSessionOK &&
      _foreground &&
      _camera.running &&
      !_viewBlocked &&
      !_stationaryScene &&
      _walkingWarning == null &&
      expected.kind == MallCueKind.arrived &&
      expected == _displayCue &&
      _navigation.committedCueCurrentAt(expected, _camera.now);

  /// Both buttons consume the same bound receipt. The camera must be running
  /// to *obtain* it. Once intentionally stopped, only that exact stopped
  /// generation can finish the pending action, within the original deadline.
  Future<void> _commitShopArrival({required bool returnTrip}) async {
    if (_ending || _committingArrival || !_guardSharedAction()) return;
    final arrival = _displayCue;
    final nav = _navigation, shop = nav.shopId;
    final observed = nav.shopArrivalObservedAt(arrival, _camera.now);
    if (observed == null ||
        shop == null ||
        !_shopArrivalCurrent(arrival) ||
        (returnTrip && !mallHasReturnFrom(_saved.map, shop))) {
      if (mounted && !_invalidRoute) {
        nav.tick(_camera.now);
        _refresh();
      }
      return;
    }
    final deadline = observed + MallNavigation.positionValidity;
    final pose = _poseEpoch, camera = _camera.generation;
    final origin = ModalRoute.of(context);
    final saved = _saved;
    final version = saved.version,
        revision = saved.revision,
        mapId = saved.map.id;
    final anchor = nav.anchorId, start = nav.startId;
    var arrivalEpoch = _arrivalEpoch;
    bool bound({bool onOrigin = true}) {
      final now = _camera.now;
      return mounted &&
          !_disposed &&
          !_ending &&
          !_invalidRoute &&
          !_helpOpen &&
          !_stationaryScene &&
          _foreground &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          origin?.isActive == true &&
          (!onOrigin || origin!.isCurrent) &&
          _shareSessionOK &&
          _entranceProofCurrent &&
          _entryCatalogCurrent &&
          _navigation == nav &&
          nav.startId == start &&
          nav.shopId == shop &&
          nav.anchorId == anchor &&
          identical(saved, widget.saved) &&
          widget.saved.map.id == mapId &&
          widget.saved.version == version &&
          widget.saved.revision == revision &&
          pose == _poseEpoch &&
          arrivalEpoch == _arrivalEpoch &&
          now >= observed &&
          now <= deadline;
    }

    bool live() =>
        bound() && _camera.generation == camera && _shopArrivalCurrent(arrival);
    if (!live()) return;
    setState(() {
      _committingArrival = true;
      _arrivalActionNotice = null;
    });
    var committed = false;
    try {
      await Future.wait([_voice.stop(), _vision.setRunning(false)]);
      if (!live() || !await _verifyPublishedMap() || !live()) return;

      // Withdraw visible, AX and replay arrival immediately, not after native
      // stop replies. This intentional transition is the only epoch change
      // allowed. Later contradictions, background trips or restarts fail.
      nav.cameraPaused();
      _refresh();
      arrivalEpoch = _arrivalEpoch;
      final stop = _camera.stop(reason: RouteCaptureStatus.paused);
      final stoppedGeneration = _camera.generation;
      bool stopped({bool onOrigin = true}) =>
          bound(onOrigin: onOrigin) &&
          stoppedGeneration == camera + 1 &&
          _camera.generation == stoppedGeneration &&
          _camera.status == RouteCaptureStatus.paused &&
          !_camera.running &&
          nav.cue.kind == MallCueKind.cameraPaused;
      if (!await stop ||
          !stopped() ||
          !await _verifyPublishedMap() ||
          !stopped() ||
          !mounted) {
        return;
      }

      if (!returnTrip) {
        // No asynchronous gap from the final check through pop/callback.
        committed = true;
        nav.end();
        Navigator.of(context).pop(_saved);
        widget.onFinished?.call();
        return;
      }

      // push registers the page synchronously but its first build may arrive
      // a frame later. Refuse to render the picker if the original proof
      // expired in between. Once admitted, this is not a new ongoing grant.
      final navigator = Navigator.of(context);
      bool? admitted;
      late final MaterialPageRoute<void> picker;
      picker = MaterialPageRoute<void>(
        builder: (_) {
          admitted ??= picker.isCurrent && stopped(onOrigin: false);
          if (!admitted!) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (navigator.mounted && picker.isActive) {
                navigator.removeRoute(picker);
              }
            });
            return const SizedBox.shrink();
          }
          committed = true;
          return MallReturnPage(
            parentAccountScope: _borrowedAccount ?? _tripCloudAccount,
            settings: settings,
            store: widget.store,
            saved: saved,
            initialShopId: shop,
            previewBuilder: widget.previewBuilder,
            onFinished: widget.onFinished,
          );
        },
      );
      await navigator.push<void>(picker);
    } finally {
      if (mounted && !_disposed) {
        setState(() => _committingArrival = false);
        _syncVision();
        _announceMapStopIfReady();
        if (!committed &&
            !_invalidRoute &&
            identical(_navigation, nav) &&
            nav.shopId == shop &&
            origin?.isCurrent == true) {
          if (_camera.running) {
            nav.tick(_camera.now);
            _refresh();
          }
          // A corrected pair of new independent door images cannot renew the
          // old tap, but need not be thrown away. Only a fresh tap may use it.
          final renewed = _shopArrivalCurrent(nav.cue);
          final message = renewed
              ? t(
                  '上次操作已取消。店門已重新核對，請再揀下一步。',
                  'Previous action cancelled. Entrance rechecked. Choose your next action again.',
                )
              : _camera.running && nav.cue.hold == MallHoldReason.floorConflict
              ? _message(nav.cue)
              : t(
                  '未確認到店。請停低，重新核對店門。你亦可以結束導航。',
                  'Arrival not confirmed. Stop and recheck the shop entrance, or end guidance.',
                );
          setState(() => _arrivalActionNotice = message);
          if (_foreground && speechAllowed) {
            unawaited(say(message, priority: NavigationSpeechPriority.safety));
          }
        }
        if (origin?.isCurrent == true) focusGuidanceRecovery(_recoveryFocus);
      }
    }
  }

  // Explicit exit is always a cancellation, even from the arrival screen.
  // Only the separate Finish action can submit verified shop arrival.
  Future<void> _end() async {
    if (_ending || _committingArrival) return;
    setState(() => _ending = true);
    _syncVision();
    _navigation.end();
    _refresh();
    final stopped = await _camera.stop();
    if (!mounted) return;
    if (!stopped) {
      setState(() => _ending = false);
      return;
    }
    if (_invalidRoute) {
      if (_navigation.shopId case final shop?) {
        widget.onMapInvalidatedExit?.call(shop);
      }
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(_saved);
  }

  Widget _activeCameraStage({
    required bool recover,
    required String? cameraStatus,
  }) {
    final feed = _camera.sceneFeed();
    final floor = _shareSessionOK
        ? _saved.map.floors[_destinationFloor]?.label
        : null;
    final direction = _shareSessionOK ? _displayCue.direction : null;
    final fullMessage = _message(_displayCue);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final shortViewport = MediaQuery.sizeOf(context).width <= 360;
    final primary = largeText && shortViewport
        ? _compactPrimary(_displayCue) ?? fullMessage
        : fullMessage;
    final split = primary != fullMessage;
    return GuideCameraStage(
      feedback: settings.feedbackEnabled
          ? CaptureFeedbackButton(trace: _feedback)
          : null,
      navigationStyle: true,
      preview: ListenableBuilder(
        listenable: _vision,
        child: MallPreview(
          key: const ValueKey('mall-guidance-preview'),
          builder: widget.previewBuilder,
          height: double.infinity,
        ),
        builder: (_, preview) =>
            NavigationCameraPreview(session: _vision, preview: preview),
      ),
      title: GuideRouteHeading(
        title: t('室內導航', 'Indoor guidance'),
        destination: floor == null
            ? _destinationName
            : '$_destinationName · $floor',
      ),
      statusRibbon: ListenableBuilder(
        listenable: _vision,
        builder: (_, _) {
          final frame = _vision.frame;
          return GuideRecognitionStatus(
            phase: guideRecognitionPhase(
              _vision,
              enabled: _recognize,
              taskActive: _camera.running && speechAllowed,
              routeViewBlocked: _viewBlocked,
            ),
            language: settings.language,
            sharedRouteCameraRunning: _camera.running,
            detail: _camera.viewIssue == null
                ? (_vision.cameraHealthNotice == null
                      ? (_vision.modelControlNotice == null ? null : appText(_vision.modelControlNotice!, settings.language))
                      : appText(_vision.cameraHealthNotice!, settings.language))
                : appText(_camera.viewIssue!.message, settings.language),
            summary: frame == null
                ? null
                : appText(
                    resultSummary(
                      frame.detections,
                      minScore: settings.speakThreshold,
                      modelMode: frame.modelMode,
                    ),
                    settings.language,
                  ),
          );
        },
      ),
      cameraStatusAction: guideRecognitionRetry(
        session: _vision,
        enabled: _recognize,
        taskActive: _camera.running && speechAllowed && !_viewBlocked,
        language: settings.language,
      ),
      guidance: Column(
        children: [
          GuideStatus(
            message: primary,
            semanticMessage: split ? fullMessage : null,
            icon: recover
                ? Icons.location_searching
                : switch (direction) {
                    MallDirection.left => Icons.turn_left_rounded,
                    MallDirection.right => Icons.turn_right_rounded,
                    MallDirection.straight => Icons.arrow_upward_rounded,
                    null => Icons.center_focus_strong_rounded,
                  },
            navigationCard: true,
            tone: recover || direction == null
                ? GuideTone.yellow
                : GuideTone.green,
            announce: context.needsLiveRegion,
          ),
          if (split)
            ExcludeSemantics(
              // VoiceOver has this precise full message on the main card;
              // the sighted companion can scroll to the same evidence here.
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    fullMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          if (cameraStatus != null) Text(cameraStatus),
          if (_guideAnswer case final answer?
              when _shareSessionOK && answer.isCurrent())
            Semantics(liveRegion: true, child: Text(answer.text)),
        ],
      ),
      end: GuideRoundAction(
        icon: Icons.close,
        label: t('結束導航並返回', 'End guidance and go back'),
        size: GuideActionSize.compact,
        visibleLabel: t('結束', 'End'),
        boldLabel: true,
        tone: GuideTone.secondary,
        onPressed: _back,
      ),
      help: NavigationHelpButton(
        onCameraStage: true,
        pause: _pauseForHelp,
        onClose: _closeHelp,
        resumeHint: '關閉求助後，按「重新定位並繼續」重新核對位置同面向。',
      ),
      question: GuideRoundAction(
        key: const ValueKey('guide-ai-assistant'),
        icon: Icons.auto_awesome,
        label: t('AI 助手', 'AI Assistant'),
        size: GuideActionSize.camera,
        labelPill: true,
        boldLabel: true,
        onPressed: _shareSessionOK && !_ending ? _readDuringTrip : null,
      ),
      scene: GuideSceneAction(
        backend: widget.sceneBackend,
        onStationaryChanged: _setStationaryScene,
        onCameraStage: true,
        input: feed == null ? null : guideRouteScene(feed),
        cameraPermissionDenied: _camera.status == RouteCaptureStatus.permission,
        settings: settings,
        voice: _voice,
        taskCurrent: () =>
            mounted &&
            _camera.running &&
            !_viewBlocked &&
            speechAllowed &&
            _displayCue.kind != MallCueKind.arrived &&
            !_invalidRoute,
        allowObjects: (allow) {
          _allowSceneObjectSpeech = allow;
          if (!allow && mounted) {
            unawaited(_vision.announcer.cancel());
          }
        },
      ),
      repeat: GuideRepeatAction(
        english: settings.language == AppLanguage.english,
        direction:
            _shareSessionOK &&
            !_invalidRoute &&
            !_stationaryScene &&
            _camera.running &&
            !_viewBlocked &&
            _walkingWarning == null &&
            const {
              MallCueKind.located,
              MallCueKind.following,
              MallCueKind.recovered,
              MallCueKind.turn,
              MallCueKind.prepareTurn,
              MallCueKind.rerouted,
              MallCueKind.lift,
            }.contains(_displayCue.kind),
        arrival:
            _shareSessionOK &&
            !_invalidRoute &&
            _displayCue.kind == MallCueKind.arrived,
        onPressed: _ending ? null : _repeatGuidance,
      ),
      pause: GuideRoundAction(
        boldLabel: true,
        focusNode: _recoveryFocus,
        icon: recover ? Icons.my_location : Icons.pause,
        tone: recover ? GuideTone.yellow : GuideTone.blue,
        label: recover
            ? (_autoSeeking
                  ? t('選擇我身處嘅位置', 'Choose my known location')
                  : t('重新確認位置', 'Recheck my location'))
            : t('暫停室內導航', 'Pause indoor navigation'),
        onPressed: _stationaryScene
            ? null
            : recover
            ? (_autoSeeking
                  ? _chooseKnownAnchor
                  : () {
                      _seekPosition();
                      _refresh(force: true);
                    })
            : () => _camera.stop(reason: RouteCaptureStatus.paused),
      ),
      more: GuideRoundAction(
        icon: Icons.more_horiz,
        label: t('更多操作', 'More actions'),
        tone: GuideTone.guideMore,
        boldLabel: true,
        onPressed: _shareSessionOK ? _showGuideOptions : null,
      ),
    );
  }

  Future<void> _showGuideOptions() async {
    if (!_guardSharedAction()) return;
    final report = _saved.map.segments[_navigation.passageToReport];
    Route<dynamic>? currentSheet;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        currentSheet = _optionsRoute = ModalRoute.of(sheetContext);
        return SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              ListenableBuilder(
                listenable: _vision,
                builder: (_, _) => OutlinedButton(
                  key: const ValueKey('ask-guide-view'),
                  onPressed: _canAskGuide
                      ? () {
                          Navigator.pop(sheetContext);
                          unawaited(_askGuide());
                        }
                      : null,
                  child: Text(t('問目前畫面', 'Ask about the view')),
                ),
              ),
              GuideRecognitionSettingsAction(
                asMenuItem: true,
                settings: settings,
                sceneConfigured:
                    Theme.of(context).platform == TargetPlatform.iOS &&
                    const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
                tripRecognition: () => _recognize,
                onTripRecognitionChanged: _syncVision,
              ),
              ListenableBuilder(
                listenable: settings,
                builder: (_, _) => WalkingRecognitionControls(
                  session: _vision,
                  settings: settings,
                  enabled: _recognize,
                  onChanged: (_) => _syncVision(),
                ),
              ),
              NavigationDetailControl(settings: settings),
              if (_autoSeeking)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    unawaited(_chooseKnownAnchor());
                  },
                  child: Text(t('選擇我身處嘅位置', 'Choose my known location')),
                ),
              if (_canReplan && _navigation.pendingShopId == null)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    unawaited(_changeDestination());
                  },
                  child: Text(t('更改目的地', 'Change destination')),
                ),
              if (_navigation.pendingShopId != null)
                OutlinedButton(
                  onPressed: () {
                    if (!_guardSharedAction()) return;
                    Navigator.pop(sheetContext);
                    _navigation.cancelReplan(now: _camera.now);
                    _refresh(force: true);
                  },
                  child: Text(
                    t(
                      '取消更改，保留原目的地',
                      'Cancel change, keep original destination',
                    ),
                  ),
                ),
              OutlinedButton(
                onPressed: () {
                  if (!_guardSharedAction()) return;
                  Navigator.pop(sheetContext);
                  _seekPosition();
                  _refresh(force: true);
                },
                child: Text(t('重新確認位置', 'Recheck my location')),
              ),
              if (_navigation.lastConfirmed case final last?)
                OutlinedButton(
                  onPressed: () {
                    if (!_guardSharedAction()) return;
                    unawaited(
                      say(
                        t(
                          '最近確認位置係 ${last.name}。',
                          'Last confirmed position was ${last.name}.',
                        ),
                      ),
                    );
                  },
                  child: Text(t('重聽上次確認位置', 'Repeat last confirmed position')),
                ),
              if (settings.feedbackEnabled)
                CaptureFeedbackButton(trace: _feedback),
              if (report != null)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _block(report.id);
                  },
                  child: Text(t('避開路段，只限今次', 'Avoid passage for this trip')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: Text(t('關閉', 'Close')),
              ),
            ],
          ),
        );
      },
    );
    if (identical(_optionsRoute, currentSheet)) _optionsRoute = null;
  }

  @override
  Widget build(BuildContext context) {
    final waitingForCamera = [
      RouteCaptureStatus.starting,
      RouteCaptureStatus.stopping,
    ].contains(_camera.status);
    final cameraStatus = mallCameraStatus(settings, _camera.status);
    final arrived =
        _shareSessionOK && !_outward && _displayCue.kind == MallCueKind.arrived;
    final outwardReady =
        _shareSessionOK && _outward && _displayCue.kind == MallCueKind.arrived;
    final recoverWithCamera =
        _shareSessionOK &&
        _camera.running &&
        !_invalidRoute &&
        !_ending &&
        !_exitTransferring &&
        const {
          MallCueKind.lost,
          MallCueKind.alignmentHelp,
          MallCueKind.passageClosed,
        }.contains(_displayCue.kind);
    final pendingFirstShare =
        _saved.shareOrigin?.isCloud == true &&
        !_shareReady &&
        _shareAttemptCurrent;
    final recoverWithoutCamera =
        !pendingFirstShare &&
        !_camera.running &&
        !_ending &&
        !_exitTransferring &&
        (_camera.status == RouteCaptureStatus.stopUnconfirmed ||
            (!_invalidRoute &&
                !waitingForCamera &&
                _displayCue.kind != MallCueKind.ended &&
                !arrived));
    final fixedArrivalRecovery =
        recoverWithoutCamera &&
        !_invalidRoute &&
        _camera.status == RouteCaptureStatus.paused &&
        _arrivalActionNotice != null;
    Widget recoveryControl() => FilledButton(
      focusNode: _recoveryFocus,
      onPressed: recoverWithCamera
          ? () {
              _seekPosition();
              _refresh(force: true);
            }
          : _camera.status == RouteCaptureStatus.stopUnconfirmed
          ? _camera.stop
          : _camera.supported
          ? _start
          : null,
      child: Text(
        recoverWithCamera
            ? t('重新確認位置', 'Recheck my location')
            : _camera.status == RouteCaptureStatus.stopUnconfirmed
            ? t('重試停止相機', 'Retry stopping camera')
            : fixedArrivalRecovery
            ? t('重新核對店門', 'Recheck shop entrance')
            : t('重新定位並繼續', 'Recheck position and resume'),
      ),
    );
    Widget endControl({bool secondary = false}) {
      final action = _ending ? null : _end;
      final label = Text(
        !_entered && widget.onEntranceVerified != null
            ? t('返回原本戶外路線', 'Resume original outdoor route')
            : t('結束導航', 'End guidance'),
      );
      return secondary
          ? OutlinedButton(onPressed: action, child: label)
          : FilledButton(onPressed: action, child: label);
    }

    if (_camera.running &&
        !arrived &&
        !outwardReady &&
        !_ending &&
        !_invalidRoute &&
        !_exitTransferring) {
      return PopScope<MallSavedMap>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_back());
        },
        child: Scaffold(
          body: ListenableBuilder(
            listenable: _vision,
            builder: (_, _) => _activeCameraStage(
              recover: recoverWithCamera,
              cameraStatus: cameraStatus,
            ),
          ),
        ),
      );
    }
    return PopScope<MallSavedMap>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_destinationName),
          actions: [
            if (!_ending)
              NavigationHelpButton(
                pause: _pauseForHelp,
                onClose: _closeHelp,
                resumeHint: '關閉求助後，按「重新定位並繼續」重新核對位置同面向。',
              ),
          ],
          leading: IconButton(
            tooltip: t('結束導航並返回', 'End guidance and go back'),
            onPressed: _back,
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        bottomNavigationBar: arrived
            ? SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(
                      onPressed: _ending || _committingArrival
                          ? null
                          : () => _commitShopArrival(returnTrip: false),
                      child: Text(t('完成導航', 'Finish guidance')),
                    ),
                    if (!_outward &&
                        _navigation.shopId != null &&
                        mallHasReturnFrom(_saved.map, _navigation.shopId!))
                      OutlinedButton(
                        onPressed: _committingArrival || _ending
                            ? null
                            : () => _commitShopArrival(returnTrip: true),
                        child: Text(t('開始回程', 'Start return trip')),
                      ),
                  ],
                ),
              )
            : fixedArrivalRecovery
            ? SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    recoveryControl(),
                    const SizedBox(height: 8),
                    endControl(secondary: true),
                  ],
                ),
              )
            : null,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (cameraStatus != null && !fixedArrivalRecovery)
                Text(cameraStatus),
              if (_arrivalActionNotice case final notice? when !_invalidRoute)
                Semantics(
                  liveRegion: context.needsLiveRegion,
                  label: notice,
                  excludeSemantics: true,
                  child: Text(
                    fixedArrivalRecovery
                        ? t('未確認到店。請停低。', 'Stop. Arrival not confirmed.')
                        : notice,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              if (_exitNotice != null)
                Semantics(liveRegion: true, child: Text(_exitNotice!)),
              if (_exitTransferring || outwardReady)
                const LinearProgressIndicator(),
              if (arrived) ...[
                const ExcludeSemantics(
                  child: Center(
                    child: CircleAvatar(
                      radius: 44,
                      backgroundColor: AppColors.success,
                      foregroundColor: AppColors.onPrimary,
                      child: Icon(Icons.check_rounded, size: 48),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (!fixedArrivalRecovery)
                Semantics(
                  liveRegion: context.needsLiveRegion,
                  child: Text(
                    _message(_displayCue),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              if ((recoverWithCamera || recoverWithoutCamera) &&
                  !fixedArrivalRecovery)
                recoveryControl(),
              if (arrived && !_ending)
                OutlinedButton.icon(
                  onPressed: _repeatGuidance,
                  icon: const Icon(Icons.volume_up),
                  label: Text(t('重聽位置', 'Repeat current location')),
                ),
              if (arrived && _camera.running)
                OutlinedButton(
                  onPressed: _ending
                      ? null
                      : () {
                          if (!_guardSharedAction()) return;
                          _navigation.recheckEntrance(_camera.now);
                          _refresh();
                        },
                  child: Text(t('再確認入口', 'Check entrance again')),
                ),
              if (!arrived) ...[
                OutlinedButton.icon(
                  onPressed: _ending ? null : _repeatGuidance,
                  icon: const Icon(Icons.replay),
                  label: Text(t('重聽目前狀態', 'Repeat current status')),
                ),
                TextButton(
                  onPressed: _shareSessionOK && !_ending
                      ? _readDuringTrip
                      : null,
                  child: Text(t('AI 助手', 'AI Assistant')),
                ),
                if (_guideAnswer case final answer?
                    when _shareSessionOK && answer.isCurrent())
                  Semantics(liveRegion: true, child: Text(answer.text)),
                if (_camera.sceneFeed() case final feed?)
                  GuideSceneAction(
                    backend: widget.sceneBackend,
                    onStationaryChanged: _setStationaryScene,
                    input: guideRouteScene(feed),
                    settings: settings,
                    voice: _voice,
                    taskCurrent: () =>
                        mounted &&
                        _camera.running &&
                        !_viewBlocked &&
                        speechAllowed &&
                        _displayCue.kind != MallCueKind.arrived &&
                        !_invalidRoute,
                    allowObjects: (allow) {
                      _allowSceneObjectSpeech = allow;
                      if (!allow && mounted) {
                        unawaited(_vision.announcer.cancel());
                      }
                    },
                  ),
                if (_camera.running) ...[
                  if (!recoverWithCamera)
                    OutlinedButton(
                      onPressed: () {
                        _seekPosition();
                        _refresh(force: true);
                      },
                      child: Text(t('重新確認位置', 'Recheck my location')),
                    ),
                  OutlinedButton(
                    onPressed: () =>
                        _camera.stop(reason: RouteCaptureStatus.paused),
                    child: Text(t('暫停室內導航', 'Pause indoor navigation')),
                  ),
                ],
                if (!arrived)
                  OutlinedButton(
                    onPressed: _shareSessionOK ? _showGuideOptions : null,
                    child: Text(t('更多操作', 'More actions')),
                  ),
                if (_camera.running)
                  ListenableBuilder(
                    listenable: _vision,
                    builder: (_, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        WalkingRecognitionControls(
                          session: _vision,
                          settings: settings,
                          enabled: _recognize,
                          onChanged: (_) => _syncVision(),
                        ),
                        if (_vision.frame case final frame?)
                          Text(
                            appText(
                              resultSummary(
                                frame.detections,
                                minScore: settings.speakThreshold,
                                modelMode: frame.modelMode,
                              ),
                              settings.language,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              if (!arrived && !fixedArrivalRecovery) endControl(),
            ],
          ),
        ),
      ),
    );
  }
}

class _IndoorOutput implements CoordinatedSpeaker {
  _IndoorOutput(this.page);
  final _MallGuidancePageState page;
  @override
  Future<void> speak(String text) async {
    await trySpeak(text, isCurrent: () => true);
  }

  @override
  Future<bool> trySpeak(String text, {required bool Function() isCurrent}) =>
      page._output(
        page._pendingStartSpeech == text
            ? text
            : appText(text, page.settings.language),
        producerCurrent: isCurrent,
      );
  @override
  Future<void> stop() => page._stopOutput();
  @override
  Future<List<String>> languages() => page.routeSpeaker.languages();
}
