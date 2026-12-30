import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../tts/announcer.dart';
import 'vision_source.dart';
import 'camera_health.dart';
import 'result_summary.dart';
import 'pilot_frame_capabilities.dart';

/// Camera ownership for navigation. No photo storage/upload is performed.
/// Stop invalidates callbacks immediately; native start/stop remain serialized.
class RecognitionSession extends ChangeNotifier {
  RecognitionSession({
    required this.createSource,
    required this.announcer,
    this.speakObjects,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final DateTime Function() clock;
  static const _unavailable = '辨識暫時不可用，請停止後重試。';
  final bool Function()? speakObjects;
  final VisionSource Function() createSource;
  final Announcer announcer;
  VisionSource? source;
  VisionFrame? frame;
  String status = '辨識已停止';
  bool requested = false,
      _initialized = false,
      _expired = false,
      _disposed = false;
  var _health = CameraHealthGate();
  String? _lastModelMode;
  bool _noModelEvidence = false;
  bool _sceneControlRetainsCamera = false;

  /// A model-only notice can revoke object evidence without invalidating a
  /// previously usable camera. Only an already-running scene may use this
  /// gate; its original capture expiry is never renewed by a control notice.
  bool get sceneCameraReady =>
      _initialized &&
      !_expired &&
      !_health.blocked &&
      (!_noModelEvidence || _sceneControlRetainsCamera);
  String? get modelControlNotice =>
      requested && _noModelEvidence ? status : null;
  bool get modelPaused =>
      _noModelEvidence && _lastModelMode == 'recognition_paused';
  bool get ready =>
      _initialized && !_expired && !_health.blocked && !_noModelEvidence;
  String get diagnosticCameraState => !requested
      ? 'stopped'
      : _health.issue?.name ??
            (_expired
                ? 'expired'
                : frame != null
                ? 'freshFrame'
                : _initialized
                ? 'waitingFrame'
                : 'startingOrUnavailable');
  String? get cameraHealthNotice =>
      _health.persistent ? _health.issue?.message : null;
  String? get failureNotice =>
      requested && !ready && !_health.blocked && status != '正在準備辨識…'
      ? status
      : null;
  int _generation = 0;
  int _evidenceEpoch = 0;
  int get evidenceEpoch => _evidenceEpoch;
  StreamSubscription<VisionFrame>? _subscription;
  Future<void> _transition = Future<void>.value();
  Timer? _freshness;

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _streamFailed(int generation, [Object? error]) {
    if (!_isCurrent(generation)) return;
    // A terminal stream event invalidates pending initialization too.
    ++_generation;
    ++_evidenceEpoch;
    _freshness?.cancel();
    _initialized = false;
    _health = CameraHealthGate();
    _cancelSpeech();
    frame = null;
    status = switch (error) {
      PlatformException(code: 'camera_interrupted') => '相機已中斷，請重試。',
      PlatformException(code: 'model_failed') => '物件模型運行失敗，請重試。',
      _ => _unavailable,
    };
    _discardSource();
    _notify();
  }

  void _cancelSpeech() {
    unawaited(announcer.cancel().catchError((Object _) {}));
  }

  void _armFreshness(int generation, Duration remaining) {
    _freshness?.cancel();
    _freshness = Timer(remaining, () {
      if (!_isCurrent(generation)) return;
      _expired = true;
      ++_evidenceEpoch;
      frame = null;
      _cancelSpeech();
      status = '結果已過期，正在重新取得。可停止後重試或返回。';
      _notify();
    });
  }

  Future<void>? _discarding;

  void _discardSource() {
    final subscription = _subscription;
    _subscription = null;
    final release = _releaseSource();
    _discarding = Future.wait<void>([
      if (subscription != null) subscription.cancel(),
      ?release,
    ]).then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> retry() {
    if (!requested || failureNotice == null) return _transition;
    setRunning(false);
    return setRunning(true);
  }

  Future<void>? _releaseSource() {
    final old = source;
    source = null;
    return old?.dispose();
  }

  Future<void> setRunning(bool value) {
    if (_disposed || value == requested) return _transition;
    requested = value;
    final generation = ++_generation;
    ++_evidenceEpoch;
    _cancelSpeech();
    _freshness?.cancel();
    frame = null;
    _initialized = false;
    _expired = false;
    _lastModelMode = null;
    _noModelEvidence = false;
    _sceneControlRetainsCamera = false;
    _health = CameraHealthGate();
    status = value ? '正在準備辨識…' : '辨識已停止';
    _notify();
    // Stop reaches native immediately even while camera permission is pending.
    final stopping = value ? null : _releaseSource();
    _transition = _transition
        .then((_) async {
          await stopping;
          await _discarding;
          _discarding = null;
          await _subscription?.cancel();
          _subscription = null;
          await _releaseSource();
          if (!_isCurrent(generation) || !requested) return;
          final next = createSource();
          source = next;
          final freshness = FrameFreshness();
          _subscription = next.frames.listen(
            (value) {
              if (!_isCurrent(generation) || !_initialized) return;
              final now = clock();
              final restricted = PilotFrameCapabilities.isDowngrade(
                _lastModelMode,
                value.modelMode,
              );
              final remaining = value.noModelEvidence
                  ? null
                  : freshness.accept(value, now);
              if (value.noModelEvidence || (restricted && remaining == null)) {
                final changed =
                    !_noModelEvidence || _lastModelMode != value.modelMode;
                final previousCameraReady = sceneCameraReady;
                // Keep the *existing* freshness timer only for an explicit
                // model-only transition. Neither incomplete results nor
                // camera-health revocations may keep a scene lease alive.
                _sceneControlRetainsCamera =
                    previousCameraReady &&
                    value.modelStatusOnly &&
                    (value.cameraHealth == null ||
                        value.cameraHealth == CameraViewIssue.clear) &&
                    (_freshness?.isActive ?? false);
                if (!_sceneControlRetainsCamera) {
                  _freshness?.cancel();
                }
                freshness.withdraw(now);
                _noModelEvidence = true;
                _lastModelMode = value.modelMode;
                frame = null;
                if (changed) {
                  ++_evidenceEpoch;
                  _cancelSpeech();
                  status = modelWaitingSummary(value.modelMode);
                  _notify();
                } else if (previousCameraReady != sceneCameraReady) {
                  _notify();
                }
                return;
              }
              if (remaining == null) return;
              final modeChanged =
                  _lastModelMode != null && _lastModelMode != value.modelMode;
              _lastModelMode = value.modelMode;
              _noModelEvidence = false;
              _sceneControlRetainsCamera = false;
              final previousNotice = cameraHealthNotice;
              final previousStatus = status;
              final hadFrame = frame != null;
              final wasBlocked = _health.blocked;
              if (!_health.accept(value.cameraHealth, value.observedAtMs)) {
                _expired = false;
                frame = null;
                status = _health.issue?.message ?? '正在重新取得新畫面。';
                // Invalidate speech immediately on entry, not once per bad camera frame.
                if (!wasBlocked || hadFrame) {
                  ++_evidenceEpoch;
                  _cancelSpeech();
                }
                _armFreshness(generation, remaining);
                if (hadFrame ||
                    previousStatus != status ||
                    previousNotice != cameraHealthNotice) {
                  _notify();
                }
                return;
              }
              _expired = false;
              if (modeChanged) {
                ++_evidenceEpoch;
                // Keep normal per-class speech cooldowns through mode changes.
                _cancelSpeech();
              }
              frame = value;
              status = value.modelMode == null
                  ? value.detections.isEmpty
                        ? '暫未辨識到支援的物件。可繼續觀察或停止；不代表前方暢通。'
                        : '辨識中'
                  : modelModeSummary('', value.modelMode);
              _armFreshness(generation, remaining);
              announcer.observeFrame(
                value.automaticDetections,
                observedAtMs: value.observedAtMs,
                observedClassIds: value.observedClassIds,
              );
              announcer.enabled = speakObjects?.call() ?? true;
              if (announcer.enabled) {
                announcer.onFrame(
                  value.automaticDetections,
                  validFor: remaining,
                );
              }
              _notify();
            },
            onError: (Object error) => _streamFailed(generation, error),
            onDone: () => _streamFailed(generation),
          );
          try {
            final result = await next.initialize();
            if (!_isCurrent(generation)) return;
            _initialized = result.ok;
            if (result.ok && result.initialModelMode == 'recognition_paused') {
              _lastModelMode = result.initialModelMode;
              _noModelEvidence = true;
              freshness.withdraw(clock());
            }
            status = result.message;
            announcer.reset();
            announcer.enabled = ready;
            if (ready) _armFreshness(generation, FrameFreshness.lifetime);
          } catch (_) {
            if (!_isCurrent(generation)) return;
            status = _unavailable;
          }
          if (!_initialized) _discardSource();
          _notify();
        })
        .catchError((Object _) {
          if (!_isCurrent(generation)) return;
          _initialized = false;
          _discardSource();
          status = _unavailable;
          _notify();
        });
    return _transition;
  }

  @override
  void dispose() {
    unawaited(setRunning(false));
    _disposed = true;
    ++_generation;
    announcer.enabled = false;
    super.dispose();
  }
}
