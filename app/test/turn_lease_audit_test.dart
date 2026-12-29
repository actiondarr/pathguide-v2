import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  test('unmatched frame with no step reading interrupts the turn', () {
    final f = MallFork(), r = Replay(f)..toFork();
    final old = r.navigation.cue;
    r.see(null, null);
    expect(r.navigation.cue.direction, isNull);
    expect(r.navigation.committedCueCurrentAt(old, r.now), isFalse);
  });
  for (final mode in [
    'expired-then-walk',
    'known-departure',
    'blank-then-still',
    'blank-then-wrong-pose',
    'same-while-moving',
    'still-control',
  ]) {
    test('turn lease $mode', () {
      final f = MallFork(), r = Replay(f)..toFork();
      final nav = r.navigation, old = nav.cue;
      if (mode == 'expired-then-walk') {
        r.now += const Duration(seconds: 6);
        nav.tick(r.now);
        expect(nav.committedCueCurrentAt(old, r.now), isFalse);
        r.see(null, 9);
      }
      if (mode == 'known-departure') r.see(f.book.approachViewId, 9);
      if (mode.startsWith('blank')) {
        r.see(null, 9);
        expect(nav.committedCueCurrentAt(old, r.now), isFalse);
      }
      int authorized = 0, originals = 0;
      for (int i = 1; i <= 100; i++) {
        final moving = mode == 'same-while-moving';
        final steps = moving ? 6 + i : (mode == 'still-control' ? 6 : 9);
        r.see(
          f.corridor.endViewId,
          steps,
          aligned: !moving && mode != 'blank-then-wrong-pose',
          stationarySample: moving ? null : i.toDouble(),
        );
        nav.tick(r.now);
        if (nav.cue.direction != null &&
            nav.committedCueCurrentAt(nav.cue, r.now)) {
          authorized++;
        }
        if (nav.committedCueCurrentAt(old, r.now)) originals++;
      }
      debugPrintSynchronously(
        '$mode with direction=$authorized original=$originals kind=${nav.cue.kind} elapsed=${r.now.inSeconds}',
      );
      expect(authorized, mode == 'still-control' ? 100 : 0);
      expect(originals, mode == 'still-control' ? 100 : 0);
    });
  }
}
