import '../mall/mall_navigation.dart';

/// A directed, ordered set of verified scene references. A view is evidence
/// for a specific pose, not a GPS coordinate, distance or absolute height.
class CoveredAnchorProof {
  const CoveredAnchorProof(this.viewId, this.first, this.second);
  final String viewId;
  final MallObservation first, second;
}

/// Uses complete global rivals (including other levels/directions), consecutive
/// fresh stationary observations and actual movement between successive poses.
/// No GPS mutation, bearing extrapolation or arrival authority lives here.
class OutdoorCoveredLocalizer {
  OutdoorCoveredLocalizer({
    required Iterable<String> ordered,
    required Iterable<String> references,
    required Map<String, double> headings,
  }) : ordered = List.unmodifiable(ordered),
       references = Set.unmodifiable(references),
       headings = Map.unmodifiable(headings) {
    if (this.ordered.length < 2 ||
        this.ordered.toSet().length != this.ordered.length ||
        !this.references.containsAll(this.ordered) ||
        this.references.length < 2 ||
        this.references.length > 128 ||
        this.ordered.any(
          (id) =>
              !this.headings.containsKey(id) ||
              !this.headings[id]!.isFinite ||
              this.headings[id]! < 0 ||
              this.headings[id]! >= 360,
        )) {
      throw ArgumentError('Invalid directed covered reference set');
    }
  }

  final List<String> ordered;
  final Set<String> references;
  final Map<String, double> headings;
  static const maximumAge = MallNavigation.maximumFrameAge;
  int _next = 0, _lastSequence = -1;
  Duration? _lastCapture;
  MallObservation? _vote;
  int? _lastAnchorSteps, _lastSteps;
  Duration? _lastStepTime;
  // Engineering rejection bound only: three steps/sec plus four seconds
  // batching allowance from the native pedometer. Never estimates distance.
  static const maximumCadence = 3.0, batchingAllowance = 12;
  CoveredAnchorProof? _confirmed;
  int get nextIndex => _next;
  bool get complete => _next == ordered.length;
  String get expected => ordered[complete ? ordered.length - 1 : _next];
  CoveredAnchorProof? get confirmed => _confirmed;
  bool get hasPendingVote => _vote != null;

  /// An interruption revokes the current run, including walking baseline.
  /// The caller must seek the entry again instead of skipping unseen anchors.
  void reset() {
    _next = 0;
    _lastSequence = -1;
    _lastCapture = null;
    _vote = null;
    _lastAnchorSteps = null;
    _lastSteps = null;
    _lastStepTime = null;
    _confirmed = null;
  }

  /// A denied/stale observation clears only the current vote, not recorded
  /// order. No instructions can rely on a previously confirmed stale pose.
  void revokeVote() {
    _vote = null;
    _confirmed = null;
  }

  bool isFresh(CoveredAnchorProof proof, Duration now) =>
      identical(proof, _confirmed) &&
      now >= proof.second.capturedAt &&
      now - proof.first.capturedAt <= maximumAge;

  CoveredAnchorProof? observe(
    MallObservation frame, {
    required Duration now,
    required double? liveHeading,
  }) {
    final time = frame.capturedAt;
    if (frame.sequence <= _lastSequence ||
        time.isNegative ||
        time > now ||
        now - time > maximumAge ||
        (_lastCapture != null && time <= _lastCapture!)) {
      revokeVote();
      return null;
    }
    _lastSequence = frame.sequence;
    _lastCapture = time;
    final steps = frame.walkingSteps;
    final stationary = frame.stationarySample;
    if (steps == null ||
        steps < 0 ||
        stationary == null ||
        !stationary.isFinite ||
        stationary < 0 ||
        frame.distances.length != references.length ||
        !references.containsAll(frame.distances.keys)) {
      revokeVote();
      return null;
    }
    final priorSteps = _lastSteps, priorStepTime = _lastStepTime;
    if ((_lastAnchorSteps != null && steps < _lastAnchorSteps!) ||
        (priorSteps != null &&
            priorStepTime != null &&
            (steps < priorSteps ||
                steps - priorSteps >
                    maximumCadence *
                            (time - priorStepTime).inMilliseconds /
                            1000 +
                        batchingAllowance))) {
      // Pedometer reset or replayed samples invalidate all progress.
      // Keep the replay watermark so the rejected old frame cannot be used.
      reset();
      _lastSequence = frame.sequence;
      _lastCapture = time;
      return null;
    }
    _lastSteps = steps;
    _lastStepTime = time;
    final (match, ambiguous) = MallNavigation.matchViews(
      frame.distances,
      references,
    );
    final heading = headings[expected]!;
    final headingDelta =
        liveHeading == null ||
            !liveHeading.isFinite ||
            liveHeading < 0 ||
            liveHeading >= 360
        ? double.infinity
        : ((liveHeading - heading + 540) % 360 - 180).abs();
    if (ambiguous ||
        match != expected ||
        headingDelta > 25 ||
        frame.alignedEntranceView != match ||
        (!complete && _lastAnchorSteps != null && steps <= _lastAnchorSteps!)) {
      revokeVote();
      return null;
    }
    final previous = _vote;
    _vote = frame;
    if (previous == null ||
        now - previous.capturedAt > maximumAge ||
        previous.walkingSteps != steps ||
        previous.stationarySample! >= stationary) {
      return null;
    }
    final proof = CoveredAnchorProof(match!, previous, frame);
    _confirmed = proof;
    _vote = null;
    _lastAnchorSteps = steps;
    if (!complete) _next++;
    return proof;
  }
}
