import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  test('G76 negative-only receipt cannot grant a position, direction or positive floor vote', () {
    final f = MallFork();
    final nav = MallNavigation(
      f.map,
      startId: f.start.id,
      shopId: f.bookShop.id,
    );
    for (var i = 1; i <= 4; i++) {
      final at = Duration(milliseconds: i * 300);
      nav.observe(
        MallObservation(
          sequence: i,
          capturedAt: at,
          walkingSteps: 0,
          stationarySample: i.toDouble(),
          alignedEntranceView: f.start.viewId,
          negativeFloorOnly: true,
          text: ['G/F'],
          distances: {
            for (final v in nav.referenceIds) v: v == f.start.viewId ? 1 : 20,
          },
        ),
        now: at,
      );
      expect(nav.confirmedStart, isFalse);
      expect(nav.cue.direction, isNull);
    }
  });

  test('G76-4 waiting 5/7/10/15/30/35 seconds changes help only; never move on behalf of user', () {
    final f = MallFork(), r = Replay(f)..toFork();
    r.see(f.book.approachViewId, 9);
    final old = r.navigation.cue, anchor = r.navigation.anchorId;
    r.see(null, 9);
    for (final pair in [
      (5, MallRecoveryStep.initial),
      (7, MallRecoveryStep.clearCamera),
      (10, MallRecoveryStep.clearCamera),
      (15, MallRecoveryStep.retry),
      (30, MallRecoveryStep.askCompanion),
      (35, MallRecoveryStep.askCompanion),
    ]) {
      final now = r.now + Duration(seconds: pair.$1);
      r.navigation.tick(now);
      expect(r.navigation.recoveryStepAt(now), pair.$2);
      expect(r.navigation.cue.kind, MallCueKind.lost);
      expect(r.navigation.cue.direction, isNull);
      expect(r.navigation.committedCueCurrentAt(old, now), isFalse);
      expect(r.navigation.anchorId, anchor);
    }
  });

  for (final defect in [
    'aged',
    'shifted steps',
    'no motion count',
    'wrong layout',
    'rival',
    'other floor',
    'same sample',
  ]) {
    test('G76-4 a nearby saved approach cannot resume from $defect', () {
      final f = MallFork(), r = Replay(f)..toFork();
      r.see(f.book.approachViewId, 9);
      r.see(null, 9);
      if (defect == 'aged') r.now += const Duration(seconds: 6);
      for (var i = 0; i < 2; i++) {
        r.see(
          f.book.approachViewId,
          defect == 'no motion count'
              ? null
              : defect == 'shifted steps'
              ? 12
              : 9,
          aligned: defect != 'wrong layout',
          stationarySample: defect == 'same sample' ? 1 : i.toDouble(),
          text: defect == 'other floor' ? ['L9'] : [],
          competesWith: defect == 'rival' ? f.glasses.approachViewId : null,
        );
        expect(r.navigation.cue.direction, isNull);
        expect(r.navigation.cue.kind, isNot(MallCueKind.following));
        expect(r.navigation.cue.side, isNull);
      }
    });
  }

  test('G76-4 same floor search exposes a candidate only; no unproven shortcut or reopening', () {
    final f = MallFork(alternateRoute: true), r = Replay(f);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    r.navigation.seekPosition(now: r.now);
    r.see(f.book.approachViewId, 0);
    expect(r.navigation.recoveryCandidate, MallRecoveryCandidate.sameFloor);
    r.see(f.corridor.endViewId, 0);
    expect(r.navigation.recoveryCandidate, MallRecoveryCandidate.nextAnchor);
    r.see(f.corridor.approachViewId, 0, competesWith: f.book.approachViewId);
    expect(r.navigation.recoveryCandidate, isNull);
    r.see(f.corridor.approachViewId, 0);
    expect(
      r.navigation.recoveryCandidate,
      MallRecoveryCandidate.currentPassage,
    );
    expect(r.navigation.cue.direction, isNull);
  });

  test('G76-4 another direction-specific route beyond a missing fork cannot snap to the shop', () {
    final f = MallFork(alternateRoute: true), r = Replay(f);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    r.navigation.seekPosition(now: r.now);
    // Both views are real and unambiguous. The leg is still NOT connected
    // to this start without first traversing the intermediate fork.
    r.see(f.book.approachViewId, 3);
    r.see(f.book.endViewId, 6, aligned: true, stationarySample: 1);
    r.see(f.book.endViewId, 6, aligned: true, stationarySample: 2);
    expect(r.navigation.anchorId, f.start.id);
    expect(r.navigation.cue.side, isNull);
    expect(r.navigation.cue.direction, isNull);
    expect(r.navigation.cue.kind, isNot(MallCueKind.arrived));
  });

  test('G76-4 brief obstruction on a verified approach: two fresh still aligned views can resume without a step', () {
    final f = MallFork(), r = Replay(f)..toFork();
    final n = r.navigation;
    r.see(f.book.approachViewId, 9);
    final active = n.cue;
    expect(active.kind, MallCueKind.following);
    r.see(null, 9);
    expect(n.committedCueCurrentAt(active, r.now), isFalse);
    r.see(f.book.approachViewId, 9, aligned: true, stationarySample: 1);
    expect(n.cue.kind, isNot(MallCueKind.following));
    r.see(f.book.approachViewId, 9, aligned: true, stationarySample: 2);
    expect(n.cue.kind, MallCueKind.following);
    expect(n.anchorId, f.corridor.id);
    expect(n.cue.side, isNull);
  });

  test(
    'G76-4 a later pose cannot borrow a return direction from the old fork',
    () {
      final f = MallFork(), r = Replay(f)..toFork();
      r.see(f.book.approachViewId, 9);
      r.see(null, 9);
      for (var i = 0; i < 6; i++) {
        r.see(
          f.corridor.endViewId,
          9,
          aligned: true,
          stationarySample: i.toDouble(),
        );
        expect(r.navigation.cue.direction, isNull);
      }
    },
  );
}
