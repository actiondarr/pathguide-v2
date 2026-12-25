import 'dart:math' as math;

import '../navigation/navigation_models.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_package.dart' show RoutePoint;
import 'outdoor_track.dart';
import 'outdoor_covered_passage.dart';
import 'outdoor_gap_repair.dart';

enum OutdoorRecordingState {
  waiting,
  recording,
  weak,
  permission,
  paused,
  checkingResume,
  awayFromPause,
  resumeFailed,
  background,
  capacity,
}

enum OutdoorMarkResult { added, noPosition, capacity, invalid }

class OutdoorRecorder {
  OutdoorRecorder();

  /// Recover only from the saved final vertex. Two fresh, stationary fixes
  /// must still confirm it. Nothing fills a historical gap.
  factory OutdoorRecorder.fromDraft(OutdoorTrack track) {
    if (!canResumeDraft(track)) {
      throw ArgumentError('Outdoor draft cannot be resumed safely');
    }
    final last = track.segments.last.last;
    return OutdoorRecorder()
      .._segments.addAll(track.segments.map((segment) => segment.toList()))
      .._marks.addAll(track.marks)
      .._speeds.addAll(track.speeds)
      .._manualGapConnections.addAll(track.manualGapConnections)
      .._coveredPassages.addAll(track.coveredPassages)
      .._points = track.pointCount
      .._audioBytes = track.audioBytes
      .._distance = track.distance
      .._elapsed = track.elapsed
      .._hasGap = track.hasGap
      .._lastSample = last.time
      .._state = OutdoorRecordingState.paused
      .._pauseAnchor = last;
  }

  static bool canResumeDraft(OutdoorTrack track) =>
      track.draftReason != null &&
      track.gapRepairs.isEmpty &&
      !track.atCapacity &&
      track.segments.isNotEmpty &&
      track.segments.last.isNotEmpty &&
      track.segments.last.last.accuracy <= _resumeAccuracy;

  static const _movementCandidateAge = Duration(seconds: 8);
  static const _resumeAccuracy = 8.0;
  static const _resumeRadius = 5.0;
  static const _resumeTimeout = Duration(seconds: 15);

  final _segments = <List<OutdoorPoint>>[];
  final _marks = <OutdoorMark>[];
  final _speeds = <OutdoorSpeed>[];
  final _manualGapConnections = <int, DateTime>{};
  final _coveredPassages = <OutdoorCoveredPassage>[];
  final _stationaryWitnesses = <OutdoorPoint>[];
  final _exitCandidates = <OutdoorPoint>[];
  bool _covered = false, _coveredInterrupted = false;
  int? _pendingCoveredExit;
  bool get coveredActive => _covered;
  bool get awaitingCoveredExit => _pendingCoveredExit != null;
  bool get coveredInterrupted => _coveredInterrupted;
  int get coveredLeftSegment => _segments.length - 1;
  int get coveredCount => _coveredPassages.length;

  // While the companion is explicitly recording visual anchors, GPS is
  // witness-only. Even a strong fix never inserts a point inside the passage.
  void beginCovered(Duration now) {
    if (_covered ||
        atCapacity ||
        manuallyPaused ||
        checkingResume ||
        coveredCount >= OutdoorCoveredPassage.maxPassages) {
      throw StateError('Cannot start covered capture');
    }
    _covered = true;
    _coveredInterrupted = false;
    _pendingCoveredExit = null;
    _exitCandidates.clear();
    _stopClock(now);
    _interrupt(OutdoorRecordingState.weak);
    _split = true;
  }

  List<OutdoorPoint> entryWitnesses(DateTime capturedAt) {
    if (!_covered ||
        _coveredInterrupted ||
        _segments.isEmpty ||
        _stationaryWitnesses.length != 2 ||
        _stationaryWitnesses.last.time.isAfter(capturedAt) ||
        capturedAt.difference(_stationaryWitnesses.last.time) >
            const Duration(seconds: 12) ||
        !OutdoorGapJoin.validWitnessPair(
          _stationaryWitnesses,
          _segments.last.last.coordinate,
        )) {
      return const [];
    }
    return List.unmodifiable(_stationaryWitnesses);
  }

  void endCovered(OutdoorCoveredPassage? passage) {
    if (!_covered) throw StateError('Covered recording is not active');
    _covered = false;
    _stationaryWitnesses.clear();
    if (passage != null) {
      if (_coveredInterrupted && !passage.interrupted) {
        passage = OutdoorCoveredPassage(
          id: passage.id,
          leftSegment: passage.leftSegment,
          anchors: passage.anchors,
          entryWitnesses: passage.entryWitnesses,
          exitWitnesses: const [],
          reverse: passage.reverse,
          interrupted: true,
        );
      }
      _coveredPassages.add(passage);
      _hasGap = true;
      if (passage.anchors.last.action == OutdoorCoveredAction.exit &&
          !passage.interrupted) {
        _pendingCoveredExit = _coveredPassages.length - 1;
      }
    }
    _split = true;
    _lastFix = _candidate = null;
    _lastFixAt = null;
    _state = OutdoorRecordingState.weak;
  }

  void _witness(LocationFix fix) {
    if (fix.sampledAt == null ||
        fix.accuracy > OutdoorGapJoin.maxAccuracy ||
        fix.speed == null ||
        fix.speed! < 0 ||
        fix.speed! > OutdoorGapJoin.maxStationarySpeed ||
        fix.speedAccuracy == null ||
        !fix.speedAccuracy!.isFinite ||
        fix.speedAccuracy! < 0 ||
        fix.speedAccuracy! > 0.6) {
      _stationaryWitnesses.clear();
      return;
    }
    final point = OutdoorPoint.fromFix(fix, fix.speed);
    final pair = [
      if (_stationaryWitnesses.isNotEmpty) _stationaryWitnesses.last,
      point,
    ];
    if (pair.length == 2 &&
        OutdoorGapJoin.validWitnessPair(pair, pair.first.coordinate)) {
      _stationaryWitnesses
        ..clear()
        ..addAll(pair);
    } else {
      _stationaryWitnesses
        ..clear()
        ..add(point);
    }
  }

  bool _coverExitFix(LocationFix fix, Duration now) {
    final pending = _pendingCoveredExit;
    if (pending == null) return false;
    final passage = _coveredPassages[pending];
    final captured = passage.anchors.last.capturedAt;
    final time = fix.sampledAt!;
    if (!time.isAfter(captured)) return true;
    if (time.difference(captured) > const Duration(seconds: 12) ||
        passage.leftSegment < 0 ||
        passage.leftSegment != _segments.length - 1 ||
        _points >= OutdoorTrack.maxPoints - 1) {
      _pendingCoveredExit = null;
      _exitCandidates.clear();
      return false;
    }
    if (fix.accuracy > OutdoorGapJoin.maxAccuracy ||
        fix.speed == null ||
        fix.speed! < 0 ||
        fix.speed! > OutdoorGapJoin.maxStationarySpeed ||
        fix.speedAccuracy == null ||
        !fix.speedAccuracy!.isFinite ||
        fix.speedAccuracy! < 0 ||
        fix.speedAccuracy! > 0.6) {
      _exitCandidates.clear();
      return true;
    }
    final point = OutdoorPoint.fromFix(fix, fix.speed);
    final pair = [if (_exitCandidates.isNotEmpty) _exitCandidates.last, point];
    if (pair.length < 2 ||
        !OutdoorGapJoin.validWitnessPair(pair, pair.first.coordinate)) {
      _exitCandidates
        ..clear()
        ..add(point);
      return true;
    }
    // This is an independently measured pair outside the covered passage.
    // The actual first observation becomes the new GPS section's first point.
    _coveredPassages[pending] = passage.withExitWitnesses(pair);
    _pendingCoveredExit = null;
    _exitCandidates.clear();
    _segments.add([pair.first]);
    _points++;
    _split = false;
    _activeSince ??= now;
    _lastFix = point;
    _lastFixAt = now;
    _state = OutdoorRecordingState.recording;
    _speed = point.speed;
    return true;
  }

  int _points = 0, _audioBytes = 0;
  double _distance = 0;
  bool _split = true, _hasGap = false;
  // Weak data is not yet a gap; keep the last accepted fix until a bounded
  // recovery proves continuity or a real interruption is established.
  bool _recoveringWeak = false;
  OutdoorRecordingState _state = OutdoorRecordingState.waiting;
  OutdoorPoint? _lastFix, _candidate;
  OutdoorPoint? _pauseAnchor, _resumeCandidate;
  late Duration _checkingSince;
  DateTime? _lastSample, _markFrom;
  Duration? _lastFixAt, _activeSince;
  Duration _elapsed = Duration.zero;
  double? _speed;
  int _stillFixes = 0;

  OutdoorRecordingState get state => _state;
  double get distance => _distance;
  double? get speed => _speed;
  // A preserved last observation is recovery evidence, not live position.
  OutdoorPoint? get currentPosition =>
      _state == OutdoorRecordingState.recording ? _lastFix : null;
  double? get accuracy => currentPosition?.accuracy;
  Iterable<Iterable<Coordinate>> get recordedSegments =>
      _segments.map((segment) => segment.map((point) => point.coordinate));
  Iterable<OutdoorMark> get marks => _marks;
  int get pointCount => _points;
  bool get atStart =>
      _points == 1 &&
      _lastFix != null &&
      !_hasGap &&
      _lastFix!.coordinate.distanceTo(_segments.first.first.coordinate) <=
          outdoorStartNoteRadius;
  int get markCount => _marks.length;
  bool get hasGap => _hasGap;
  bool get canCheckPause => _pauseAnchor != null;
  bool get resumeAsDraft => manuallyPaused && !canCheckPause && _points > 0;
  bool get checkingResume => _state == OutdoorRecordingState.checkingResume;
  bool get manuallyPaused =>
      _state == OutdoorRecordingState.paused ||
      (_pauseAnchor != null && !checkingResume);
  bool get atCapacity => _state == OutdoorRecordingState.capacity;

  Duration elapsedAt(Duration now) =>
      _elapsed + (_activeSince == null ? Duration.zero : now - _activeSince!);

  void _stopClock(Duration now) {
    _elapsed = elapsedAt(now);
    _activeSince = null;
  }

  void pause(Duration now) {
    _pendingCoveredExit = null;
    _exitCandidates.clear();
    _stationaryWitnesses.clear();
    if (atCapacity || manuallyPaused) return;
    if (!checkingResume) {
      final last = _lastFix;
      _pauseAnchor =
          last != null &&
              last.accuracy <= _resumeAccuracy &&
              now - _lastFixAt! <= outdoorFixAge
          ? last
          : null;
    }
    _stopClock(now);
    _interrupt(OutdoorRecordingState.paused, hasGap: false);
  }

  void resume(Duration now) {
    if (atCapacity) return;
    if (_pauseAnchor != null) {
      _state = OutdoorRecordingState.checkingResume;
      _checkingSince = now;
      _resumeCandidate = null;
      return;
    }
    if (manuallyPaused && _points != 0) {
      _activeSince = now;
      _hasGap = true;
    }
    _state = OutdoorRecordingState.waiting;
  }

  void _checkResume(LocationFix fix, Duration now, Duration age) {
    if (age.isNegative ||
        now - age < _checkingSince ||
        fix.receivedAt < _checkingSince) {
      return;
    }
    final point = OutdoorPoint.fromFix(fix, null);
    if (point.accuracy > _resumeAccuracy) {
      _resumeCandidate = null;
      return;
    }
    if (_pauseAnchor!.coordinate.distanceTo(point.coordinate) > _resumeRadius) {
      _state = OutdoorRecordingState.awayFromPause;
      _resumeCandidate = null;
      return;
    }
    final speed = fix.speed;
    if (speed != null && (!validOutdoorSpeed(speed) || speed > 0.30)) {
      _resumeCandidate = null;
      return;
    }
    final first = _resumeCandidate;
    if (first == null ||
        point.time.difference(first.time) > outdoorFixAge ||
        first.coordinate.distanceTo(point.coordinate) > 3) {
      _resumeCandidate = point;
      return;
    }
    if (point.time.difference(first.time) < const Duration(seconds: 1)) return;

    // Resume at the last recorded vertex. The two checks are observations,
    // not extra track points or movement during the pause.
    _pauseAnchor = _resumeCandidate = null;
    _split = false;
    _lastFix = point;
    _lastFixAt = now - age;
    _markFrom = point.time;
    _activeSince = now;
    _state = OutdoorRecordingState.recording;
  }

  void background() {
    _stationaryWitnesses.clear();
    if (_covered) {
      _coveredInterrupted = true;
      _stationaryWitnesses.clear();
      return;
    }
    _pendingCoveredExit = null;
    _exitCandidates.clear();
    if (checkingResume) {
      _interrupt(OutdoorRecordingState.paused, hasGap: false);
    } else if (!manuallyPaused && !atCapacity) {
      _interrupt(OutdoorRecordingState.background);
    }
  }

  void unavailable({required bool permission}) {
    _stationaryWitnesses.clear();
    if (_covered) {
      if (permission) _coveredInterrupted = true;
      return;
    }
    _exitCandidates.clear();
    if (permission) _pendingCoveredExit = null;
    if (manuallyPaused || atCapacity) return;
    if (!permission && !checkingResume && _lastFix != null) {
      _weakObservation();
      return;
    }
    final failure = checkingResume
        ? OutdoorRecordingState.resumeFailed
        : OutdoorRecordingState.weak;
    _interrupt(
      permission ? OutdoorRecordingState.permission : failure,
      hasGap: !checkingResume,
    );
  }

  void _weakObservation() {
    _recoveringWeak = true;
    _candidate = null;
    _speed = null;
    _stillFixes = 0;
    _state = OutdoorRecordingState.weak;
  }

  void _interrupt(OutdoorRecordingState state, {bool hasGap = true}) {
    _hasGap |= hasGap && _points > 0;
    _recoveringWeak = false;
    _state = state;
    _split = true;
    _lastFix = _candidate = _resumeCandidate = null;
    _lastFixAt = null;
    _speed = null;
    _stillFixes = 0;
  }

  void tick(Duration now) {
    if (_covered) return;
    if (checkingResume && now - _checkingSince >= _resumeTimeout) {
      _interrupt(OutdoorRecordingState.resumeFailed, hasGap: false);
    }
    final last = _lastFixAt;
    // The same continuity limit used when the next sample arrives must be
    // visible during recording, not discovered only when the user finishes.
    if (last != null &&
        ((_points > 1 || _recoveringWeak)
            ? now - last > outdoorRecordingBridgeTime
            : now - last >= outdoorRecordingLoss)) {
      // A single initial vertex may still receive co-located setup notes
      // under the original 20 s timeout; it never forms a replayable route.
      _interrupt(OutdoorRecordingState.weak);
    }
  }

  void fix(LocationFix fix, Duration now, DateTime wallTime) {
    tick(now);
    if (manuallyPaused ||
        atCapacity ||
        _state == OutdoorRecordingState.background) {
      return;
    }
    final sample = fix.sampledAt;
    // A queued or duplicate fix cannot replace the last observation or bridge a gap.
    if (sample == null ||
        (_lastSample != null && !sample.isAfter(_lastSample!))) {
      return;
    }
    final age = wallTime.difference(sample);
    if (age > outdoorFixAge || age < const Duration(seconds: -1)) return;
    _lastSample = sample;
    if (!usableOutdoorFix(fix, now, wallTime)) {
      _stationaryWitnesses.clear();
      _exitCandidates.clear();
      if (_covered || _pendingCoveredExit != null) return;
      if (checkingResume) {
        _resumeCandidate = null;
        return;
      }
      if (_lastFix != null) {
        _weakObservation();
      } else {
        _interrupt(OutdoorRecordingState.weak);
      }
      return;
    }

    _witness(fix);
    if (_covered) return;
    if (_coverExitFix(fix, now)) return;
    if (checkingResume) {
      _checkResume(fix, now, age);
      return;
    }

    if (_lastFix case final prior?) {
      final elapsed = sample.difference(prior.time);
      final moved = prior.coordinate.distanceTo(fix.coordinate);
      // A short, bounded interruption may be treated like ordinary GPS
      // sampling, not filled with artificial points. A larger unknown span
      // is kept separate, even when the next fix is accurate.
      final anchor = _segments.last.last;
      final before = anchor.coordinate.distanceTo(prior.coordinate);
      final uncertainTurn =
          _recoveringWeak &&
          before >= 4 &&
          moved >= 4 &&
          outdoorTurn(
                outdoorBearing(anchor.coordinate, prior.coordinate),
                outdoorBearing(prior.coordinate, fix.coordinate),
              ).abs() >
              60;
      if (elapsed > outdoorRecordingBridgeTime ||
          (_recoveringWeak && moved > outdoorRecordingBridgeDistance) ||
          uncertainTurn) {
        _interrupt(OutdoorRecordingState.weak);
      }
    }
    final previous = _lastFix;
    final displacement = previous?.coordinate.distanceTo(fix.coordinate) ?? 0;
    if (previous != null) {
      final seconds = sample.difference(previous.time).inMilliseconds / 1000;
      // Reject a jump until another credible observation or the loss timeout.
      if (displacement > seconds * 4 + fix.accuracy + previous.accuracy) return;
    }

    final speed = fix.speed, error = fix.speedAccuracy;
    final validSpeed =
        speed != null &&
        validOutdoorSpeed(speed) &&
        error != null &&
        error.isFinite &&
        error >= 0 &&
        error <= 1.2;
    final stationary =
        validSpeed &&
        speed <= 0.30 &&
        error <= 0.6 &&
        (previous == null ||
            displacement <= math.max(3, fix.accuracy + previous.accuracy));
    _stillFixes = stationary ? _stillFixes + 1 : 0;
    _speed = _stillFixes >= 2
        ? 0
        : validSpeed && speed - error >= 0.35
        ? speed
        : null;
    final point = OutdoorPoint.fromFix(fix, _speed);
    _recoveringWeak = false;
    _lastFix = point;
    _lastFixAt = now - Duration(milliseconds: math.max(0, age.inMilliseconds));
    _state = OutdoorRecordingState.recording;
    if (_speed != null &&
        (_speeds.isEmpty ||
            sample.difference(_speeds.last.time) >=
                const Duration(seconds: 5))) {
      if (_speeds.length < OutdoorTrack.maxSpeeds) {
        _speeds.add((time: sample, metresPerSecond: _speed!));
      } else {
        _limit(now);
        return;
      }
    }
    if (_split) {
      _split = false;
      _activeSince ??= now;
      _segments.add([]);
      _append(point, now);
      return;
    }

    final pending = _candidate;
    if (pending != null &&
        sample.difference(pending.time) > _movementCandidateAge) {
      _candidate = null;
    }
    if (stationary) {
      final candidate = _candidate;
      if (candidate != null &&
          candidate.speed != null &&
          candidate.speed! > 0 &&
          point.coordinate.distanceTo(candidate.coordinate) <=
              math.max(2, math.min(candidate.accuracy, point.accuracy))) {
        if (_stillFixes >= 2) {
          _append(candidate, now);
          _candidate = null;
        }
      } else {
        _candidate = null;
      }
      return;
    }
    final anchor = _segments.last.last;
    final moved = anchor.coordinate.distanceTo(point.coordinate);
    double thresholdFrom(OutdoorPoint from) =>
        math.max(4.0, 0.65 * (point.accuracy + from.accuracy));
    if (moved < thresholdFrom(anchor)) {
      _candidate = null;
      return;
    }
    final candidate = _candidate;
    if (candidate != null) {
      final candidateDistance = anchor.coordinate.distanceTo(
        candidate.coordinate,
      );
      final fromCandidate = candidate.coordinate.distanceTo(point.coordinate);
      final minimumProgress = math.max(1.5, point.accuracy * 0.25);
      final candidateBearing = outdoorBearing(
        anchor.coordinate,
        candidate.coordinate,
      );
      final sameDirection =
          outdoorTurn(
            candidateBearing,
            outdoorBearing(anchor.coordinate, point.coordinate),
          ).abs() <=
          60;
      if (sameDirection && moved >= candidateDistance + minimumProgress) {
        _append(candidate, now);
        _candidate = !atCapacity && fromCandidate >= thresholdFrom(candidate)
            ? point
            : null;
        return;
      }
      // Consecutive moving fixes approaching and leaving a bend can
      // corroborate a vertex even when the total displacement barely changes.
      final bend = outdoorTurn(
        candidateBearing,
        outdoorBearing(candidate.coordinate, point.coordinate),
      ).abs();
      if ((candidate.speed ?? 0) > 0 &&
          (_speed ?? 0) > 0 &&
          fromCandidate >= 1.5 &&
          bend >= 50 &&
          bend <= 115) {
        _append(candidate, now);
        _candidate = null;
        return;
      }
      // Keep the point while small, consistent GPS updates accumulate evidence
      // of progress. Replacing it each time can leave a slow walk unrecorded.
      if (sameDirection && moved >= candidateDistance - minimumProgress) {
        return;
      }
    }
    _candidate = point;
  }

  void _append(OutdoorPoint point, Duration now) {
    final segment = _segments.last;
    if (segment.isNotEmpty) {
      _distance += segment.last.coordinate.distanceTo(point.coordinate);
    }
    segment.add(point);
    if (++_points == OutdoorTrack.maxPoints) _limit(now);
  }

  void _limit(Duration now) {
    _stopClock(now);
    _interrupt(OutdoorRecordingState.capacity);
  }

  OutdoorMark? makeMark(OutdoorMarkKind kind, Duration now) {
    tick(now);
    final point = _lastFix;
    if (_state != OutdoorRecordingState.recording || point == null) return null;
    return OutdoorMark(
      kind: kind,
      point: point,
      segment: _segments.length - 1,
      pointIndex: _segments.last.length - 1,
    );
  }

  OutdoorMarkResult addMark(
    OutdoorMark mark,
    Duration now, {
    String? text,
    RouteAudioNote? audio,
  }) {
    tick(now);
    // Notes use the position when the action was started and cannot cross an
    // interruption while the keyboard or microphone is open.
    if (_state != OutdoorRecordingState.recording ||
        (_markFrom != null && mark.point.time.isBefore(_markFrom!)) ||
        mark.segment != _segments.length - 1) {
      return OutdoorMarkResult.noPosition;
    }
    final added = OutdoorMark(
      kind: mark.kind,
      point: mark.point,
      segment: mark.segment,
      pointIndex: mark.pointIndex,
      text: text,
      audio: audio,
    );
    if (text != null && !RoutePoint.validTextNote(text)) {
      return OutdoorMarkResult.invalid;
    }
    if (!added.valid) return OutdoorMarkResult.invalid;
    final bytes = audio?.bytes.length ?? 0;
    if (_marks.length == OutdoorTrack.maxMarks ||
        bytes + _audioBytes > RouteMediaBounds.audioBytesPerRoute) {
      return OutdoorMarkResult.capacity;
    }
    _audioBytes += bytes;
    _marks.add(added);
    return OutdoorMarkResult.added;
  }

  OutdoorMark? undo() {
    if (_marks.isEmpty) return null;
    final mark = _marks.removeLast();
    _audioBytes -= mark.audio?.bytes.length ?? 0;
    return mark;
  }

  OutdoorTrack finish(Duration now) {
    tick(now);
    // A recording ending while quality is unresolved has an unknown tail.
    if (_recoveringWeak) _interrupt(OutdoorRecordingState.weak);
    return OutdoorTrack(
      segments: _segments,
      marks: _marks,
      speeds: _speeds,
      elapsed: elapsedAt(now),
      hasGap: _hasGap,
      atCapacity: atCapacity,
      manualGapConnections: _manualGapConnections,
      coveredPassages: _coveredPassages,
    );
  }
}
