import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_recorder.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'outdoor_route_fixtures.dart';

OutdoorPoint point(int time, int x, {double speed = 0}) =>
    OutdoorPoint(metres(x, 0), at(time), 3, speed);
OutdoorCoveredAnchor anchor(
  String id,
  int time, {
  OutdoorCoveredAction action = OutdoorCoveredAction.straight,
  bool heading = true,
}) => OutdoorCoveredAnchor(
  id: id,
  viewId: 'view-$id',
  name: id,
  level: 'Ground',
  facing: 'East',
  action: action,
  capturedAt: at(time),
  headingDegrees: heading ? 90 : null,
  headingSampledAt: heading ? at(time + 1) : null,
  headingBeforeDegrees: heading ? 90 : null,
  headingBeforeSampledAt: heading ? at(time - 1) : null,
);
OutdoorCoveredPassage passage({
  bool interrupted = false,
  bool heading = true,
  int endTime = 20,
  bool reverse = false,
}) => OutdoorCoveredPassage(
  id: 'p',
  leftSegment: 0,
  anchors: [
    anchor('entry', 9, heading: heading),
    anchor('exit', endTime, action: OutdoorCoveredAction.exit),
  ],
  entryWitnesses: [point(6, 20), point(7, 20)],
  exitWitnesses: [point(21, 60), point(22, 60)],
  interrupted: interrupted,
  reverse: reverse,
);
OutdoorTrack trackWith([List<OutdoorCoveredPassage> passages = const []]) =>
    OutdoorTrack(
      segments: [
        [point(0, 0), point(3, 10), point(6, 20)],
        [point(21, 60), point(25, 70), point(28, 80)],
      ],
      marks: const [],
      speeds: const [],
      elapsed: elapsed(28),
      hasGap: true,
      atCapacity: false,
      coveredPassages: passages,
    );
RouteDocument doc(
  OutdoorTrack track, {
  List<CapturedRouteView> views = const [],
}) => RouteDocument(
  id: 'route',
  name: 'Covered test',
  buildingId: 'outdoor',
  nodes: const [],
  edges: const [],
  source: RouteContentSource.outdoor,
  outdoor: track,
  views: views,
  featureRevision: views.isEmpty ? 'p0-synthetic-v1' : 'vision-featureprint-v1',
  preprocessRevision: views.isEmpty ? 'none-synthetic' : 'upright-jpeg-v1',
);
CapturedRouteView view(
  OutdoorCoveredAnchor a,
  int n, {
  String routeId = 'route',
  String? owner,
}) => CapturedRouteView(
  nodeId: owner ?? a.id,
  viewId: a.viewId,
  imageSha: '$n' * 64,
  imageBytes: 100,
  width: 64,
  height: 64,
  savedAtUtc: a.capturedAt.toIso8601String(),
  observation: {
    'routeId': routeId,
    'routeVersion': 1,
    'session': 's',
    'generation': 1,
    'sequence': n,
    'clockEpoch': 'c',
    'captureClockId': 'avcapture-session-c',
    'clockMapping': 'coremedia-host',
    'source': 'avfoundation-back-wide',
    'profile': 'route-camera-engineering-v1',
    'walkingValidated': false,
    'mirrored': false,
    'rotationDegrees': 90,
    'capturedHostSeconds': n * 10.0,
    'stationaryHostSeconds': n * 10.0 - 0.1,
    'cameraHealth': 'clear',
    'viewEpoch': 1,
  },
  featureSha: '${n + 2}' * 64,
  featureBytes: 3,
);
void main() {
  test('legacy schema9 retains exact GPS-only serialization; visual schema11 owns ordered provenance', () {
    final legacy = doc(trackWith());
    expect(legacy.toMap()['schemaVersion'], 9);
    expect(legacy.toMap().containsKey('views'), isFalse);
    expect(legacy.outdoor!.toMap().containsKey('coveredPassages'), isFalse);
    expect(RouteDocument.fromMap(legacy.toMap()).toMap(), legacy.toMap());
    final p = passage(), track = trackWith([p]);
    expect(p.usableFor(track), isTrue);
    final refs = [view(p.anchors[0], 1), view(p.anchors[1], 2)];
    final hybrid = doc(track, views: refs);
    expect(hybrid.toMap()['schemaVersion'], 11);
    expect(RouteDocument.fromMap(hybrid.toMap()).toMap(), hybrid.toMap());
    expect(() => doc(track, views: []), throwsA(isA<RouteStoreFailure>()));
    expect(
      () => doc(
        track,
        views: [
          view(p.anchors[0], 1, routeId: 'wrong'),
          refs[1],
        ],
      ),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(
      () => doc(
        track,
        views: [
          view(p.anchors[0], 1, owner: 'wrong'),
          refs[1],
        ],
      ),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(
      () => doc(track, views: [view(p.anchors[0], 2), view(p.anchors[1], 1)]),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(
      () => RouteDocument.fromMap({...hybrid.toMap(), 'schemaVersion': 9}),
      throwsA(isA<RouteStoreFailure>()),
    );
  });
  test('incomplete, interrupted, missing heading, wrong reverse witnesses never promote a gap', () {
    for (final p in [
      passage(interrupted: true),
      passage(heading: false),
      passage(reverse: true),
    ]) {
      final track = trackWith([p]);
      expect(p.usableFor(track), isFalse);
      expect(track.replayableSegmentIndices, [0, 1]);
      expect(track.hasVerifiedTraversalJoin(0, 1), isFalse);
      expect(track.distance, closeTo(40, 0.05));
    }
    final reversed = OutdoorCoveredPassage(
      id: 'reverse',
      leftSegment: 0,
      reverse: true,
      anchors: [
        anchor('r-entry', 39),
        anchor('r-exit', 50, action: OutdoorCoveredAction.exit),
      ],
      entryWitnesses: [point(36, 60), point(37, 60)],
      exitWitnesses: [point(51, 20), point(52, 20)],
    );
    expect(reversed.usableFor(trackWith([reversed])), isTrue);
  });
  test('permission loss invalidates pending covered exit witness and next real GPS remains a gap', () {
    final r = OutdoorRecorder();
    for (final (t, x) in [(0, 0), (3, 6), (6, 12), (9, 18), (12, 24)]) {
      r.fix(fix(t, x, 0), elapsed(t), at(t));
    }
    r.beginCovered(elapsed(13));
    final p = OutdoorCoveredPassage(
      id: 'permission',
      leftSegment: r.coveredLeftSegment,
      anchors: [
        anchor('entry', 14),
        anchor('exit', 18, action: OutdoorCoveredAction.exit),
      ],
      entryWitnesses: const [],
      exitWitnesses: const [],
    );
    r.endCovered(p);
    r.fix(fix(19, 60, 0, speed: 0), elapsed(19), at(19));
    r.unavailable(permission: true);
    r.fix(fix(20, 60, 0, speed: 0), elapsed(20), at(20));
    r.fix(fix(23, 66, 0), elapsed(23), at(23));
    final saved = r.finish(elapsed(23));
    expect(saved.coveredPassages.single.exitWitnesses, isEmpty);
    expect(saved.coveredPassages.single.usableFor(saved), isFalse);
    expect(saved.hasGap, isTrue);
  });
  test('entry GPS pair expires only beyond 12000 ms on the capture clock', () {
    final recorder = OutdoorRecorder();
    for (final (t, x) in [(0, 0), (3, 6), (6, 12), (9, 18), (12, 24)]) {
      recorder.fix(fix(t, x, 0), elapsed(t), at(t));
    }
    for (final t in [15, 17]) {
      recorder.fix(fix(t, 24, 0, speed: 0), elapsed(t), at(t));
    }
    recorder.beginCovered(elapsed(18));
    final limit = at(29);
    expect(recorder.entryWitnesses(limit).map((p) => p.time), [at(15), at(17)]);
    expect(recorder.entryWitnesses(limit.add(const Duration(milliseconds: 1))), isEmpty);
  });
  test('GPS unavailable before entrance preserves real visual evidence without fabricated seam', () {
    for (final hadGps in [false, true]) {
      final recorder = OutdoorRecorder();
      if (hadGps) {
        for (final (t, x) in [(0, 0), (3, 6), (6, 12), (9, 18), (12, 24)]) {
          recorder.fix(fix(t, x, 0), elapsed(t), at(t));
        }
      }
      // Arrived under the bridge before the user explicitly opens capture:
      // no current verified coordinate and no fresh stationary entry pair.
      recorder.fix(fix(15, 30, 0, accuracy: 25), elapsed(15), at(15));
      recorder.beginCovered(elapsed(16));
      expect(recorder.entryWitnesses(at(17)), isEmpty);
      final left = recorder.coveredLeftSegment;
      expect(left, hadGps ? 0 : -1);
      final recorded = OutdoorCoveredPassage(
        id: 'weak-start',
        leftSegment: left,
        anchors: [
          anchor('entrance', 17),
          anchor('actual-exit', 22, action: OutdoorCoveredAction.exit),
        ],
        entryWitnesses: const [],
        exitWitnesses: const [],
      );
      recorder.endCovered(recorded);
      recorder.fix(fix(23, 60, 0, speed: 0), elapsed(23), at(23));
      recorder.fix(fix(24, 60, 0, speed: 0), elapsed(24), at(24));
      for (final (t, x) in [(27, 66), (30, 72), (33, 78), (36, 84)]) {
        recorder.fix(fix(t, x, 0), elapsed(t), at(t));
      }
      final result = recorder.finish(elapsed(36));
      expect(result.coveredPassages.single.anchors.map((a) => a.id), [
        'entrance',
        'actual-exit',
      ]);
      expect(result.coveredPassages.single.usableFor(result), isFalse);
      expect(result.coveredPassages.single.entryWitnesses, isEmpty);
      expect(result.hasGap, isTrue);
      expect(result.draftReason, OutdoorDraftReason.gap);
      expect(result.partiallyReplayable, isTrue);
      expect(result.segments.length, hadGps ? 2 : 1);
      expect(
        result.segments
            .expand((s) => s)
            .every((p) => p.coordinate.distanceTo(metres(30, 0)) > 1),
        isTrue,
      );
      expect(
        result.segments.last.first.coordinate.distanceTo(metres(60, 0)),
        lessThan(0.001),
      );
      expect(result.gapRepairs, isEmpty);
    }
  });
}
