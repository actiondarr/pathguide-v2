import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_recording.dart';

import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  for (final n in [6, 30]) {
    test('G76-1 wrong-floor wins over $n perfect approach matches', () {
      final f = MallFork();
      final r = Replay(f)..toFork();
      r.see(f.book.approachViewId, 8);
      final old = r.navigation.cue;
      expect(old.kind, MallCueKind.following);
      for (var i = 0; i < n; i++) {
        r.see(
          f.book.approachViewId,
          8,
          aligned: true,
          stationarySample: i.toDouble(),
          text: ['L9'],
        );
        expect(r.navigation.cue.hold, MallHoldReason.floorConflict);
        expect(r.navigation.committedCueCurrentAt(old, r.now), isFalse);
        expect(r.navigation.cue.direction, isNull);
        expect(r.navigation.cue.side, isNull);
      }
      for (var i = 0; i < 8; i++) {
        r.see(
          f.corridor.endViewId,
          8,
          aligned: true,
          stationarySample: 31 + i.toDouble(),
        );
        expect(
          r.navigation.cue.direction,
          isNull,
          reason: 'No fresh floor sign',
        );
        expect(r.navigation.committedCueCurrentAt(old, r.now), isFalse);
      }
    });
  }

  test('G76-1 floor recovery requires fresh floor and two aligned poses, not digits', () {
    final f = MallFork();
    final r = Replay(f)..toFork();
    final nav = r.navigation;
    r.see(null, 6, text: ['L9']);
    for (var i = 0; i < 6; i++) {
      r.see(
        f.corridor.endViewId,
        6,
        aligned: true,
        stationarySample: i.toDouble(),
        text: ['309', '199.90', 'SHOP 102', 'HK\$50'],
      );
      expect(nav.cue.direction, isNull);
    }
    r.see(
      f.corridor.endViewId,
      6,
      aligned: false,
      stationarySample: 7,
      text: ['G/F'],
    );
    r.see(
      f.corridor.endViewId,
      6,
      aligned: true,
      stationarySample: 8,
      text: ['G/F'],
    );
    expect(nav.cue.direction, isNull);
    r.see(f.corridor.endViewId, 6, aligned: true, stationarySample: 9);
    expect(nav.cue.direction, MallDirection.right);
    final ordinary = Replay(f)..toFork();
    ordinary.see(f.book.approachViewId, 8, text: ['Shop 309', 'HK\$199']);
    expect(ordinary.navigation.cue.kind, MallCueKind.following);
  });

  test('G76-2 returning to the old fork: 100 still poses cannot reconstruct arrival direction', () {
    final f = MallFork(), r = Replay(f)..toFork();
    final turn = r.navigation.cue;
    r.see(f.book.approachViewId, 9);
    final forward = r.navigation.cue;
    for (var i = 0; i < 100; i++) {
      r.see(
        f.corridor.endViewId,
        9,
        aligned: true,
        stationarySample: i.toDouble(),
        text: ['G/F'],
      );
      expect(r.navigation.cue.direction, isNull);
      expect(r.navigation.cue.kind, isNot(MallCueKind.following));
      expect(r.navigation.committedCueCurrentAt(turn, r.now), isFalse);
      expect(r.navigation.committedCueCurrentAt(forward, r.now), isFalse);
      expect(r.navigation.anchorId, f.corridor.id);
    }
    // An actually observed direction-specific approach, real displacement,
    // and two fresh aligned end views are distinct from staying at the fork.
    r.see(f.corridor.approachViewId, 9);
    r.see(f.corridor.endViewId, 12, aligned: true, stationarySample: 102);
    expect(r.navigation.cue.direction, isNull);
    r.see(f.corridor.endViewId, 12, aligned: true, stationarySample: 103);
    expect(r.navigation.cue.direction, MallDirection.right);
  });

  for (final n in [3, 10]) {
    for (final lastTurn in [MallDirection.left, MallDirection.right]) {
      test(
        'G76-3 $n single straight anchors then ${lastTurn.name}; no extra step while stopped',
        () {
          final rec = MallRecording(
            id: 'mall',
            name: 'synthetic',
            floor: MallFork.floor,
          );
          var sequence = 0;
          final start = rec.recordStart(
            name: 'start',
            facing: 'hall',
            capture: mallCapture('mall', ++sequence),
          );
          final edges = <MallSegment>[];
          for (var i = 0; i <= n; i++) {
            rec.beginSegment(i == n ? lastTurn : MallDirection.straight);
            rec.recordApproach(mallCapture('mall', ++sequence));
            edges.add(
              rec.finishSegment(
                name: 'point $i',
                capture: mallCapture('mall', ++sequence),
              ),
            );
          }
          rec.beginSegment(MallDirection.straight);
          rec.recordApproach(mallCapture('mall', ++sequence));
          final door = rec.finishSegment(
            name: 'door',
            capture: mallCapture('mall', ++sequence),
            door: const MallDoorDetails(name: 'shop', side: MallSide.left),
          );
          final map = rec.build();
          final nav = MallNavigation(
            map,
            startId: start.id,
            shopId: map.search('shop').single.id,
          );
          int sec = 0;
          void frame(
            String? view,
            int steps, {
            bool still = false,
            bool aligned = false,
          }) {
            final now = Duration(seconds: ++sec);
            nav.observe(
              MallObservation(
                sequence: sec,
                capturedAt: now,
                walkingSteps: steps,
                stationarySample: still ? sec.toDouble() : null,
                alignedEntranceView: aligned ? view : null,
                distances: {
                  for (final v in nav.referenceIds) v: v == view ? 2 : 20,
                },
              ),
              now: now,
            );
          }

          frame(start.viewId, 0);
          frame(start.viewId, 0);
          var steps = 0;
          for (var i = 0; i < edges.length; i++) {
            final e = edges[i];
            frame(e.approachViewId, steps += 3);
            if (i == n - 1) expect(nav.cue.direction, lastTurn);
            frame(e.endViewId, steps += 3, still: true);
            if (i == n - 1) {
              expect(nav.cue.kind, MallCueKind.turn);
              expect(nav.cue.direction, lastTurn);
            } else {
              expect(nav.cue.kind, MallCueKind.following);
            }
            if (i == 0) {
              final fresh = nav.cue;
              for (var t = 1; t <= 35; t++) {
                frame(e.endViewId, steps, still: true);
                if ([5, 10, 15, 30, 35].contains(t)) {
                  expect(nav.cue.kind, MallCueKind.following);
                  expect(
                    nav.committedCueCurrentAt(fresh, Duration(seconds: sec)),
                    isTrue,
                  );
                  expect(nav.anchorId, e.id);
                }
              }
            }
          }
          frame(door.approachViewId, steps += 3);
          frame(door.endViewId, steps += 3, still: true, aligned: true);
          expect(nav.cue.side, isNull);
          frame(door.endViewId, steps, still: true, aligned: true);
          expect(nav.cue.kind, MallCueKind.arrived);
        },
      );
    }
  }
}
