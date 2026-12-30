import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  for (final steps in <int?>[7, 5, 0, null]) {
    for (final action in ['pause', 'replan', 'expired', 'floor', 'approach']) {
      test('turn continuity 6 -> $steps, $action', () {
        final f = MallFork(), r = Replay(f)..toFork();
        final nav = r.navigation, old = nav.cue;
        if (action == 'expired') {
          r.now += const Duration(seconds: 6);
          nav.tick(r.now);
        }
        if (action == 'approach') r.see(f.book.approachViewId, 6);
        r.see(null, steps, text: action == 'floor' ? ['L9'] : []);
        expect(nav.committedCueCurrentAt(old, r.now), isFalse);
        expect(nav.cue.direction, isNull);
        if (action == 'pause') {
          nav.cameraPaused();
          nav.seekPosition(now: r.now, restartCamera: true);
        }
        if (action == 'replan') {
          expect(
            nav.beginReplan(
              f.map,
              destinationId: f.map.search('眼鏡舖').single.id,
              now: r.now,
            ),
            isTrue,
          );
        }
        // Even if the sensor returns to its old value, a repeated view
        // cannot supply the missing direction of approach.
        for (var i = 1; i <= 5; i++) {
          r.see(
            f.corridor.endViewId,
            6,
            aligned: true,
            stationarySample: i.toDouble(),
            text: ['G/F'],
          );
          expect(nav.cue.direction, isNull);
          expect(nav.committedCueCurrentAt(old, r.now), isFalse);
        }
      });
    }
  }

  test(
    'the same stationary turn can be renewed, then a legal passage followed',
    () {
      final f = MallFork(), r = Replay(f)..toFork();
      for (var i = 1; i <= 10; i++) {
        r.see(
          f.corridor.endViewId,
          6,
          aligned: true,
          stationarySample: i.toDouble(),
        );
        expect(r.navigation.cue.direction, MallDirection.right);
      }
      r.see(f.book.approachViewId, 8);
      expect(r.navigation.cue.kind, MallCueKind.following);
    },
  );

  test('new camera does not compare counts with a previous camera', () {
    final f = MallFork(), r = Replay(f)..toFork();
    r.navigation.cameraPaused();
    r.navigation.seekPosition(now: r.now, restartCamera: true);
    r.see(f.corridor.endViewId, 0, aligned: true, stationarySample: 1);
    expect(r.navigation.cue.direction, isNull);
    r.see(f.corridor.endViewId, 0, aligned: true, stationarySample: 2);
    expect(r.navigation.cue.direction, MallDirection.right);
  });

  test(
    'interrupted disputed door needs an independent new pair with a floor sign',
    () {
      final f = MallFork(), r = Replay(f)..toFork();
      r.see(f.book.approachViewId, 9);
      void door(double sample, List<String> text) {
        r.see(
          f.book.endViewId,
          12,
          aligned: true,
          stationarySample: sample,
          text: text,
        );
      }

      door(1, []);
      door(2, ['L9']);
      door(3, ['G/F']);
      r.navigation.cameraPaused();
      r.navigation.seekPosition(now: r.now, restartCamera: true);
      door(4, []);
      door(5, ['500', 'G']);
      door(6, []);
      expect(r.navigation.cue.side, isNull);
      door(7, ['地下']);
      expect(r.navigation.cue.side, isNull);
      door(8, []);
      expect(r.navigation.cue.kind, MallCueKind.arrived);
    },
  );
}
