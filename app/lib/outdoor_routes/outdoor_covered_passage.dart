import 'outdoor_gap_repair.dart';
import 'outdoor_track.dart';

enum OutdoorCoveredAction { straight, left, right, exit }

/// A fixed physical landmark in the original walked direction. A heading is
/// a genuine calibrated true-north sample, not inferred from GPS geometry.
class OutdoorCoveredAnchor {
  const OutdoorCoveredAnchor({
    required this.id,
    required this.name,
    required this.level,
    required this.facing,
    required this.viewId,
    required this.action,
    required this.capturedAt,
    this.headingDegrees,
    this.headingSampledAt,
    this.headingBeforeDegrees,
    this.headingBeforeSampledAt,
  });

  final String id, name, level, facing, viewId;
  final OutdoorCoveredAction action;
  final DateTime capturedAt;
  final double? headingDegrees;
  final DateTime? headingSampledAt;
  final double? headingBeforeDegrees;
  final DateTime? headingBeforeSampledAt;

  bool get headingVerified =>
      headingDegrees != null && headingBeforeDegrees != null && valid;
  static double headingDifference(double a, double b) =>
      ((a - b + 540) % 360 - 180).abs();

  static bool validId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id);
  static bool validLabel(String value) =>
      value.trim().isNotEmpty && value.length <= 120;

  bool get valid =>
      validId(id) &&
      validId(viewId) &&
      validLabel(name) &&
      validLabel(level) &&
      validLabel(facing) &&
      capturedAt.isUtc &&
      ((headingDegrees == null) == (headingSampledAt == null)) &&
      ((headingDegrees == null) == (headingBeforeDegrees == null)) &&
      ((headingDegrees == null) == (headingBeforeSampledAt == null)) &&
      (headingDegrees == null ||
          headingDegrees!.isFinite &&
              headingDegrees! >= 0 &&
              headingDegrees! < 360 &&
              headingSampledAt!.isUtc &&
              headingBeforeDegrees!.isFinite &&
              headingBeforeDegrees! >= 0 &&
              headingBeforeDegrees! < 360 &&
              headingBeforeSampledAt!.isUtc &&
              !headingBeforeSampledAt!.isAfter(capturedAt) &&
              !headingSampledAt!.isBefore(capturedAt) &&
              capturedAt.difference(headingBeforeSampledAt!) <=
                  const Duration(seconds: 10) &&
              headingSampledAt!.difference(capturedAt) <=
                  const Duration(seconds: 10) &&
              headingDifference(headingDegrees!, headingBeforeDegrees!) <= 8);

  Map<String, Object> toMap() => {
    'id': id,
    'name': name,
    'level': level,
    'facing': facing,
    'viewId': viewId,
    'action': action.name,
    'capturedAtMs': capturedAt.millisecondsSinceEpoch,
    'headingDegrees': ?headingDegrees,
    if (headingSampledAt != null)
      'headingSampledAtMs': headingSampledAt!.millisecondsSinceEpoch,
    'headingBeforeDegrees': ?headingBeforeDegrees,
    if (headingBeforeSampledAt != null)
      'headingBeforeSampledAtMs':
          headingBeforeSampledAt!.millisecondsSinceEpoch,
  };

  factory OutdoorCoveredAnchor.fromMap(Map value) => OutdoorCoveredAnchor(
    id: value['id'] as String,
    name: value['name'] as String,
    level: value['level'] as String,
    facing: value['facing'] as String,
    viewId: value['viewId'] as String,
    action: OutdoorCoveredAction.values.byName(value['action'] as String),
    capturedAt: DateTime.fromMillisecondsSinceEpoch(
      value['capturedAtMs'] as int,
      isUtc: true,
    ),
    headingDegrees: (value['headingDegrees'] as num?)?.toDouble(),
    headingBeforeDegrees: (value['headingBeforeDegrees'] as num?)?.toDouble(),
    headingBeforeSampledAt: value['headingBeforeSampledAtMs'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            value['headingBeforeSampledAtMs'] as int,
            isUtc: true,
          ),
    headingSampledAt: value['headingSampledAtMs'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            value['headingSampledAtMs'] as int,
            isUtc: true,
          ),
  );
}

/// Independently walked, ordered visual evidence between actual GPS sections.
/// An unfinished capture or a missing GPS seam is deliberately retained but
/// cannot issue guidance. GPS distance/point count are never derived from it.
class OutdoorCoveredPassage {
  OutdoorCoveredPassage({
    required this.id,
    required this.leftSegment,
    required Iterable<OutdoorCoveredAnchor> anchors,
    required Iterable<OutdoorPoint> entryWitnesses,
    required Iterable<OutdoorPoint> exitWitnesses,
    this.reverse = false,
    this.interrupted = false,
  }) : anchors = List.unmodifiable(anchors),
       entryWitnesses = List.unmodifiable(entryWitnesses),
       exitWitnesses = List.unmodifiable(exitWitnesses);

  static const maxAnchors = 16;
  static const maxPassages = 16;
  final String id;

  /// -1 denotes an unlinked visual-only start, never a navigation seam.
  final int leftSegment;
  int get rightSegment => leftSegment + 1;
  final List<OutdoorCoveredAnchor> anchors;
  final List<OutdoorPoint> entryWitnesses, exitWitnesses;
  final bool reverse, interrupted;

  bool get complete =>
      !interrupted &&
      anchors.length >= 2 &&
      anchors.last.action == OutdoorCoveredAction.exit &&
      anchors.every((a) => a.headingVerified);

  bool get structurallyValid =>
      OutdoorCoveredAnchor.validId(id) &&
      leftSegment >= -1 &&
      anchors.isNotEmpty &&
      anchors.length <= maxAnchors &&
      anchors.every((a) => a.valid) &&
      anchors.map((a) => a.id).toSet().length == anchors.length &&
      anchors.map((a) => a.viewId).toSet().length == anchors.length &&
      !anchors
          .take(anchors.length - 1)
          .any((a) => a.action == OutdoorCoveredAction.exit) &&
      [
        for (var i = 1; i < anchors.length; i++)
          anchors[i].capturedAt.isAfter(anchors[i - 1].capturedAt),
      ].every((ok) => ok) &&
      _validPair(entryWitnesses) &&
      _validPair(exitWitnesses) &&
      (entryWitnesses.isEmpty ||
          !entryWitnesses.last.time.isAfter(anchors.first.capturedAt)) &&
      (exitWitnesses.isEmpty ||
          anchors.last.action == OutdoorCoveredAction.exit &&
              exitWitnesses.first.time.isAfter(anchors.last.capturedAt));

  static bool _validPair(List<OutdoorPoint> points) =>
      points.isEmpty ||
      OutdoorGapJoin.validWitnessPair(points, points.first.coordinate);

  bool usableFor(OutdoorTrack track) {
    if (!complete ||
        !structurallyValid ||
        !track.hasGap ||
        leftSegment < 0 ||
        rightSegment >= track.originalSegmentCount ||
        !track.replayableSegmentIndices.contains(leftSegment) ||
        !track.replayableSegmentIndices.contains(rightSegment) ||
        track.gapRepairs.any((r) => r.leftSegment == leftSegment)) {
      return false;
    }
    final left = track.segments[leftSegment].last;
    final right = track.segments[rightSegment].first;
    final entry = reverse ? right : left;
    final exit = reverse ? left : right;
    return entry.accuracy <= OutdoorGapJoin.maxAccuracy &&
        exit.accuracy <= OutdoorGapJoin.maxAccuracy &&
        OutdoorGapJoin.validWitnessPair(entryWitnesses, entry.coordinate) &&
        OutdoorGapJoin.validWitnessPair(exitWitnesses, exit.coordinate) &&
        anchors.first.capturedAt.difference(entryWitnesses.last.time) <=
            const Duration(seconds: 12) &&
        exitWitnesses.first.time.difference(anchors.last.capturedAt) <=
            const Duration(seconds: 12) &&
        // A forward capture took place within this original recording. A
        // separately walked reverse can be recorded later, never synthesized.
        (reverse ||
            !entryWitnesses.last.time.isBefore(left.time) &&
                right.time == exitWitnesses.first.time &&
                right.coordinate.distanceTo(exitWitnesses.first.coordinate) <
                    0.001);
  }

  OutdoorCoveredPassage withExitWitnesses(Iterable<OutdoorPoint> witnesses) =>
      OutdoorCoveredPassage(
        id: id,
        leftSegment: leftSegment,
        anchors: anchors,
        entryWitnesses: entryWitnesses,
        exitWitnesses: witnesses,
        reverse: reverse,
        interrupted: interrupted,
      );

  Map<String, Object> toMap() => {
    'id': id,
    'leftSegment': leftSegment,
    'direction': reverse ? 'reverse' : 'forward',
    'interrupted': interrupted,
    'anchors': anchors.map((a) => a.toMap()).toList(),
    'entryWitnesses': entryWitnesses.map((p) => p.toMap()).toList(),
    'exitWitnesses': exitWitnesses.map((p) => p.toMap()).toList(),
  };

  factory OutdoorCoveredPassage.fromMap(Map value) {
    if (value['direction'] != 'forward' && value['direction'] != 'reverse') {
      throw const FormatException('Invalid covered passage direction');
    }
    return OutdoorCoveredPassage(
      id: value['id'] as String,
      leftSegment: value['leftSegment'] as int,
      anchors: (value['anchors'] as List).map(
        (a) => OutdoorCoveredAnchor.fromMap(a as Map),
      ),
      entryWitnesses: (value['entryWitnesses'] as List).map(
        (p) => OutdoorPoint.fromMap(p as List),
      ),
      exitWitnesses: (value['exitWitnesses'] as List).map(
        (p) => OutdoorPoint.fromMap(p as List),
      ),
      reverse: value['direction'] == 'reverse',
      interrupted: value['interrupted'] as bool,
    );
  }
}
