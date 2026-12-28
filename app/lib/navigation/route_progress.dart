import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'navigation_models.dart';
import '../l10n/navigation_text.dart';
import '../settings/app_settings.dart';

class RouteProjection {
  const RouteProjection(this.along, this.distance, [this.segment = 0]);
  final int segment;
  final double along, distance;
}

class _GeometricRun {
  _GeometricRun(this.first, this.last);
  final int first;
  int last;
}

class RouteGeometry {
  RouteGeometry(this.points) {
    for (var i = 1; i < points.length; i++) {
      final segment = i - 1;
      final distance = points[segment].distanceTo(points[i]);
      cumulative.add(cumulative.last + distance);
      if (distance < .01) continue;
      final last = _runs.lastOrNull;
      if (last != null && _sameAxis(last.first, segment)) {
        last.last = segment;
      } else {
        _runs.add(_GeometricRun(segment, segment));
      }
      _runOfSegment[segment] = _runs.length - 1;
    }
  }
  final List<Coordinate> points;
  final List<double> cumulative = [0];
  final List<_GeometricRun> _runs = [];
  final Map<int, int> _runOfSegment = {};
  double get length => cumulative.last;

  bool _sameAxis(int a, int b) {
    // Only contiguous segments with the same forward axis can merge. Compare
    // with the first segment of the run (not the previous segment) so a chain
    // of small bends cannot remove a real curved road or reversal.
    return _cosine(points[a], points[a + 1], points[b], points[b + 1]) >=
        1 - 1e-8;
  }

  static double _cosine(
    Coordinate u,
    Coordinate v,
    Coordinate w,
    Coordinate z,
  ) {
    final cos = math.cos((u.latitude + v.latitude) / 2 * math.pi / 180);
    final ax = (v.longitude - u.longitude) * cos, ay = v.latitude - u.latitude;
    final bx = (z.longitude - w.longitude) * cos, by = z.latitude - w.latitude;
    final norm = math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by));
    return norm == 0 ? -1 : (ax * bx + ay * by) / norm;
  }

  // Planned navigation only: one closest actual projection per continuous
  // collinear run. Familiar-route replay keeps all original segment candidates
  // from the public projection API, including clipped marker candidates.
  List<RouteProjection> _navigationProjections(Coordinate p) {
    final nearest = <int, RouteProjection>{};
    for (final projection in projections(p)) {
      final run = _runOfSegment[projection.segment];
      if (run != null) nearest.putIfAbsent(run, () => projection);
    }
    return nearest.values.toList();
  }

  List<RouteProjection> projections(Coordinate p) {
    const scale = 6371000 * math.pi / 180;
    final cos = math.cos(p.latitude * math.pi / 180);
    final result = <RouteProjection>[];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final ax = (a.longitude - p.longitude) * scale * cos,
          ay = (a.latitude - p.latitude) * scale;
      final dx = (b.longitude - a.longitude) * scale * cos,
          dy = (b.latitude - a.latitude) * scale;
      final square = dx * dx + dy * dy;
      if (square < 0.0001) continue;
      final t = (-(ax * dx + ay * dy) / square).clamp(0.0, 1.0);
      result.add(
        RouteProjection(
          cumulative[i - 1] + t * (cumulative[i] - cumulative[i - 1]),
          math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)),
          i - 1,
        ),
      );
    }
    result.sort((a, b) => a.distance.compareTo(b.distance));
    return result;
  }

  double align(Coordinate p, double minimum) {
    // Provider step alignment keeps the original polyline and segment
    // ordering, rather than altering step start distances during matching.
    final match = projections(p)
        .where((c) => c.along >= minimum - 2)
        .firstOrNull;
    return match == null ? minimum : math.max(minimum, match.along);
  }
}

/// A withheld update is not automatically an instruction to replan. Only
/// stable, independent unambiguous fixes may support the controller's recovery.
enum RouteMatchIssue {
  invalidFix,
  duplicate,
  outOfOrder,
  noProjection,
  offRoute,
  outsideCorridor,
  outsideProgressWindow,
  ambiguous,
  progressJump,
  motionInconsistent,
  precision,
  pendingTurn,
}

class ProgressUpdate {
  const ProgressUpdate({
    this.message,
    this.deviated = false,
    this.nearby = false,
    this.uncertain = false,
    this.issue,
    this.pendingStepIndex,
    this.candidateStepIndex,
    this.candidateRun,
  });
  final RouteMatchIssue? issue;
  bool get awaitingTurnConfirmation => issue == RouteMatchIssue.pendingTurn;
  // Null if more than one step was skipped: a fix at one spot cannot attest
  // to the turns on multiple earlier legs.
  final int? pendingStepIndex;
  // Leg of the current projection. The first independent match must be
  // compared with this candidate, not with a historical step index.
  final int? candidateStepIndex;
  final int? candidateRun;
  final String? message;
  final bool deviated, nearby, uncertain;
}

class RouteProgress {
  RouteProgress(
    this.route,
    this.destination, {
    this.rules = const NavigationRules(),
    this.linkedEntrance = false,
  }) : geometry = RouteGeometry(route.polyline) {
    var previous = 0.0;
    for (final step in route.steps) {
      final start = step.polyline.isEmpty
          ? previous
          : geometry.align(step.polyline.first, previous);
      starts.add(start);
      previous = start;
    }
    // Providers may prepend an empty, zero-length departure marker.
    while (stepIndex + 1 < route.steps.length &&
        route.steps[stepIndex].instructions.trim().isEmpty &&
        route.steps[stepIndex].notice.trim().isEmpty &&
        starts[stepIndex + 1] - starts[stepIndex] < 1) {
      stepIndex++;
    }
  }
  final WalkingRoute route;
  final Coordinate destination;
  final NavigationRules rules;
  final bool linkedEntrance;
  int get _lastGuidanceStep {
    var last = route.steps.length - 1;
    while (last > 0 && starts[last] >= geometry.length - 1) {
      last--;
    }
    return last;
  }

  final RouteGeometry geometry;
  final List<double> starts = [];
  final Set<String> _announced = {};
  int stepIndex = 0,
      _nextEvidence = 0,
      _nearEvidence = 0,
      _arrivalEvidence = 0,
      _offEvidence = 0;
  Duration? _offSince, _lastAt, _lastObservation;
  // Source time and monotonic callback time are not interchangeable. Legacy
  // synthetic sources without a wall timestamp use their measured age only.
  bool _usingSourceTime = false, _pendingTurn = false, _canOfferTurn = false;
  double? _previousAfterTurn;

  /// Presentation-only: the original uniquely matched forward observation
  /// met the existing close/precise post-turn candidate conditions, but the
  /// next route leg is not authorized. Never used as a walking/turn receipt.
  bool get precisePendingForwardTurn =>
      _pendingTurn && _previousAfterTurn != null;
  // Keep uncertain geometric observations separate from public, confirmed
  // route progress. A single fix after a turn cannot publish a zero-metre
  // turn distance or advance the public route index.
  // Never used to authorize direction or centre a search window.
  double _furthestConfirmedAlong = 0;
  double get furthestConfirmedAlong => _furthestConfirmedAlong;
  // along is the latest committed projection (it may move backwards).
  LocationFix? _committedFix;
  static const double _walkingMetresPerSecond = 3;
  static const double stationaryUpperSpeed = .5;
  // Intersection of all time-adjusted, confirmed position intervals.
  // For a fix at time t with measured along x and accuracy a, a later fix
  // cannot attest travel beyond x + a + 3 * elapsed + its own accuracy.
  // An equal lower bound prevents false backward movement. Taking the
  // intersection retains the previous evidence instead of paying
  // both accuracy allowances anew at every hop. Rejected observations never
  // move this bound. It is a veto only; it does not estimate a position.
  Duration? _motionOrigin, _stationaryOrigin, _stationaryLastObservation;
  double? _forwardBound,
      _backwardBound,
      _stationaryBound,
      _stationaryLowerBound;

  double _secondsSince(Duration at, Duration origin) =>
      (at - origin).inMicroseconds / Duration.microsecondsPerSecond;

  static bool reliablyStationary(LocationFix fix) {
    final speed = fix.speed, accuracy = fix.speedAccuracy;
    return speed != null &&
        accuracy != null &&
        speed.isFinite &&
        accuracy.isFinite &&
        speed >= 0 &&
        accuracy >= 0 &&
        speed + accuracy <= stationaryUpperSpeed;
  }

  int? _confirmedRun;
  double? _confirmedBearing;
  int? get confirmedRun => _confirmedRun;
  double? get confirmedBearing => _confirmedBearing;

  // A run is one continuous, collinear stretch of the actual geometry, not
  // a provider text step. A different turn or reversal has a different run.
  // True north tangent describes the route itself, never the user's body.
  void _commit(RouteProjection projection, Duration at, LocationFix fix) {
    final value = projection.along;
    _confirmedRun = geometry._runOfSegment[projection.segment];
    final a = geometry.points[projection.segment];
    final b = geometry.points[projection.segment + 1];
    final east =
        (b.longitude - a.longitude) *
        math.cos((a.latitude + b.latitude) * math.pi / 360);
    final north = b.latitude - a.latitude;
    _confirmedBearing = (math.atan2(east, north) * 180 / math.pi + 360) % 360;
    _motionOrigin ??= at;
    final constraint =
        value +
        fix.accuracy -
        _walkingMetresPerSecond * _secondsSince(at, _motionOrigin!);
    _forwardBound = math.min(_forwardBound ?? constraint, constraint);
    final lower =
        value -
        fix.accuracy +
        _walkingMetresPerSecond * _secondsSince(at, _motionOrigin!);
    _backwardBound = math.max(_backwardBound ?? lower, lower);
    if (reliablyStationary(fix)) {
      _stationaryOrigin ??= at;
      final stationary =
          value +
          fix.accuracy -
          stationaryUpperSpeed * _secondsSince(at, _stationaryOrigin!);
      _stationaryBound = math.min(_stationaryBound ?? stationary, stationary);
      final stationaryLower =
          value -
          fix.accuracy +
          stationaryUpperSpeed * _secondsSince(at, _stationaryOrigin!);
      _stationaryLowerBound = math.max(
        _stationaryLowerBound ?? stationaryLower,
        stationaryLower,
      );
    } else {
      _stationaryOrigin = null;
      _stationaryBound = _stationaryLowerBound = null;
    }
    _committedFix = fix;
    along = value;
    _furthestConfirmedAlong = math.max(_furthestConfirmedAlong, value);
    _lastAt = at;
  }

  double along = 0;
  double get remaining => math.max(0, geometry.length - along);
  double get nextDistance => math.max(
    0,
    (stepIndex + 1 < starts.length ? starts[stepIndex + 1] : geometry.length) -
        along,
  );
  String _text(int index, [AppLanguage language = AppLanguage.chinese]) {
    final step = route.steps[index];
    final text = step.instructions.trim(), notice = step.notice.trim();
    final cue = text.isEmpty
        ? (language == AppLanguage.english
              ? 'Continue along the current route.'
              : '沿目前路線前進。')
        : navigationMapInstruction(text, language);
    return '$cue${notice.isEmpty ? '' : ' $notice'}';
  }

  // A completed incoming maneuver belongs to its verified leg, independently
  // of which leg is currently selected. Reacquiring an older leg must never
  // replay the maneuver that originally entered that leg.
  final Set<int> _completedManeuverSteps = {};
  int? _reversalCandidate;

  String get instruction {
    // Provider text describes entering a leg. Once the incoming maneuver has
    // been executed and the leg verified, that text is not an instruction to
    // execute the maneuver a second time. Apple and other sources can have
    // unknown maneuver kinds, translated text or arbitrary phrase order.
    // Track the completed route step identity, never infer completion from
    // strings. Raw text remains available for a genuinely upcoming step and
    // in the route preview. Preserve the step's separate advisory notice.
    if (!_completedManeuverSteps.contains(stepIndex)) return _text(stepIndex);
    final notice = route.steps[stepIndex].notice.trim();
    return '沿目前路線前進。${notice.isEmpty ? '' : ' $notice'}';
  }

  // This leg identity, not the provider's incoming maneuver text, tells us
  // that a turn has already finished. Keep any separate provider advisory.
  String guidanceFor(AppLanguage language) {
    if (!_completedManeuverSteps.contains(stepIndex)) {
      return _text(stepIndex, language);
    }
    final notice = route.steps[stepIndex].notice.trim();
    final words = language == AppLanguage.english
        ? 'New section confirmed. Continue along the route.'
        : '已確認新路段。沿目前路線前進。';
    return notice.isEmpty ? words : '$words $notice';
  }

  String _currentTurn(int next, AppLanguage language) {
    final at = nextDistance == 0;
    // Positive sub-metre distance remains a preparation/approach message.
    // Do not round a positive remaining distance down to an instruction to
    // turn now. The maneuver evidence and original thresholds do not change.
    final distance = at ? 0 : math.max(1, nextDistance.round());
    if (nextDistance <= rules.nearNotice) {
      return navigationTurnText(
        distance,
        _text(next, language),
        language,
        atManeuver: at,
      );
    }
    // Ahead-of-time preparation is not an instruction to turn now.
    final turn = navigationTurnText(distance, _text(next, language), language);
    return language == AppLanguage.english ? 'Prepare. $turn' : '準備。$turn';
  }

  String? get turnPrompt => turnPromptFor(AppLanguage.chinese);
  String? turnPromptFor(AppLanguage language) {
    final next = stepIndex + 1;
    if (next > _lastGuidanceStep) return null;
    if (!_canOfferTurn || _pendingTurn || _previousAfterTurn != null) {
      return null;
    }
    final confirmed = nextDistance <= rules.nearNotice
        ? _nearEvidence >= 2
        : nextDistance <= rules.advanceNotice &&
              _announced.contains('$next:advance');
    return confirmed ? _currentTurn(next, language) : null;
  }

  String _turnText(int next) => _currentTurn(next, AppLanguage.chinese);

  void withdrawMatchedRun() {
    _confirmedRun = null;
    _confirmedBearing = null;
  }

  void resetEvidence() {
    withdrawMatchedRun();
    _nextEvidence = _nearEvidence = _arrivalEvidence = _offEvidence = 0;
    _offSince = null;
    _previousAfterTurn = null;
    _pendingTurn = false;
    _canOfferTurn = false;
    _reversalCandidate = null;
  }

  ProgressUpdate _hold(RouteMatchIssue reason) {
    resetEvidence();
    return ProgressUpdate(uncertain: true, issue: reason);
  }

  // Single-observation geometry evaluator used by isolated geometry tests.
  @visibleForTesting
  ProgressUpdate update(LocationFix fix, Duration now) =>
      _observe(fix, now, authorized: true, usePairGate: false);

  // Production gate: an unconfirmed first fix can seed votes, but cannot
  // move the route window, current position, leg or historical record.
  ProgressUpdate observeForNavigation(
    LocationFix fix,
    Duration now, {
    required bool authorized,
    required int? pairedWithStep,
  }) => _observe(
    fix,
    now,
    authorized: authorized,
    usePairGate: true,
    pairedWithStep: pairedWithStep,
  );

  bool _conflictingLegs(RouteProjection a, RouteProjection b) {
    final ai = geometry._runOfSegment[a.segment];
    final bi = geometry._runOfSegment[b.segment];
    if (ai == null || bi == null || ai == bi || (a.along - b.along).abs() < 1) {
      return false;
    }
    final ar = geometry._runs[ai], br = geometry._runs[bi];
    final points = geometry.points;
    final cosine = RouteGeometry._cosine(
      points[ar.first],
      points[ar.last + 1],
      points[br.first],
      points[br.last + 1],
    );
    if ((ai - bi).abs() != 1) {
      // Even locally parallel, same-heading paths can lead to different
      // instructions. Distinguish a genuine intervening detour from two
      // clipped vertices on the same short stretch of footpath.
      final detour = (a.along - b.along).abs() > a.distance + b.distance + 2;
      return cosine < 0.71 ||
          (detour &&
              starts.any(
                (s) =>
                    s > math.min(a.along, b.along) &&
                    s <= math.max(a.along, b.along),
              ));
    }
    // At an ordinary bend, the shared closest endpoint is one physical
    // location. Use the real run junction, regardless of how many collinear
    // provider points were supplied on either arm. A genuine hairpin still
    // has two different interior projections and remains ambiguous.
    final vertex = geometry.cumulative[math.max(ar.first, br.first)];
    return cosine < 0.71 &&
        (a.along - vertex).abs() > 1 &&
        (b.along - vertex).abs() > 1;
  }

  ProgressUpdate _observe(
    LocationFix fix,
    Duration now, {
    required bool authorized,
    required bool usePairGate,
    int? pairedWithStep,
  }) {
    final stamp = fix.sampledAt;
    final Duration observation;
    if (stamp != null) {
      if (!_usingSourceTime) {
        resetEvidence();
        _lastObservation = _lastAt = null;
        // Monotonic receipt times cannot constrain a new source-clock epoch.
        // The confirmed geometric anchor/window itself remains unchanged.
        _motionOrigin = _stationaryOrigin = _stationaryLastObservation = null;
        _forwardBound = _backwardBound = _stationaryBound =
            _stationaryLowerBound = null;
        _usingSourceTime = true;
      }
      observation = Duration(microseconds: stamp.microsecondsSinceEpoch);
    } else {
      if (_usingSourceTime || !fix.ageSeconds.isFinite || fix.ageSeconds < 0) {
        return _hold(RouteMatchIssue.invalidFix);
      }
      observation =
          fix.receivedAt -
          Duration(microseconds: (fix.ageSeconds * 1000000).round());
    }
    final previousObservation = _lastObservation;
    if (previousObservation != null && observation <= previousObservation) {
      // Re-delivery is not new evidence and does not disturb a genuine
      // independent vote. It never refreshes guidance or progress.
      return ProgressUpdate(
        uncertain: true,
        issue: observation == previousObservation
            ? RouteMatchIssue.duplicate
            : RouteMatchIssue.outOfOrder,
      );
    }
    // Even an unusable new measurement supersedes all older measurements.
    if (previousObservation != null &&
        observation - previousObservation > rules.maxAge) {
      // New location, not a continuation of stale turn/arrival/deviation votes.
      resetEvidence();
    }
    _lastObservation = observation;
    if (!fix.usable(now, rules)) return _hold(RouteMatchIssue.invalidFix);
    // A contradictory position does not erase continuous independent speed
    // evidence. Track only when the separate reliable speed measurement was
    // observed; a rejected fix cannot contribute position or uncertainty to
    // the trusted stationary interval. An actual source-time gap or missing,
    // moving or unreliable speed ends that episode, never a rejected position.
    final continuesStationary = reliablyStationary(fix);
    if (!continuesStationary ||
        (_stationaryLastObservation != null &&
            observation - _stationaryLastObservation! > rules.maxAge)) {
      _stationaryOrigin = null;
      _stationaryBound = _stationaryLowerBound = null;
    }
    _stationaryLastObservation = continuesStationary ? observation : null;

    final candidates = geometry._navigationProjections(fix.coordinate);
    if (candidates.isEmpty) return _hold(RouteMatchIssue.noProjection);
    final best = candidates.first;
    if (best.distance > math.max(rules.offRouteMetres, 2 * fix.accuracy)) {
      _nextEvidence = _nearEvidence = _arrivalEvidence = 0;
      _previousAfterTurn = null;
      _pendingTurn = false;
      _canOfferTurn = false;
      _offSince ??= observation;
      _offEvidence++;
      return ProgressUpdate(
        deviated:
            _offEvidence >= 3 &&
            observation - _offSince! >= rules.deviationTime,
        issue: RouteMatchIssue.offRoute,
        uncertain: true,
      );
    }
    _offSince = null;
    _offEvidence = 0;
    if (fix.accuracy > rules.nearAccuracy) {
      return _hold(RouteMatchIssue.precision);
    }
    bool inWindow(RouteProjection p) =>
        p.along >= along - 20 && p.along <= along + 120;
    bool ambiguousNear(RouteProjection anchor) => candidates.any((p) {
      final conflict = _conflictingLegs(anchor, p);
      final separated = (p.along - anchor.along).abs() > 40;
      if (!separated && !conflict) return false;
      final priorAmbiguity =
          p.distance <= anchor.distance + 5 &&
          p.distance <= math.max(10, fix.accuracy);
      // An accuracy radius containing two direction-conflicting road legs
      // remains ambiguous even if their residual distances differ by >5m.
      // Keep the old near-tie check as well; no ambiguity gate is relaxed.
      final bothPlausible =
          conflict &&
          anchor.distance <= fix.accuracy &&
          p.distance <= fix.accuracy;
      return priorAmbiguity || bothPlausible;
    });
    // The closest projection can be the short connector of a hairpin. In
    // that case neither arm conflicts with the connector's shared endpoints,
    // even though the two possible travel directions conflict with EACH OTHER.
    // Inspect every pair within the same measured uncertainty radius. This
    // does not change the corridor, progress window or near-tie rules.
    final plausible = candidates
        .where((p) => p.distance <= fix.accuracy)
        .toList(growable: false);
    for (var i = 0; i < plausible.length; i++) {
      for (var j = i + 1; j < plausible.length; j++) {
        if (_conflictingLegs(plausible[i], plausible[j])) {
          return _hold(RouteMatchIssue.ambiguous);
        }
      }
    }
    if (ambiguousNear(best)) return _hold(RouteMatchIssue.ambiguous);
    final selected = candidates.where(inWindow).firstOrNull;
    // A route can be close enough to avoid recalculation while still too
    // far away to justify a turn, e.g. a separate parallel pavement.
    final corridor = math.max(6, fix.accuracy.clamp(0, 12));
    final elapsed = _lastAt == null
        ? 10.0
        : (observation - _lastAt!).inMilliseconds / 1000;
    final anchor = _committedFix;
    // A previously verified position is not a licence for successive
    // inconsistent fixes to move the anchor. Use the same pair-consistency
    // rule as the controller, not a larger recovery window.
    if (usePairGate &&
        best.distance <= corridor &&
        authorized &&
        anchor != null &&
        anchor.coordinate.distanceTo(fix.coordinate) >
            anchor.accuracy + fix.accuracy + elapsed * 3) {
      return _hold(RouteMatchIssue.motionInconsistent);
    }
    if (usePairGate &&
        best.distance <= corridor &&
        anchor != null &&
        _lastAt != null) {
      final delta = best.along - along;
      // A large measured displacement that mostly consumes the two fixes'
      // uncertainty is not confirmed motion in either direction. The old
      // -20/+120m geometric window is unchanged; a genuine return still
      // requires elapsed physical evidence and an independent location pair.
      final locallyPlausible =
          delta.abs() <=
          _walkingMetresPerSecond * elapsed +
              math.min(anchor.accuracy, fix.accuracy);
      final travel = _motionOrigin == null
          ? 0.0
          : _walkingMetresPerSecond *
                _secondsSince(observation, _motionOrigin!);
      final cumulativelyPlausible =
          (_forwardBound == null ||
              best.along <= _forwardBound! + fix.accuracy + travel) &&
          (_backwardBound == null ||
              best.along >= _backwardBound! - fix.accuracy - travel);
      // Reliable consecutive stationary speed reports may contradict apparent
      // movement. Missing/invalid/uncertain speed never means stationary.
      // Do not extend that assumption across an outage; it cannot infer a fix.
      final stationaryTravel = _stationaryOrigin == null
          ? 0.0
          : stationaryUpperSpeed *
                _secondsSince(observation, _stationaryOrigin!);
      final stationaryConflict =
          reliablyStationary(anchor) &&
          reliablyStationary(fix) &&
          _stationaryBound != null &&
          _stationaryLowerBound != null &&
          _stationaryLastObservation == observation &&
          (best.along > _stationaryBound! + fix.accuracy + stationaryTravel ||
              best.along <
                  _stationaryLowerBound! - fix.accuracy - stationaryTravel);
      if (!locallyPlausible || !cumulativelyPlausible || stationaryConflict) {
        return _hold(RouteMatchIssue.motionInconsistent);
      }
    }
    // Never replace an out-of-window best match by a less likely vertex
    // inside the window just because the latter is within the corridor.
    if (selected == null || !inWindow(best)) {
      return _hold(RouteMatchIssue.outsideProgressWindow);
    }
    if (selected.distance > corridor) {
      return _hold(RouteMatchIssue.outsideCorridor);
    }
    if (ambiguousNear(selected)) return _hold(RouteMatchIssue.ambiguous);
    if (selected.along - along > math.max(30, elapsed * 3)) {
      return _hold(RouteMatchIssue.progressJump);
    }
    final nextAfterTurn = stepIndex + 2;
    if (nextAfterTurn <= _lastGuidanceStep &&
        selected.along > starts[nextAfterTurn]) {
      resetEvidence();
      _pendingTurn = true;
      return const ProgressUpdate(
        uncertain: true,
        issue: RouteMatchIssue.pendingTurn,
      );
    }
    // Identify the projected leg before using any old instruction. At an
    // exact vertex keep the previous arm until the actual turn is confirmed.
    int leg = stepIndex;
    while (leg > 0 && selected.along < starts[leg]) {
      leg--;
    }
    while (leg < _lastGuidanceStep && selected.along > starts[leg + 1]) {
      leg++;
    }
    final reversing = leg < stepIndex;
    if (reversing && (stepIndex - leg > 1 || pairedWithStep != leg)) {
      resetEvidence();
      _pendingTurn = true;
      // The first independent fix on the earlier leg can vote only for the
      // next turn on that leg, not an already completed entering maneuver.
      if (stepIndex - leg == 1) {
        _reversalCandidate = leg;
        if (starts[leg + 1] - selected.along <= rules.nearNotice) {
          _nearEvidence = 1;
        }
      }
      return ProgressUpdate(
        uncertain: true,
        issue: RouteMatchIssue.pendingTurn,
        pendingStepIndex: stepIndex - leg == 1 ? leg : null,
        candidateRun: geometry._runOfSegment[selected.segment],
      );
    }
    final commit =
        !usePairGate || (!reversing && authorized) || pairedWithStep == leg;
    if (usePairGate && !commit) {
      // Any earlier inconsistent first match cannot vote for arrival/a turn.
      _nearEvidence = _arrivalEvidence = _nextEvidence = 0;
      _previousAfterTurn = null;
    }
    _pendingTurn = false;
    _canOfferTurn = commit;
    if (reversing) {
      final matchedNearVote =
          _reversalCandidate == leg &&
          pairedWithStep == leg &&
          _nearEvidence == 1;
      stepIndex = leg;
      _nearEvidence = matchedNearVote ? 1 : 0;
      _announced.removeWhere((key) => key.startsWith('${leg + 1}:'));
    }
    _reversalCandidate = null;
    final turn = stepIndex + 1;
    if (turn <= _lastGuidanceStep) {
      final beyond = selected.along - starts[turn];
      final previous = _previousAfterTurn;
      if (beyond >= rules.advanceMetres) {
        _nextEvidence++;
      } else {
        _nextEvidence = 0;
      }
      final progressingOnNewLeg =
          fix.accuracy <= 6 &&
          selected.distance <= 3 &&
          previous != null &&
          beyond - previous >= 2 &&
          beyond >= rules.advanceMetres;
      _previousAfterTurn =
          fix.accuracy <= 6 && selected.distance <= 3 && beyond >= 2.5
          ? beyond
          : null;
      if (commit && (_nextEvidence >= 2 || progressingOnNewLeg)) {
        _commit(selected, observation, fix);
        stepIndex++;
        _completedManeuverSteps.add(stepIndex);
        _nextEvidence = _nearEvidence = _arrivalEvidence = 0;
        _previousAfterTurn = null;
        return ProgressUpdate(message: instruction);
      }
      if (beyond > 0) {
        _pendingTurn = true;
        _nearEvidence = _arrivalEvidence = 0;
        return ProgressUpdate(
          uncertain: true,
          issue: RouteMatchIssue.pendingTurn,
          pendingStepIndex: turn,
          candidateRun: geometry._runOfSegment[selected.segment],
        );
      }
    }
    if (commit) _commit(selected, observation, fix);
    final approach = linkedEntrance
        ? rules.linkedEntranceRadius
        : rules.arrivalRemaining;
    final radius = linkedEntrance
        ? rules.linkedEntranceRadius
        : rules.arrivalRadius;
    if ((!linkedEntrance || fix.accuracy <= rules.linkedEntranceAccuracy) &&
        stepIndex >= _lastGuidanceStep &&
        geometry.length - selected.along <= approach &&
        fix.coordinate.distanceTo(destination) <= radius) {
      if (++_arrivalEvidence >= 2 && commit) {
        return const ProgressUpdate(nearby: true, message: '已接近目的地，請確認入口。');
      }
    } else {
      _arrivalEvidence = 0;
    }
    final next = stepIndex + 1;
    if (!commit) {
      if (next <= _lastGuidanceStep &&
          starts[next] - selected.along <= rules.nearNotice) {
        _nearEvidence = 1;
      }
      return ProgressUpdate(
        candidateStepIndex: leg,
        candidateRun: geometry._runOfSegment[selected.segment],
      );
    }
    if (next <= _lastGuidanceStep) {
      if (nextDistance <= rules.nearNotice &&
          fix.accuracy <= rules.nearAccuracy) {
        if (_previousAfterTurn == null && ++_nearEvidence >= 2) {
          // The already-authorized turn has three presentation stages.
          // Reaching the exact recorded corner is a new spoken receipt,
          // never a new permission to enter the next leg. The near vote
          // count, GPS constraints and route transition stay identical.
          final at = nextDistance == 0;
          if (_announced.add(at ? '$next:at' : '$next:near')) {
            if (at) _announced.add('$next:near');
            return ProgressUpdate(message: _turnText(next));
          }
        }
      } else {
        _nearEvidence = 0;
      }
      if (nextDistance > rules.nearNotice &&
          nextDistance <= rules.advanceNotice &&
          starts[next] - starts[stepIndex] > rules.advanceNotice &&
          _announced.add('$next:advance')) {
        return ProgressUpdate(message: _turnText(next));
      }
    }
    return const ProgressUpdate();
  }
}
