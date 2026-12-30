import 'dart:async';

import '../ui/guide_live_question.dart';
import '../ui/app_theme.dart';
import '../ui/guide_design.dart';
import '../ui/guide_recognition_settings.dart';
import '../ui/guide_start_action.dart';
import '../ui/guide_recognition_status.dart';
import '../ui/guide_scene_copy.dart';
import '../ui/guide_reading.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../feedback/feedback_page.dart';
import '../feedback/feedback_trace.dart';
import '../l10n/app_language.dart';
import '../l10n/navigation_text.dart';
import '../scene/live_scene_controller.dart';
import '../scene/live_scene_signal.dart';
import '../scene/scene_backend.dart';
import '../settings/prompt_settings.dart';
import '../settings/app_settings.dart';
import '../tts/flutter_tts_speaker.dart';
import '../tts/speech_coordinator.dart';
import '../vision/platform_vision.dart';
import '../vision/recognition_session.dart';
import '../vision/result_summary.dart';
import '../navigation/navigation_camera_preview.dart';
import '../vision/vision_source.dart';

import '../navigation/navigation_models.dart';
import '../navigation/navigation_page.dart';
import '../navigation/navigation_help.dart';
import '../route_memory/route_audio_note_dialog.dart';
import '../route_memory/route_package.dart';
import '../tts/announcer.dart';
import 'outdoor_replay.dart';
import '../ui/screen_reader.dart';
import 'outdoor_route_page_state.dart';
import 'outdoor_track.dart';
import 'outdoor_covered_passage.dart';
import 'outdoor_covered_localizer.dart';
import 'outdoor_route_store.dart';
import '../mall/mall_camera.dart';
import '../mall/mall_navigation.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/encrypted_route_store.dart';

enum _CoveredNotice {
  verifyEntry,
  unverified,
  cameraInterrupted,
  unavailable,
  exitWaiting,
  direction,
}

class OutdoorReplayPage extends OutdoorRoutePage {
  const OutdoorReplayPage({
    super.key,
    required super.settings,
    required this.snapshot,
    super.location,
    super.speaker,
    super.clock,
    super.wallClock,
    this.visionFactory,
    this.sceneBackend,
    this.preview,
    this.onFinished,
    this.startImmediately = false,
    this.direction = OutdoorReplayDirection.forward,
    this.refreshReverseApproval,
    this.refreshForwardSnapshot,
    this.coveredStore,
    this.coveredVisionFactory,
  });

  final RouteSnapshot snapshot;
  final VisionSource Function()? visionFactory;
  final SceneBackend? sceneBackend;
  final Widget? preview;
  final VoidCallback? onFinished;
  final bool startImmediately;
  final OutdoorReplayDirection direction;
  final Future<RouteSnapshot?> Function()? refreshReverseApproval,
      refreshForwardSnapshot;
  final OutdoorRouteStore? coveredStore;
  final VisionSource Function(RouteObjectFeed)? coveredVisionFactory;

  @override
  State<OutdoorReplayPage> createState() => _OutdoorReplayPageState();
}

class _OutdoorReplayPageState extends OutdoorRoutePageState<OutdoorReplayPage> {
  late final _track = widget.snapshot.document.outdoor!;
  late final _startNotes = _track.startNotes.toList();
  bool get _return => widget.direction == OutdoorReplayDirection.reverse;
  String get _routeName => _return
      ? tr(
          '${widget.snapshot.displayName} · 回程',
          '${widget.snapshot.displayName} · Return',
        )
      : widget.snapshot.displayName;
  bool _validatingReturn = false, _returnUnavailable = false;
  int _returnEpoch = 0;
  bool get _published =>
      !_returnUnavailable &&
      (!_return || widget.snapshot.canReplayReverse) &&
      ((widget.snapshot.published && _track.draftReason == null) ||
          _track.partiallyReplayable);
  bool get _showStartNotes =>
      !_return &&
      _startNotes.isNotEmpty &&
      _published &&
      (_replay == null ||
          (_replay!.state == OutdoorReplayState.checkingDirection &&
              _replay!.currentRecordedSegment == 0 &&
              !_replay!.inGap));
  bool _canPlay(OutdoorMark mark) =>
      (_showStartNotes && _startNotes.contains(mark)) ||
      (_replay?.nearbyMarks.contains(mark) ?? false);
  OutdoorReplay? _replay;
  static const _navigation = MethodChannel('hk.pathguide/navigation');
  int _headingEpoch = 0;
  bool _checkingHeading = false;
  String? _headingMessage;
  Duration? _headingValidUntil;
  Timer? _headingExpiry;
  Duration? _directionWaitSince;
  int _directionWaitPhase = 0;

  String? get _currentHeadingMessage =>
      _active &&
          _headingValidUntil != null &&
          now <= _headingValidUntil! &&
          _replay?.canCheckFacing(now) == true
      ? _headingMessage
      : null;

  void _clearHeading() {
    ++_headingEpoch;
    _headingExpiry?.cancel();
    if (_checkingHeading) {
      unawaited(
        _navigation
            .invokeMethod<void>('cancelStartHeading')
            .catchError((Object _) {}),
      );
    }
    _checkingHeading = false;
    if (_fallbackAnnouncement == _headingMessage) _fallbackAnnouncement = null;
    _headingMessage = null;
    _headingValidUntil = null;
  }

  Future<void> _checkHeading() async {
    final replay = _replay!;
    if (!_active || _checkingHeading) return;
    if (!replay.canCheckFacing(now)) {
      _change(() => replay.tick(now));
      if (replay.state == OutdoorReplayState.checkingDirection) {
        unawaited(
          say(
            tr(
              '未能確認你喺起點企定。請核對起點地標，等候精確定位再試。',
              'Cannot confirm you are stationary at the start. Check the landmark and wait for a precise fix before retrying.',
            ),
            isCurrent: () =>
                replay.state == OutdoorReplayState.checkingDirection,
          ),
        );
      }
      return;
    }
    setState(() {
      _clearHeading();
      ++_guideCueEpoch;
      _checkingHeading = true;
    });
    unawaited(_voice.stopOwned(SpeechChannel.navigation));
    final ticket = _headingEpoch, started = wallTime;
    if (_playing != null) await _stopAudio();
    bool current() => mounted && _active && ticket == _headingEpoch;
    if (!current()) return;
    OutdoorFacing? facing;
    try {
      final result = await _navigation
          .invokeMapMethod<String, dynamic>('checkStartHeading')
          .timeout(const Duration(seconds: 7));
      if (!current()) return;
      final timestamp = result?['sampledAtMillis'],
          degrees = result?['degrees'];
      if (timestamp is int && degrees is num) {
        final sample = DateTime.fromMillisecondsSinceEpoch(
          timestamp,
          isUtc: true,
        );
        final age = wallTime.difference(sample);
        if (!sample.isBefore(started) &&
            !age.isNegative &&
            age <= const Duration(seconds: 1)) {
          facing = replay.startFacing(degrees.toDouble(), now);
        }
      }
    } catch (_) {
      // Missing sensors, cancellation and timeouts give no direction.
    }
    if (!current()) return;
    final message = switch (facing) {
      OutdoorFacing.left => tr(
        '起步方向喺鏡頭左邊。請原地向左慢慢轉，再核對。',
        'The recorded start is to the left of the camera. Turn slowly left in place and check again.',
      ),
      OutdoorFacing.right => tr(
        '起步方向喺鏡頭右邊。請原地向右慢慢轉，再核對。',
        'The recorded start is to the right of the camera. Turn slowly right in place and check again.',
      ),
      OutdoorFacing.opposite => tr(
        '鏡頭同起步方向大致相反。請企定核對起點地標。',
        'The camera faces roughly opposite the recorded direction. Stay still and check the starting landmark.',
      ),
      OutdoorFacing.aligned => tr(
        '鏡頭大致對準起步方向。請自行核對地標同前路，行進方向仍待確認。',
        'Camera roughly aligned. Check the landmark and path yourself. Walking direction is still unconfirmed.',
      ),
      null => tr(
        '未能確認鏡頭朝向。請直立手機再試，或搵同行者核對。',
        'Camera direction uncertain. Hold the phone upright and retry or check with a companion.',
      ),
    };
    setState(() {
      _checkingHeading = false;
      _headingMessage = message;
      _headingValidUntil = now + const Duration(seconds: 4);
    });
    _headingExpiry = Timer(const Duration(seconds: 4), () {
      if (current()) {
        ++_guideCueEpoch;
        unawaited(_voice.stopOwned(SpeechChannel.navigation));
        _change(_clearHeading, announce: true);
      }
    });
    await say(
      message,
      priority: NavigationSpeechPriority.status,
      isCurrent: () => current() && _currentHeadingMessage == message,
    );
  }

  final _audio = RouteNoteAudio();
  OutdoorMark? _playing;
  String? _audioError;
  int _audioEpoch = 0;
  bool _leaving = false;
  bool _confirmingExit = false;
  bool _exitInterrupted = false;
  bool _selectionAnnouncementPending = false;
  String get _selectionIntro => _return
      ? tr(
          '已選擇熟路「${widget.snapshot.displayName}」回程。',
          'Selected return walk "${widget.snapshot.displayName}".',
        )
      : tr(
          '已選擇熟路「${widget.snapshot.displayName}」。',
          'Selected recorded walk "${widget.snapshot.displayName}".',
        );
  bool get _recognize => settings.navigationRecognition;
  bool _sceneStarting = false, _sceneRequested = false;
  String? _fallbackAnnouncement;
  int _sceneEpoch = 0;
  ({String text, int ticket})? _navigationSubmission;
  ({
    String text,
    bool Function() valid,
    String? Function()? latest,
    ({OutdoorReplay replay, int segment, int turn})? maneuver,
  })?
  _routePublication;
  final _submittedReplayTurns =
      <({OutdoorReplay replay, int segment, int turn})>{};
  final _rejectedReplayTurns =
      <({OutdoorReplay replay, int segment, int turn}), int>{};
  ({({OutdoorReplay replay, int segment, int turn}) maneuver, DateTime? last})?
  _retryReplayTurn;
  String? _cameraError, _pendingCameraNotice;
  StreamSubscription<LiveSceneUpdate>? _sceneUpdates;
  Future<void> _sceneWork = Future.value();
  late final _feedback = FeedbackTrace(settings, 'outdoorReplay');
  late final _voice = SpeechCoordinator(_ReplayOutput(this));
  late final LiveSceneController _scene = LiveSceneController(
    capture: _captureScene,
    backend: widget.sceneBackend ?? FirebaseSceneBackend(),
    speaker: _ReplaySceneOutput(this),
    detail: () => settings.sceneDetail,
  )..addListener(_sceneChanged);
  bool _sceneAllowed = true, _fallbackAnnounced = false;
  void _sceneChanged() {
    final allowed = _scene.allowsObjectSpeech;
    if (!allowed && _sceneAllowed) unawaited(_vision.announcer.cancel());
    _sceneAllowed = allowed;
    if (_sceneBorrowing && _scene.objectFallback && !_fallbackAnnounced) {
      _fallbackAnnounced = true;
      final text = tr(
        '描述暫未更新。物件播報按原有設定。請停留原地。',
        'No new description yet. Local object announcements follow your settings. Stay stopped.',
      );
      unawaited(
        _voice.speakStatus(
          text,
          isCurrent: () => mounted && _sceneBorrowing && _scene.objectFallback,
        ),
      );
    } else if (!_scene.objectFallback) {
      _fallbackAnnounced = false;
    }
    _refresh();
  }

  late final RecognitionSession _vision = RecognitionSession(
    createSource: () {
      final camera = _coveredCamera;
      if (camera != null) {
        final feed = camera.objectFeed();
        return widget.coveredVisionFactory?.call(feed) ??
            PlatformVision(routeFeed: feed);
      }
      return (widget.visionFactory ?? PlatformVision.new)();
    },
    announcer: Announcer(
      speaker: _voice.channel(SpeechChannel.environment),
      minSpeakScore: settings.speakThreshold,
      allowsRoutine: () => _allowsRoutineObjects,
    ),
    speakObjects: () =>
        settings.objectSpeech && _playing == null && _scene.allowsObjectSpeech,
  )..addListener(_visionChanged);

  bool get _allowsRoutineObjects =>
      mounted &&
      _active &&
      !_sceneBorrowing &&
      (_coveredActive
          ? _coveredStraightCurrent?.call() == true
          : _replay?.state == OutdoorReplayState.following &&
                _replay?.hasDirectionAt(now) == true &&
                _replay?.nextTurn == null);

  bool get _cameraSupported =>
      widget.visionFactory != null ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
  bool get _sceneSupported =>
      _cameraSupported &&
      (widget.sceneBackend != null ||
          const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'));
  bool get _sceneBorrowing =>
      _sceneRequested &&
      foreground &&
      !_confirmingExit &&
      !_leaving &&
      _replay?.state == OutdoorReplayState.paused &&
      _recognize &&
      _vision.sceneCameraReady;

  bool get _active =>
      foreground &&
      !_leaving &&
      !_confirmingExit &&
      _replay != null &&
      _replay!.state != OutdoorReplayState.paused &&
      !(_coveredActive && _replay!.state == OutdoorReplayState.permission) &&
      _replay!.state != OutdoorReplayState.arrived;

  @override
  void initState() {
    super.initState();
    settings.addListener(_settingsChanged);
    // The user explicitly tapped a usable favourite, not the hub itself.
    if (widget.startImmediately) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            foreground &&
            !_leaving &&
            _published &&
            _replay == null) {
          _selectionAnnouncementPending = true;
          _begin();
        }
      });
    }
  }

  void _refresh() {
    if (!mounted || _leaving) return;
    _vision.announcer.recheckRoutinePermission();
    setState(() {});
  }

  void _settingsChanged() {
    _vision.announcer.minSpeakScore = settings.speakThreshold;
    if (!settings.objectSpeech) {
      _vision.announcer.enabled = false;
      unawaited(_voice.stopOwned(SpeechChannel.environment));
    }
    _refresh();
  }

  void _visionChanged() {
    _feedback.cameraState(_vision.diagnosticCameraState);
    if (!_vision.sceneCameraReady && _sceneRequested) {
      unawaited(_stopScene());
    }
    final status = _vision.cameraHealthNotice ?? _vision.failureNotice;
    if (status != null && _cameraError != status) {
      _cameraError = status;
      _pendingCameraNotice = status;
      _announceCameraNotice();
    }
    if (_vision.ready || !_vision.requested) {
      _cameraError = _pendingCameraNotice = null;
    }
    _refresh();
  }

  String _localized(String text) => appText(text, settings.language);

  bool get _canAnnounceCameraNotice =>
      _replay?.state == OutdoorReplayState.waiting ||
      (_replay?.state == OutdoorReplayState.following &&
          _replay?.nextTurn == null);

  void _announceCameraNotice() {
    final status = _pendingCameraNotice;
    if (status == null ||
        !_active ||
        !_canAnnounceCameraNotice ||
        _voice.owner != null) {
      return;
    }
    _pendingCameraNotice = null;
    unawaited(
      _voice
          .speakStatus(
            _localized(status),
            isCurrent: () =>
                _active &&
                _canAnnounceCameraNotice &&
                _vision.requested &&
                !_vision.ready &&
                _vision.status == status,
          )
          .catchError((Object _) {}),
    );
  }

  bool _guideQuestionOpen = false;
  int _guideCueEpoch = 0;
  GuideQuestionAnswer? _guideAnswer;
  bool get _canAskGuide => guideQuestionReady(
    _vision,
    taskCurrent: mounted && _active && !_leaving && !_confirmingExit,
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
            mounted && _active && !_leaving && cueEpoch == _guideCueEpoch,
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

  MallCamera? _coveredCamera;
  OutdoorCoveredLocalizer? _coveredLocalizer;
  OutdoorCoveredPassage? _coveredPassage;
  Map<String, Uint8List> _coveredReferences = {}, _coveredImages = {};
  bool _coveredPolling = false, _coveredTransition = false;
  // Version authentication and the live camera confirmation both await I/O.
  // Preserve input order; a newer callback must not consume witness 2 first.
  bool _checkingCoveredGps = false;
  final _coveredGpsPending =
      <({LocationFix fix, RouteKeyframe frame, int epoch})>[];
  int _coveredEpoch = 0;
  String? _coveredStatus;
  _CoveredNotice? _coveredNotice;
  bool Function()? _coveredStraightCurrent;
  int _coveredNoticeEpoch = 0;
  bool _coveredVersionInvalid = false;
  Future<void>? _coveredStopping;
  RouteSceneFeed? _coveredSceneFeed;
  RouteKeyframe? _coveredExitFrame;
  Duration? _coveredExitAt;
  OutdoorRouteStore? _coveredStore;
  BoundOutdoorMedia? _coveredBinding;
  Future<bool> _coveredRevisionCurrent(OutdoorRouteStore store) async {
    final binding = _coveredBinding;
    return binding != null && await store.store.isBoundOutdoorCurrent(binding);
  }

  bool get _coveredActive => _replay?.coveredInProgress == true;

  Future<void> _endCovered() {
    final pending = _coveredStopping;
    if (pending != null) return pending;
    final camera = _coveredCamera;
    ++_coveredEpoch;
    _coveredLocalizer = null;
    _coveredPassage = null;
    _coveredReferences = {};
    _coveredImages = {};
    _clearCoveredNotice();
    _coveredBinding = null;
    _coveredStore = null;
    _coveredExitFrame = null;
    _coveredExitAt = null;
    _coveredGpsPending.clear();
    // Feed/model initialization is optional and never owns the route camera.
    // Invalidate it synchronously. RecognitionSession serializes any later
    // direct-camera acquisition behind the canceled generation; the exact
    // route owner is released independently, even if an old loader is pending.
    unawaited(_stopScene().catchError((Object _) {}));
    unawaited(_vision.setRunning(false).catchError((Object _) {}));
    if (_coveredPolling) {
      unawaited(
        _navigation
            .invokeMethod<void>('cancelStartHeading')
            .catchError((Object _) {}),
      );
    }
    final task = () async {
      if (camera != null) {
        final stopped = await camera.stop();
        // Never attempt another lease if native release is unconfirmed.
        if (!stopped) return;
        camera.dispose();
        if (identical(_coveredCamera, camera)) _coveredCamera = null;
      }
    }();
    _coveredStopping = task;
    return task.whenComplete(() => _coveredStopping = null);
  }

  Future<void> _startCovered() async {
    if (_coveredTransition ||
        _coveredStopping != null ||
        !_active ||
        !_coveredActive) {
      return;
    }
    final passage = _replay?.coveredPassage;
    if (passage == null) return;
    _coveredTransition = true;
    final epoch = ++_coveredEpoch;
    bool current() =>
        mounted &&
        _active &&
        _coveredActive &&
        _coveredEpoch == epoch &&
        identical(_replay?.coveredPassage, passage);
    try {
      await _stopScene();
      await _vision.setRunning(false);
      if (!current()) return;
      final document = widget.snapshot.document;
      final all = <String, Uint8List>{}, images = <String, Uint8List>{};
      final store = widget.coveredStore ?? await OutdoorRouteStore.open();
      final binding = await store.store.readBoundOutdoorMedia(
        widget.snapshot,
        requireReverse: _return,
      );
      if (!current()) return;
      _coveredStore = store;
      _coveredBinding = binding;
      final media = binding.media;
      for (final view in document.views) {
        final feature = media[view.featureSha], image = media[view.imageSha];
        if (feature == null || image == null) {
          throw StateError('Missing evidence');
        }
        all[view.viewId] = feature;
        images[view.viewId] = image;
      }
      if (!current()) return;
      final localizer = OutdoorCoveredLocalizer(
        ordered: passage.anchors.map((a) => a.viewId),
        references: all.keys,
        headings: {
          for (final a in passage.anchors) a.viewId: a.headingDegrees!,
        },
      );
      final camera = _coveredCamera ??= MallCamera();
      await camera.start(document.id, widget.snapshot.version, walking: true);
      if (!current()) return;
      if (!camera.running) throw StateError('Camera unavailable');
      _coveredLocalizer = localizer;
      _coveredPassage = passage;
      _coveredReferences = all;
      _coveredImages = images;
      _setCoveredNotice(
        _CoveredNotice.verifyEntry,
        tr('請企定核對已錄地標。', 'Stand still and verify the recorded landmark.'),
      );
      // The visual route is ready. Optional recognition may still prepare
      // its own model; it must not block route state or owner release.
      unawaited(_vision.setRunning(_recognize).catchError((Object _) {}));
    } catch (_) {
      if (current()) {
        _setCoveredNotice(
          _CoveredNotice.unavailable,
          tr(
            '未能確認有蓋路段，請停低搵同行者協助。',
            'Covered passage could not be verified. Stop and ask a companion.',
          ),
        );
      }
    } finally {
      _coveredTransition = false;
      if (!current() && _coveredCamera != null) await _endCovered();
      _refresh();
    }
  }

  void _clearCoveredNotice() {
    ++_coveredNoticeEpoch;
    if (_fallbackAnnouncement == _coveredStatus) _fallbackAnnouncement = null;
    _coveredNotice = null;
    _coveredStraightCurrent = null;
    _coveredStatus = null;
  }

  /// Current covered-route guidance uses the existing priority navigation
  /// speech and screen-reader output. Repeated bad frames do not cancel or
  /// repeatedly submit the same safety warning.
  void _setCoveredNotice(
    _CoveredNotice kind,
    String message, {
    bool force = false,
    bool straight = false,
    bool Function()? evidenceCurrent,
  }) {
    if (!mounted || !_active || !_coveredActive) return;
    if (!force && _coveredNotice == kind && _coveredStatus == message) return;
    if (_fallbackAnnouncement == _coveredStatus) _fallbackAnnouncement = null;
    _coveredNotice = kind;
    _coveredStatus = message;
    final ticket = ++_coveredNoticeEpoch;
    final epoch = _coveredEpoch;
    final replay = _replay;
    ++_guideCueEpoch;
    bool current() =>
        mounted &&
        _active &&
        _coveredActive &&
        identical(replay, _replay) &&
        epoch == _coveredEpoch &&
        ticket == _coveredNoticeEpoch &&
        _coveredStatus == message &&
        (evidenceCurrent?.call() ?? true);
    _coveredStraightCurrent = kind == _CoveredNotice.direction && straight
        ? current
        : null;
    // Synchronously revoke an older navigation generation before submitting
    // this notice. An environment or scene cue cannot outrank navigation.
    final withdrawn = _voice.stopOwned(SpeechChannel.navigation);
    unawaited(() async {
      try {
        await withdrawn;
      } catch (_) {}
      if (current()) await say(message, isCurrent: current);
    }());
    _refresh();
  }

  void _revokeCoveredEvidence(OutdoorCoveredLocalizer localizer) {
    localizer.revokeVote();
    _replay?.revokeCoveredExit();
    _coveredExitFrame = null;
    _coveredExitAt = null;
  }

  void _rejectCoveredObservation(OutdoorCoveredLocalizer localizer) {
    _revokeCoveredEvidence(localizer);
    _setCoveredNotice(
      _CoveredNotice.unverified,
      tr(
        '位置或朝向未能核對，請停低，重新核對地標。',
        'Position or direction unverified. Stop and check the recorded landmark.',
      ),
    );
  }

  void _coveredCameraInterrupted(OutdoorCoveredLocalizer? localizer) {
    localizer?.reset();
    _replay?.revokeCoveredExit();
    _coveredExitFrame = null;
    _coveredExitAt = null;
    _setCoveredNotice(
      _CoveredNotice.cameraInterrupted,
      tr(
        '相機中斷，請停低，重新核對入口。',
        'Camera interrupted. Stop and verify the entry again.',
      ),
    );
  }

  void _invalidateCoveredRoute(OutdoorCoveredLocalizer localizer) {
    localizer.reset();
    _revokeCoveredEvidence(localizer);
    _clearCoveredNotice();
    ++_guideCueEpoch;
    unawaited(_voice.stopOwned(SpeechChannel.navigation));
    _change(() {
      _coveredVersionInvalid = true;
      _replay!.suspend(OutdoorReplayState.paused);
    });
    _syncTracking(false);
  }

  Future<void> _pollCovered() async {
    final camera = _coveredCamera, localizer = _coveredLocalizer;
    final passage = _coveredPassage;
    if (_coveredPolling ||
        !_active ||
        !_coveredActive ||
        _replay?.coveredSeamVerified == true ||
        camera == null ||
        localizer == null ||
        passage == null) {
      return;
    }
    if (!camera.running) {
      _coveredCameraInterrupted(localizer);
      return;
    }
    _coveredPolling = true;
    final epoch = _coveredEpoch;
    bool current() =>
        mounted &&
        _active &&
        _coveredActive &&
        epoch == _coveredEpoch &&
        identical(_coveredCamera, camera) &&
        identical(_coveredLocalizer, localizer) &&
        camera.running;
    try {
      if (_replay?.coveredExitCurrent(now) == true) {
        final frame = _coveredExitFrame, capturedAt = _coveredExitAt;
        if (frame == null ||
            capturedAt == null ||
            !await camera.observationStillCurrent(frame, capturedAt) ||
            !current()) {
          if (current()) _rejectCoveredObservation(localizer);
        }
        // Keep one exact pair window. Refreshing on every pulse would
        // continually invalidate the already collected first GPS witness.
        return;
      }
      // Calibrated true north from the existing native one-shot, then obtain
      // a fresh stationary visual observation. No synthetic heading.
      final requested = wallTime;
      final heading = await _navigation
          .invokeMapMethod<String, dynamic>('checkStartHeading')
          .timeout(const Duration(seconds: 7));
      if (!current()) return;
      final stamp = heading?['sampledAtMillis'], degrees = heading?['degrees'];
      if (stamp is! int || degrees is! num) {
        _rejectCoveredObservation(localizer);
        return;
      }
      final sampled = DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true);
      if (sampled.isBefore(requested) ||
          wallTime.difference(sampled).isNegative ||
          wallTime.difference(sampled) > const Duration(seconds: 1)) {
        _rejectCoveredObservation(localizer);
        return;
      }
      final result = await camera.observe(
        _coveredReferences,
        entranceImages: _coveredImages,
        hasSigns: false,
      );
      if (!current() ||
          result == null ||
          wallTime.difference(sampled) > const Duration(seconds: 2) ||
          !await camera.observationStillCurrent(
            result.frame,
            result.observation.capturedAt,
          ) ||
          !current()) {
        _rejectCoveredObservation(localizer);
        return;
      }
      final proof = localizer.observe(
        result.observation,
        now: camera.now,
        liveHeading: degrees.toDouble(),
      );
      if (proof == null) {
        if (localizer.confirmed == null && !localizer.hasPendingVote) {
          _rejectCoveredObservation(localizer);
        }
        return;
      }
      // Every confirmed pose can authorize a recorded direction, not just
      // exits. Revalidate the exact authenticated selected version before
      // any cue; never silently rebind this active journey to a changed map.
      final store = _coveredStore;
      final boundCurrent =
          store != null && await _coveredRevisionCurrent(store);
      if (!current()) return;
      if (!boundCurrent) {
        _invalidateCoveredRoute(localizer);
        return;
      }
      if (!localizer.isFresh(proof, camera.now) ||
          !await camera.observationStillCurrent(
            result.frame,
            result.observation.capturedAt,
          ) ||
          !current() ||
          !localizer.isFresh(proof, camera.now)) {
        if (current()) {
          // The ordered vote already advanced internally. Don't silently
          // skip an anchor whose cue was never authorized.
          localizer.reset();
          _rejectCoveredObservation(localizer);
        }
        return;
      }
      final anchor = passage.anchors.singleWhere(
        (a) => a.viewId == proof.viewId,
      );
      if (anchor.action == OutdoorCoveredAction.exit) {
        final firstAge = camera.now - proof.first.capturedAt;
        final secondAge = camera.now - proof.second.capturedAt;
        final accepted = _replay?.authorizeCoveredExit(
          now,
          now - firstAge,
          now - secondAge,
          secondCapturedAtUtc: wallTime.subtract(secondAge),
        );
        if (accepted != true) return;
        _coveredExitFrame = result.frame;
        _coveredExitAt = result.observation.capturedAt;
        _setCoveredNotice(
          _CoveredNotice.exitWaiting,
          tr(
            '已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。',
            'Exit landmark confirmed. Stand still while the phone checks your outdoor location and next direction. Wait for a direction before moving.',
          ),
          evidenceCurrent: () =>
              current() &&
              _replay?.coveredExitCurrent(now) == true &&
              camera.now - proof.second.capturedAt <=
                  MallNavigation.maximumFrameAge,
        );
      } else {
        // This is a recorded landmark cue, not a safe passage assertion.
        final direction = switch (anchor.action) {
          OutdoorCoveredAction.left => tr(
            '錄路方向：左轉。',
            'Recorded direction: left.',
          ),
          OutdoorCoveredAction.right => tr(
            '錄路方向：右轉。',
            'Recorded direction: right.',
          ),
          _ => tr('錄路方向：向前。', 'Recorded direction: ahead.'),
        };
        _setCoveredNotice(
          _CoveredNotice.direction,
          '${anchor.name} · ${anchor.level}。$direction',
          force: true,
          straight: anchor.action == OutdoorCoveredAction.straight,
          evidenceCurrent: () =>
              current() && localizer.isFresh(proof, camera.now),
        );
      }
    } catch (_) {
      if (current()) _rejectCoveredObservation(localizer);
    } finally {
      _coveredPolling = false;
      _refresh();
    }
  }

  Future<void> _syncVision() async {
    // Paused replay does not need a second camera: the current owner is on
    // loan only while this explicit scene session is still current.
    if (_sceneBorrowing) return;
    if (_sceneRequested && !_active) unawaited(_stopScene());
    if (_coveredTransition) {
      if (!_active || !_coveredActive) ++_coveredEpoch;
      return;
    }
    if (_active && _coveredActive) {
      if (_coveredLocalizer == null || _coveredCamera?.running != true) {
        if (_coveredCamera != null) {
          await _endCovered();
          if (_coveredCamera != null || !_active || !_coveredActive) return;
        }
        await _startCovered();
      } else {
        await _vision.setRunning(_recognize && _coveredCamera!.running);
      }
      return;
    }
    if (_coveredCamera != null ||
        _coveredLocalizer != null ||
        _coveredStopping != null) {
      await _endCovered();
      if (_coveredCamera != null || !mounted || _leaving) return;
      // Native route owner is now confirmed stopped. A pending recognition
      // transition is only a canceled borrowed feed; queue direct acquisition
      // after that old generation drains. Do not block navigation or reading
      // on it, and do not acquire a camera when paused.
      final run = _cameraSupported && _active && _recognize;
      unawaited(_vision.setRunning(run).catchError((Object _) {}));
      return;
    }
    final run = _cameraSupported && _active && _recognize;
    if (!run && _sceneRequested) unawaited(_stopScene());
    await _vision.setRunning(run);
  }

  Future<Uint8List?> _captureScene() async {
    final source = _vision.source, epoch = _sceneEpoch;
    if (!_sceneBorrowing || !_vision.sceneCameraReady || source is! PlatformVision) {
      return null;
    }
    final feed = _coveredSceneFeed;
    if (_coveredCamera != null && feed == null) return null;
    final bytes = await (feed?.capture() ?? source.captureSceneFrame());
    return _sceneBorrowing &&
            epoch == _sceneEpoch &&
            identical(source, _vision.source)
        ? bytes
        : null;
  }

  Future<void> _stopScene() {
    final wasRequested = _sceneRequested;
    final coveredFeed = _coveredSceneFeed;
    _coveredSceneFeed = null;
    _sceneRequested = false;
    _sceneEpoch++;
    _scene.setAvailable(false);
    final source = _vision.source;
    final subscription = _sceneUpdates;
    _sceneUpdates = null;
    // Send stop to the current owner now; do not wait for a pending stream
    // cancellation or enable acknowledgement before withdrawing observation.
    final stopEpoch = _sceneEpoch;
    Future<void> disable() async {
      try {
        if (coveredFeed != null) {
          await coveredFeed.configure(false);
        } else if (source is PlatformVision &&
            identical(source, _vision.source)) {
          await source.setSceneObservation(false);
        }
      } catch (_) {
        // The paused route releases its borrowed camera below.
      }
    }

    final disabled = disable();
    return Future.wait<void>([
          disabled,
          if (subscription != null) subscription.cancel(),
        ])
        .whenComplete(() {
          if (wasRequested &&
              mounted &&
              !_leaving &&
              stopEpoch == _sceneEpoch &&
              !_sceneRequested) {
            unawaited(_syncVision());
            focusGuidanceRecovery(_recoveryFocus);
          }
        })
        .then<void>((_) {});
  }

  Future<void> _setScene(bool enabled) async {
    if (!enabled) {
      await _stopScene();
      return;
    }
    final source = _vision.source;
    if (_sceneStarting ||
        !_active ||
        !_vision.ready ||
        source is! PlatformVision) {
      return;
    }
    setState(() => _sceneStarting = true);
    final epoch = _sceneEpoch;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(tr('開啟場景描述？', 'Enable scene descriptions?')),
          content: Text(
            guideSceneConsent(
              english: settings.language == AppLanguage.english,
              navigation: true,
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('同意並開始', 'Agree and start')),
            ),
          ],
        ),
      );
      bool current() =>
          mounted &&
          (_active || _sceneBorrowing) &&
          epoch == _sceneEpoch &&
          (_sceneRequested ? _vision.sceneCameraReady : _vision.ready) &&
          identical(source, _vision.source);
      if (accepted != true || !current()) return;
      _sceneRequested = true;
      ++_guideCueEpoch;
      ++_coveredEpoch;
      _guideAnswer = null;
      _coveredLocalizer?.reset();
      _coveredGpsPending.clear();
      _clearCoveredNotice();
      if (_playing != null) unawaited(_stopAudio());
      _clearHeading();
      unawaited(_voice.stop());
      // Stop GPS walking evidence, clear old turns and keep the same camera.
      // No restart on stop: Continue calls the original verified _begin().
      setState(() => _replay!.suspend(OutdoorReplayState.paused));
      unawaited(setLocating(false));
      if (!current()) {
        await _stopScene();
        return;
      }
      await (_sceneWork = _sceneWork
          .then((_) async {
            if (!current()) return;
            final feed = _coveredCamera?.sceneFeed();
            if (_coveredCamera != null && feed == null) {
              throw StateError("Scene unavailable");
            }
            _coveredSceneFeed = feed;
            _sceneUpdates = (feed?.updates ?? source.sceneUpdates).listen(
              (event) {
                if (current() && _sceneRequested) {
                  _scene.observe(event.signal, sourceIssue: event.issue);
                }
              },
              onError: (Object _) {
                if (current() && _sceneRequested) {
                  unawaited(_stopScene());
                  _scene.preparationFailed('scene_stream');
                }
              },
            );
            if (feed != null) {
              if (!await feed.configure(true)) {
                throw StateError("Scene unavailable");
              }
            } else {
              await source.setSceneObservation(true);
            }
            if (!current()) {
              if (feed != null) {
                await feed.configure(false);
              } else if (identical(source, _vision.source)) {
                await source.setSceneObservation(false);
              }
              return;
            }
            _scene.setAvailable(true);
            _scene.setAutomatic(true);
            unawaited(_scene.refreshStatus());
          })
          .catchError((Object _) {
            if (current()) {
              unawaited(_stopScene());
              _scene.preparationFailed('not_ready');
            }
          }));
    } finally {
      _sceneStarting = false;
      _refresh();
    }
  }

  @override
  void onSpeechSubmitted(String message, {required bool voiceOver}) {
    if (voiceOver) _voice.protectScreenReaderCue(message);
    final submission = _navigationSubmission;
    _navigationSubmission = null;
    final publication = _routePublication;
    if (_voice.owner == SpeechChannel.navigation &&
        publication != null &&
        publication.valid() &&
        publication.maneuver != null) {
      _submittedReplayTurns.add(publication.maneuver!);
    }
    _feedback.submitted(
      message,
      voiceOver: voiceOver,
      ticket: submission?.text == message ? submission!.ticket : null,
    );
  }

  @override
  void onSpeechPlayback(TtsPlaybackEvent event) => _feedback.playback(event);

  @override
  Future<void> say(
    String message, {
    bool Function()? isCurrent,
    NavigationSpeechPriority priority = NavigationSpeechPriority.maneuver,
    String? Function()? latestText,
    ({OutdoorReplay replay, int segment, int turn})? maneuver,
  }) async {
    if (!_voice.canSpeakNavigation(priority) || isCurrent?.call() == false) {
      return;
    }
    final generation = ++_guideCueEpoch;
    final text = _localized(message);
    final ticket = _feedback.queue(text);
    bool valid() =>
        mounted &&
        foreground &&
        !_leaving &&
        !_confirmingExit &&
        generation == _guideCueEpoch &&
        (isCurrent?.call() ?? true);
    String? latest() {
      final actual = latestText == null ? text : latestText();
      return actual == null ? null : _localized(actual);
    }

    _routePublication = (
      text: text,
      valid: valid,
      latest: latestText == null ? null : latest,
      maneuver: maneuver,
    );
    try {
      await _voice.speakNavigation(
        text,
        priority: priority,
        isCurrent: valid,
        onEvent: (event) {
          if (event == SceneSpeechEvent.submitted) {
            _navigationSubmission = (text: text, ticket: ticket);
          } else if (event == SceneSpeechEvent.cancelled) {
            _feedback.event('cancelled', {'utterance': ticket, 'text': text});
          }
        },
      );
    } catch (_) {}
  }

  Future<bool> _output(
    String text, {
    required bool Function() producerCurrent,
  }) async {
    if (!mounted ||
        !foreground ||
        _leaving ||
        _confirmingExit ||
        !producerCurrent()) {
      return false;
    }
    final language = settings.language;
    final publication = _voice.owner == SpeechChannel.navigation
        ? _routePublication
        : null;
    bool valid() =>
        mounted &&
        foreground &&
        !_leaving &&
        !_confirmingExit &&
        producerCurrent() &&
        settings.language == language &&
        (publication == null ||
            (_voice.owner == SpeechChannel.navigation &&
                publication.text == text &&
                publication.valid()));
    if (!valid()) return false;
    String? latest() =>
        publication?.latest == null ? text : publication!.latest!();
    final actual = latest();
    if (actual == null || !valid()) return false;
    if (_selectionAnnouncementPending && actual.startsWith(_selectionIntro)) {
      _selectionAnnouncementPending = false;
    }
    if (context.needsLiveRegion) {
      if (!valid()) return false;
      setState(() => _fallbackAnnouncement = actual);
      onSpeechSubmitted(actual, voiceOver: true);
      return true;
    }
    return speakBoundRouteMessage(
      text,
      isCurrent: valid,
      latestText: publication?.latest,
      onFailure: (error) {
        final key = publication?.maneuver;
        // A definite native refusal, unlike an unknown playback failure,
        // can retry once when the same turn receives new measured evidence.
        if (key == null || error is! TtsSubmissionRejected) return;
        _submittedReplayTurns.remove(key);
        final attempt = (_rejectedReplayTurns[key] ?? 0) + 1;
        _rejectedReplayTurns[key] = attempt;
        if (attempt == 1) {
          _retryReplayTurn = (maneuver: key, last: key.replay.lastMeasuredAt);
        }
      },
    );
  }

  String _withReplayDetail(String message) {
    final replay = _replay;
    if (!settings.detailedNavigation ||
        replay == null ||
        replay.state != OutdoorReplayState.following ||
        !replay.hasDirectionAt(now) ||
        replay.nextTurn != null) {
      return message;
    }
    return '$message ${tr('已錄路線剩餘約 ${outdoorDistanceLabel(replay.remaining, false)}。', 'About ${outdoorDistanceLabel(replay.remaining, true)} of the recorded route remaining.')}';
  }

  ({LocationFix fix, String address})? _positionAddress;
  Future<void> _readCurrentPosition() async {
    final replay = _replay;
    final language = settings.language;
    bool active() =>
        mounted &&
        _active &&
        !_sceneBorrowing &&
        identical(replay, _replay) &&
        settings.language == language;
    if (!active() || replay == null) return;
    final fix = positionInfoFix;
    if (fix == null) {
      await say(
        tr(
          '定位暫時不足，無法確認目前位置。',
          'Location is not reliable enough to confirm your current position.',
        ),
        priority: NavigationSpeechPriority.request,
        isCurrent: () => active() && positionInfoFix == null,
      );
      return;
    }
    final address = await positionInfoAddress(fix);
    if (!active()) return;
    if (!identical(fix, positionInfoFix)) {
      await say(
        tr(
          '定位已變更，請重新查詢目前位置。',
          'Location changed. Request your current position again.',
        ),
        priority: NavigationSpeechPriority.request,
        isCurrent: () => active() && !identical(fix, positionInfoFix),
      );
      return;
    }
    final remaining =
        replay.state == OutdoorReplayState.following &&
            replay.hasDirectionAt(now)
        ? replay.remaining.round()
        : null;
    if (address != null && address.trim().isNotEmpty) {
      setState(() => _positionAddress = (fix: fix, address: address));
    }
    bool current() =>
        active() &&
        identical(fix, positionInfoFix) &&
        (remaining == null ||
            (replay.state == OutdoorReplayState.following &&
                replay.hasDirectionAt(now) &&
                replay.remaining.round() == remaining));
    await say(
      navigationPositionText(
        address: address,
        accuracy: fix.accuracy.round(),
        remaining: remaining,
        language: language,
      ),
      priority: NavigationSpeechPriority.request,
      isCurrent: current,
    );
  }

  void _repeat() {
    final replay = _replay!;
    const request = NavigationSpeechPriority.request;
    if (_sceneBorrowing) {
      unawaited(
        say(
          guideSceneHoldMessage(settings.language == AppLanguage.english),
          priority: request,
          isCurrent: () => _sceneBorrowing,
        ),
      );
      return;
    }
    // Recheck evidence before reading even if the UI timer has not fired yet.
    setState(() {
      replay.tick(now);
      _updateDirectionWait(replay);
      if (_headingMessage != null && _currentHeadingMessage == null) {
        _clearHeading();
        ++_guideCueEpoch;
        unawaited(_voice.stopOwned(SpeechChannel.navigation));
      }
    });
    if (_currentHeadingMessage case final message?) {
      final headingEpoch = _headingEpoch;
      // Repeat is informational; starting another orientation check is a
      // separate deliberate action.
      unawaited(
        say(
          message,
          priority: request,
          isCurrent: () =>
              _headingEpoch == headingEpoch &&
              _currentHeadingMessage == message,
        ),
      );
      return;
    }
    if (_playing != null) unawaited(_stopAudio());
    final state = replay.state;
    final walking =
        state == OutdoorReplayState.following &&
        replay.hasDirectionAt(now) &&
        !_sceneBorrowing;
    final turn = walking ? replay.nextTurn : null;
    final next = walking ? replay.nextLandmark : null;
    final waitPhase = _directionWaitPhase;
    unawaited(
      say(
        _withReplayDetail(
          turn != null
              ? _turnText(turn)
              : next != null
              ? tr(
                  '下一個已錄路標係${_markName(next)}。${_crossingAdvisory([next])}',
                  'Next recorded landmark is ${_markName(next)}. ${_crossingAdvisory([next])}',
                )
              : _status(state),
        ),
        priority: request,
        isCurrent: () =>
            identical(replay, _replay) &&
            replay.state == state &&
            (state != OutdoorReplayState.following ||
                replay.hasDirectionAt(now) == walking) &&
            !_sceneBorrowing &&
            _currentHeadingMessage == null &&
            _directionWaitPhase == waitPhase &&
            (turn == null || replay.nextTurn == turn) &&
            (next == null || replay.nextLandmark == next),
      ),
    );
  }

  Widget _cameraControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WalkingRecognitionControls(
        session: _vision,
        settings: settings,
        title: tr('即時物件辨識', 'Live object recognition'),
        enabled: _recognize,
        onChanged: !_active
            ? null
            : (enabled) {
                unawaited(_syncVision());
              },
      ),
      if (_vision.ready && _vision.source != null) ...[
        SizedBox(
          height: 235,
          child: NavigationCameraPreview(
            session: _vision,
            preview:
                widget.preview ??
                (_coveredCamera != null
                    ? const UiKitView(
                        viewType: "hk.pathguide/route_camera/preview",
                      )
                    : null),
          ),
        ),
        Text(
          _localized(
            _vision.cameraHealthNotice ??
                resultSummary(
                  _vision.frame?.detections ?? [],
                  minScore: settings.speakThreshold,
                  modelMode: _vision.frame?.modelMode,
                ),
          ),
        ),
      ],
    ],
  );

  bool _updateDirectionWait(OutdoorReplay replay) {
    final waiting =
        _active &&
        !replay.inGap &&
        replay.hasRouteMatchAt(now) &&
        (replay.state == OutdoorReplayState.checkingDirection ||
            (replay.state == OutdoorReplayState.following &&
                !replay.hasDirectionAt(now)));
    final before = _directionWaitPhase;
    if (!waiting) {
      _directionWaitSince = null;
      _directionWaitPhase = 0;
    } else {
      _directionWaitSince ??= now;
      final waited = now - _directionWaitSince!;
      _directionWaitPhase = waited >= const Duration(seconds: 30)
          ? 2
          : waited >= const Duration(seconds: 15)
          ? 1
          : 0;
    }
    return _directionWaitPhase != before;
  }

  String _directionWaitStatus() => _directionWaitPhase >= 2
      ? tr(
          '暫時未能確認行進方向。請保持原位，可以求助。',
          'Direction unconfirmed. Stay still. Ask for help.',
        )
      : _replay?.canCheckFacing(now) == true
      ? tr(
          '仍未確認行進方向。請企定，核對起步方向或求助。',
          'Travel direction is still unconfirmed. Stay still and check the start direction, or ask for help.',
        )
      : tr(
          '仍未確認行進方向。請企定，核對周圍環境或求助。',
          'Travel direction is still unconfirmed. Stay still and check your surroundings or ask for help.',
        );

  String _status(OutdoorReplayState state) => switch (state) {
    OutdoorReplayState.waiting => tr(
      '等緊精確定位，核對實錄路線。',
      'Waiting for a precise fix to check the recorded route.',
    ),
    OutdoorReplayState.wrongStart => tr(
      _return ? '目前未喺回程起點。請返回已核對回程起點再試。' : '目前未喺錄製起點。請返回當日錄製嘅起點再試。',
      _return
          ? 'You are away from the verified return start. Return there and retry.'
          : 'You are away from the recorded start. Return there and try again.',
    ),
    OutdoorReplayState.checkingDirection =>
      _replay!.inGap
          ? _replay!.atManualGapConnection
                ? tr(
                    '同行者已走過未錄部分，呢度無 GPS 方向。請核對下一個可用路段嘅位置同起步方向。',
                    'A companion walked the missing part. No GPS directions here. Verify your position and starting direction at the next usable section.',
                  )
                : _replay!.atPartlyNotedGap
                ? _mixedGapNotice()
                : tr(
                    '接近下一個已錄路段，仍需核對起步方向，未恢復實錄指引。',
                    'Near the next recorded section. Check its starting direction before recorded guidance resumes.',
                  )
          : _directionWaitPhase > 0
          ? _directionWaitStatus()
          : _replay!.hasDepartureBearing
          ? tr(
              '接近起點，行進方向未確認。請企定，手機直立，背面朝前，按「核對起步方向」。',
              'Near the start. Walking direction unconfirmed. Stand still, phone upright with its back facing forward. Tap Check start direction.',
            )
          : tr(
              '接近起點。起步軌跡唔夠清晰，未能判斷朝向。請企定，核對起點地標或搵同行者幫手。',
              'Near the start. The recorded path does not give a clear initial direction. Stand still and check the landmark or ask a companion.',
            ),
    OutdoorReplayState.reverse => tr(
      '你可能沿所選路線嘅反方向行緊。請停低核對行走方向。',
      'You may be walking opposite to the selected direction. Stop and check your direction.',
    ),
    OutdoorReplayState.following =>
      _replay?.hasDirectionAt(now) != true && _directionWaitPhase > 0
          ? _directionWaitStatus()
          : _replay?.hasDirectionAt(now) != true
          ? tr(
              '請停低。已核對位置及路段，但行進方向未確認。請保持鏡頭向前，或求助。',
              'Stop. Location and route checked, but travel direction is unverified. Keep the camera facing forward, or ask for help.',
            )
          : tr(
              _return ? '已對上實錄軌跡，沿已核對回程方向重行。' : '已對上實錄軌跡，沿錄製方向重行。',
              _return
                  ? 'Matched the recorded track. Follow the return route.'
                  : 'Matched the recorded track. Follow it forward.',
            ),
    OutdoorReplayState.offRoute => tr(
      '你可能已偏離實錄路線。請停低，按「重新確認位置」。等手機重新對上路線先再行。',
      'You may be off the recorded route. Stop and tap “Recheck my location”. Wait until the route is confirmed before moving.',
    ),
    OutdoorReplayState.ambiguous => tr(
      '附近路段或入口未能分辨。請停低，按「重新確認位置」。等手機重新對上路線先再行。',
      'Nearby paths or entrances cannot be distinguished. Stop and tap “Recheck my location”. Wait until the route is confirmed before moving.',
    ),
    OutdoorReplayState.weak => tr(
      '定位暫時不足。請停低，等手機確認位置。需要再試，可按「重新確認位置」。',
      'Location is uncertain. Stop and wait for the phone to confirm your position. To try again, tap “Recheck my location”.',
    ),
    OutdoorReplayState.permission => tr(
      '未有精確定位。請喺系統設定允許 App 使用時取得精確定位。返回後按「重新確認位置」。',
      'Precise Location is unavailable. Allow Precise Location while using the app in Settings. Return and tap “Recheck my location”.',
    ),
    OutdoorReplayState.paused =>
      _coveredVersionInvalid
          ? tr(
              '路線已改變或未能驗證，請結束重行並返回路線列表重新選擇。',
              'Route changed or could not be verified. End replay and select it again from the route list.',
            )
          : tr(
              '重行已暫停。按繼續重新核對位置。',
              'Replay paused. Resume to check your position again.',
            ),
    OutdoorReplayState.nearEnd =>
      !_replay!.lastRecordedSection
          ? _replay!.nextVerifiedRepairJoin
                ? tr(
                    '接近已覆核補錄接駁位，下一段仍需重新核對。',
                    'Near the reviewed repair join. The next section must be independently checked.',
                  )
                : _replay!.nextManualGapConnection
                ? tr(
                    '接近呢段終點。同行者已確認接駁，未錄部分無 GPS 方向。下一個可用路段要重新核對位置同行進方向。',
                    'Near this section’s end. A companion walked the connection, but there are no GPS directions through the missing part. Verify position and direction at the next usable section.',
                  )
                : _replay!.nextPartlyNotedGap
                ? _mixedGapNotice()
                : tr(
                    '接近呢段終點。中間接駁未核實，無 GPS 方向。下一段要重新定位。',
                    'Near this section’s end. The connection has not been verified. There are no GPS directions through it. Recheck location at the next section.',
                  )
          : _replay!.nextManualGapConnection || _replay!.nextPartlyNotedGap
          ? _lastSectionNotice()
          : _replay!.partial
          ? tr(
              '已接近最後一個可用實錄路段終點，未代表到達整條路線目的地。',
              'Near the end of the available recording. This does not establish arrival at the full destination.',
            )
          : tr(
              '已接近實錄終點，定位未能分辨入口。請核對你當日到達嘅位置。',
              'Near the recorded endpoint. GPS cannot identify the entrance. Check where the recording ended.',
            ),
    OutdoorReplayState.gap =>
      _coveredActive
          ? (_coveredStatus ??
                tr(
                  "有蓋路段，正在核對視覺地標。",
                  "Covered passage: checking recorded visual landmarks.",
                ))
          : _replay!.atVerifiedRepairJoin
          ? tr(
              '已到補錄接駁位，實錄指引暫停，核對下一個實錄路段後恢復。',
              'At the reviewed repair join. Recorded directions are paused until the next recorded section is independently verified.',
            )
          : _replay!.atManualGapConnection
          ? tr(
              '同行者已親身走過未錄部分，但無 GPS 方向。請停低核對位置，或搵同行者幫手。到下一個可用路段，確認位置同行進方向後先恢復指引。',
              'A companion walked the missing part, but it has no GPS directions. Stop and check your position or ask a companion. Guidance resumes only after your position and direction match the next usable section.',
            )
          : _replay!.atPartlyNotedGap
          ? _mixedGapNotice()
          : tr(
              '中間接駁未核實，無 GPS 方向。請停低核對位置，或搵同行者幫手。下一個可用路段確認位置同行進方向後先恢復。',
              'The connection has not been verified and has no GPS directions. Stop and check your position or ask a companion. Guidance resumes only after your position and direction match the next usable section.',
            ),
    OutdoorReplayState.arrived =>
      _replay!.partial
          ? tr(
              '已結束可用實錄路段，未確認全程到達。',
              'Available recorded sections finished. Full-trip arrival was not verified.',
            )
          : _return
          ? tr(
              '你已確認到達回程終點，重行結束。',
              'Return endpoint confirmed. Replay finished.',
            )
          : tr('你已確認到達，重行結束。', 'Arrival confirmed. Replay finished.'),
  };

  String _mixedGapNotice() => tr(
    '同行者只確認過部分接駁。中間無完整 GPS 方向。請停低，核對下一個可用路段嘅位置同起步方向。',
    'A companion confirmed only some connections. There are no continuous GPS directions here. Stop and verify your position and direction at the next usable section.',
  );

  String _lastSectionNotice() {
    final completeNote = _replay!.nextManualGapConnection;
    return tr(
      '${completeNote ? "同行者已確認前面接駁" : "同行者只確認過部分接駁"}，但無下一段可用 GPS 指引。請喺呢段終點停低核對。未確認到達目的地。',
      '${completeNote ? "A companion confirmed the connection ahead" : "A companion confirmed only some connections ahead"}, but there is no next usable GPS section. Stop and check at the end of this section. Arrival is not confirmed.',
    );
  }

  String _markName(OutdoorMark mark) => tr(mark.kind.zh, mark.kind.en);

  String _crossingAdvisory(Iterable<OutdoorMark> marks) =>
      marks.any(
        (mark) => const {
          OutdoorMarkKind.pedestrianSignal,
          OutdoorMarkKind.zebraCrossing,
          OutdoorMarkKind.audibleCrossing,
          OutdoorMarkKind.crossingRefuge,
        }.contains(mark.kind),
      )
      ? tr(
          '只係已錄過路設施，唔代表而家可以過馬路。過路前停低，自行核對交通情況。',
          'Recorded crossing facility only, not permission to cross. Stop before crossing and check traffic independently.',
        )
      : '';
  String _turnText(({int metres, bool left}) turn) {
    final direction = turn.left
        ? tr('左轉', 'turn left')
        : tr('右轉', 'turn right');
    return turn.metres <= 3
        ? tr(
            '實錄路線喺附近$direction。',
            'The recorded route turns ${turn.left ? 'left' : 'right'} nearby.',
          )
        : tr(
            '實錄路線約 ${turn.metres} 米後$direction。',
            'The recorded route goes ${turn.metres} metres, then $direction.',
          );
  }

  void _change(VoidCallback action, {bool announce = false}) {
    final replay = _replay!;
    final previous = replay.state, cue = replay.cue;
    final previousTurn = replay.nextTurn;
    final previousIdentity = replay.currentTurnIdentity;
    final previousDirection = replay.hasDirection;
    late bool directionWaitChanged;
    setState(() {
      action();
      directionWaitChanged = _updateDirectionWait(replay);
    });
    _vision.announcer.recheckRoutinePermission();
    final walking = replay.hasDirectionAt(now);
    final changedDirection = previousDirection != walking;
    if (previous != replay.state ||
        changedDirection ||
        previousIdentity != replay.currentTurnIdentity ||
        previousTurn?.left != replay.nextTurn?.left) {
      ++_guideCueEpoch;
      // Retired accessibility content must not reappear on the paused or
      // completed presentation while a fresh status is waiting to submit.
      _fallbackAnnouncement = null;
    }
    if ((_checkingHeading && !replay.canCheckFacing(now)) ||
        (_headingMessage != null && _currentHeadingMessage == null)) {
      setState(_clearHeading);
      ++_guideCueEpoch;
      unawaited(_voice.stopOwned(SpeechChannel.navigation));
      announce = true;
    }
    if (settings.feedbackEnabled && previous != replay.state) {
      final state = replay.state;
      _feedback.context = switch (state) {
        OutdoorReplayState.weak ||
        OutdoorReplayState.paused ||
        OutdoorReplayState.permission => {'state': state.name},
        _ => {
          ..._feedback.context,
          'state': state.name,
          'segment': replay.matchedSegment,
        },
      };
      _feedback.event('state');
    }
    if ((previousDirection && !walking) ||
        (previousTurn != null && replay.nextTurn == null) ||
        (previous != replay.state && replay.state == OutdoorReplayState.gap)) {
      unawaited(_voice.stopOwned(SpeechChannel.navigation));
    }
    if (_playing != null &&
        (previous != replay.state ||
            (replay.nextTurn != null && previousTurn == null) ||
            !_canPlay(_playing!))) {
      unawaited(_stopAudio());
    }
    final identity = replay.currentTurnIdentity;
    final key = identity == null
        ? null
        : (
            replay: replay,
            segment: identity.recordedSegment,
            turn: identity.turn,
          );
    final retry = _retryReplayTurn;
    final newRetry =
        retry != null &&
        retry.maneuver == key &&
        replay.lastMeasuredAt != null &&
        retry.last != null &&
        replay.lastMeasuredAt!.isAfter(retry.last!) &&
        walking;
    if (retry != null && retry.maneuver != key) _retryReplayTurn = null;
    if (!announce &&
        !directionWaitChanged &&
        !changedDirection &&
        previous == replay.state &&
        cue == replay.cue &&
        !newRetry) {
      return;
    }
    final pendingMarks = replay.takeNewMarks();
    final newMarks = walking ? pendingMarks : <OutdoorMark>[];
    final turn = walking ? replay.nextTurn : null;
    final wantsTurn =
        turn != null &&
        key != null &&
        !_submittedReplayTurns.contains(key) &&
        (_rejectedReplayTurns[key] ?? 0) < 2 &&
        (previousIdentity != identity || previousTurn == null || newRetry);
    if (newRetry) _retryReplayTurn = null;
    final selection = _selectionAnnouncementPending ? _selectionIntro : null;
    final describeState =
        announce ||
        directionWaitChanged ||
        changedDirection ||
        previous != replay.state;
    final state = replay.state;
    final language = settings.language;
    final waitPhase = _directionWaitPhase;
    bool sameTurn() =>
        wantsTurn &&
        identical(_replay, replay) &&
        replay.hasDirectionAt(now) &&
        replay.currentTurnIdentity == identity &&
        replay.nextTurn != null;
    bool valid() =>
        identical(_replay, replay) &&
        replay.state == state &&
        language == settings.language &&
        waitPhase == _directionWaitPhase &&
        (state != OutdoorReplayState.following ||
            replay.hasDirectionAt(now) == walking) &&
        (wantsTurn ? sameTurn() : newMarks.every(replay.nearbyMarks.contains));
    String? latest() {
      if (!valid()) return null;
      final currentlyNearby = newMarks
          .where(replay.nearbyMarks.contains)
          .toList();
      final turnNow = sameTurn() ? replay.nextTurn : null;
      final text = [
        ?selection,
        if (describeState) _status(state),
        if (turnNow != null) _turnText(turnNow),
        if (currentlyNearby.isNotEmpty)
          tr(
            '附近路標，${currentlyNearby.map(_markName).join('、')}。${_crossingAdvisory(currentlyNearby)}',
            'Nearby landmarks, ${currentlyNearby.map(_markName).join(', ')}. ${_crossingAdvisory(currentlyNearby)}',
          ),
      ].join(' ');
      // Statistics belong to deliberate repeat/details, not automatic cues.
      return text.isEmpty ? null : text;
    }

    final message = latest();
    if (message != null && _playing == null) {
      unawaited(
        say(
          message,
          isCurrent: valid,
          latestText: wantsTurn ? latest : null,
          maneuver: wantsTurn ? key : null,
          priority:
              directionWaitChanged && !changedDirection && previous == state
              ? NavigationSpeechPriority.status
              : !walking
              ? NavigationSpeechPriority.safety
              : NavigationSpeechPriority.maneuver,
        ),
      );
    }
  }

  bool _planningGap = false;
  Future<void> _planGap() async {
    final replay = _replay;
    final coordinate = replay?.nextRecordedStart;
    if (_planningGap ||
        _coveredActive ||
        _leaving ||
        coordinate == null ||
        replay!.state != OutdoorReplayState.gap) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr(
            '用地圖規劃至下一個實錄路段？',
            'Plan a map route to the next recorded section?',
          ),
        ),
        content: Text(
          tr(
            '會暫停熟路重行，另行核對地圖步行路線；不會補寫缺口或自動更改實錄路線。返回後需要重新核對實錄位置。',
            'Recorded replay will pause. Review a separate map walking route; it will not fill or change the recorded track. The recorded position must be checked again on return.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('規劃步行路線', 'Plan walking route')),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _leaving ||
        replay.state != OutdoorReplayState.gap ||
        replay.nextRecordedStart != coordinate) {
      return;
    }
    _planningGap = true;
    try {
      _pause();
      await Future.wait([
        setLocating(false),
        _voice.stop(),
        _syncVision(),
        if (_playing != null) _stopAudio(),
      ]);
      if (!mounted || _leaving || !foreground) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _GapMapNavigation(
            settings: settings,
            destination: Place(
              provider: MapProvider.apple,
              id: 'coordinate/gap/${replay.currentRecordedSegment}',
              name: tr('下一個實錄路段起點', 'Next recorded section start'),
              address: tr(
                '獨立地圖步行路線，非實錄指引',
                'Independent map walking route, not recorded guidance',
              ),
              coordinate: coordinate,
            ),
          ),
        ),
      );
      if (mounted && !_leaving) focusGuidanceRecovery(_recoveryFocus);
    } finally {
      _planningGap = false;
    }
  }

  Widget _gapPlanningButton() => OutlinedButton(
    onPressed: _planningGap ? null : _planGap,
    child: Text(tr('用地圖規劃至下一個實錄路段', 'Plan map route to next recorded section')),
  );

  String get _changedRecordingMessage => _return
      ? tr(
          '回程核對已改變或無法確認，請返回路線列表重新選擇。',
          'Return approval changed or could not be verified. Return to the route list and select again.',
        )
      : tr(
          '呢條路線已更新或暫時未能核對。未開始去程，請返回列表重新選擇。',
          'The route changed or cannot be checked. Outbound navigation has not started. Return to the list and select again.',
        );

  Future<void> _begin() async {
    if (_sceneRequested ||
        !_published ||
        _validatingReturn ||
        _coveredVersionInvalid) {
      return;
    }
    var snapshot = widget.snapshot;
    final refresh = _return
        ? widget.refreshReverseApproval
        : widget.refreshForwardSnapshot;
    if (refresh != null) {
      final epoch = ++_returnEpoch;
      setState(() => _validatingReturn = true);
      try {
        final actual = await refresh();
        if (!mounted || _leaving || !foreground || epoch != _returnEpoch) {
          return;
        }
        if (actual == null ||
            actual.document.id != snapshot.document.id ||
            (_return && !actual.canReplayReverse) ||
            actual.version != snapshot.version ||
            actual.manifestSha != snapshot.manifestSha ||
            !setEquals(
              actual.reverseApproval?.verifiedSegments,
              snapshot.reverseApproval?.verifiedSegments,
            )) {
          throw StateError('Return approval changed');
        }
        snapshot = actual;
      } catch (_) {
        if (mounted && !_leaving && epoch == _returnEpoch) {
          setState(() => _returnUnavailable = true);
          unawaited(say(_changedRecordingMessage));
        }
        return;
      } finally {
        if (mounted && epoch == _returnEpoch) {
          setState(() => _validatingReturn = false);
        }
      }
    }
    if (!mounted || _leaving || !foreground) return;
    if (_replay == null) _selectionAnnouncementPending = true;
    _replay ??= OutdoorReplay.forDirection(snapshot, widget.direction);
    if (_coveredActive) {
      _coveredLocalizer?.reset();
      _clearCoveredNotice();
    }
    _change(() => _replay!.suspend(OutdoorReplayState.waiting), announce: true);
    _syncTracking(true);
  }

  void _syncTracking(bool enabled) {
    unawaited(setLocating(enabled, restart: enabled));
    unawaited(_syncVision());
  }

  @override
  void onFix(LocationFix fix) {
    if (_sceneRequested) return;
    if (_replay?.coveredExitCurrent(now) == true) {
      final frame = _coveredExitFrame, localizer = _coveredLocalizer;
      if (frame == null || localizer == null) return;
      if (_coveredGpsPending.length >= 2) {
        // Cannot check every witness in time. Drop the entire pair rather
        // than skip a possibly conflicting fix or manufacture a direction.
        _coveredGpsPending.clear();
        _rejectCoveredObservation(localizer);
        return;
      }
      _coveredGpsPending.add((fix: fix, frame: frame, epoch: _coveredEpoch));
      if (!_checkingCoveredGps) unawaited(_drainCoveredGps());
      return;
    }
    _applyFix(fix);
  }

  Future<void> _drainCoveredGps() async {
    _checkingCoveredGps = true;
    try {
      while (_coveredGpsPending.isNotEmpty) {
        final job = _coveredGpsPending.removeAt(0);
        if (!mounted ||
            !_active ||
            _coveredEpoch != job.epoch ||
            !identical(_coveredExitFrame, job.frame) ||
            _replay?.coveredExitCurrent(now) != true) {
          continue;
        }
        await _checkCoveredGpsFix(job.fix);
      }
    } finally {
      _checkingCoveredGps = false;
    }
  }

  Future<void> _checkCoveredGpsFix(LocationFix fix) async {
    final camera = _coveredCamera, frame = _coveredExitFrame;
    final capturedAt = _coveredExitAt, epoch = _coveredEpoch;
    final localizer = _coveredLocalizer;
    bool current() =>
        mounted &&
        _active &&
        epoch == _coveredEpoch &&
        identical(_coveredExitFrame, frame) &&
        _replay?.coveredExitCurrent(now) == true;
    if (camera == null ||
        frame == null ||
        capturedAt == null ||
        localizer == null) {
      return;
    }
    final store = _coveredStore;
    final boundCurrent = store != null && await _coveredRevisionCurrent(store);
    if (!current()) return;
    if (!boundCurrent) {
      _invalidateCoveredRoute(localizer);
      return;
    }
    if (!await camera.observationStillCurrent(frame, capturedAt) ||
        !current()) {
      if (current()) _rejectCoveredObservation(localizer);
      return;
    }
    _applyFix(fix);
  }

  void _applyFix(LocationFix fix) => _change(() {
    final covered = _coveredActive;
    if (covered &&
        _replay!.coveredSeamVerified &&
        _coveredCamera?.running != true) {
      _replay!.suspend(OutdoorReplayState.gap);
      _coveredCameraInterrupted(_coveredLocalizer);
    }
    _replay!.fix(fix, now, wallTime);
    if (covered != _coveredActive) unawaited(_syncVision());
    if (settings.feedbackEnabled) {
      _feedback.context = {
        if (usableOutdoorFix(fix, now, wallTime)) ...{'accuracy': fix.accuracy},
        'state': _replay!.state.name,
        'camera': _vision.diagnosticCameraState,
        'segment': _replay!.matchedSegment,
      };
      _feedback.event('location');
    }
  });
  @override
  void onLocationError(bool permission) {
    if (_sceneRequested) return;
    if (_coveredActive && !permission) {
      // GPS uncertainty is expected inside a covered passage; it does not
      // synthesize a location or invalidate otherwise fresh visual evidence.
      final localizer = _coveredLocalizer;
      if (_coveredNotice == _CoveredNotice.exitWaiting && localizer != null) {
        _rejectCoveredObservation(localizer);
      } else {
        _replay?.revokeCoveredExit();
      }
      return;
    }
    _change(
      () => _replay!.suspend(
        permission ? OutdoorReplayState.permission : OutdoorReplayState.weak,
      ),
    );
    if (_coveredActive && permission) unawaited(_syncVision());
  }

  @override
  void onPulse() {
    if (_replay != null) _change(() => _replay!.tick(now));
    _announceCameraNotice();
    if (_coveredActive && _active) {
      if (_replay?.coveredSeamVerified == true) {
        if (_coveredCamera?.running != true) {
          _replay?.suspend(OutdoorReplayState.gap);
          _coveredCameraInterrupted(_coveredLocalizer);
        }
        return;
      }
      final localizer = _coveredLocalizer, camera = _coveredCamera;
      final proof = localizer?.confirmed;
      if (localizer != null &&
          ((_coveredNotice == _CoveredNotice.exitWaiting &&
                  _replay?.coveredExitCurrent(now) != true) ||
              (proof != null &&
                  camera != null &&
                  _replay?.coveredExitCurrent(now) != true &&
                  !localizer.isFresh(proof, camera.now)))) {
        _rejectCoveredObservation(localizer);
      }
      unawaited(_pollCovered());
    }
  }

  @override
  void onForegroundChanged(bool enabled) {
    if (!enabled && _sceneRequested) unawaited(_stopScene());
    if (!enabled && _confirmingExit) _exitInterrupted = true;
    if (!enabled && _playing != null) setState(() => unawaited(_stopAudio()));
    if (!enabled && _replay != null) {
      _sceneEpoch++;
      _change(() => _replay!.suspend(OutdoorReplayState.paused));
      unawaited(_syncVision());
      _feedback.clear();
    }
  }

  void _pause() {
    if (_sceneRequested) unawaited(_stopScene());
    _change(() => _replay!.suspend(OutdoorReplayState.paused));
    _syncTracking(false);
  }

  void _confirmEnd() {
    _change(() => _replay!.confirmEnd(now));
    if (_replay!.state == OutdoorReplayState.arrived) {
      _syncTracking(false);
      // Record completion only after the replay engine accepts the user's
      // explicit, independently verified endpoint confirmation.
      if (!_replay!.partial) {
        unawaited(
          settings.recordCompletedOutdoorRoute(widget.snapshot.document.id),
        );
      }
    }
  }

  Future<void> _stopAudio() {
    ++_audioEpoch;
    _playing = null;
    return _audio.cancel();
  }

  Future<void> _playAudio(OutdoorMark mark) async {
    if (_playing != null || !foreground || !_canPlay(mark)) {
      return;
    }
    final ticket = ++_audioEpoch;
    setState(() {
      _playing = mark;
      _audioError = null;
    });
    await _voice.stop();
    if (!mounted || ticket != _audioEpoch || !foreground) return;
    try {
      await _audio.play(mark.audio!);
    } catch (_) {
      if (mounted && ticket == _audioEpoch) {
        setState(
          () => _audioError = tr('未能播放錄音備註。', 'Could not play the audio note.'),
        );
        await _audio.cancel();
      }
    } finally {
      if (mounted && ticket == _audioEpoch) setState(() => _playing = null);
    }
  }

  Widget _audioButton(OutdoorMark mark, {bool start = false}) => OutlinedButton(
    onPressed: _playing == mark
        ? () => setState(() => unawaited(_stopAudio()))
        : _playing == null && !_checkingHeading
        ? () => _playAudio(mark)
        : null,
    child: Text(
      _playing == mark
          ? tr('停止播放', 'Stop playback')
          : start
          ? tr('播放起點錄音', 'Play start recording')
          : tr('播放錄音備註', 'Play audio note'),
    ),
  );

  List<Widget> _markWidgets(OutdoorMark mark, {OutdoorReplay? nearby}) {
    final start = nearby == null;
    final note = mark.text;
    if (note == null) {
      if (!start && mark.audio == null) {
        return [
          Text(tr('路標，${_markName(mark)}', 'Landmark, ${_markName(mark)}')),
          if (_crossingAdvisory([mark]).isNotEmpty)
            Text(_crossingAdvisory([mark])),
        ];
      }
      if (RouteNoteAudio.supported) return [_audioButton(mark, start: start)];
      return [if (!start) const SizedBox.shrink()];
    }
    return [
      Text(note),
      if (start || !MediaQuery.accessibleNavigationOf(context))
        OutlinedButton(
          onPressed: _playing == null && (!start || !_checkingHeading)
              ? () => say(
                  start ? tr('起點線索，$note', 'Start clue. $note') : note,
                  isCurrent: () =>
                      nearby?.nearbyMarks.contains(mark) ?? _showStartNotes,
                )
              : null,
          child: Text(
            start
                ? tr('讀出起點線索', 'Read start clue')
                : tr('讀出文字備註', 'Read text note'),
          ),
        ),
    ];
  }

  Widget _startClues() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        header: true,
        child: Text(tr('錄路時嘅起點線索', 'Recorded start clues')),
      ),
      for (final mark in _startNotes) ..._markWidgets(mark),
      if (_audioError != null) Text(_audioError!),
    ],
  );

  Future<void> _back({bool finished = false}) async {
    if (_leaving || _confirmingExit) return;
    final replay = _replay;
    if (replay != null && replay.state != OutdoorReplayState.arrived) {
      final wasActive = _active;
      _exitInterrupted = false;
      // A confirmation is not a passive overlay: invalidate old directions,
      // camera evidence and recorded audio before presenting the decision.
      setState(() {
        _confirmingExit = true;
        ++_guideCueEpoch;
        _guideAnswer = null;
        _fallbackAnnouncement = null;
        replay.suspend(OutdoorReplayState.paused);
      });
      _clearHeading();
      // RecognitionSession invalidates its evidence synchronously and
      // serializes native camera teardown/restart. An unavailable camera must
      // not prevent GPS navigation from recovering after the dialog.
      unawaited(_syncVision().catchError((Object _) {}));
      final stopped = Future.wait([
        setLocating(false),
        _voice.stop(),
        if (_playing != null) _stopAudio(),
      ]);
      var end = false;
      try {
        end =
            await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (dialog) => AlertDialog(
                scrollable: true,
                title: Text(tr('結束重行？', 'End replay?')),
                content: Text(
                  tr(
                    '確認結束會停止今次重行，原已錄路線仍然保留。繼續重行會重新核對目前位置。',
                    'Ending stops this replay and keeps your saved recording. Continuing checks your current position again.',
                  ),
                ),
                actions: [
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(tr('繼續重行', 'Continue replay')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(tr('確認結束', 'Confirm end')),
                  ),
                ],
              ),
            ) ==
            true;
        await stopped;
      } finally {
        if (mounted) setState(() => _confirmingExit = false);
      }
      if (!mounted || _leaving) return;
      if (!end) {
        if (wasActive &&
            foreground &&
            !_exitInterrupted &&
            identical(_replay, replay)) {
          // Same replay engine/route/index; old GPS and camera evidence was
          // stopped. Fresh capture starts before any recorded turn can return.
          _begin();
        }
        if (foreground) focusGuidanceRecovery(_recoveryFocus);
        return;
      }
    }
    _leaving = true;
    ++_returnEpoch;
    _clearHeading();
    // Request camera stop before exiting; a native permission/startup call
    // must not trap the user in an already-ended location session.
    unawaited(_syncVision().catchError((Object _) {}));
    await Future.wait([
      setLocating(false),
      _voice.stop(),
      if (_playing != null) _stopAudio(),
    ]);
    if (mounted) {
      Navigator.pop(context);
      if (finished) widget.onFinished?.call();
    }
  }

  bool _reading = false;
  Future<void> _readDuringTrip() async {
    if (_reading || _leaving || _replay == null) return;
    _reading = true;
    try {
      await openReadingDuringGuidance(
        context: context,
        settings: settings,
        prepare: () async {
          _pause();
          await Future.wait([setLocating(false), _voice.stop(), _syncVision()]);
          return _coveredCamera == null &&
              !_coveredTransition &&
              _coveredStopping == null;
        },
        onReturn: () => focusGuidanceRecovery(_recoveryFocus),
      );
    } finally {
      _reading = false;
    }
  }

  final _recoveryFocus = FocusNode(debugLabel: 'recorded walk recovery');

  @override
  void dispose() {
    _recoveryFocus.dispose();
    _leaving = true;
    ++_returnEpoch;
    _clearHeading();
    settings.removeListener(_settingsChanged);
    _vision.removeListener(_visionChanged);
    _scene.removeListener(_sceneChanged);
    if (_sceneRequested) unawaited(_stopScene());
    if (_coveredCamera != null || _coveredTransition) unawaited(_endCovered());
    _scene.dispose();
    _vision.dispose();
    unawaited(_voice.stop());
    _feedback.dispose();
    if (_playing != null) unawaited(_stopAudio());
    super.dispose();
  }

  Widget _activeReplayStage(OutdoorReplayState state) {
    final sceneCopy = guideSceneCopy(
      english: settings.language == AppLanguage.english,
      configured: _sceneSupported,
      running: _sceneRequested,
      ready: _vision.ready,
      scene: _scene,
      permissionDenied: guidePermissionFailure(_vision.failureNotice ?? ''),
      startFailed: _scene.preparationCode != null,
    );
    final replay = _replay!;
    final turn = replay.hasDirectionAt(now) ? replay.nextTurn : null;
    final recover = const {
      OutdoorReplayState.wrongStart,
      OutdoorReplayState.reverse,
      OutdoorReplayState.offRoute,
      OutdoorReplayState.ambiguous,
      OutdoorReplayState.weak,
      OutdoorReplayState.permission,
      OutdoorReplayState.gap,
    }.contains(state);
    final statusText = _sceneBorrowing
        ? guideSceneHoldMessage(settings.language == AppLanguage.english)
        : _currentHeadingMessage ??
              (turn != null ? _turnText(turn) : _status(state));
    final fallback = _fallbackAnnouncement;
    final liveStatus =
        context.needsLiveRegion &&
        fallback != null &&
        (fallback == statusText || fallback.startsWith('$statusText '));
    final compactArrival =
        MediaQuery.sizeOf(context).width < 350 &&
        MediaQuery.textScalerOf(context).scale(16) > 24 &&
        state == OutdoorReplayState.nearEnd &&
        replay.lastRecordedSection &&
        !replay.partial &&
        !replay.nextManualGapConnection &&
        !replay.nextPartlyNotedGap &&
        !_sceneBorrowing &&
        _currentHeadingMessage == null;
    final card = GuideStatus(
      message: compactArrival
          ? tr(
              '接近實錄終點。定位未能分辨入口。',
              'Near recorded endpoint. GPS cannot identify entrance.',
            )
          : statusText,
      semanticMessage: compactArrival ? statusText : null,
      icon:
          state == OutdoorReplayState.following &&
              replay.hasDirectionAt(now) &&
              _currentHeadingMessage == null &&
              !_sceneBorrowing
          ? Icons.directions_walk
          : Icons.info_outline,
      announce: false,
    );
    return GuideCameraStage(
      feedback: settings.feedbackEnabled
          ? CaptureFeedbackButton(trace: _feedback)
          : null,
      preview:
          ((_vision.ready && _vision.source != null) ||
              _coveredCamera?.running == true)
          ? ExcludeSemantics(
              child: ListenableBuilder(
                listenable: _vision,
                builder: (_, _) => NavigationCameraPreview(
                  session: _vision,
                  preview:
                      widget.preview ??
                      (_coveredCamera != null
                          ? const UiKitView(
                              viewType: "hk.pathguide/route_camera/preview",
                            )
                          : null),
                ),
              ),
            )
          : const ColoredBox(color: AppColors.background),
      title: Text(tr('熟悉路線', 'Familiar Routes')),
      cameraStatusAction: guideRecognitionRetry(
        session: _vision,
        enabled: _recognize,
        taskActive: _active || _sceneBorrowing,
        language: settings.language,
      ),
      guidance: Column(
        children: [
          Text(_routeName),
          if (_return && replay.partial)
            Text(
              tr(
                '部分回程可用，唔代表全程到達。',
                'Partial return only. Full-trip arrival is not verified.',
              ),
            ),
          if (liveStatus)
            Semantics(
              container: true,
              liveRegion: true,
              label: fallback,
              excludeSemantics: true,
              child: card,
            )
          else
            card,
          if (compactArrival)
            ExcludeSemantics(
              child: Text(
                tr('請核對你當日到達嘅位置。', 'Check where the recording ended.'),
                textAlign: TextAlign.center,
              ),
            ),
          if (!_sceneBorrowing &&
              state == OutdoorReplayState.following &&
              replay.hasDirectionAt(now))
            Text(
              tr(
                '已錄路線剩餘約 ${outdoorDistanceLabel(replay.remaining, false)}。',
                'About ${outdoorDistanceLabel(replay.remaining, true)} of the recorded route remaining.',
              ),
              key: const ValueKey('familiar-current-remaining'),
              textAlign: TextAlign.center,
            ),
          if (positionInfoFix case final info? when !_sceneBorrowing)
            Text(
              navigationAccuracyText(info.accuracy.round(), settings.language),
              key: const ValueKey('familiar-location-accuracy'),
              textAlign: TextAlign.center,
            ),
          if (_positionAddress case final value?
              when !_sceneBorrowing && identical(value.fix, positionInfoFix))
            Text(
              tr('目前地址：${value.address}', 'Current address: ${value.address}'),
              key: const ValueKey('familiar-current-address'),
              textAlign: TextAlign.center,
            ),
          if (_coveredActive && _coveredCamera?.running == true && !_recognize)
            Text(
              tr(
                '相機用於核對地標，即時物件辨識已關閉。',
                'Camera verifies landmarks; live object recognition is off.',
              ),
            ),
          if (state == OutdoorReplayState.checkingDirection &&
              replay.hasDepartureBearing &&
              (!replay.coveredInProgress || replay.coveredSeamVerified))
            FilledButton(
              onPressed: _checkingHeading ? null : _checkHeading,
              child: Text(tr('核對起步方向', 'Check start direction')),
            ),
          if (state == OutdoorReplayState.gap &&
              replay.nextRecordedStart != null &&
              !_coveredActive)
            _gapPlanningButton(),
          if (replay.canConfirmEnd)
            FilledButton(
              onPressed: _confirmEnd,
              child: Text(
                replay.partial
                    ? tr(
                        '我已核對目前實錄終點，結束可用路段',
                        'I have checked the recorded endpoint. Finish available sections.',
                      )
                    : tr(
                        '我已核對終點，結束重行',
                        'I have checked the endpoint. Finish replay.',
                      ),
              ),
            ),
          if (replay.nearbyMarks.where((mark) => mark.text != null).firstOrNull
              case final textMark?)
            ..._markWidgets(textMark, nearby: replay),
          if (replay.nearbyMarks.where((mark) => mark.audio != null).firstOrNull
              case final audioMark? when RouteNoteAudio.supported)
            _audioButton(audioMark),
          ListenableBuilder(
            listenable: _vision,
            builder: (_, _) {
              final frame = _vision.frame;
              return GuideRecognitionStatus(
                phase: guideRecognitionPhase(
                  _vision,
                  enabled: _recognize,
                  taskActive: _active || _sceneBorrowing,
                  supported: _cameraSupported,
                ),
                language: settings.language,
                detail: _vision.cameraHealthNotice == null
                    ? (_vision.modelControlNotice == null ? null : _localized(_vision.modelControlNotice!))
                    : _localized(_vision.cameraHealthNotice!),
                summary: frame == null
                    ? null
                    : _localized(
                        resultSummary(
                          frame.detections,
                          minScore: settings.speakThreshold,
                          modelMode: frame.modelMode,
                        ),
                      ),
              );
            },
          ),
          if (_guideAnswer case final answer? when answer.isCurrent())
            Semantics(liveRegion: true, child: Text(answer.text)),
        ],
      ),
      end: GuideRoundAction(
        icon: Icons.close,
        label: tr('結束重行', 'End replay'),
        size: GuideActionSize.compact,
        tone: GuideTone.secondary,
        onPressed: _back,
      ),
      help: NavigationHelpButton(
        pause: () {
          unawaited(_voice.suspend(true));
          _pause();
        },
        onClose: () {
          if (mounted && !_leaving) {
            unawaited(_voice.suspend(false));
            focusGuidanceRecovery(_recoveryFocus);
          }
        },
        resumeHint: '關閉求助後，按「繼續重行」重新定位。',
      ),
      question: GuideRoundAction(
        key: const ValueKey('guide-ai-assistant'),
        icon: Icons.auto_awesome,
        label: tr('AI 助手', 'AI Assistant'),
        size: GuideActionSize.camera,
        onPressed: !_leaving && _replay != null ? _readDuringTrip : null,
      ),
      scene: GuideRoundAction(
        icon: _sceneRequested ? Icons.stop : Icons.center_focus_strong,
        size: GuideActionSize.camera,
        label: sceneCopy.label,
        semanticHint: sceneCopy.hint,
        tone: _sceneRequested ? GuideTone.yellow : GuideTone.green,
        onPressed:
            _sceneRequested ||
                _sceneSupported &&
                    _vision.ready &&
                    !_sceneStarting &&
                    guideSceneMayStart(_scene)
            ? () => _setScene(!_sceneRequested)
            : null,
      ),
      repeat: GuideRepeatAction(
        english: settings.language == AppLanguage.english,
        direction:
            _currentHeadingMessage == null &&
            !_sceneBorrowing &&
            state == OutdoorReplayState.following &&
            replay.hasDirectionAt(now),
        arrival: state == OutdoorReplayState.arrived,
        onPressed: (_active || _sceneBorrowing) && _replay != null
            ? _repeat
            : null,
      ),
      pause: GuideRoundAction(
        focusNode: _recoveryFocus,
        icon: recover ? Icons.location_searching : Icons.pause,
        label: recover
            ? tr('重新確認位置', 'Recheck my location')
            : tr('暫停', 'Pause'),
        onPressed: _sceneRequested
            ? null
            : recover
            ? _begin
            : _pause,
      ),
      more: GuideRoundAction(
        icon: Icons.more_horiz,
        label: tr('更多操作', 'More actions'),
        tone: GuideTone.secondary,
        onPressed: _showReplayOptions,
      ),
    );
  }

  Future<void> _showReplayOptions() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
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
              child: Text(tr('問目前畫面', 'Ask about the view')),
            ),
          ),
          GuideRecognitionSettingsAction(
            asMenuItem: true,
            settings: settings,
            sceneConfigured: _sceneSupported,
            tripRecognition: _cameraSupported ? () => _recognize : null,
            onTripRecognitionChanged: () => unawaited(_syncVision()),
          ),
          if (_cameraSupported)
            ListenableBuilder(
              listenable: settings,
              builder: (_, _) => WalkingRecognitionControls(
                session: _vision,
                settings: settings,
                title: tr('即時物件辨識', 'Live object recognition'),
                enabled: _recognize,
                onChanged: (value) => unawaited(_syncVision()),
              ),
            ),
          NavigationDetailControl(settings: settings),
          OutlinedButton(
            onPressed: _active && !_sceneBorrowing
                ? () {
                    Navigator.pop(sheetContext);
                    unawaited(_readCurrentPosition());
                  }
                : null,
            child: Text(tr('目前位置', 'Current location')),
          ),
          PromptSettingsButton(settings: settings),
          if (_showStartNotes) _startClues(),
          if (settings.feedbackEnabled) CaptureFeedbackButton(trace: _feedback),
          if (_replay case final replay?)
            for (final mark in replay.nearbyMarks)
              ..._markWidgets(mark, nearby: replay),
          if (_audioError != null) Text(_audioError!),
          if (_sceneRequested || _scene.preparationCode != null)
            Text(_localized(_scene.status)),
          OutlinedButton(
            onPressed: () => Navigator.pop(sheetContext),
            child: Text(tr('關閉', 'Close')),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final replay = _replay, state = _replay?.state;
    if (state != null && (_active || _sceneBorrowing)) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_back());
        },
        child: Scaffold(body: _activeReplayStage(state)),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(_routeName),
          actions: [
            if (replay != null && state != OutdoorReplayState.arrived)
              NavigationHelpButton(
                pause: () {
                  unawaited(_voice.suspend(true));
                  _pause();
                },
                onClose: () {
                  if (mounted && !_leaving) {
                    unawaited(_voice.suspend(false));
                    focusGuidanceRecovery(_recoveryFocus);
                  }
                },
                resumeHint: '關閉求助後，按「繼續重行」重新定位。',
              ),
            if (replay != null) PromptSettingsButton(settings: settings),
          ],
        ),
        bottomNavigationBar: replay == null && _published
            ? GuideStartAction(
                key: const ValueKey('recorded-replay-start'),
                onPressed: _validatingReturn ? null : _begin,
                label: Text(
                  _return
                      ? tr('開始回程', 'Start return')
                      : tr('開始重行', 'Start replay'),
                ),
              )
            : null,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(outdoorTrackLabel(_track, english)),
              if (_return && !_returnUnavailable)
                Text(
                  widget.snapshot.canReplayReverse
                      ? tr(
                          '回程只使用已實地核對嘅路段，仍須重新定位。',
                          'Return only follows physically verified sections. Position still needs checking.',
                        )
                      : tr(
                          '未有有效回程核對，無法開始回程。',
                          'No valid return approval. Return cannot start.',
                        ),
                ),
              if (_return &&
                  widget.snapshot.canReplayReverse &&
                  OutdoorReplay.forDirection(
                    widget.snapshot,
                    widget.direction,
                  ).partial)
                Text(
                  tr(
                    '部分回程可用，唔代表全程到達。',
                    'Partial return only. Full-trip arrival is not verified.',
                  ),
                ),
              Text(
                tr(
                  '${outdoorDistanceLabel(_track.distance, english)}，${_track.pointCount} 個軌跡點，${_track.marks.length} 個路標',
                  '${outdoorDistanceLabel(_track.distance, english)}, ${_track.pointCount} track points, ${_track.marks.length} landmarks',
                ),
              ),
              const SizedBox(height: 16),
              if (_returnUnavailable)
                Semantics(
                  liveRegion: true,
                  child: Text(_changedRecordingMessage),
                ),
              if (replay == null && _showStartNotes) _startClues(),
              if (replay != null && state != null) ...[
                Text(_status(state)),
                if (state == OutdoorReplayState.paused)
                  FilledButton(
                    focusNode: _recoveryFocus,
                    onPressed:
                        _validatingReturn ||
                            _returnUnavailable ||
                            _coveredVersionInvalid
                        ? null
                        : _begin,
                    child: Text(tr('繼續重行', 'Resume replay')),
                  ),
                if (_fallbackAnnouncement != null &&
                    _fallbackAnnouncement != _headingMessage &&
                    context.needsLiveRegion)
                  Semantics(
                    liveRegion: true,
                    child: Text(_fallbackAnnouncement!),
                  ),
                if (state == OutdoorReplayState.arrived)
                  FilledButton(
                    onPressed: () => _back(finished: true),
                    child: Text(tr('完成重行', 'Finish replay')),
                  ),
                if (state != OutdoorReplayState.arrived) ...[
                  if (state == OutdoorReplayState.checkingDirection &&
                      replay.hasDepartureBearing) ...[
                    FilledButton(
                      onPressed: _checkingHeading ? null : _checkHeading,
                      child: Text(
                        _checkingHeading
                            ? tr('核對緊鏡頭朝向', 'Checking camera direction')
                            : tr('核對起步方向', 'Check start direction'),
                      ),
                    ),
                    if (_currentHeadingMessage case final message?)
                      Text(message).withLiveStatus(context.needsLiveRegion),
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _repeat,
                      icon: const Icon(Icons.replay),
                      label: Text(
                        state == OutdoorReplayState.following &&
                                _currentHeadingMessage == null &&
                                replay.hasDirectionAt(now)
                            ? tr('重聽下一步', 'Repeat next instruction')
                            : tr('重聽目前狀態', 'Repeat current status'),
                      ),
                    ),
                  ),
                  if (_showStartNotes) _startClues(),
                  TextButton(
                    onPressed: !_leaving && _replay != null
                        ? _readDuringTrip
                        : null,
                    child: Text(tr('AI 助手', 'AI Assistant')),
                  ),
                  TextButton(
                    onPressed: _canAskGuide ? _askGuide : null,
                    child: Text(tr('問目前畫面', 'Ask about the view')),
                  ),
                  if (_guideAnswer case final answer? when answer.isCurrent())
                    Semantics(liveRegion: true, child: Text(answer.text)),
                  if (_sceneSupported) ...[
                    SwitchListTile(
                      title: Text(tr('場景描述', 'Scene descriptions')),
                      value: _sceneRequested && _scene.automatic,
                      onChanged:
                          _sceneRequested ||
                              (_active && _vision.ready && !_sceneStarting)
                          ? _setScene
                          : null,
                    ),
                    if (_sceneRequested || _scene.preparationCode != null)
                      Text(_localized(_scene.status)),
                  ],
                  if (settings.feedbackEnabled)
                    CaptureFeedbackButton(trace: _feedback),
                  if (_cameraSupported) _cameraControls(),
                ],
                if (state == OutdoorReplayState.following ||
                    state == OutdoorReplayState.nearEnd)
                  Text(
                    tr(
                      '餘下約 ${outdoorDistanceLabel(replay.remaining, english)}',
                      'About ${outdoorDistanceLabel(replay.remaining, english)} remaining',
                    ),
                  ),
                if (replay.hasDirectionAt(now) &&
                    replay.nextLandmark != null) ...[
                  if (replay.nextLandmark case final next?)
                    Text(
                      tr(
                        '下一個已錄路標：${_markName(next)}${_crossingAdvisory([next]).isEmpty ? '' : '\n${_crossingAdvisory([next])}'}',
                        'Next recorded landmark: ${_markName(next)}${_crossingAdvisory([next]).isEmpty ? '' : '\n${_crossingAdvisory([next])}'}',
                      ),
                    ),
                ],
                if (replay.hasDirectionAt(now)) ...[
                  if (replay.nextTurn case final turn?) Text(_turnText(turn)),
                  for (final mark in replay.nearbyMarks)
                    ..._markWidgets(mark, nearby: replay),
                ],
                if (!_showStartNotes && _audioError != null) Text(_audioError!),
                if (replay.canConfirmEnd)
                  FilledButton(
                    onPressed: _confirmEnd,
                    child: Text(
                      replay.partial
                          ? tr(
                              '我已核對目前實錄終點，結束可用路段',
                              'I have checked the recorded endpoint. Finish available sections.',
                            )
                          : tr(
                              '我已核對終點，結束重行',
                              'I have checked the endpoint. Finish replay.',
                            ),
                    ),
                  ),
                if (state != OutdoorReplayState.arrived) ...[
                  OutlinedButton(
                    onPressed: _back,
                    child: Text(tr('結束重行', 'End replay')),
                  ),
                  if (state != OutdoorReplayState.paused)
                    OutlinedButton(
                      onPressed: _pause,
                      child: Text(tr('暫停', 'Pause')),
                    ),
                ],
                if (const {
                  OutdoorReplayState.wrongStart,
                  OutdoorReplayState.reverse,
                  OutdoorReplayState.offRoute,
                  OutdoorReplayState.ambiguous,
                  OutdoorReplayState.weak,
                  OutdoorReplayState.permission,
                  OutdoorReplayState.gap,
                }.contains(state))
                  FilledButton(
                    onPressed:
                        _validatingReturn ||
                            _returnUnavailable ||
                            _coveredVersionInvalid
                        ? null
                        : _begin,
                    child: Text(tr('重新確認位置', 'Recheck my location')),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Separate ordinary navigation task. The recorded task remains paused; no
/// map route is allowed to masquerade as a recorded piece.
class _GapMapNavigation extends StatefulWidget {
  const _GapMapNavigation({required this.settings, required this.destination});
  final AppSettings settings;
  final Place destination;
  @override
  State<_GapMapNavigation> createState() => _GapMapNavigationState();
}

class _GapMapNavigationState extends State<_GapMapNavigation> {
  bool _active = false;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_active,
    child: Scaffold(
      body: NavigationPage(
        settings: widget.settings,
        initialDestination: widget.destination,
        onTaskChanged: (active) {
          if (mounted && active != _active) setState(() => _active = active);
        },
        onBack: () => Navigator.of(context).pop(),
        onFinished: () {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            Navigator.of(context).pop();
          }
        },
      ),
    ),
  );
}

class _ReplayOutput implements CoordinatedSpeaker {
  _ReplayOutput(this.page);
  final _OutdoorReplayPageState page;
  @override
  Future<void> speak(String text) async {
    final proof = page._voice.currentPublicationProof;
    if (proof != null) await trySpeak(text, isCurrent: proof);
  }

  @override
  Future<bool> trySpeak(String text, {required bool Function() isCurrent}) =>
      page._output(page._localized(text), producerCurrent: isCurrent);
  @override
  Future<void> stop() => page.stopSpeech();
  @override
  Future<List<String>> languages() async => const [];
}

class _ReplaySceneOutput implements Speaker {
  _ReplaySceneOutput(this.page);
  final _OutdoorReplayPageState page;
  @override
  Future<void> speak(String text) => page._voice.speakScene(
    text,
    isCurrent: () =>
        page._sceneBorrowing &&
        page._playing == null &&
        page._scene.canDeliverText(text),
    onEvent: page._scene.speechEvent,
  );
  @override
  Future<void> stop() => page._voice.stopOwned(SpeechChannel.scene);
  @override
  Future<List<String>> languages() async => const [];
}
