import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';

import 'outdoor_route_fixtures.dart';

void main() {
  for (final overlap in [false, true]) {
    test('covered GPS seam with coordinate rival=$overlap', () {
      OutdoorPoint point(int x, int t, [double speed = 0]) =>
          OutdoorPoint(metres(x, 0), at(t), 3, speed);
      final anchors = [
        OutdoorCoveredAnchor(
          id: 'entry',
          name: 'Bridge entry',
          level: 'Bridge',
          facing: 'East',
          viewId: 'entryView',
          action: OutdoorCoveredAction.straight,
          capturedAt: at(14),
          headingDegrees: 90,
          headingSampledAt: at(15),
          headingBeforeDegrees: 90,
          headingBeforeSampledAt: at(13),
        ),
        OutdoorCoveredAnchor(
          id: 'exit',
          name: 'Bridge exit',
          level: 'Bridge',
          facing: 'East',
          viewId: 'exitView',
          action: OutdoorCoveredAction.exit,
          capturedAt: at(35),
          headingDegrees: 90,
          headingSampledAt: at(36),
          headingBeforeDegrees: 90,
          headingBeforeSampledAt: at(34),
        ),
      ];
      final passage = OutdoorCoveredPassage(
        id: 'bridge',
        leftSegment: 0,
        anchors: anchors,
        entryWitnesses: [point(30, 11), point(30, 12)],
        exitWitnesses: [point(60, 40), point(60, 41)],
      );
      final track = OutdoorTrack(
        segments: [
          [point(0, 0, 1.4), point(15, 5, 1.4), point(30, 10, 1.4)],
          [point(60, 40), point(75, 45, 1.4), point(90, 50, 1.4)],
          if (overlap) [point(60, 60), point(75, 65, 1.4), point(90, 70, 1.4)],
        ],
        marks: [],
        speeds: [],
        elapsed: elapsed(overlap ? 70 : 50),
        hasGap: true,
        atCapacity: false,
        coveredPassages: [passage],
      );
      expect(passage.usableFor(track), true);
      final replay = OutdoorReplay(track);
      void walk(int t, int x, {double speed = 1.4, double accuracy = 3}) =>
          replay.fix(
            fix(
              t,
              x,
              0,
              course: 90,
              courseAccuracy: 4,
              speed: speed,
              accuracy: accuracy,
            ),
            elapsed(t),
            at(t),
          );
      walk(0, 0, speed: 0);
      walk(1, 2); // independent post-start measured course
      walk(3, 6);
      walk(6, 12);
      walk(9, 20);
      walk(12, 25);
      walk(15, 29);
      expect(replay.coveredInProgress, true);
      expect(replay.nextTurn, isNull);
      walk(18, 60, speed: 0);
      walk(20, 60, speed: 0);
      walk(23, 66);
      expect(replay.coveredInProgress, true);
      expect(replay.positionMatched, false);
      expect(
        replay.authorizeCoveredExit(
          elapsed(24),
          elapsed(21),
          elapsed(24),
          secondCapturedAtUtc: at(24),
        ),
        false,
      ); // fresh second cannot rescue stale first.
      walk(24, 60, speed: 0);
      expect(replay.coveredInProgress, true);
      walk(25, 60, speed: 0, accuracy: 12);
      expect(replay.coveredInProgress, true);
      expect(
        replay.authorizeCoveredExit(
          elapsed(26),
          elapsed(25),
          elapsed(26),
          secondCapturedAtUtc: at(26),
        ),
        true,
      );
      // Delayed GPS fix was sampled after first visual vote but BEFORE
      // the second vote; its recent delivery is not a valid witness.
      replay.fix(
        LocationFix(
          coordinate: metres(60, 0),
          accuracy: 3,
          sampledAt: at(25).add(const Duration(milliseconds: 500)),
          receivedAt: elapsed(26),
          speed: 0,
          speedAccuracy: 0.2,
          course: 90,
          ageSeconds: 0.5,
        ),
        elapsed(26),
        at(26),
      );
      walk(26, 60, speed: 0);
      expect(replay.coveredSeamVerified, false);
      expect(
        replay.authorizeCoveredExit(
          elapsed(27),
          elapsed(26),
          elapsed(27),
          secondCapturedAtUtc: at(27),
        ),
        false,
      ); // cannot replace a still-valid proof/witness pair.
      expect(
        replay.authorizeCoveredExit(
          elapsed(29),
          elapsed(28),
          elapsed(29),
          secondCapturedAtUtc: at(29),
        ),
        true,
      ); // original expires: the earlier witness cannot be reused.
      walk(29, 60, speed: 0);
      expect(replay.coveredSeamVerified, false);
      walk(30, 60, speed: 0);
      expect(replay.coveredInProgress, true);
      if (overlap) {
        expect(replay.coveredSeamVerified, false);
        expect(replay.positionMatched, false);
        walk(33, 66);
        expect(replay.positionMatched, false);
        expect(replay.coveredInProgress, true);
        expect(replay.nextTurn, isNull);
        return;
      }
      expect(replay.coveredSeamVerified, true);
      expect(replay.positionMatched, false);
      expect(replay.canConfirmEnd, false);
      walk(33, 66);
      expect(replay.positionMatched, false);
      expect(replay.nextTurn, isNull);
      walk(
        34,
        68,
      ); // second independently measured course AFTER the visual seam
      expect(replay.positionMatched, true);
      expect(replay.canConfirmEnd, false);
      expect(track.segments.length, 2);
      expect(
        track.segments[0].last.coordinate.distanceTo(metres(30, 0)),
        lessThan(0.001),
      );
      expect(
        track.segments[1].first.coordinate.distanceTo(metres(60, 0)),
        lessThan(0.001),
      );
    });
  }
}
