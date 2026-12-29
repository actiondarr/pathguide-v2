import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'g111_multi_lift_engine_test.dart' show Walk, graph;
import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  for (final revoke in ['conflict', 'expiry', 'pause', 'explicit-recheck']) {
    test('G75 lift landing $revoke needs a fresh complete paired exit', () {
      final w = Walk(graph())..firstLift();
      final nav = w.nav;
      w.confirm('vExitA', 6, text: 'L1');
      final originalTurn = nav.cue;
      expect(originalTurn.direction, MallDirection.right);
      expect(nav.requiresFloorText, isTrue);
      expect(nav.committedCueCurrentAt(originalTurn, w.now), isTrue);
      switch (revoke) {
        case 'conflict':
          w.see(null, 6, still: true, text: 'L3');
        case 'expiry':
          w.now += const Duration(seconds: 6);
          nav.tick(w.now);
        case 'pause':
          nav.cameraPaused();
          nav.seekPosition(now: w.now);
        case 'explicit-recheck':
          nav.seekPosition(now: w.now);
      }
      expect(nav.checkingLift, isTrue);
      expect(nav.cue.direction, isNull);
      expect(nav.committedCueCurrentAt(originalTurn, w.now), isFalse);
      // Wrong sign, no sign, motion, wrong layout and ambiguity all fail.
      w.confirm('vExitA', 6, text: 'L3');
      w.confirm('vExitA', 6);
      w.see('vExitA', 6, text: 'L1');
      w.see('vExitA', 6, still: true, text: 'L1', aligned: false);
      w.see('vExitA', 6, still: true, text: 'L1', rival: 'vExitB');
      expect(nav.cue.direction, isNull);
      // One old witness or two changed steps cannot release the exit.
      w.see('vExitA', 6, still: true, text: 'L1');
      w.now += const Duration(milliseconds: 2001);
      w.see('vExitA', 6, still: true, text: 'L1');
      expect(nav.cue.direction, isNull);
      w.see('vExitA', 7, still: true, text: 'L1');
      expect(nav.cue.direction, isNull);
      // Only the fresh independent aligned pair with matching floor,
      // stationary samples and unchanged walking count reacquires the exit.
      w.see('vExitA', 7, still: true, text: 'L1');
      expect(nav.cue.direction, MallDirection.right);
      expect(nav.checkingLift, isFalse);
      expect(nav.anchorId, 'exitA');
      expect(nav.committedCueCurrentAt(nav.cue, w.now), isTrue);
      w.see('oneApproach', 10);
      expect(nav.cue.kind, MallCueKind.following);
      w.see('oneEnd', 13);
      expect(nav.liftTargetFloorId, 'three');
      w.confirm('vExitB', 13, text: 'L3');
      expect(nav.cue.direction, MallDirection.left);
      expect(nav.anchorId, 'exitB');
    });
  }

  test(
    'G75 replan from confirmed landing cannot skip the paired exit proof',
    () {
      final w = Walk(graph())..firstLift();
      w.confirm('vExitA', 6, text: 'L1');
      final nav = w.nav;
      // The actual destination picker pauses camera guidance first.
      nav.cameraPaused();
      expect(
        nav.beginReplan(nav.effectiveMap, destinationId: 'shop1', now: w.now),
        isTrue,
      );
      w.confirm('vExitA', 6); // No current floor sign.
      expect(nav.shopId, 'shop3');
      expect(nav.pendingShopId, 'shop1');
      expect(nav.cue.direction, isNull);
      w.see('vExitA', 6, still: true, text: 'L3');
      w.see('vExitA', 6, still: true, text: 'L1');
      expect(nav.cue.direction, isNull);
      w.see('vExitA', 6, still: true, text: 'L1');
      expect(nav.shopId, 'shop1');
      expect(nav.pendingShopId, isNull);
      expect(nav.cue.direction, MallDirection.left);
    },
  );

  test('G75 a moving same landing photo does not renew the old turn lease', () {
    final w = Walk(graph())..firstLift();
    w.confirm('vExitA', 6, text: 'L1');
    final nav = w.nav;
    final turn = nav.cue;
    for (var i = 0; i < 12; i++) {
      w.see('vExitA', 6 + i, text: 'L1');
    }
    expect(nav.committedCueCurrentAt(turn, w.now), isFalse);
    expect(nav.cue.direction, isNull);
    expect(nav.checkingLift, isTrue);
  });

  for (final noMatch in [false, true]) {
    test(
      'G75 arrival contradiction revokes door side and receipt noMatch=$noMatch',
      () {
        final f = MallFork();
        final r = Replay(f)..toFork();
        final nav = r.navigation;
        r.see(f.book.approachViewId, 8);
        r.see(f.book.endViewId, 12, stationarySample: 1, aligned: true);
        r.see(f.book.endViewId, 12, stationarySample: 2, aligned: true);
        final arrival = nav.cue;
        expect(arrival.kind, MallCueKind.arrived);
        expect(arrival.side, MallSide.right);
        r.see(
          noMatch ? null : f.book.endViewId,
          12,
          stationarySample: 3,
          aligned: !noMatch,
          text: ['L9'],
        );
        expect(nav.cue.kind, MallCueKind.checkingEntrance);
        expect(nav.cue.side, isNull);
        expect(nav.cue.direction, isNull);
        expect(nav.committedCueCurrentAt(arrival, r.now), isFalse);

        r.see(f.book.endViewId, 12, stationarySample: 4, aligned: false);
        r.see(
          f.book.endViewId,
          12,
          stationarySample: 5,
          aligned: true,
          competesWith: f.glasses.endViewId,
        );
        r.see(f.book.endViewId, 12, stationarySample: 6, aligned: true);
        expect(nav.cue.side, isNull);
        r.see(f.book.endViewId, 12, stationarySample: 7, aligned: true);
        expect(nav.cue.side, isNull);
        r.see(
          f.book.endViewId,
          12,
          stationarySample: 8,
          aligned: true,
          text: ['G/F'],
        );
        expect(nav.cue.side, isNull);
        r.see(f.book.endViewId, 12, stationarySample: 9, aligned: true);
        expect(nav.cue.side, MallSide.right);
        expect(nav.committedCueCurrentAt(nav.cue, r.now), isTrue);
      },
    );
  }

  test(
    'G75 explicit terminal recheck requests floor OCR for both witnesses',
    () {
      final f = MallFork();
      final r = Replay(f)..toFork();
      final nav = r.navigation;
      r.see(f.book.approachViewId, 8);
      r.see(f.book.endViewId, 12, stationarySample: 1, aligned: true);
      r.see(f.book.endViewId, 12, stationarySample: 2, aligned: true);
      nav.seekPosition(now: r.now);
      expect(nav.requiresFloorText, isTrue);
      r.see(
        f.book.endViewId,
        12,
        stationarySample: 3,
        aligned: true,
        text: ['L9'],
      );
      expect(nav.cue.side, isNull);
      expect(nav.requiresFloorText, isTrue);
      r.see(f.book.endViewId, 12, stationarySample: 4, aligned: true);
      expect(nav.cue.side, isNull);
      r.see(f.book.endViewId, 12, stationarySample: 5, aligned: true);
      expect(nav.cue.side, isNull);
      r.see(
        f.book.endViewId,
        12,
        stationarySample: 6,
        aligned: true,
        text: ['G/F'],
      );
      expect(nav.cue.side, isNull);
      r.see(f.book.endViewId, 12, stationarySample: 7, aligned: true);
      expect(nav.cue.side, MallSide.right);
    },
  );

  test('G75 planned approach keeps positive guidance during genuine wait without inventing movement', () {
    final f = MallFork();
    final r = Replay(f)..toFork();
    final nav = r.navigation;
    r.see(f.book.approachViewId, 8);
    expect(nav.cue.kind, MallCueKind.following);
    expect(nav.cue.direction, isNull);
    for (var i = 0; i < 12; i++) {
      r.see(f.book.approachViewId, 8, stationarySample: i.toDouble());
      expect(nav.cue.kind, MallCueKind.following);
      expect(nav.lastConfirmed?.name, 'KFC 分叉');
      expect(nav.cue.side, isNull);
    }
    // Progress has never been counted by waiting. An end photo while still
    // at the same walking count cannot authorize door arrival.
    r.see(f.book.endViewId, 8, stationarySample: 13, aligned: true);
    r.see(f.book.endViewId, 8, stationarySample: 14, aligned: true);
    expect(nav.cue.side, isNull);
    expect(nav.cue.kind, isNot(MallCueKind.arrived));

    // A separate walk demonstrates that the renewed approach remains usable
    // for an actual subsequent confirmed walk and two aligned door witnesses.
    final legal = Replay(f)..toFork();
    legal.see(f.book.approachViewId, 8);
    for (var i = 0; i < 12; i++) {
      legal.see(f.book.approachViewId, 8, stationarySample: i.toDouble());
    }
    legal.see(f.book.endViewId, 12, stationarySample: 13, aligned: true);
    expect(legal.navigation.cue.side, isNull);
    legal.see(f.book.endViewId, 12, stationarySample: 14, aligned: true);
    expect(legal.navigation.cue.kind, MallCueKind.arrived);
    expect(legal.navigation.cue.side, MallSide.right);
  });

  test('G75 same approach cannot manufacture walking; ambiguity and no match revoke forward cue', () {
    final f = MallFork();
    final r = Replay(f)..toFork();
    final nav = r.navigation;
    r.see(f.book.approachViewId, 6);
    for (var i = 0; i < 8; i++) {
      r.see(f.book.approachViewId, 8 + i, stationarySample: i.toDouble());
      expect(nav.cue.kind, isNot(MallCueKind.following));
    }
    expect(nav.cue.direction, isNull);
    final legal = Replay(f)..toFork();
    legal.see(f.book.approachViewId, 8);
    final forward = legal.navigation.cue;
    expect(forward.kind, MallCueKind.following);
    legal.see(null, 8, stationarySample: 1);
    expect(legal.navigation.committedCueCurrentAt(forward, legal.now), isFalse);
    expect(legal.navigation.cue.kind, MallCueKind.lost);
    final ambiguous = Replay(f)..toFork();
    ambiguous.see(f.book.approachViewId, 8);
    ambiguous.see(
      f.book.approachViewId,
      8,
      competesWith: f.glasses.approachViewId,
    );
    expect(ambiguous.navigation.cue.kind, MallCueKind.lost);
  });
}
