import 'dart:math' as math;

import '../navigation/navigation_models.dart';
import '../navigation/navigation_facing.dart';
import '../navigation/route_progress.dart';
import '../route_memory/route_package.dart';
import 'outdoor_track.dart';
import 'outdoor_covered_passage.dart';

enum OutdoorFacing { left, right, opposite, aligned }

enum OutdoorReplayState {
  waiting,
  wrongStart,
  checkingDirection,
  reverse,
  following,
  offRoute,
  ambiguous,
  weak,
  permission,
  paused,
  nearEnd,
  gap,
  arrived,
}

/// A partial route is a collection of independently recorded pieces, never a
/// single polyline with silent straight-line connectors. The original segment
/// matcher is retained; at a gap it is reset to the next recorded segment and
/// requires its normal start position and walking-direction evidence again.
class OutdoorReplay {
  OutdoorReplay(OutdoorTrack track)
    : this._(track, OutdoorReplayDirection.forward);

  /// Reverse is explicit and allowed only by the independently reviewed
  /// segment list bound to this exact immutable recording.
  factory OutdoorReplay.forDirection(
    RouteSnapshot snapshot,
    OutdoorReplayDirection direction,
  ) {
    final track = snapshot.document.outdoor;
    if (track == null ||
        (direction == OutdoorReplayDirection.reverse &&
            !snapshot.canReplayReverse)) {
      throw ArgumentError('Outdoor replay direction is unavailable');
    }
    return OutdoorReplay._(
      track,
      direction,
      reverseSections: direction == OutdoorReplayDirection.reverse
          ? snapshot.reverseApproval!.verifiedSegments
          : const {},
    );
  }

  OutdoorReplay._(
    this._track,
    this.direction, {
    Set<int> reverseSections = const {},
  }) {
    if (!_track.replayable) {
      throw ArgumentError('Outdoor route has no usable recorded segment');
    }
    _indices = _reverse
        ? _track.replayableSegmentIndices.reversed
              .where(reverseSections.contains)
              .toList()
        : _track.draftReason == null
        ? [0]
        : _track.replayableSegmentIndices;
    if (_indices.isEmpty) {
      throw ArgumentError('Outdoor route has no approved section');
    }
    _engine = _makeSegment(_indices.first);
    _inGap =
        _indices.first != (_reverse ? _track.traversalSegmentIndices.last : 0);
  }

  final OutdoorTrack _track;
  final OutdoorReplayDirection direction;
  bool get _reverse => direction == OutdoorReplayDirection.reverse;
  _OutdoorSegmentReplay _makeSegment(int i) =>
      _OutdoorSegmentReplay(_track, i, reverse: _reverse);
  List<OutdoorPoint> _oriented(int i) => _reverse
      ? _track.segments[i].reversed.toList(growable: false)
      : _track.segments[i];

  /// Actual first/last usable section endpoints in the selected direction;
  /// a partial route does NOT imply these are the full-route endpoints.
  Coordinate get startCoordinate => _oriented(_indices.first).first.coordinate;
  Coordinate get endCoordinate => _oriented(_indices.last).last.coordinate;
  bool _verifiedJoin(int from, int to) =>
      !_reverse && _track.hasVerifiedTraversalJoin(from, to);
  late final List<int> _indices;
  late _OutdoorSegmentReplay _engine;
  int _index = 0;
  int _boundaryFixes = 0;
  bool _inGap = false;
  DateTime? _lastSample;
  int get currentRecordedSegment => _indices[_index];
  bool get inGap => _inGap;
  bool get partial =>
      _track.partiallyReplayable ||
      (_reverse && _indices.length != _track.traversalSegmentIndices.length);
  bool get lastRecordedSection => _index == _indices.length - 1;
  bool get atVerifiedRepairJoin =>
      _inGap &&
      _index > 0 &&
      _verifiedJoin(_indices[_index - 1], currentRecordedSegment);
  OutdoorCoveredPassage? get coveredPassage {
    if (!_inGap || _index == 0) return null;
    final from = _indices[_index - 1], to = currentRecordedSegment;
    final matches = _track.coveredPassages.where(
      (passage) =>
          passage.reverse == _reverse &&
          (_reverse
              ? passage.rightSegment == from && passage.leftSegment == to
              : passage.leftSegment == from && passage.rightSegment == to) &&
          passage.usableFor(_track),
    );
    return matches.length == 1 ? matches.single : null;
  }

  Duration? _coveredExitUntil, _coveredProofAt, _coveredSeamAt;
  DateTime? _coveredProofUtc, _coveredFirstFixUtc;
  Coordinate? _coveredFirstFixCoordinate;
  int _coveredExitFixes = 0;
  bool _coveredSeamVerified = false;
  bool get coveredInProgress => coveredPassage != null;
  bool get coveredSeamVerified => coveredInProgress && _coveredSeamVerified;

  /// Controller supplies an independently verified fresh directed visual exit.
  /// GPS remains required at the existing recorded seam and for direction.
  bool coveredExitCurrent(Duration now) =>
      coveredInProgress &&
      !_coveredSeamVerified &&
      _coveredExitUntil != null &&
      _coveredProofAt != null &&
      now >= _coveredProofAt! &&
      now <= _coveredExitUntil!;

  bool authorizeCoveredExit(
    Duration now,
    Duration firstCapturedAt,
    Duration secondCapturedAt, {
    required DateTime secondCapturedAtUtc,
  }) {
    if (!coveredInProgress ||
        _coveredSeamVerified ||
        coveredExitCurrent(now) ||
        !secondCapturedAtUtc.isUtc ||
        firstCapturedAt.isNegative ||
        firstCapturedAt >= secondCapturedAt ||
        secondCapturedAt > now ||
        now - firstCapturedAt > const Duration(seconds: 2)) {
      return false;
    }
    // Both votes were independently fresh at authorization. Use the newer
    // verified frame as the bounded witness clock, not a refreshed timestamp.
    _coveredProofAt = secondCapturedAt;
    _coveredProofUtc = secondCapturedAtUtc;
    _coveredFirstFixUtc = null;
    _coveredFirstFixCoordinate = null;
    _coveredExitFixes = 0;
    _coveredExitUntil = secondCapturedAt + const Duration(seconds: 2);
    return true;
  }

  void revokeCoveredExit() {
    if (_coveredSeamVerified && coveredInProgress) {
      // A verified seam is a temporary GPS start, never reusable after loss.
      _engine.suspend(OutdoorReplayState.gap);
    }
    _coveredExitUntil = null;
    _coveredProofAt = null;
    _coveredProofUtc = null;
    _coveredFirstFixUtc = null;
    _coveredFirstFixCoordinate = null;
    _coveredSeamAt = null;
    _coveredExitFixes = 0;
    _coveredSeamVerified = false;
  }

  bool get nextVerifiedRepairJoin =>
      !lastRecordedSection &&
      _verifiedJoin(currentRecordedSegment, _indices[_index + 1]);

  // These labels describe old records only. They never enter the position,
  // motion, heading or arrival checks. Include the breaks either side of tiny
  // skipped recordings, and any before the first/after the last usable piece.
  late final _recordedOrder = _track.traversalSegmentIndices;
  late final _recordedIndex = {
    for (var n = 0; n < _recordedOrder.length; n++) _recordedOrder[n]: n,
  };
  late final _recordedJoins = {
    for (final join in _track.gapRepairs) ...[
      (join.leftSegment, join.bridgeSegment),
      (join.bridgeSegment, join.rightSegment),
    ],
  };

  ({int noted, int unknown}) _breaks(int from, int to) {
    if (_reverse || from == to) return (noted: 0, unknown: 0);
    final order = _recordedOrder;
    final first = _recordedIndex[from]!, last = _recordedIndex[to]!;
    var noted = 0, unknown = 0;
    for (var n = first; n >= 0 && n < last; n++) {
      final left = order[n], right = order[n + 1];
      if (_recordedJoins.contains((left, right))) continue;
      if (right == left + 1 && _track.manualGapConnections.containsKey(left)) {
        noted++;
      } else {
        unknown++;
      }
    }
    return (noted: noted, unknown: unknown);
  }

  late final _incomingBreaks = [
    for (var n = 0; n < _indices.length; n++)
      _breaks(n == 0 ? _recordedOrder.first : _indices[n - 1], _indices[n]),
  ];
  late final _trailingBreaks = _breaks(_indices.last, _recordedOrder.last);
  ({int noted, int unknown}) get _outgoingBreaks =>
      lastRecordedSection ? _trailingBreaks : _incomingBreaks[_index + 1];
  bool get atManualGapConnection =>
      _inGap &&
      _incomingBreaks[_index].noted > 0 &&
      _incomingBreaks[_index].unknown == 0;
  bool get atPartlyNotedGap =>
      _inGap &&
      _incomingBreaks[_index].noted > 0 &&
      _incomingBreaks[_index].unknown > 0;
  bool get nextManualGapConnection =>
      _outgoingBreaks.noted > 0 && _outgoingBreaks.unknown == 0;
  bool get nextPartlyNotedGap =>
      _outgoingBreaks.noted > 0 && _outgoingBreaks.unknown > 0;
  Coordinate? get nextRecordedStart {
    final start = _oriented(currentRecordedSegment).first;
    return _inGap && start.accuracy <= 8 ? start.coordinate : null;
  }

  OutdoorReplayState get state {
    final s = _engine.state;
    if (_inGap &&
        s != OutdoorReplayState.paused &&
        s != OutdoorReplayState.permission &&
        s != OutdoorReplayState.checkingDirection) {
      return OutdoorReplayState.gap;
    }
    return s;
  }

  RouteGeometry get geometry => _engine.geometry;
  double get along => _engine.along;
  double get remaining =>
      _engine.remaining +
      _indices
          .skip(_index + 1)
          .fold(0.0, (sum, i) => sum + outdoorDistance(_track.segments[i]));
  bool get positionMatched => !_inGap && _engine.positionMatched;
  // Two fresh fixes can separately confirm the recorded START while still
  // waiting for direction. This never unlocks a gap or authorizes departure.
  bool hasRouteMatchAt(Duration now) => !_inGap && _engine.hasRouteMatchAt(now);
  // A precise route position is not a verified direction of travel.
  bool get hasDirection => !_inGap && _engine.hasDirection;
  bool hasDirectionAt(Duration now) => !_inGap && _engine.hasDirectionAt(now);
  int? get matchedSegment => _inGap ? null : _engine.matchedSegment;
  OutdoorMark? get nextLandmark => _inGap ? null : _engine.nextLandmark;
  bool get hasDepartureBearing => _engine.hasDepartureBearing;
  bool canCheckFacing(Duration now) => _engine.canCheckFacing(now);
  OutdoorFacing? startFacing(double heading, Duration now) =>
      _engine.startFacing(heading, now);
  ({int metres, bool left})? get nextTurn => _inGap ? null : _engine.nextTurn;

  /// Identity only, after the existing motion and matching gate. The UI
  /// can refresh the distance of this turn without giving another turn its
  /// authority. It cannot create or change any navigation evidence.
  ({int recordedSegment, int turn})? get currentTurnIdentity =>
      !_inGap && _engine._currentTurn != null
      ? (recordedSegment: currentRecordedSegment, turn: _engine._currentTurn!)
      : null;
  DateTime? get lastMeasuredAt => _engine._lastSample;

  List<OutdoorMark> get nearbyMarks => _inGap ? const [] : _engine.nearbyMarks;
  List<OutdoorMark> takeNewMarks() =>
      _inGap ? const [] : _engine.takeNewMarks();
  int get cue => _index * 1000000 + _engine.cue;
  void tick(Duration now) {
    _engine.tick(now);
    if (coveredInProgress &&
        _coveredSeamVerified &&
        (_coveredSeamAt == null ||
            now - _coveredSeamAt! >= outdoorReplayLoss ||
            _engine._startObservation == null)) {
      revokeCoveredExit();
      _engine.suspend(OutdoorReplayState.gap);
    }
    if (!_engine.positionMatched) _boundaryFixes = 0;
  }

  void suspend(OutdoorReplayState reason) {
    revokeCoveredExit();
    _boundaryFixes = 0;
    _engine.suspend(reason);
  }

  void fix(LocationFix fix, Duration now, DateTime wallTime) {
    if (_engine.state == OutdoorReplayState.arrived ||
        _engine.state == OutdoorReplayState.paused) {
      return;
    }
    tick(now);
    final sample = fix.sampledAt;
    if (sample == null ||
        (_lastSample != null && !sample.isAfter(_lastSample!))) {
      _engine.revokeDirection();
      return;
    }
    _lastSample = sample;
    var coveredPairReady = false;
    if (coveredInProgress && !_coveredSeamVerified) {
      final expiry = _coveredExitUntil;
      final start = _oriented(currentRecordedSegment).first;
      if (expiry == null ||
          now > expiry ||
          _coveredProofAt == null ||
          fix.receivedAt < _coveredProofAt! ||
          _coveredProofUtc == null ||
          sample.isBefore(_coveredProofUtc!) ||
          !usableOutdoorFix(fix, now, wallTime) ||
          fix.accuracy > 8 ||
          start.accuracy > 8 ||
          fix.coordinate.distanceTo(start.coordinate) > 6 ||
          fix.speed == null ||
          !validOutdoorSpeed(fix.speed!) ||
          fix.speed! > 0.3 ||
          fix.speedAccuracy == null ||
          !fix.speedAccuracy!.isFinite ||
          fix.speedAccuracy! < 0 ||
          fix.speedAccuracy! > 0.5) {
        _coveredExitFixes = 0;
        _coveredFirstFixUtc = null;
        _coveredFirstFixCoordinate = null;
        return;
      }
      if (_coveredExitFixes == 0) {
        _coveredExitFixes = 1;
        _coveredFirstFixUtc = sample;
        _coveredFirstFixCoordinate = fix.coordinate;
        return;
      }
      final interval = sample.difference(_coveredFirstFixUtc!);
      if (interval < const Duration(seconds: 1)) return;
      if (interval > outdoorFixAge ||
          fix.coordinate.distanceTo(_coveredFirstFixCoordinate!) > 5) {
        _coveredFirstFixUtc = sample;
        _coveredFirstFixCoordinate = fix.coordinate;
        return;
      }
      coveredPairReady = true;
    }
    // During a gap, reject an ambiguous match to other recorded pieces.
    // Repeated/crossing corridors cannot jump the replay to a later segment.
    if (_inGap && usableOutdoorFix(fix, now, wallTime)) {
      final candidate = _engine.geometry
          .projections(fix.coordinate)
          .firstOrNull;
      if (candidate != null && candidate.distance <= 8) {
        final competing =
            (_reverse ? _track.replayableSegmentIndices : _indices)
                .where(
                  (i) =>
                      i != currentRecordedSegment &&
                      !(_index > 0 &&
                          i == _indices[_index - 1] &&
                          _verifiedJoin(i, currentRecordedSegment)) &&
                      !(_index + 1 < _indices.length &&
                          i == _indices[_index + 1] &&
                          _verifiedJoin(currentRecordedSegment, i)),
                )
                .where((i) {
                  final other = RouteGeometry(
                    _track.segments[i].map((p) => p.coordinate).toList(),
                  ).projections(fix.coordinate).firstOrNull;
                  return other != null &&
                      other.distance <= 8 &&
                      other.distance <= candidate.distance + 3;
                })
                .toList();
        if (competing.isNotEmpty) {
          // A reverse bridge can end at the same actual point as the next
          // reviewed section. The old forward join is NOT verified here.
          // Permit only a new stationary start observation at that shared
          // endpoint; until movement independently separates the match from
          // the preceding recording, there are no recorded direction cues.
          final order = _track.traversalSegmentIndices.reversed.toList();
          final current = order.indexOf(currentRecordedSegment);
          final sharedEndpoint =
              _reverse &&
              current > 0 &&
              competing.length == 1 &&
              competing.single == order[current - 1] &&
              candidate.along <= 6.5 &&
              _oriented(competing.single).last.coordinate.distanceTo(
                    _oriented(currentRecordedSegment).first.coordinate,
                  ) <=
                  6.5;
          if (sharedEndpoint && !coveredInProgress) {
            final stationary =
                fix.accuracy <= 8 &&
                fix.coordinate.distanceTo(
                      _oriented(currentRecordedSegment).first.coordinate,
                    ) <=
                    6 &&
                fix.speed != null &&
                validOutdoorSpeed(fix.speed!) &&
                fix.speed! <= 0.3;
            if (stationary && _engine._startObservation == null) {
              _engine.fix(fix, now, wallTime);
            }
            return;
          }
          suspend(OutdoorReplayState.ambiguous);
          return;
        }
      }
    }
    _engine.fix(fix, now, wallTime);
    if (coveredInProgress) {
      if (coveredPairReady &&
          _engine.state == OutdoorReplayState.checkingDirection &&
          _engine._startObservation != null) {
        _coveredSeamVerified = true;
        _coveredSeamAt = now;
      } else if (!_engine.positionMatched &&
          (!_coveredSeamVerified ||
              _engine.state != OutdoorReplayState.checkingDirection)) {
        revokeCoveredExit();
        _engine.suspend(OutdoorReplayState.gap);
      }
    }
    if (_engine.positionMatched) {
      _inGap = false;
      revokeCoveredExit();
    }
    final endpoint = _oriented(currentRecordedSegment).last.coordinate;
    if (_engine.positionMatched &&
        usableOutdoorFix(fix, now, wallTime) &&
        fix.accuracy <= 8 &&
        fix.coordinate.distanceTo(endpoint) <= 6.5 &&
        _engine.remaining <= 8) {
      _boundaryFixes++;
    } else {
      _boundaryFixes = 0;
    }
    if (_index < _indices.length - 1 &&
        _engine.state == OutdoorReplayState.nearEnd &&
        _boundaryFixes >= 2) {
      // Two fresh precise fixes matched to the CURRENT verified segment near
      // its tail permit a fail-closed gap transition, not destination arrival.
      // The stored endpoint may be 10–15 m accurate; final arrival still
      // requires canConfirmEnd. Never reuse boundary fixes to confirm the next
      // independently recorded piece; its start and direction are verified anew.
      suspend(OutdoorReplayState.gap);
      _index++;
      revokeCoveredExit();
      _engine = _makeSegment(_indices[_index]);
      _inGap = true;
    }
  }

  bool get canConfirmEnd =>
      !_inGap && _index == _indices.length - 1 && _engine.canConfirmEnd;
  bool confirmEnd(Duration now) => canConfirmEnd && _engine.confirmEnd(now);
}

class _OutdoorSegmentReplay {
  _OutdoorSegmentReplay(
    OutdoorTrack track,
    this.segmentIndex, {
    required bool reverse,
  }) : _points = reverse
           ? track.segments[segmentIndex].reversed.toList(growable: false)
           : track.segments[segmentIndex],
       geometry = RouteGeometry(
         (reverse
                 ? track.segments[segmentIndex].reversed
                 : track.segments[segmentIndex])
             .map((p) => p.coordinate)
             .toList(),
       ) {
    // Recorded labels, text and audio may encode forward-only directions.
    // Reverse turns are re-derived from geometry, not transformed recordings.
    for (final mark
        in reverse
            ? const <OutdoorMark>[]
            : track.marks.where((m) => m.segment == segmentIndex)) {
      final anchor = geometry.cumulative[mark.pointIndex];
      final match = geometry
          .projections(mark.point.coordinate)
          .where((p) => (p.along - anchor).abs() <= outdoorAccuracy)
          .firstOrNull;
      _marks.add((mark: mark, along: match?.along ?? anchor));
    }
    for (var i = 1; i < geometry.points.length - 1; i++) {
      final along = geometry.cumulative[i];
      if (_turns.isNotEmpty && along - _turns.last.along < 15) continue;
      var before = i - 1, after = i + 1;
      while (before > 0 && along - geometry.cumulative[before] < 8) {
        before--;
      }
      while (after + 1 < geometry.points.length &&
          geometry.cumulative[after] - along < 8) {
        after++;
      }
      final a = geometry.points[before],
          b = geometry.points[i],
          c = geometry.points[after];
      if (a.distanceTo(b) < 4 || b.distanceTo(c) < 4) continue;
      final angle = outdoorTurn(outdoorBearing(a, b), outdoorBearing(b, c));
      if (angle.abs() >= 45 && angle.abs() <= 140) {
        _turns.add((along: along, left: angle < 0));
      }
    }
  }

  final RouteGeometry geometry;
  final List<OutdoorPoint> _points;
  final int segmentIndex;
  final _turns = <({double along, bool left})>[];
  final _marks = <({double along, OutdoorMark mark})>[];
  final _spokenTurns = <int>{};
  final _spokenMarks = <OutdoorMark>{};
  OutdoorReplayState state = OutdoorReplayState.waiting;
  bool _started = false;
  LocationFix? _startObservation;
  LocationFix? _startPositionCandidate;
  Duration? _startPositionUntil;

  bool hasRouteMatchAt(Duration now) =>
      (positionMatched &&
          _lastFixAt != null &&
          now >= _lastFixAt! &&
          now - _lastFixAt! < outdoorReplayLoss) ||
      (state == OutdoorReplayState.checkingDirection &&
          _startPositionUntil != null &&
          now <= _startPositionUntil!);
  double along = 0;
  DateTime? _lastSample, _lastProgress;
  Duration? _lastFixAt;
  LocationFix? _motionAnchor;
  ({LocationFix fix, int run})? _courseCandidate;
  WalkingCourseEvidence? _courseEvidence;
  Duration? _courseUntil;

  bool get hasDirection =>
      state == OutdoorReplayState.following && _courseEvidence != null;
  bool hasDirectionAt(Duration now) =>
      hasDirection &&
      _courseUntil != null &&
      now <= _courseUntil! &&
      now >= _courseEvidence!.latest.receivedAt;

  // A geometric run is a contiguous piece of nearly the same directed axis,
  // not the provider's wording or the phone heading. Never reuse a course
  // candidate across a bend/reversal or a new replay section.
  late final _runs = _routeRuns();
  List<int> _routeRuns() {
    final ids = <int>[];
    int run = 0;
    double? first;
    for (var i = 1; i < geometry.points.length; i++) {
      final a = geometry.points[i - 1], b = geometry.points[i];
      if (a.distanceTo(b) < .01) {
        ids.add(run);
        continue;
      }
      final angle = outdoorBearing(a, b);
      if (first != null && bearingDifference(first, angle) > 8) {
        run++;
        first = angle;
      } else {
        first ??= angle;
      }
      ids.add(run);
    }
    return ids;
  }

  void _forgetCourse() {
    _courseCandidate = null;
    _courseEvidence = null;
    _courseUntil = null;
  }

  void revokeDirection() {
    final active =
        hasDirection || _currentTurn != null || nearbyMarks.isNotEmpty;
    _forgetCourse();
    _startPositionCandidate = null;
    _startPositionUntil = null;
    _clearCues();
    if (active) cue++;
  }

  void _observeStartPosition(
    LocationFix fix,
    double startDistance,
    double radius,
    Duration now,
    DateTime wallTime,
  ) {
    final prior = _startPositionCandidate;
    _startPositionUntil = null;
    if (startDistance > radius) {
      _startPositionCandidate = null;
      return;
    }
    _startPositionCandidate = fix;
    if (prior == null || !usableOutdoorFix(prior, now, wallTime)) return;
    final elapsed = fix.sampledAt!.difference(prior.sampledAt!);
    if (elapsed <= Duration.zero ||
        elapsed > outdoorFixAge ||
        prior.coordinate.distanceTo(fix.coordinate) >
            prior.accuracy +
                fix.accuracy +
                3 * elapsed.inMicroseconds / 1000000) {
      return;
    }
    final left = _pairTimeLeft(prior, fix, now, wallTime);
    if (!left.isNegative) _startPositionUntil = now + left;
  }

  Duration _pairTimeLeft(
    LocationFix first,
    LocationFix latest,
    Duration now,
    DateTime wallTime,
  ) {
    Duration remaining(LocationFix f) {
      final raw = wallTime.difference(f.sampledAt!);
      final receipt = now - f.receivedAt;
      final reported =
          Duration(microseconds: (f.ageSeconds * 1000000).round()) + receipt;
      final age = raw > reported ? raw : reported;
      return outdoorFixAge - age;
    }

    final a = remaining(first), b = remaining(latest);
    return a < b ? a : b;
  }

  // Scope this pair only AFTER the original current-segment GPS projection
  // passed every existing start, corridor, gap, accuracy and ambiguity gate.
  void _observeCourse(
    LocationFix fix,
    RouteProjection projection,
    double legBearing,
    Duration now,
    DateTime wallTime,
  ) {
    final previous = _courseCandidate;
    final run = _runs[projection.segment];
    final course = validatedWalkingCourse(fix);
    _courseEvidence = null;
    _courseUntil = null;
    if (course == null ||
        bearingDifference(course.degrees, legBearing) + course.accuracy > 55) {
      _courseCandidate = null;
      return;
    }
    _courseCandidate = (fix: fix, run: run);
    if (previous == null ||
        previous.run != run ||
        !usableOutdoorFix(previous.fix, now, wallTime)) {
      return;
    }
    final evidence = matchingWalkingCoursePair(
      previous.fix,
      fix,
      legBearing,
      now: now,
      wallNow: wallTime,
    );
    if (evidence == null) return;
    // Existing recorded-route freshness is five seconds, stricter than the
    // shared ordinary GPS ten-second maximum. Neither sample renews the other.
    final left = _pairTimeLeft(previous.fix, fix, now, wallTime);
    if (left.isNegative) return;
    _courseUntil = now + left;
    _courseEvidence = evidence;
  }

  int _nearEndFixes = 0;

  bool get positionMatched =>
      state == OutdoorReplayState.following ||
      state == OutdoorReplayState.nearEnd;

  int? get matchedSegment {
    if (!positionMatched) return null;
    final next = geometry.cumulative.indexWhere((metres) => metres > along);
    return next < 1 ? geometry.cumulative.length - 2 : next - 1;
  }

  OutdoorMark? get nextLandmark {
    if (!hasDirection) return null;
    ({double along, OutdoorMark mark})? next;
    for (final mark in _marks) {
      if (mark.along >= along && (next == null || mark.along < next.along)) {
        next = mark;
      }
    }
    return next?.mark;
  }

  double get remaining => math.max(0, geometry.length - along);
  OutdoorPoint get _start => _points.first;
  OutdoorPoint get _end => _points.last;

  // Direction of the recorded departure, independent of the phone's facing.
  late final double? _departure = _departureBearing();
  bool _stationaryAtStart = false;
  bool get hasDepartureBearing => _departure != null;

  double? _departureBearing() {
    final points = _points;
    if (_start.accuracy > 8) return null;
    double? first;
    for (var i = 1; i < points.length && geometry.cumulative[i] <= 30; i++) {
      final from = points[i - 1], to = points[i];
      if (to.accuracy > 8 || from.coordinate.distanceTo(to.coordinate) < 3) {
        return null;
      }
      final leg = outdoorBearing(from.coordinate, to.coordinate);
      first ??= leg;
      if (outdoorTurn(first, leg).abs() > 25) return null;
      final span = _start.coordinate.distanceTo(to.coordinate);
      if (i >= 2 &&
          span >= math.max(12, 1.5 * (_start.accuracy + to.accuracy))) {
        return outdoorBearing(_start.coordinate, to.coordinate);
      }
    }
    return null;
  }

  bool canCheckFacing(Duration now) =>
      state == OutdoorReplayState.checkingDirection &&
      _stationaryAtStart &&
      _departure != null &&
      _lastFixAt != null &&
      now - _lastFixAt! <= outdoorFixAge;

  OutdoorFacing? startFacing(double heading, Duration now) {
    if (!canCheckFacing(now) ||
        !heading.isFinite ||
        heading < 0 ||
        heading >= 360) {
      return null;
    }
    final delta = outdoorTurn(heading, _departure!);
    if (delta.abs() <= 20) return OutdoorFacing.aligned;
    if (delta.abs() >= 160) return OutdoorFacing.opposite;
    if (delta.abs() < 35 || delta.abs() > 145) return null;
    return delta > 0 ? OutdoorFacing.right : OutdoorFacing.left;
  }

  ({int metres, bool left})? nextTurn;
  int? _currentTurn;
  List<OutdoorMark> nearbyMarks = const [];
  int cue = 0;

  void suspend(OutdoorReplayState reason) {
    if (state == OutdoorReplayState.arrived) return;
    state = reason;
    _stationaryAtStart = false;
    _startObservation = null;
    _startPositionCandidate = null;
    _startPositionUntil = null;
    _motionAnchor = null;
    _lastFixAt = null;
    _nearEndFixes = 0;
    _forgetCourse();
    _clearCues();
  }

  void _clearCues() {
    nextTurn = null;
    if (_currentTurn case final turn?) _spokenTurns.remove(turn);
    _currentTurn = null;
    nearbyMarks = const [];
  }

  void tick(Duration now) {
    final last = _lastFixAt;
    if (last != null && now - last >= outdoorReplayLoss) {
      suspend(OutdoorReplayState.weak);
    } else if (_courseUntil != null && now > _courseUntil!) {
      // The oldest member expired, not necessarily the latest measured
      // sample. Retain that independent candidate for a NEW pair, checking
      // its original acquisition age against the next observation.
      _courseEvidence = null;
      _courseUntil = null;
      _clearCues();
      cue++;
    }
  }

  void fix(LocationFix fix, Duration now, DateTime wallTime) {
    if (state == OutdoorReplayState.arrived ||
        state == OutdoorReplayState.paused) {
      return;
    }
    tick(now);
    final sample = fix.sampledAt;
    if (sample == null ||
        (_lastSample != null && !sample.isAfter(_lastSample!))) {
      return;
    }
    _lastSample = sample;
    if (!usableOutdoorFix(fix, now, wallTime)) {
      suspend(OutdoorReplayState.weak);
      return;
    }
    final wasGuiding = hasDirection;
    _lastFixAt =
        now -
        Duration(
          milliseconds: math.max(0, wallTime.difference(sample).inMilliseconds),
        );
    final candidates = geometry.projections(fix.coordinate);
    final best = candidates.first;
    final uncertainty =
        fix.accuracy + math.max(_start.accuracy, _end.accuracy) * 0.4;
    // High uncertainty must not widen the usable corridor indefinitely.
    final nearTrack = uncertainty.clamp(5.0, 8.0);
    if (_started && fix.accuracy > 10) {
      suspend(OutdoorReplayState.weak);
      return;
    }
    if (!_started) {
      final startDistance = fix.coordinate.distanceTo(_start.coordinate);
      if (_startObservation == null && startDistance > nearTrack) {
        suspend(OutdoorReplayState.wrongStart);
        return;
      }
      if (fix.accuracy > 10) {
        suspend(OutdoorReplayState.weak);
        return;
      }
      if (_ambiguous(candidates, best, uncertainty)) {
        suspend(OutdoorReplayState.ambiguous);
        return;
      }
      final origin = _startObservation ??= fix;
      state = OutdoorReplayState.checkingDirection;
      _stationaryAtStart =
          fix.accuracy <= 8 &&
          startDistance <= 6 &&
          (fix.speed != null &&
              validOutdoorSpeed(fix.speed!) &&
              fix.speed! <= 0.3 &&
              fix.speedAccuracy != null &&
              fix.speedAccuracy!.isFinite &&
              fix.speedAccuracy! >= 0 &&
              fix.speedAccuracy! <= .5);
      final movement = origin.coordinate.distanceTo(fix.coordinate);
      // The old coordinate-derived direction is a veto only. It may warn
      // about reverse motion, but never authorize a departure.
      final measured = validatedWalkingCourse(fix);
      final reverseVeto =
          measured?.degrees ??
          (movement >= math.max(5, (origin.accuracy + fix.accuracy) * 0.75)
              ? outdoorBearing(origin.coordinate, fix.coordinate)
              : null);
      final firstLeg = geometry.cumulative.indexWhere((value) => value >= 8);
      final startBearing = outdoorBearing(
        _start.coordinate,
        geometry.points[firstLeg == -1 ? 1 : firstLeg],
      );
      final deviation = reverseVeto == null
          ? null
          : outdoorTurn(startBearing, reverseVeto).abs();
      if (deviation != null && deviation > 105) {
        suspend(OutdoorReplayState.reverse);
        return;
      }
      if (best.distance > nearTrack || best.along > 26) {
        suspend(OutdoorReplayState.wrongStart);
        return;
      }
      _observeStartPosition(fix, startDistance, nearTrack, now, wallTime);
      _observeCourse(fix, best, startBearing, now, wallTime);
      if (_courseEvidence == null ||
          movement < math.max(4, fix.accuracy * 0.7) ||
          best.along < 5) {
        return;
      }
      _started = true;
    } else {
      if (best.distance > nearTrack) {
        suspend(OutdoorReplayState.offRoute);
        return;
      }
      if (_ambiguous(candidates, best, uncertainty)) {
        suspend(OutdoorReplayState.ambiguous);
        return;
      }
      final elapsed = sample.difference(_lastProgress!).inMilliseconds / 1000;
      // Reacquisition remains local to the last confirmed progress.
      final allowedAhead = (elapsed * 3 + fix.accuracy).clamp(10.0, 26.0);
      if (best.along > along + allowedAhead) {
        suspend(OutdoorReplayState.ambiguous);
        return;
      }
      final leg = geometry.cumulative.indexWhere((value) => value > best.along);
      final ahead = leg < 1 ? geometry.points.length - 1 : leg;
      final heading = outdoorBearing(
        geometry.points[ahead - 1],
        geometry.points[ahead],
      );
      final motion = _motionAnchor;
      final distance = motion?.coordinate.distanceTo(fix.coordinate) ?? 0;
      final displaced =
          motion != null &&
          distance >= math.max(5, fix.accuracy + motion.accuracy);
      final course =
          validatedWalkingCourse(fix)?.degrees ??
          (displaced
              ? outdoorBearing(motion.coordinate, fix.coordinate)
              : null);
      // A single course reading at a corner can describe the adjoining leg.
      final nearCorner =
          geometry.cumulative[ahead] - best.along < 5 ||
          best.along - geometry.cumulative[ahead - 1] < 5;
      if (best.along < along - math.max(8, fix.accuracy * 1.5) ||
          (!nearCorner &&
              course != null &&
              outdoorTurn(heading, course).abs() > 115)) {
        suspend(OutdoorReplayState.reverse);
        return;
      }
      if (motion == null || displaced) _motionAnchor = fix;
      _observeCourse(fix, best, heading, now, wallTime);
    }

    final regained = !positionMatched;
    _motionAnchor ??= fix;
    _lastProgress = sample;
    along = math.max(along, best.along);
    if (geometry.length - best.along <= 12 &&
        fix.coordinate.distanceTo(_end.coordinate) <= 10) {
      if (fix.accuracy <= 8 && _end.accuracy <= 10) {
        _nearEndFixes++;
      } else {
        _nearEndFixes = 0;
      }
      state = OutdoorReplayState.nearEnd;
    } else {
      _nearEndFixes = 0;
      state = OutdoorReplayState.following;
    }
    final previousTurn = _currentTurn;
    final previousMarks = nearbyMarks;
    _updateCues(best.along, fix);
    if (regained ||
        wasGuiding != hasDirection ||
        _currentTurn != previousTurn ||
        !_sameMarks(previousMarks)) {
      cue++;
    }
  }

  bool _sameMarks(List<OutdoorMark> previous) =>
      previous.length == nearbyMarks.length &&
      previous.every(nearbyMarks.contains);

  void _updateCues(double matched, LocationFix fix) {
    final active = _currentTurn;
    _currentTurn = null;
    nextTurn = null;
    if (hasDirection) {
      for (var i = 0; i < _turns.length; i++) {
        final turn = _turns[i];
        final distance = turn.along - along;
        if (distance >= 0 &&
            distance <= 18 &&
            (active == i || !_spokenTurns.contains(i))) {
          _currentTurn = i;
          nextTurn = (metres: math.max(0, distance.round()), left: turn.left);
          _spokenTurns.add(i);
          break;
        }
        if (distance > 18) break;
      }
    }
    if (!hasDirection) {
      if (active != null) _spokenTurns.remove(active);
      nearbyMarks = const [];
      return;
    }
    nearbyMarks = [
      for (final mark in _marks)
        if ((mark.along - matched).abs() <= 12 &&
            mark.mark.point.coordinate.distanceTo(fix.coordinate) <=
                math.max(12, fix.accuracy))
          mark.mark,
    ];
  }

  List<OutdoorMark> takeNewMarks() =>
      nearbyMarks.where(_spokenMarks.add).toList();

  bool _ambiguous(
    List<RouteProjection> candidates,
    RouteProjection best,
    double uncertainty,
  ) => candidates.any(
    (candidate) =>
        (candidate.along - best.along).abs() >= 22 &&
        candidate.distance <= uncertainty &&
        candidate.distance <= best.distance + uncertainty * 0.75,
  );

  bool get canConfirmEnd =>
      state == OutdoorReplayState.nearEnd && _nearEndFixes >= 2;

  bool confirmEnd(Duration now) {
    tick(now);
    if (!canConfirmEnd) return false;
    state = OutdoorReplayState.arrived;
    _clearCues();
    return true;
  }
}
