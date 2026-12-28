import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_map.dart';

import 'mall_navigation_test.dart' as fork_replay;
import 'straight_test.dart' as straight_replay;
import 'support/mall_fixture.dart';
import 'support/straight_fixture.dart' show StraightFork;

void main() {
  test('G76 next ordinary landmark: already walked while authorized, two still fresh aligned end views recover', () {
    final f = StraightFork(), r = straight_replay.Replay(f);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    r.see(f.corridor.approachViewId, 3);
    expect(r.navigation.cue.kind, MallCueKind.following);
    final old = r.navigation.cue;
    r.see(null, 6);
    expect(r.navigation.cue.kind, MallCueKind.lost);
    expect(r.navigation.committedCueCurrentAt(old, r.now), isFalse);
    r.see(f.corridor.endViewId, 6, aligned: true, stationarySample: 1);
    expect(r.navigation.cue.direction, isNull);
    expect(r.navigation.anchorId, f.start.id);
    r.see(f.corridor.endViewId, 6, aligned: true, stationarySample: 2);
    expect(r.navigation.anchorId, f.corridor.id);
    expect(r.navigation.cue.kind, MallCueKind.following);
    expect(r.navigation.cue.direction, isNull);
    expect(r.navigation.cue.side, isNull);
    r.see(f.book.approachViewId, 9);
    r.see(f.book.endViewId, 12, aligned: true, stationarySample: 3);
    expect(r.navigation.cue.kind, isNot(MallCueKind.arrived));
    r.see(f.book.endViewId, 12, aligned: true, stationarySample: 4);
    expect(r.navigation.cue.kind, MallCueKind.arrived);
  });
  test('G76 new ordinary-end recovery never replaces the distinct terminal door contract', () {
    final f = MallFork(), r = fork_replay.Replay(f)..toFork();
    r.see(f.book.approachViewId, 9);
    expect(r.navigation.cue.kind, MallCueKind.following);
    r.see(null, 12);
    for (var i = 1; i <= 2; i++) {
      r.see(
        f.book.endViewId,
        12,
        aligned: true,
        stationarySample: i.toDouble(),
      );
      expect(r.navigation.anchorId, f.corridor.id);
      expect(r.navigation.cue.kind, isNot(MallCueKind.arrived));
      expect(r.navigation.cue.side, isNull);
    }
  });
  for (final scenario in [
    'fresh pair',
    'exact five seconds and two steps',
    'old first witness',
    'six seconds',
    'one step',
    'steps after stop',
    'no movement',
    'stale',
    'ambiguous',
    'wrong floor',
    'unaligned',
    'repeated motion sample',
    'skipped junction',
    'camera pause',
    'changed route',
    'wrong sign first frame',
    'missing count',
    'additional blank',
  ]) {
    test('G76 next junction safe hold: $scenario', () {
      final f = MallFork(), r = fork_replay.Replay(f)..toApproach();
      final old = r.navigation.cue;
      final lostSteps = scenario == 'no movement'
          ? 3
          : scenario == 'one step'
          ? 4
          : scenario == 'exact five seconds and two steps'
          ? 5
          : scenario == 'missing count'
          ? null
          : 6;
      r.see(
        null,
        lostSteps,
        text: scenario == 'wrong sign first frame' ? ['L9'] : [],
      );
      // Walking count must NEVER be added in response to a stop action.
      // Only the deliberate adverse-input test below tries to add it later.
      if (scenario == 'no movement' || scenario == 'one step') {
        r.navigation.tick(r.now + const Duration(seconds: 6));
      }
      expect(r.navigation.committedCueCurrentAt(old, r.now), isFalse);
      final current = scenario == 'steps after stop' ? 9 : lostSteps;
      if (scenario == 'stale') {
        r.now += const Duration(seconds: 6);
        r.navigation.tick(r.now);
      }
      if (scenario == 'camera pause') r.navigation.cameraPaused();
      if (scenario == 'changed route') {
        expect(
          r.navigation.beginReplan(
            f.map,
            destinationId: f.map.search('眼鏡舖').single.id,
            now: r.now,
          ),
          isTrue,
        );
      }
      if (scenario == 'additional blank') r.see(null, lostSteps);
      final view = scenario == 'skipped junction'
          ? f.book.endViewId
          : f.corridor.endViewId;
      final shouldFinish =
          scenario == 'fresh pair' ||
          scenario == 'exact five seconds and two steps';
      for (var i = 1; i <= 2; i++) {
        if (scenario == 'exact five seconds and two steps' ||
            (scenario == 'six seconds' && i == 1)) {
          r.now += const Duration(seconds: 1);
        }
        if (scenario == 'old first witness' && i == 2) {
          r.now += const Duration(seconds: 2);
        }
        if (scenario == 'six seconds' && i == 2) {
          r.now += const Duration(seconds: 2);
        }
        r.see(
          view,
          current,
          aligned: scenario != 'unaligned',
          stationarySample: scenario == 'repeated motion sample'
              ? 1
              : i.toDouble(),
          text: scenario == 'wrong floor' ? ['L9'] : [],
          competesWith: scenario == 'ambiguous' ? f.book.approachViewId : null,
        );
        if (i == 1 || !shouldFinish) {
          expect(r.navigation.cue.direction, isNull);
          expect(r.navigation.anchorId, f.start.id);
          expect(r.navigation.cue.kind, isNot(MallCueKind.arrived));
        }
      }
      if (shouldFinish) {
        expect(r.navigation.anchorId, f.corridor.id);
        expect(r.navigation.cue.kind, MallCueKind.turn);
        expect(r.navigation.cue.direction, MallDirection.right);
      }
    });
  }
}
