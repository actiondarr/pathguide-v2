import 'dart:math' as math;

import '../navigation/navigation_models.dart';
import '../navigation/route_progress.dart';
import 'outdoor_track.dart';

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
  OutdoorReplay(this._track) {
    if (!_track.replayable) {
      throw ArgumentError('Outdoor route has no usable recorded segment');
    }
    _indices = _track.draftReason == null
        ? [0]
        : _track.replayableSegmentIndices;
    _engine = _OutdoorSegmentReplay(_track, _indices.first);
    _inGap = _indices.first != 0;
  }

  final OutdoorTrack _track;
  late final List<int> _indices;
  late _OutdoorSegmentReplay _engine;
  int _index = 0;
  int _boundaryFixes = 0;
  bool _inGap = false;
  DateTime? _lastSample;
  int get currentRecordedSegment => _indices[_index];
  bool get inGap => _inGap;
  bool get partial => _track.partiallyReplayable;
  bool get lastRecordedSection => _index == _indices.length - 1;
  bool get atVerifiedRepairJoin =>
      _inGap &&
      _index > 0 &&
      _track.hasVerifiedTraversalJoin(
        _indices[_index - 1],
        currentRecordedSegment,
      );
  bool get nextVerifiedRepairJoin =>
      !lastRecordedSection &&
      _track.hasVerifiedTraversalJoin(
        currentRecordedSegment,
        _indices[_index + 1],
      );
  Coordinate? get nextRecordedStart {
    final start = _track.segments[currentRecordedSegment].first;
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
  int? get matchedSegment => _inGap ? null : _engine.matchedSegment;
  OutdoorMark? get nextLandmark => _inGap ? null : _engine.nextLandmark;
  bool get hasDepartureBearing => _engine.hasDepartureBearing;
  bool canCheckFacing(Duration now) => _engine.canCheckFacing(now);
  OutdoorFacing? startFacing(double heading, Duration now) =>
      _engine.startFacing(heading, now);
  ({int metres, bool left})? get nextTurn => _inGap ? null : _engine.nextTurn;
  List<OutdoorMark> get nearbyMarks => _inGap ? const [] : _engine.nearbyMarks;
  List<OutdoorMark> takeNewMarks() =>
      _inGap ? const [] : _engine.takeNewMarks();
  int get cue => _index * 1000000 + _engine.cue;
  void tick(Duration now) {
    _engine.tick(now);
    if (!_engine.positionMatched) _boundaryFixes = 0;
  }

  void suspend(OutdoorReplayState reason) {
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
      return;
    }
    _lastSample = sample;
    // During a gap, reject an ambiguous match to other recorded pieces.
    // Repeated/crossing corridors cannot jump the replay to a later segment.
    if (_inGap && usableOutdoorFix(fix, now, wallTime)) {
      final candidate = _engine.geometry
          .projections(fix.coordinate)
          .firstOrNull;
      if (candidate != null &&
          candidate.distance <= 8 &&
          _indices
              .where(
                (i) =>
                    i != currentRecordedSegment &&
                    !(_index > 0 &&
                        i == _indices[_index - 1] &&
                        _track.hasVerifiedTraversalJoin(
                          i,
                          currentRecordedSegment,
                        )) &&
                    !(_index + 1 < _indices.length &&
                        i == _indices[_index + 1] &&
                        _track.hasVerifiedTraversalJoin(
                          currentRecordedSegment,
                          i,
                        )),
              )
              .any((i) {
                final other = RouteGeometry(
                  _track.segments[i].map((p) => p.coordinate).toList(),
                ).projections(fix.coordinate).firstOrNull;
                return other != null &&
                    other.distance <= 8 &&
                    other.distance <= candidate.distance + 3;
              })) {
        suspend(OutdoorReplayState.ambiguous);
        return;
      }
    }
    _engine.fix(fix, now, wallTime);
    if (_engine.positionMatched) _inGap = false;
    final endpoint = _track.segments[currentRecordedSegment].last.coordinate;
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
      _engine = _OutdoorSegmentReplay(_track, _indices[_index]);
      _inGap = true;
    }
  }

  bool get canConfirmEnd =>
      !_inGap && _index == _indices.length - 1 && _engine.canConfirmEnd;
  bool confirmEnd(Duration now) => canConfirmEnd && _engine.confirmEnd(now);
}

class _OutdoorSegmentReplay {
  _OutdoorSegmentReplay(OutdoorTrack track, this.segmentIndex)
    : geometry = RouteGeometry(
        track.segments[segmentIndex].map((p) => p.coordinate).toList(),
      ),
      _track = track {
    for (final mark in track.marks.where((m) => m.segment == segmentIndex)) {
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
  final OutdoorTrack _track;
  final int segmentIndex;
  final _turns = <({double along, bool left})>[];
  final _marks = <({double along, OutdoorMark mark})>[];
  final _spokenTurns = <int>{};
  final _spokenMarks = <OutdoorMark>{};
  OutdoorReplayState state = OutdoorReplayState.waiting;
  bool _started = false;
  LocationFix? _startObservation;
  double along = 0;
  DateTime? _lastSample, _lastProgress;
  Duration? _lastFixAt;
  LocationFix? _motionAnchor;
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
    if (!positionMatched) return null;
    ({double along, OutdoorMark mark})? next;
    for (final mark in _marks) {
      if (mark.along >= along && (next == null || mark.along < next.along)) {
        next = mark;
      }
    }
    return next?.mark;
  }

  double get remaining => math.max(0, geometry.length - along);
  OutdoorPoint get _start => _track.segments[segmentIndex].first;
  OutdoorPoint get _end => _track.segments[segmentIndex].last;

  // Direction of the recorded departure, independent of the phone's facing.
  late final double? _departure = _departureBearing();
  bool _stationaryAtStart = false;
  bool get hasDepartureBearing => _departure != null;

  double? _departureBearing() {
    final points = _track.segments[segmentIndex];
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
    _motionAnchor = null;
    _lastFixAt = null;
    _nearEndFixes = 0;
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
          (fix.speed == null ||
              (validOutdoorSpeed(fix.speed!) && fix.speed! <= 0.3));
      final movement = origin.coordinate.distanceTo(fix.coordinate);
      final course =
          _walkingCourse(fix) ??
          (movement >= math.max(5, (origin.accuracy + fix.accuracy) * 0.75)
              ? outdoorBearing(origin.coordinate, fix.coordinate)
              : null);
      final firstLeg = geometry.cumulative.indexWhere((value) => value >= 8);
      final startBearing = outdoorBearing(
        _start.coordinate,
        geometry.points[firstLeg == -1 ? 1 : firstLeg],
      );
      final deviation = course == null
          ? null
          : outdoorTurn(startBearing, course).abs();
      if (deviation != null && deviation > 105) {
        suspend(OutdoorReplayState.reverse);
        return;
      }
      if (best.distance > nearTrack || best.along > 26) {
        suspend(OutdoorReplayState.wrongStart);
        return;
      }
      if (deviation == null ||
          deviation > 55 ||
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
          _walkingCourse(fix) ??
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
    if (state == OutdoorReplayState.following) {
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

  double? _walkingCourse(LocationFix fix) {
    final speed = fix.speed, accuracy = fix.speedAccuracy, course = fix.course;
    return speed != null &&
            validOutdoorSpeed(speed) &&
            accuracy != null &&
            accuracy >= 0 &&
            speed >= 0.8 &&
            speed - accuracy >= 0.35 &&
            course != null &&
            course.isFinite &&
            course >= 0 &&
            course < 360
        ? course
        : null;
  }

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
