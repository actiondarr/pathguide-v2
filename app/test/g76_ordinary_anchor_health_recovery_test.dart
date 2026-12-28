import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'straight_test.dart' show Replay;
import 'support/straight_fixture.dart';

void main() {
  for (final scenario in [
    'health clear',
    'new camera scope',
    'no face proof',
    'moving not stationary',
    'missing count',
    'changed step count',
    'duplicate motion sample',
    'first stale image',
    'wrong floor',
    'rival',
    'background before second',
    'unmatched after first',
    'missing then known count',
  ]) {
    test('G76 D11 D17 known ordinary endpoint recheck: $scenario', () {
      final f = StraightFork(), r = Replay(f);
      r.see(f.start.viewId, 0);
      r.see(f.start.viewId, 0);
      r.see(f.corridor.approachViewId, 3);
      r.see(f.corridor.endViewId, 6);
      final n = r.navigation, old = r.navigation.cue;
      expect(old.kind, MallCueKind.following);
      expect(n.anchorId, f.corridor.id);
      n.cameraPaused();
      n.seekPosition(now: r.now, restartCamera: scenario == 'new camera scope');
      final count = scenario == 'new camera scope' ? 0 : 6;
      expect(n.committedCueCurrentAt(old, r.now), isFalse);
      final good = scenario == 'health clear' || scenario == 'new camera scope';
      for (var i = 1; i <= 2; i++) {
        if (i == 2 && scenario == 'background before second') {
          n.cameraPaused();
          n.seekPosition(now: r.now, restartCamera: true);
        }
        if (i == 2 && scenario == 'unmatched after first') {
          r.see(null, count);
        }
        r.see(
          f.corridor.endViewId,
          scenario == 'missing count' ||
                  (scenario == 'missing then known count' && i == 1)
              ? null
              : scenario == 'changed step count'
              ? count + i
              : count,
          aligned: scenario != 'no face proof',
          stationarySample: scenario == 'moving not stationary'
              ? null
              : scenario == 'duplicate motion sample'
              ? 1
              : i.toDouble(),
          age: scenario == 'first stale image' && i == 1
              ? const Duration(seconds: 3)
              : Duration.zero,
          text: scenario == 'wrong floor' ? ['L9'] : [],
          competesWith: scenario == 'rival' ? f.book.endViewId : null,
        );
        expect(n.anchorId, f.corridor.id);
        expect(n.cue.side, isNull);
        if (i == 1 || !good) {
          expect(n.cue.direction, isNull);
          expect(
            n.cue.kind,
            isNot(anyOf(MallCueKind.following, MallCueKind.recovered)),
          );
          expect(n.committedCueCurrentAt(n.cue, r.now), isFalse);
        }
      }
      if (good) {
        expect(
          n.cue.kind,
          MallCueKind.following,
          reason: 'Fresh matching and facing already identified an ordinary straight-only position; give an action, not status only',
        );
        // Subsequent real movement must prove the path; no unauthorized steps.
        r.see(f.book.approachViewId, count + 3);
        r.see(f.book.endViewId, count + 6, aligned: true, stationarySample: 3);
        expect(n.cue.kind, isNot(MallCueKind.arrived));
        r.see(f.book.endViewId, count + 6, aligned: true, stationarySample: 4);
        expect(n.cue.kind, MallCueKind.arrived);
      }
    });
  }
}
