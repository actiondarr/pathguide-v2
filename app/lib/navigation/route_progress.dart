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

class RouteGeometry {
  RouteGeometry(this.points) {
    for (var i = 1; i < points.length; i++) {
      cumulative.add(cumulative.last + points[i - 1].distanceTo(points[i]));
    }
  }
  final List<Coordinate> points;
  final List<double> cumulative = [0];
  double get length => cumulative.last;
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
  });
  final RouteMatchIssue? issue;
  bool get awaitingTurnConfirmation => issue == RouteMatchIssue.pendingTurn;
  // Null if more than one step was skipped: a fix at one spot cannot attest
  // to the turns on multiple earlier legs.
  final int? pendingStepIndex;
  // Leg of the current projection. The first independent match must be
  // compared with this candidate, not with a historical step index.
  final int? candidateStepIndex;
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
  // Keep uncertain geometric observations separate from public, confirmed
  // route progress. A single fix after a turn cannot publish a zero-metre
  // turn distance or advance the public route index.
  // Never used to authorize direction or centre a search window.
  double _furthestConfirmedAlong = 0;
  double get furthestConfirmedAlong => _furthestConfirmedAlong;
  // along is the latest committed projection (it may move backwards).
  LocationFix? _committedFix;
  void _commit(double value, Duration at, LocationFix fix) {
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
  String _text(int index) {
    final step = route.steps[index];
    final text = step.instructions.trim(), notice = step.notice.trim();
    return '${text.isEmpty ? '沿目前路線前進。' : text}${notice.isEmpty ? '' : ' $notice'}';
  }

  bool _advanced = false;

  String get instruction {
    final step = route.steps[stepIndex];
    final completedTurn =
        _advanced &&
        (step.maneuver.toUpperCase().contains('TURN') ||
            RegExp(
              r'^(?:(?:最後)?(?:左轉|右轉|掉頭|轉左|轉右)|(?:turn|bear|keep)\s+(?:slightly\s+)?(?:left|right)|make a u-turn)',
              caseSensitive: false,
            ).hasMatch(step.instructions.trim()));
    if (!completedTurn) return _text(stepIndex);
    final notice = step.notice.trim();
    return '沿目前路線前進。${notice.isEmpty ? '' : ' $notice'}';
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
    return confirmed
        ? navigationTurnText(nextDistance.round(), _text(next), language)
        : null;
  }

  String _turnText(int next) => '約 ${nextDistance.round()} 米後，${_text(next)}';

  void resetEvidence() {
    _nextEvidence = _nearEvidence = _arrivalEvidence = _offEvidence = 0;
    _offSince = null;
    _previousAfterTurn = null;
    _pendingTurn = false;
    _canOfferTurn = false;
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
    if (a.segment == b.segment || (a.along - b.along).abs() < 1) return false;
    final points = geometry.points;
    final u = points[a.segment], v = points[a.segment + 1];
    final w = points[b.segment], z = points[b.segment + 1];
    final cos = math.cos((u.latitude + v.latitude) / 2 * math.pi / 180);
    final ax = (v.longitude - u.longitude) * cos, ay = v.latitude - u.latitude;
    final bx = (z.longitude - w.longitude) * cos, by = z.latitude - w.latitude;
    final norm = math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by));
    if (norm == 0) return false;
    final cosine = (ax * bx + ay * by) / norm;
    if ((a.segment - b.segment).abs() != 1) {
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
    // At a normal bend, the shared endpoint projects onto both arms.
    // If either projection is the shared point it is not an alternative
    // route from a different location. A real hairpin overlap still is.
    final vertex = geometry.cumulative[math.max(a.segment, b.segment)];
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

    final candidates = geometry.projections(fix.coordinate);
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
    bool ambiguousNear(RouteProjection anchor) => candidates.any(
      (p) =>
          ((p.along - anchor.along).abs() > 40 ||
              _conflictingLegs(anchor, p)) &&
          p.distance <= anchor.distance + 5 &&
          p.distance <= math.max(10, fix.accuracy),
    );
    if (ambiguousNear(best)) return _hold(RouteMatchIssue.ambiguous);
    final selected = candidates.where(inWindow).firstOrNull;
    // A route can be close enough to avoid recalculation while still too
    // far away to justify a turn, e.g. a separate parallel pavement.
    final corridor = math.max(6, fix.accuracy.clamp(0, 12));
    // Never replace an out-of-window best match by a less likely vertex
    // inside the window just because the latter is within the corridor.
    if (selected == null || !inWindow(best)) {
      return _hold(RouteMatchIssue.outsideProgressWindow);
    }
    if (selected.distance > corridor) {
      return _hold(RouteMatchIssue.outsideCorridor);
    }
    if (ambiguousNear(selected)) return _hold(RouteMatchIssue.ambiguous);
    final elapsed = _lastAt == null
        ? 10.0
        : (observation - _lastAt!).inMilliseconds / 1000;
    final anchor = _committedFix;
    // A previously verified position is not a licence for successive
    // inconsistent fixes to move the anchor. Use the same pair-consistency
    // rule as the controller, not a larger recovery window.
    if (usePairGate &&
        authorized &&
        anchor != null &&
        anchor.coordinate.distanceTo(fix.coordinate) >
            anchor.accuracy + fix.accuracy + elapsed * 3) {
      return _hold(RouteMatchIssue.progressJump);
    }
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
      return ProgressUpdate(
        uncertain: true,
        issue: RouteMatchIssue.pendingTurn,
        pendingStepIndex: stepIndex - leg == 1 ? leg : null,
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
      stepIndex = leg;
      _advanced = false;
      _announced.removeWhere((key) => key.startsWith('${leg + 1}:'));
    }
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
        _commit(selected.along, observation, fix);
        stepIndex++;
        _advanced = true;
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
        );
      }
    }
    if (commit) _commit(selected.along, observation, fix);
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
      return ProgressUpdate(candidateStepIndex: leg);
    }
    if (next <= _lastGuidanceStep) {
      if (nextDistance <= rules.nearNotice &&
          fix.accuracy <= rules.nearAccuracy) {
        if (_previousAfterTurn == null &&
            ++_nearEvidence >= 2 &&
            _announced.add('$next:near')) {
          return ProgressUpdate(message: _turnText(next));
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
