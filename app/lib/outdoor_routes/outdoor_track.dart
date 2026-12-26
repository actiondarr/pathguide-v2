import 'dart:math' as math;

import '../navigation/navigation_models.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_package.dart' show RoutePoint;
import 'outdoor_gap_repair.dart' show OutdoorGapJoin;
import 'outdoor_covered_passage.dart';
import 'outdoor_covered_form.dart';

const outdoorFixAge = Duration(seconds: 5);
const outdoorRecordingLoss = Duration(seconds: 20);
// Short weak observations do not condemn a previously recorded segment.
const outdoorRecordingBridgeTime = Duration(seconds: 8);
const outdoorRecordingBridgeDistance = 8.0;
const outdoorReplayLoss = Duration(seconds: 8);
const outdoorAccuracy = 15.0;
const outdoorStartNoteRadius = 5.0;

enum OutdoorMarkKind {
  steps('台階', 'Steps'),
  junction('路口', 'Junction'),
  door('門口', 'Entrance'),
  toilet('洗手間', 'Toilet'),
  subway('行人隧道', 'Pedestrian subway'),
  footbridge('行人天橋', 'Footbridge'),
  busStop('巴士站', 'Bus stop'),
  parking('停車場', 'Car park'),
  turnLeft('左轉', 'Turn left'),
  aheadLeft('左前方', 'Ahead on the left'),
  aheadRight('右前方', 'Ahead on the right'),
  turnRight('右轉', 'Turn right'),
  bypassLeft('向左繞過', 'Go around to the left'),
  bypassRight('向右繞過', 'Go around to the right'),
  audio('錄音', 'Audio'),
  text('文字', 'Text'),
  pedestrianSignal('行人過路燈', 'Pedestrian crossing signal'),
  zebraCrossing('斑馬線', 'Zebra crossing'),
  audibleCrossing('有聲行人過路裝置', 'Audible pedestrian crossing device'),
  crossingRefuge('過路安全島', 'Pedestrian refuge island'),
  ramp('斜道', 'Ramp'),
  lift('升降機', 'Lift'),
  escalator('扶手電梯', 'Escalator'),
  mtrExit('港鐵站出口', 'MTR station exit');

  const OutdoorMarkKind(this.zh, this.en);
  final String zh, en;
}

class OutdoorPoint {
  const OutdoorPoint(this.coordinate, this.time, this.accuracy, this.speed);

  final Coordinate coordinate;
  final DateTime time;
  final double accuracy;
  final double? speed;

  factory OutdoorPoint.fromFix(LocationFix fix, double? speed) =>
      OutdoorPoint(fix.coordinate, fix.sampledAt!, fix.accuracy, speed);

  factory OutdoorPoint.fromMap(List p) => OutdoorPoint(
    Coordinate((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    DateTime.fromMillisecondsSinceEpoch(p[2] as int, isUtc: true),
    (p[3] as num).toDouble(),
    (p[4] as num?)?.toDouble(),
  );

  List<Object?> toMap() => [
    coordinate.latitude,
    coordinate.longitude,
    time.millisecondsSinceEpoch,
    accuracy,
    speed,
  ];

  bool get valid =>
      coordinate.valid &&
      time.isUtc &&
      accuracy.isFinite &&
      accuracy >= 0 &&
      accuracy <= outdoorAccuracy &&
      (speed == null || validOutdoorSpeed(speed!));
}

bool validOutdoorSpeed(double speed) =>
    speed.isFinite && speed >= 0 && speed <= 4;

bool usableOutdoorFix(LocationFix fix, Duration now, DateTime wallTime) {
  final sample = fix.sampledAt;
  if (sample == null) return false;
  final age = wallTime.difference(sample);
  return age >= const Duration(seconds: -1) &&
      age <= outdoorFixAge &&
      fix.receivedAt <= now &&
      now - fix.receivedAt <= outdoorFixAge &&
      fix.ageSeconds.isFinite &&
      fix.ageSeconds >= 0 &&
      fix.ageSeconds <= outdoorFixAge.inSeconds &&
      fix.coordinate.valid &&
      fix.accuracy.isFinite &&
      fix.accuracy >= 0 &&
      fix.accuracy <= outdoorAccuracy;
}

class OutdoorMark {
  const OutdoorMark({
    required this.kind,
    required this.point,
    required this.segment,
    required this.pointIndex,
    this.text,
    this.audio,
  });

  final OutdoorMarkKind kind;
  final OutdoorPoint point;
  final int segment, pointIndex;
  final String? text;
  final RouteAudioNote? audio;

  factory OutdoorMark.fromMap(Map mark) => OutdoorMark(
    kind: OutdoorMarkKind.values.byName(mark['kind'] as String),
    point: OutdoorPoint.fromMap(mark['position'] as List),
    segment: mark['segment'] as int,
    pointIndex: mark['point'] as int,
    text: mark['text'] as String?,
    audio: mark['audio'] == null
        ? null
        : RouteAudioNote.fromBase64(mark['audio'] as String),
  );

  Map<String, Object> toMap() => {
    'kind': kind.name,
    'position': point.toMap(),
    'segment': segment,
    'point': pointIndex,
    'text': ?text,
    if (audio != null) 'audio': audio!.encoded,
  };

  bool get valid =>
      point.valid &&
      ((kind == OutdoorMarkKind.text) == (text != null)) &&
      ((kind == OutdoorMarkKind.audio) == (audio != null)) &&
      (text == null || RoutePoint.validTextNote(text!));
}

typedef OutdoorSpeed = ({DateTime time, double metresPerSecond});

enum OutdoorDraftReason { noStart, singlePoint, gap, shortTrack, capacity }

/// A selected traversal direction, not a modification to the recorded points.
enum OutdoorReplayDirection { forward, reverse }

/// An explicit on-site companion attestation for individual recorded sections.
/// Stored separately in the encrypted catalog, bound to the exact route version
/// and immutable recording manifest; never inferred from a forward recording.
class OutdoorReverseApproval {
  OutdoorReverseApproval({
    required this.version,
    required this.manifestSha,
    required Iterable<int> verifiedSegments,
    required this.confirmedAt,
  }) : verifiedSegments = Set.unmodifiable(verifiedSegments);

  final int version;
  final String manifestSha;
  final Set<int> verifiedSegments;
  final DateTime confirmedAt;

  bool validFor(OutdoorTrack track, int version, String manifestSha) =>
      this.version == version &&
      version > 0 &&
      this.manifestSha == manifestSha &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(manifestSha) &&
      confirmedAt.isUtc &&
      track.latestObservationTime != null &&
      !confirmedAt.isBefore(track.latestObservationTime!) &&
      track.replayable &&
      verifiedSegments.isNotEmpty &&
      track.replayableSegmentIndices.toSet().containsAll(verifiedSegments);

  Map<String, Object> toMap() => {
    'version': version,
    'manifestSha': manifestSha,
    'verifiedSegments': verifiedSegments.toList()..sort(),
    'confirmedAt': confirmedAt.toIso8601String(),
    'companionAttested': true,
  };

  /// Optional metadata can only enable reverse after strict validation. A
  /// missing, malformed or stale record leaves forward replay readable.
  static OutdoorReverseApproval? tryParse(Object? raw) {
    if (raw is! Map || raw['companionAttested'] != true) return null;
    final version = raw['version'], sha = raw['manifestSha'];
    final ids = raw['verifiedSegments'], date = raw['confirmedAt'];
    if (version is! int ||
        version <= 0 ||
        sha is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha) ||
        ids is! List ||
        ids.isEmpty ||
        ids.any((id) => id is! int || id < 0) ||
        ids.toSet().length != ids.length ||
        date is! String) {
      return null;
    }
    final confirmed = DateTime.tryParse(date);
    if (confirmed == null || !confirmed.isUtc) return null;
    return OutdoorReverseApproval(
      version: version,
      manifestSha: sha,
      verifiedSegments: ids.cast<int>(),
      confirmedAt: confirmed,
    );
  }
}

class OutdoorTrack {
  OutdoorTrack({
    required Iterable<List<OutdoorPoint>> segments,
    required Iterable<OutdoorMark> marks,
    required Iterable<OutdoorSpeed> speeds,
    required this.elapsed,
    required this.hasGap,
    required this.atCapacity,
    Iterable<OutdoorGapJoin> gapRepairs = const [],
    Map<int, DateTime> manualGapConnections = const {},
    Iterable<OutdoorCoveredPassage> coveredPassages = const [],
    this.coveredFormDraft,
  }) : gapRepairs = List.unmodifiable(gapRepairs),
       manualGapConnections = Map.unmodifiable(manualGapConnections),
       coveredPassages = List.unmodifiable(coveredPassages),
       segments = List.unmodifiable(
         segments.map(List<OutdoorPoint>.unmodifiable),
       ),
       marks = List.unmodifiable(marks),
       speeds = List.unmodifiable(speeds) {
    validate();
  }

  static const maxPoints = 2200;
  static const maxMarks = 128;
  static const maxSpeeds = 1500;
  static const minimumDistance = 20.0;
  final List<List<OutdoorPoint>> segments;
  final List<OutdoorMark> marks;
  final List<OutdoorSpeed> speeds;
  final Duration elapsed;
  final bool hasGap, atCapacity;
  // Actual new recordings are appended chronologically. This explicit traversal
  // metadata places each optional bridge between its original neighbours
  // without changing any GPS timestamp, mark index or original polyline.
  final List<OutdoorGapJoin> gapRepairs;

  /// Companion-attested physical continuity in the original recording
  /// direction, keyed by the immutable original left segment index. This
  /// is metadata only: no points, marks, measured distance, replayable
  /// section, reverse approval or verified traversal join is created.
  final Map<int, DateTime> manualGapConnections;
  final List<OutdoorCoveredPassage> coveredPassages;
  final OutdoorCoveredForm? coveredFormDraft;

  OutdoorTrack withUnverifiedForm(OutdoorCoveredForm form) => OutdoorTrack(
    segments: segments,
    marks: marks,
    speeds: speeds,
    elapsed: elapsed,
    hasGap: hasGap,
    atCapacity: atCapacity,
    gapRepairs: gapRepairs,
    manualGapConnections: manualGapConnections,
    coveredPassages: coveredPassages,
    coveredFormDraft: form,
  );

  bool canAnnotateGap(int left) =>
      hasGap &&
      left >= 0 &&
      left + 1 < originalSegmentCount &&
      !gapRepairs.any((repair) => repair.leftSegment == left);

  OutdoorTrack withManualGapConnection(
    int left, {
    required bool connected,
    DateTime? confirmedAt,
  }) {
    if (!canAnnotateGap(left) ||
        (connected && (confirmedAt == null || !confirmedAt.isUtc))) {
      throw const FormatException('Invalid manual gap annotation');
    }
    final updated = {...manualGapConnections};
    if (connected) {
      updated[left] = DateTime.fromMillisecondsSinceEpoch(
        confirmedAt!.millisecondsSinceEpoch,
        isUtc: true,
      );
    } else {
      updated.remove(left);
    }
    return OutdoorTrack(
      segments: segments,
      marks: marks,
      speeds: speeds,
      elapsed: elapsed,
      hasGap: hasGap,
      atCapacity: atCapacity,
      gapRepairs: gapRepairs,
      manualGapConnections: updated,
      coveredFormDraft: coveredFormDraft,
      coveredPassages: coveredPassages,
    );
  }

  static Map<int, DateTime> _readManualGapConnections(Object? raw) {
    if (raw == null) return const {};
    if (raw is! List) {
      throw const FormatException('Invalid manual gap annotations');
    }
    final result = <int, DateTime>{};
    for (final item in raw) {
      if (item is! Map ||
          item['left'] is! int ||
          item['confirmedAtMs'] is! int ||
          result.containsKey(item['left'])) {
        throw const FormatException('Invalid manual gap annotation');
      }
      result[item['left'] as int] = DateTime.fromMillisecondsSinceEpoch(
        item['confirmedAtMs'] as int,
        isUtc: true,
      );
    }
    return result;
  }

  int get originalSegmentCount => segments.length - gapRepairs.length;
  List<int> get traversalSegmentIndices => [
    for (var i = 0; i < originalSegmentCount; i++) ...[
      i,
      for (final repair in gapRepairs.where((r) => r.leftSegment == i))
        repair.bridgeSegment,
    ],
  ];

  bool hasVerifiedTraversalJoin(int from, int to) => gapRepairs.any(
    (r) =>
        (from == r.leftSegment && to == r.bridgeSegment) ||
        (from == r.bridgeSegment && to == r.rightSegment),
  );

  DateTime? get latestObservationTime {
    DateTime? latest;
    for (final time in [
      for (final segment in segments) segment.last.time,
      for (final mark in marks) mark.point.time,
      for (final speed in speeds) speed.time,
      for (final repair in gapRepairs) repair.endWitnesses.last.time,
      for (final passage in coveredPassages) ...[
        ...passage.anchors.map((a) => a.capturedAt),
        ...passage.exitWitnesses.map((p) => p.time),
      ],
    ]) {
      if (latest == null || time.isAfter(latest)) latest = time;
    }
    return latest;
  }

  // A mark can still point to vertex zero while the recorder is waiting for
  // enough evidence to append a second vertex. Check its actual location too.
  Iterable<OutdoorMark> get startNotes => marks.where(
    (mark) =>
        (mark.text != null || mark.audio != null) &&
        mark.segment == 0 &&
        mark.pointIndex == 0 &&
        mark.point.coordinate.distanceTo(segments.first.first.coordinate) <=
            outdoorStartNoteRadius,
  );

  int get pointCount =>
      segments.fold(0, (count, segment) => count + segment.length);
  double get distance =>
      segments.fold(0.0, (sum, segment) => sum + outdoorDistance(segment));
  int get audioBytes =>
      marks.fold(0, (sum, m) => sum + (m.audio?.bytes.length ?? 0));
  int get encodedAudioLength =>
      marks.fold(0, (sum, m) => sum + (m.audio?.encoded.length ?? 0));

  // Completeness is deliberately separate from whether a confirmed portion
  // can be replayed. Legacy encrypted drafts remain readable without migration.
  static const minimumReplaySegmentDistance = 12.0;
  List<int> get replayableSegmentIndices => [
    for (final i in traversalSegmentIndices)
      if (segments[i].length >= 2 &&
          outdoorDistance(segments[i]) >= minimumReplaySegmentDistance)
        i,
  ];
  bool get replayable =>
      draftReason == null ||
      (hasGap || atCapacity) && replayableSegmentIndices.isNotEmpty;
  bool get partiallyReplayable => draftReason != null && replayable;

  OutdoorDraftReason? get draftReason {
    if (atCapacity) return OutdoorDraftReason.capacity;
    if (pointCount == 0) return OutdoorDraftReason.noStart;
    if (pointCount == 1) return OutdoorDraftReason.singlePoint;
    if (hasGap) return OutdoorDraftReason.gap;
    if (pointCount < 3 || distance < minimumDistance) {
      return OutdoorDraftReason.shortTrack;
    }
    return null;
  }

  factory OutdoorTrack.fromMap(Map data) {
    final track = OutdoorTrack(
      segments: (data['segments'] as List).map(
        (segment) => (segment as List)
            .map((p) => OutdoorPoint.fromMap(p as List))
            .toList(),
      ),
      marks: (data['marks'] as List).map((m) => OutdoorMark.fromMap(m as Map)),
      speeds: (data['speeds'] as List).map((value) {
        final s = value as List;
        return (
          time: DateTime.fromMillisecondsSinceEpoch(s[0] as int, isUtc: true),
          metresPerSecond: (s[1] as num).toDouble(),
        );
      }),
      elapsed: Duration(milliseconds: data['durationMs'] as int),
      hasGap: data['hasGap'] as bool,
      atCapacity: data['atCapacity'] as bool,
      gapRepairs: ((data['gapRepairs'] as List?) ?? const []).map(
        (r) => OutdoorGapJoin.fromMap(r as Map),
      ),
      coveredFormDraft: data['coveredFormDraft'] == null
          ? null
          : OutdoorCoveredForm.fromMap(data['coveredFormDraft'] as Map),
      coveredPassages: ((data['coveredPassages'] as List?) ?? const []).map(
        (p) => OutdoorCoveredPassage.fromMap(p as Map),
      ),
      manualGapConnections: _readManualGapConnections(
        data['manualGapConnections'],
      ),
    );
    final savedDistance = (data['distanceMetres'] as num).toDouble();
    if (!savedDistance.isFinite ||
        (savedDistance - track.distance).abs() > 0.001) {
      throw const FormatException('Invalid outdoor distance');
    }
    return track;
  }

  Map<String, Object> toMap() => {
    'segments': [
      for (final s in segments) [for (final p in s) p.toMap()],
    ],
    'marks': [for (final m in marks) m.toMap()],
    'speeds': [
      for (final s in speeds)
        [s.time.millisecondsSinceEpoch, s.metresPerSecond],
    ],
    'durationMs': elapsed.inMilliseconds,
    'distanceMetres': distance,
    'hasGap': hasGap,
    'atCapacity': atCapacity,
    if (gapRepairs.isNotEmpty)
      'gapRepairs': gapRepairs.map((r) => r.toMap()).toList(),
    if (coveredFormDraft != null) 'coveredFormDraft': coveredFormDraft!.toMap(),
    if (coveredPassages.isNotEmpty)
      'coveredPassages': coveredPassages.map((p) => p.toMap()).toList(),
    if (manualGapConnections.isNotEmpty)
      'manualGapConnections': [
        for (final left in manualGapConnections.keys.toList()..sort())
          {
            'left': left,
            'confirmedAtMs': manualGapConnections[left]!.millisecondsSinceEpoch,
          },
      ],
  };

  void validate() {
    if ((coveredFormDraft != null &&
            (coveredFormDraft!.empty ||
                !coveredFormDraft!.valid ||
                replayable)) ||
        pointCount > maxPoints ||
        marks.length > maxMarks ||
        speeds.length > maxSpeeds ||
        elapsed.isNegative ||
        (segments.length > 1 && !hasGap) ||
        audioBytes > RouteMediaBounds.audioBytesPerRoute) {
      throw const FormatException('Invalid outdoor track');
    }
    OutdoorPoint? previous;
    for (final segment in segments) {
      if (segment.isEmpty) throw const FormatException('Empty outdoor segment');
      for (final point in segment) {
        if (!point.valid ||
            (previous != null && !point.time.isAfter(previous.time))) {
          throw const FormatException('Invalid outdoor point');
        }
        previous = point;
      }
    }
    if (gapRepairs.isNotEmpty) {
      if (!hasGap ||
          originalSegmentCount < 2 ||
          gapRepairs.map((r) => r.leftSegment).toSet().length !=
              gapRepairs.length ||
          gapRepairs.map((r) => r.bridgeSegment).toSet().length !=
              gapRepairs.length ||
          gapRepairs.any(
            (r) =>
                r.leftSegment < 0 ||
                r.rightSegment >= originalSegmentCount ||
                r.bridgeSegment < originalSegmentCount ||
                !r.validFor(segments),
          )) {
        throw const FormatException('Invalid gap repair evidence');
      }
    }
    if (coveredPassages.length > OutdoorCoveredPassage.maxPassages ||
        (coveredPassages.isNotEmpty && !hasGap) ||
        coveredPassages.map((p) => p.id).toSet().length !=
            coveredPassages.length ||
        coveredPassages.any(
          (p) => !p.structurallyValid || p.leftSegment >= originalSegmentCount,
        )) {
      throw const FormatException('Invalid covered passages');
    }
    final anchors = [for (final p in coveredPassages) ...p.anchors];
    if (anchors.length > RouteMediaBounds.viewsPerRoute ||
        anchors.map((a) => a.id).toSet().length != anchors.length ||
        anchors.map((a) => a.viewId).toSet().length != anchors.length) {
      throw const FormatException('Invalid covered anchors');
    }
    if (manualGapConnections.entries.any(
      (entry) => !canAnnotateGap(entry.key) || !entry.value.isUtc,
    )) {
      throw const FormatException('Invalid manual gap annotations');
    }
    for (final mark in marks) {
      if (!mark.valid ||
          mark.segment < 0 ||
          mark.segment >= segments.length ||
          mark.pointIndex < 0 ||
          mark.pointIndex >= segments[mark.segment].length ||
          mark.point.time.isBefore(
            segments[mark.segment][mark.pointIndex].time,
          )) {
        throw const FormatException('Invalid outdoor mark');
      }
    }
    DateTime? lastSpeed;
    for (final speed in speeds) {
      if (!validOutdoorSpeed(speed.metresPerSecond) ||
          !speed.time.isUtc ||
          (lastSpeed != null && !speed.time.isAfter(lastSpeed))) {
        throw const FormatException('Invalid outdoor speed');
      }
      lastSpeed = speed.time;
    }
  }
}

double outdoorDistance(List<OutdoorPoint> segment) {
  var distance = 0.0;
  for (var i = 1; i < segment.length; i++) {
    distance += segment[i - 1].coordinate.distanceTo(segment[i].coordinate);
  }
  return distance;
}

double outdoorBearing(Coordinate a, Coordinate b) {
  final north = b.latitude - a.latitude;
  final east =
      (b.longitude - a.longitude) *
      math.cos((a.latitude + b.latitude) * math.pi / 360);
  return (math.atan2(east, north) * 180 / math.pi + 360) % 360;
}

double outdoorTurn(double before, double after) =>
    (after - before + 540) % 360 - 180;
