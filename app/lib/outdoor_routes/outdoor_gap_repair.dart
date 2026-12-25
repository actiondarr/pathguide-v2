import '../navigation/navigation_models.dart';
import 'outdoor_recorder.dart';
import 'outdoor_track.dart';

/// A separately recorded bridge. These GPS observations are evidence, not
/// navigational vertices. Coordinates and timestamps are never synthesized.
class OutdoorGapJoin {
  OutdoorGapJoin({
    required this.leftSegment,
    required this.bridgeSegment,
    required Iterable<OutdoorPoint> startWitnesses,
    required Iterable<OutdoorPoint> endWitnesses,
  }) : startWitnesses = List.unmodifiable(startWitnesses),
       endWitnesses = List.unmodifiable(endWitnesses);

  final int leftSegment, bridgeSegment;
  int get rightSegment => leftSegment + 1;
  final List<OutdoorPoint> startWitnesses, endWitnesses;

  static const radius = 5.0;
  static const maxAccuracy = 8.0;
  static const maxStationarySpeed = 0.3;

  bool validFor(List<List<OutdoorPoint>> segments) {
    if (leftSegment < 0 ||
        rightSegment >= bridgeSegment ||
        bridgeSegment >= segments.length ||
        segments[leftSegment].isEmpty ||
        segments[rightSegment].isEmpty ||
        segments[bridgeSegment].length < 2) {
      return false;
    }
    final left = segments[leftSegment].last;
    final right = segments[rightSegment].first;
    final bridge = segments[bridgeSegment];
    if (left.accuracy > maxAccuracy ||
        right.accuracy > maxAccuracy ||
        bridge.first.accuracy > maxAccuracy ||
        bridge.last.accuracy > maxAccuracy ||
        outdoorDistance(bridge) < OutdoorTrack.minimumReplaySegmentDistance ||
        !bridge.first.time.isAfter(segments[bridgeSegment - 1].last.time) ||
        startWitnesses.isEmpty ||
        !startWitnesses.first.time.isAfter(
          segments[bridgeSegment - 1].last.time,
        ) ||
        !validWitnessPair(startWitnesses, left.coordinate) ||
        !validWitnessPair(endWitnesses, right.coordinate)) {
      return false;
    }
    return bridge.first.coordinate.distanceTo(left.coordinate) <= radius &&
        bridge.last.coordinate.distanceTo(right.coordinate) <= radius &&
        bridge.first.time == startWitnesses.last.time &&
        bridge.first.coordinate.distanceTo(startWitnesses.last.coordinate) <
            0.001 &&
        !bridge.last.time.isAfter(endWitnesses.last.time) &&
        endWitnesses.last.time.difference(bridge.last.time) <=
            outdoorFixAge + const Duration(seconds: 8) &&
        bridge.last.coordinate.distanceTo(endWitnesses.last.coordinate) <=
            radius &&
        endWitnesses.first.time.isAfter(startWitnesses.last.time);
  }

  static bool validWitnessPair(List<OutdoorPoint> points, Coordinate anchor) {
    if (points.length != 2) return false;
    final first = points.first, last = points.last;
    return points.every(
          (p) =>
              p.valid &&
              p.accuracy <= maxAccuracy &&
              p.speed != null &&
              p.speed! <= maxStationarySpeed &&
              p.coordinate.distanceTo(anchor) <= radius,
        ) &&
        last.time.difference(first.time) >= const Duration(seconds: 1) &&
        last.time.difference(first.time) <= outdoorFixAge &&
        first.coordinate.distanceTo(last.coordinate) <= radius;
  }

  factory OutdoorGapJoin.fromMap(Map value) => OutdoorGapJoin(
    leftSegment: value['left'] as int,
    bridgeSegment: value['bridge'] as int,
    startWitnesses: (value['start'] as List).map(
      (p) => OutdoorPoint.fromMap(p as List),
    ),
    endWitnesses: (value['end'] as List).map(
      (p) => OutdoorPoint.fromMap(p as List),
    ),
  );

  Map<String, Object> toMap() => {
    'left': leftSegment,
    'bridge': bridgeSegment,
    'start': startWitnesses.map((p) => p.toMap()).toList(),
    'end': endWitnesses.map((p) => p.toMap()).toList(),
  };
}

enum OutdoorGapRepairPhase { waitingStart, recording, ready, failed }

/// Explicit capture session: a verified start, a continuous actual recording,
/// then an independently verified end. Any backgrounding or real recording
/// interruption invalidates this attempt. The source track is never mutated.
class OutdoorGapRepairSession {
  OutdoorGapRepairSession({required this.source, required this.leftSegment}) {
    if (!canRepair(source, leftSegment)) {
      throw ArgumentError(
        'Gap cannot be verified from these recorded endpoints',
      );
    }
  }

  final OutdoorTrack source;
  final int leftSegment;
  OutdoorPoint get start => source.segments[leftSegment].last;
  OutdoorPoint get end => source.segments[leftSegment + 1].first;
  OutdoorGapRepairPhase phase = OutdoorGapRepairPhase.waitingStart;
  final OutdoorRecorder _recorder = OutdoorRecorder();
  final _startWitnesses = <OutdoorPoint>[];
  final _endWitnesses = <OutdoorPoint>[];
  DateTime? _lastSample;
  OutdoorTrack? _bridge;
  OutdoorGapJoin? _join;

  OutdoorTrack? get bridge => _bridge;
  OutdoorGapJoin? get join => _join;

  static bool canRepair(OutdoorTrack track, int left) =>
      track.hasGap &&
      left >= 0 &&
      left + 1 < track.originalSegmentCount &&
      !track.gapRepairs.any((r) => r.leftSegment == left) &&
      !track.atCapacity &&
      track.pointCount < OutdoorTrack.maxPoints - 2 &&
      track.segments[left].last.accuracy <= OutdoorGapJoin.maxAccuracy &&
      track.segments[left + 1].first.accuracy <= OutdoorGapJoin.maxAccuracy &&
      track.segments[left].last.coordinate.distanceTo(
            track.segments[left + 1].first.coordinate,
          ) >=
          OutdoorTrack.minimumReplaySegmentDistance;

  bool _observeBoundary(
    List<OutdoorPoint> witness,
    Coordinate anchor,
    LocationFix fix,
    Duration now,
    DateTime wallTime,
  ) {
    if (!usableOutdoorFix(fix, now, wallTime) ||
        fix.accuracy > OutdoorGapJoin.maxAccuracy ||
        fix.speed == null ||
        !fix.speed!.isFinite ||
        fix.speed! < 0 ||
        fix.speed! > OutdoorGapJoin.maxStationarySpeed ||
        fix.speedAccuracy == null ||
        !fix.speedAccuracy!.isFinite ||
        fix.speedAccuracy! < 0 ||
        fix.speedAccuracy! > 0.5 ||
        fix.coordinate.distanceTo(anchor) > OutdoorGapJoin.radius) {
      witness.clear();
      return false;
    }
    final point = OutdoorPoint.fromFix(fix, fix.speed);
    if (witness.isEmpty) {
      witness.add(point);
      return false;
    }
    final interval = point.time.difference(witness.first.time);
    if (interval < const Duration(seconds: 1)) return false;
    if (interval > outdoorFixAge ||
        point.coordinate.distanceTo(witness.first.coordinate) >
            OutdoorGapJoin.radius) {
      witness
        ..clear()
        ..add(point);
      return false;
    }
    witness.add(point);
    return OutdoorGapJoin.validWitnessPair(witness, anchor);
  }

  void fix(LocationFix fix, Duration now, DateTime wallTime) {
    if (phase == OutdoorGapRepairPhase.ready ||
        phase == OutdoorGapRepairPhase.failed) {
      return;
    }
    final sample = fix.sampledAt;
    if (sample == null ||
        !sample.isAfter(source.latestObservationTime!) ||
        (_lastSample != null && !sample.isAfter(_lastSample!))) {
      return;
    }
    _lastSample = sample;
    if (phase == OutdoorGapRepairPhase.waitingStart) {
      if (_observeBoundary(
        _startWitnesses,
        start.coordinate,
        fix,
        now,
        wallTime,
      )) {
        _recorder.fix(fix, now, wallTime);
        phase = OutdoorGapRepairPhase.recording;
      }
      return;
    }
    _recorder.fix(fix, now, wallTime);
    if (_recorder.hasGap || _recorder.atCapacity) {
      interrupt();
      return;
    }
    if (!_observeBoundary(_endWitnesses, end.coordinate, fix, now, wallTime)) {
      return;
    }
    final track = _recorder.finish(now);
    if (track.hasGap ||
        track.atCapacity ||
        track.segments.length != 1 ||
        track.distance < OutdoorTrack.minimumReplaySegmentDistance) {
      interrupt();
      return;
    }
    final proof = OutdoorGapJoin(
      leftSegment: leftSegment,
      bridgeSegment: source.segments.length,
      startWitnesses: _startWitnesses,
      endWitnesses: _endWitnesses,
    );
    if (!proof.validFor([...source.segments, ...track.segments])) {
      // The recorder did not retain a sufficiently verified terminal vertex.
      interrupt();
      return;
    }
    _bridge = track;
    _join = proof;
    phase = OutdoorGapRepairPhase.ready;
  }

  /// The original record stays byte-for-byte unchanged. GPS timestamps, marks,
  /// speed samples and proof witnesses are retained. The appended bridge is
  /// still independent; no full-trip arrival claim or fabricated line.
  OutdoorTrack repairedCopy() {
    final track = _bridge;
    final proof = _join;
    if (phase != OutdoorGapRepairPhase.ready ||
        track == null ||
        proof == null) {
      throw StateError('No verified repair recording');
    }
    final segments = [...source.segments, ...track.segments];
    final marks = [
      ...source.marks,
      for (final mark in track.marks)
        OutdoorMark(
          kind: mark.kind,
          point: mark.point,
          segment: source.segments.length + mark.segment,
          pointIndex: mark.pointIndex,
          text: mark.text,
          audio: mark.audio,
        ),
    ];
    return OutdoorTrack(
      segments: segments,
      marks: marks,
      speeds: [...source.speeds, ...track.speeds],
      elapsed: source.elapsed + track.elapsed,
      hasGap: true,
      atCapacity: false,
      gapRepairs: [...source.gapRepairs, proof],
      coveredPassages: source.coveredPassages,
      // A real separate GPS bridge supersedes this gap's manual annotation;
      // other physically attested gaps remain unchanged in the copy.
      manualGapConnections: {...source.manualGapConnections}
        ..remove(proof.leftSegment),
    );
  }

  void tick(Duration now) {
    if (phase != OutdoorGapRepairPhase.recording) return;
    _recorder.tick(now);
    if (_recorder.hasGap || _recorder.atCapacity) interrupt();
  }

  void interrupt() {
    if (phase == OutdoorGapRepairPhase.waitingStart) {
      _startWitnesses.clear();
    } else if (phase == OutdoorGapRepairPhase.recording) {
      phase = OutdoorGapRepairPhase.failed;
    }
  }
}
