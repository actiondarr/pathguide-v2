import 'dart:async';

import '../serial_queue.dart';
import 'announcer.dart';

enum SpeechChannel { scene, environment, sceneStatus, navigation }

/// Only existing navigation publications use these tiers. Ordinary detector
/// labels are never promoted to safety alerts or permission to proceed.
enum NavigationSpeechPriority { status, request, maneuver, safety }

enum SceneSpeechEvent {
  waiting,
  submitted,
  finished,
  cancelled,
  interrupted,
  priorityTimeout,
  navigationBlocked,
  failed,
}

/// One output, with navigation taking priority. Detector speech never queues;
/// one current scene may wait briefly for an alert to finish. Generations also
/// invalidate requests waiting for a slow native stop call.
class SpeechCoordinator {
  SpeechCoordinator(this.output, {Duration Function()? elapsed})
    : _elapsed = elapsed ?? _monotonicClock();
  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final Duration Function() _elapsed;
  final Speaker output;
  final _operations = SerialQueue();
  SpeechChannel? _owner;
  NavigationSpeechPriority? _navigationPriority;
  int _generation = 0;
  bool _suspended = false;
  int _sceneRequest = 0;
  Completer<void> _ownerChanged = Completer<void>();
  SpeechChannel? get owner => _owner;
  bool Function()? _activeNavigationProof;
  bool Function()? _publicationProof;

  /// Capture synchronously at the output adapter's entry, before any await.
  /// This is the exact producer receipt being dispatched now, not permission
  /// to fetch a later owner's receipt. Null means no current dispatch.
  /// The captured receipt irrevocably expires on source withdrawal,
  /// supersession, stop, suspend or completion. It is separate from the
  /// longer reader reservation, which is not audible playback confirmation.
  bool Function()? get currentPublicationProof {
    final proof = _publicationProof;
    return proof != null && proof() ? proof : null;
  }

  bool Function()? _readerProof;
  NavigationSpeechPriority? _readerPriority;
  Duration _quietUntil = Duration.zero;

  // VoiceOver acknowledges submission, not playback. Leave time for the
  // navigation cue and drop competing observations instead of replaying them.
  void protectScreenReaderCue(String message) {
    if (_owner != SpeechChannel.navigation) return;
    final milliseconds = (message.runes.length * 160).clamp(3000, 10000);
    _quietUntil = _elapsed() + Duration(milliseconds: milliseconds);
    _readerProof = _activeNavigationProof;
    _readerPriority = _navigationPriority;
  }

  void _changed() {
    final previous = _ownerChanged;
    _ownerChanged = Completer<void>();
    if (!previous.isCompleted) previous.complete();
  }

  /// One fresh scene may wait briefly for a local alert to finish. It never
  /// interrupts an alert, waits behind navigation, or retries cloud work.
  Future<void> speakScene(
    String text, {
    required bool Function() isCurrent,
    required void Function(SceneSpeechEvent) onEvent,
    Duration waitLimit = const Duration(seconds: 3),
  }) async {
    final request = ++_sceneRequest;
    final elapsed = Stopwatch()..start();
    bool valid() => request == _sceneRequest && !_suspended && isCurrent();
    var waiting = false;
    for (;;) {
      if (!valid()) {
        onEvent(SceneSpeechEvent.cancelled);
        return;
      }
      if (_owner == SpeechChannel.navigation) {
        onEvent(SceneSpeechEvent.navigationBlocked);
        return;
      }
      if (_owner == null) break;
      if (!waiting) {
        waiting = true;
        onEvent(SceneSpeechEvent.waiting);
      }
      final remaining = waitLimit - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        onEvent(SceneSpeechEvent.priorityTimeout);
        return;
      }
      try {
        await _ownerChanged.future.timeout(remaining);
      } on TimeoutException {
        onEvent(SceneSpeechEvent.priorityTimeout);
        return;
      }
    }
    await _speak(
      SpeechChannel.scene,
      text,
      isCurrent: valid,
      onSceneEvent: onEvent,
    );
  }

  Future<void> speakStatus(String text, {required bool Function() isCurrent}) =>
      _speak(SpeechChannel.sceneStatus, text, isCurrent: isCurrent);

  bool canSpeakNavigation(NavigationSpeechPriority priority) {
    if (_suspended) return false;
    if (_owner == SpeechChannel.navigation &&
        (_navigationPriority?.index ?? 0) > priority.index &&
        (_activeNavigationProof?.call() ?? true)) {
      return false;
    }
    // The platform does not tell us when a VoiceOver announcement finishes.
    // Only suppress incidental automatic status, never a deliberate replay
    // or fresh action/stop based on an estimated audio duration.
    if (_readerPriority != null &&
        (_elapsed() >= _quietUntil || _readerProof?.call() == false)) {
      _readerPriority = null;
      _readerProof = null;
    }
    return priority != NavigationSpeechPriority.status ||
        (_readerPriority?.index ?? 0) <= priority.index;
  }

  Future<void> speakNavigation(
    String text, {
    required bool Function() isCurrent,
    void Function(SceneSpeechEvent)? onEvent,
    NavigationSpeechPriority priority = NavigationSpeechPriority.maneuver,
  }) => _speak(
    SpeechChannel.navigation,
    navigationPriority: priority,
    text,
    isCurrent: isCurrent,
    onSceneEvent: onEvent,
  );

  CoordinatedSpeaker channel(SpeechChannel channel) =>
      _ChannelSpeaker(this, channel);

  Future<void> suspend(bool value) async {
    _suspended = value;
    if (value) await stop();
  }

  /// Withdraw stale results from only their current producer. A detector
  /// timeout must not cancel a fresh scene or navigation utterance.
  Future<void> stopOwned(SpeechChannel channel) =>
      _owner == channel ? stop(channel) : Future<void>.value();

  Future<void> stop([SpeechChannel? channel]) {
    if (channel == null ||
        channel == SpeechChannel.scene ||
        channel == SpeechChannel.navigation) {
      ++_sceneRequest;
      _changed();
    }
    if (channel != null && _owner != null && channel.index < _owner!.index) {
      return Future<void>.value();
    }
    ++_generation;
    _publicationProof = null;
    if (channel == null || channel == SpeechChannel.navigation) {
      _readerProof = null;
      _readerPriority = null;
    }
    _activeNavigationProof = null;
    _owner = null;
    _navigationPriority = null;
    _changed();
    return _operations.run(output.stop);
  }

  Future<void> _speak(
    SpeechChannel channel,
    String text, {
    bool Function()? isCurrent,
    void Function(SceneSpeechEvent)? onSceneEvent,
    NavigationSpeechPriority navigationPriority =
        NavigationSpeechPriority.maneuver,
  }) async {
    if (_suspended ||
        (channel == SpeechChannel.navigation &&
            !canSpeakNavigation(navigationPriority)) ||
        isCurrent?.call() == false ||
        (channel != SpeechChannel.navigation && _elapsed() < _quietUntil) ||
        (_owner != null &&
            channel.index <= _owner!.index &&
            channel != SpeechChannel.navigation)) {
      onSceneEvent?.call(SceneSpeechEvent.cancelled);
      return;
    }
    final generation = ++_generation;
    _publicationProof = null;
    _owner = channel;
    _activeNavigationProof = channel == SpeechChannel.navigation
        ? isCurrent
        : null;
    _navigationPriority = channel == SpeechChannel.navigation
        ? navigationPriority
        : null;
    _changed();
    var revoked = false;
    bool stillCurrent() {
      if (_suspended ||
          generation != _generation ||
          isCurrent?.call() == false) {
        revoked = true;
      }
      return !revoked;
    }

    Future<bool>? utterance;
    try {
      await _operations.run(() async {
        if (!stillCurrent()) return;
        await output.stop();
        if (!stillCurrent()) return;
        // Release the command lock while speech plays, allowing preemption.
        _publicationProof = stillCurrent;
        onSceneEvent?.call(SceneSpeechEvent.submitted);
        if (!stillCurrent()) return;
        final sink = output;
        // A coordinated adapter takes the exact receipt as an explicit
        // argument. A legacy adapter may capture currentPublicationProof.
        utterance = sink is CoordinatedSpeaker
            ? sink.trySpeak(text, isCurrent: stillCurrent)
            : sink.speak(text).then((_) => true);
        unawaited(utterance!.catchError((Object _) => false));
      });
      final accepted = await utterance;
      onSceneEvent?.call(
        utterance == null
            ? SceneSpeechEvent.cancelled
            : generation != _generation
            ? SceneSpeechEvent.interrupted
            : accepted == true
            ? SceneSpeechEvent.finished
            : SceneSpeechEvent.cancelled,
      );
    } catch (_) {
      onSceneEvent?.call(SceneSpeechEvent.failed);
      rethrow;
    } finally {
      revoked = true;
      if (generation == _generation) {
        _publicationProof = null;
        _owner = null;
        _navigationPriority = null;
        _activeNavigationProof = null;
        _changed();
      }
    }
  }
}

class _ChannelSpeaker implements CoordinatedSpeaker {
  _ChannelSpeaker(this.coordinator, this.source);
  final SpeechCoordinator coordinator;
  final SpeechChannel source;
  @override
  Future<void> speak(String text) => coordinator._speak(source, text);
  @override
  Future<bool> trySpeak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    var completed = false;
    await coordinator._speak(
      source,
      text,
      isCurrent: isCurrent,
      onSceneEvent: (event) => completed = event == SceneSpeechEvent.finished,
    );
    return completed;
  }

  @override
  Future<void> stop() => coordinator.stop(source);
  @override
  Future<List<String>> languages() => coordinator.output.languages();
}
