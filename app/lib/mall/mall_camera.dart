import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../route_memory/route_frame_quality.dart';
import '../vision/camera_health.dart';
import '../route_memory/route_landmark_client.dart';
import '../route_memory/route_observation_source.dart';
import 'mall_navigation.dart';
import 'mall_candidate_recording.dart';
import 'mall_entrance_alignment.dart';
import 'mall_recording.dart';

/// Uses the shared route-camera lease. Operations from a stopped session
/// cannot deliver a reference photograph or observation to the Flutter page.
enum MallRecordingImageIssue {
  noFrame,
  analysis,
  changed,
  deviation,
  shake,
  unavailable,
  dark,
  bright,
  lowDetail,
  stale,
}

class MallCamera extends ChangeNotifier with WidgetsBindingObserver {
  MallCamera({this.wallClock}) {
    WidgetsBinding.instance.addObserver(this);
    if (_source.supported) {
      _events = _source.events.listen(
        (status) {
          if (status == RouteCaptureStatus.paused ||
              status == RouteCaptureStatus.stopUnconfirmed) {
            unawaited(stop(reason: status));
          }
        },
        onError: (Object _) =>
            unawaited(stop(reason: RouteCaptureStatus.failed)),
      );
    }
  }

  // Optional capture wall time. Frame age continues to use the monotonic clock.
  final DateTime Function()? wallClock;
  final _source = RouteObservationSource();
  final _analyzer = RouteLandmarkClient();
  final _entranceLayouts = <String, MallEntranceAlignment>{};
  Duration? _lastTextAt;
  var _viewGate = CameraHealthGate();
  MallRecordingImageIssue? _recordingImageIssue;
  MallRecordingImageIssue? get recordingImageIssue => _recordingImageIssue;
  CameraViewIssue? get viewIssue => _viewGate.issue;
  bool get viewBlocked => _viewGate.blocked;
  final _clock = Stopwatch()..start();
  StreamSubscription<RouteCaptureStatus>? _events;
  RouteCaptureStatus status = RouteCaptureStatus.idle;
  int _epoch = 0;
  int get generation => _epoch;
  bool _capturing = false, _disposed = false;
  int _candidateEpoch = 0;
  Future<MallCandidateFrame?>? _candidate;
  Future<bool>? _stopping;

  RouteObjectFeed objectFeed() => _source.objectFeed();
  RouteSceneFeed? sceneFeed() => running ? _source.sceneFeed() : null;

  bool get running => status == RouteCaptureStatus.running;
  bool get supported => _source.supported;
  Duration get now => _clock.elapsed;

  void _report(RouteCaptureStatus next) {
    if (_disposed || status == next) return;
    status = next;
    notifyListeners();
  }

  Future<void> start(
    String id,
    int version, {
    bool walking = false,
    bool monitorHealth = false,
  }) async {
    if (_disposed ||
        running ||
        _stopping != null ||
        status == RouteCaptureStatus.starting) {
      return;
    }
    final epoch = ++_epoch;
    _lastTextAt = null;
    _viewGate = CameraHealthGate();
    _report(RouteCaptureStatus.starting);
    final next = await _source.start(
      routeId: id,
      routeVersion: version,
      trackWalking: walking,
      monitorHealth: monitorHealth,
    );
    if (_disposed || epoch != _epoch) return;
    if (next == RouteCaptureStatus.running) {
      _report(next);
    } else {
      await stop(reason: next);
    }
  }

  Future<bool> stop({RouteCaptureStatus reason = RouteCaptureStatus.stopped}) {
    final pending = _stopping;
    if (pending != null) return pending;
    _epoch++;
    _report(RouteCaptureStatus.stopping);
    final stopping = _stop(reason);
    _stopping = stopping;
    return stopping;
  }

  Future<bool> _stop(RouteCaptureStatus reason) async {
    final cancelled = _analyzer.cancel();
    final result = await _source.stop();
    await cancelled;
    _stopping = null;
    final stopped = result == RouteCaptureStatus.stopped;
    _report(stopped ? reason : RouteCaptureStatus.stopUnconfirmed);
    return stopped;
  }

  // Candidate work shares the existing capture latch and mailbox. Manual
  // capture waits for cancellation to drain rather than overlapping Vision.
  Future<MallCandidateFrame?> captureCandidate() {
    if (_candidate != null || _capturing || !running) return Future.value(null);
    final token = ++_candidateEpoch;
    final generation = _epoch;
    final task = _capture(
      (capture, _) async => MallCandidateFrame(
        capture: capture,
        generation: generation,
        thumbnail: await MallCandidateFrame.smallLuma(capture.frame.bytes),
      ),
      candidate: true,
    );
    _candidate = task;
    return task
        .then(
          (value) => token == _candidateEpoch && generation == _epoch && running
              ? value
              : null,
        )
        .whenComplete(() {
          if (identical(_candidate, task)) _candidate = null;
        });
  }

  Future<void> cancelCandidate() async {
    final task = _candidate;
    ++_candidateEpoch;
    if (task == null) return;
    await Future.wait([_source.cancelCapture(), _analyzer.cancel()]);
    await task;
  }

  // Historical candidates already passed age/quality at capture. At review
  // require the original live camera generation and a fresh clear view epoch,
  // not a fake timestamp on the historical picture.
  Future<bool> candidateViewCurrent(MallCandidateFrame candidate) async {
    final epoch = _epoch;
    if (!running || _disposed || candidate.generation != epoch) return false;
    final current = await _source.isCurrentView(candidate.capture.frame);
    return current && running && !_disposed && epoch == _epoch;
  }

  Future<MallCapture?> photograph({bool includeText = false}) =>
      _capture((capture, _) async => capture, includeText: includeText);

  Future<
    ({MallObservation observation, String? walkingStatus, RouteKeyframe frame})?
  >
  observe(
    Map<String, Uint8List> references, {
    required Map<String, Uint8List> entranceImages,
    required bool hasSigns,
    bool verifyingFloor = false,
    bool Function(Iterable<String>)? rejectFloorEvidence,
  }) {
    return _capture(
      (capture, at) async {
        if (now - at > MallNavigation.maximumFrameAge) return null;
        // The full mall reference set, including other floors and negative
        // rivals, must be compared from one live frame before any match.
        // Each native comparison remains capped at 64; a stale/missing batch
        // invalidates the whole observation and never emits a partial best.
        Map<String, double> byView;
        var negativeFloorOnly = false;
        try {
          byView = await _analyzer.compareMallGlobal(
            capture.analysis.feature,
            references,
            isCurrent: () => observationStillCurrent(capture.frame, at),
          );
        } catch (failure) {
          // The image's OCR reply was already bound to request, photo hash,
          // feature/preprocess revision and current camera session. Failure
          // of the later comparison cannot turn this explicit contradiction
          // into walking permission. Never consume partial visual distances.
          final failedComparison =
              failure is PlatformException ||
              (failure is LandmarkFailure &&
                  failure.code != 'cancelled' &&
                  failure.code != 'stale');
          if (!failedComparison ||
              rejectFloorEvidence?.call(capture.analysis.text) != true ||
              !await observationStillCurrent(capture.frame, at)) {
            rethrow;
          }
          byView = const {};
          negativeFloorOnly = true;
        }
        final fields = capture.frame.observation;
        final motion = fields['stationaryHostSeconds'],
            captured = fields['capturedHostSeconds'];
        final still =
            motion is num &&
                motion.isFinite &&
                captured is num &&
                motion >= 0 &&
                captured >= motion &&
                captured - motion <= 0.30
            ? motion.toDouble()
            : null;
        String? aligned;
        if (still != null) {
          // Do not spend alignment work on a local entrance winner if
          // another floor/view is the global best or a competing rival.
          final (id, _) = MallNavigation.matchViews(byView, byView.keys);
          final image = id == null ? null : entranceImages[id];
          if (id != null &&
              image != null &&
              await observationStillCurrent(capture.frame, at)) {
            final layout = _entranceLayouts[id] ??=
                await MallEntranceAlignment.decode(image);
            final live = await MallEntranceAlignment.decode(
              capture.frame.bytes,
            );
            if (layout.matches(live)) aligned = id;
          }
        }
        return (
          observation: MallObservation(
            sequence: fields['sequence'] as int,
            capturedAt: at,
            distances: byView,
            stationarySample: still,
            alignedEntranceView: aligned,
            text: capture.analysis.text,
            negativeFloorOnly: negativeFloorOnly,
            walkingSteps: fields['walkingSteps'] is int
                ? fields['walkingSteps'] as int
                : null,
          ),
          walkingStatus: fields['walkingStatus'] as String?,
          frame: capture.frame,
        );
      },
      includeText: hasSigns || verifyingFloor,
      verifyingFloor: verifyingFloor,
      navigation: true,
    );
  }

  Future<bool> observationStillCurrent(
    RouteKeyframe frame,
    Duration capturedAt,
  ) async {
    final epoch = _epoch;
    if (_disposed ||
        !running ||
        now - capturedAt > MallNavigation.maximumFrameAge) {
      return false;
    }
    final valid = await _source.isCurrentView(frame);
    return valid &&
        _epoch == epoch &&
        !_disposed &&
        running &&
        now - capturedAt <= MallNavigation.maximumFrameAge;
  }

  Future<T?> _capture<T>(
    Future<T?> Function(MallCapture capture, Duration capturedAt) use, {
    bool includeText = false,
    bool navigation = false,
    bool verifyingFloor = false,
    bool candidate = false,
  }) async {
    if (_disposed || !running || _capturing) return null;
    final epoch = _epoch;
    final candidateEpoch = _candidateEpoch;
    bool active() =>
        _epoch == epoch && (!candidate || candidateEpoch == _candidateEpoch);
    _capturing = true;
    final requestedAt = now;
    void issue(MallRecordingImageIssue? value) {
      if (active() && !navigation) _recordingImageIssue = value;
    }

    issue(null);
    try {
      final result = await _source.capture();
      final frame = result.keyframe;
      if (!active()) return null;
      if (frame == null) {
        issue(
          result.status == RouteCaptureStatus.staleFrame
              ? MallRecordingImageIssue.stale
              : MallRecordingImageIssue.noFrame,
        );
        return null;
      }
      if (candidate &&
          (frame.observation['rotationDegrees'] != 90 ||
              frame.observation['cameraHealth'] != 'clear' ||
              frame.observation['viewEpoch'] is! int)) {
        // The acceptance condition stays exactly the same. Explain a real
        // native health reason when available; never infer blur, obstruction,
        // location or physical angle from the quality screen.
        final health = CameraViewIssue.parse(frame.observation['cameraHealth']);
        issue(switch (health) {
          CameraViewIssue.deviation => MallRecordingImageIssue.deviation,
          CameraViewIssue.shake => MallRecordingImageIssue.shake,
          CameraViewIssue.lowLight => MallRecordingImageIssue.dark,
          CameraViewIssue.lowDetail => MallRecordingImageIssue.lowDetail,
          CameraViewIssue.unavailable => MallRecordingImageIssue.unavailable,
          _ =>
            frame.observation['rotationDegrees'] != 90
                ? MallRecordingImageIssue.deviation
                : MallRecordingImageIssue.changed,
        });
        return null;
      }
      final age = (frame.observation['ageMs'] as num).toDouble();
      // The request duration is a conservative upper bound on delivery time.
      final capturedAt =
          requestedAt - Duration(microseconds: (age * 1000).ceil());
      final quality = await RouteFrameQuality.evaluate(frame);
      final usable = quality == RouteFrameQualityResult.usable;
      if (!usable) {
        issue(switch (quality) {
          RouteFrameQualityResult.dark => MallRecordingImageIssue.dark,
          RouteFrameQualityResult.bright => MallRecordingImageIssue.bright,
          RouteFrameQualityResult.lowDetail =>
            MallRecordingImageIssue.lowDetail,
          _ => MallRecordingImageIssue.noFrame,
        });
      }
      if (!active()) return null;
      if (navigation) {
        final native = CameraViewIssue.parse(frame.observation['cameraHealth']);
        final issue = native != null && native != CameraViewIssue.clear
            ? native
            : usable
            ? CameraViewIssue.clear
            : quality == RouteFrameQualityResult.dark
            ? CameraViewIssue.lowLight
            : CameraViewIssue.lowDetail;
        final previous = viewIssue;
        final capturedMs =
            ((frame.observation['capturedHostSeconds'] as num) * 1000).round();
        final accepted = _viewGate.accept(issue, capturedMs);
        if (previous != viewIssue) notifyListeners();
        if (!accepted) return null;
      }
      if (!usable) return null;
      final readyAt = now;
      if ((navigation || candidate) &&
          readyAt - capturedAt > MallNavigation.maximumFrameAge) {
        issue(MallRecordingImageIssue.stale);
        return null;
      }
      var readText = includeText;
      if (navigation && readText) {
        // Only a usable frame sent for OCR consumes a scanning interval.
        final lastTextAt = _lastTextAt;
        readText =
            verifyingFloor ||
            lastTextAt == null ||
            readyAt - lastTextAt >= const Duration(seconds: 2);
        if (readText) _lastTextAt = readyAt;
      }
      final analysis = await _analyzer.analyze(frame, includeText: readText);
      if (!active()) return null;
      final value = await use(
        MallCapture(frame, analysis, capturedAt: wallClock?.call()),
        capturedAt,
      );
      if ((navigation || candidate) &&
          !await observationStillCurrent(frame, capturedAt)) {
        issue(MallRecordingImageIssue.changed);
        return null;
      }
      return active() && !_disposed ? value : null;
    } catch (_) {
      issue(MallRecordingImageIssue.analysis);
      return null;
    } finally {
      _capturing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (running || status == RouteCaptureStatus.starting) {
        unawaited(stop(reason: RouteCaptureStatus.paused));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(stop());
    unawaited(_events?.cancel());
    _analyzer.dispose();
    super.dispose();
  }
}
