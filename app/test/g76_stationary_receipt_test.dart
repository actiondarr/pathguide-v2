import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

void main() {
  for (final knowsCount in [false, true]) {
    test(
      'G76 a still image can renew an existing straight cue only with the same observed step count: known=$knowsCount',
      () {
        final f = MallFork(), r = Replay(f)..toFork();
        r.see(f.book.approachViewId, 9);
        final walk = r.navigation.cue;
        expect(walk.kind, MallCueKind.following);
        for (var i = 1; i <= 12; i++) {
          r.see(
            f.book.approachViewId,
            knowsCount ? 9 : null,
            aligned: true,
            stationarySample: i.toDouble(),
          );
          r.navigation.tick(r.now);
        }
        expect(
          r.navigation.committedCueCurrentAt(walk, r.now),
          knowsCount,
          reason: 'A missing counter is not a measured unchanged counter',
        );
        if (knowsCount) {
          expect(r.navigation.cue.kind, MallCueKind.following);
        } else {
          expect(r.navigation.cue.direction, isNull);
          expect(r.navigation.cue.kind, isNot(MallCueKind.following));
        }
      },
    );
  }

  for (final scenario in [
    'fresh pair',
    'changed count',
    'expired',
    'duplicate sample',
  ]) {
    test(
      'G76 a returning counter is not retroactive walking evidence: $scenario',
      () {
        final f = MallFork(), r = Replay(f)..toFork();
        r.see(f.book.approachViewId, 9);
        final walk = r.navigation.cue;
        r.see(f.book.approachViewId, null, aligned: true, stationarySample: 1);
        expect(r.navigation.cue.kind, isNot(MallCueKind.following));
        expect(r.navigation.committedCueCurrentAt(walk, r.now), isFalse);
        if (scenario == 'expired') {
          r.now += const Duration(seconds: 7);
          r.navigation.tick(r.now);
        }
        final steps = scenario == 'changed count' ? 12 : 9;
        r.see(f.book.approachViewId, steps, aligned: true, stationarySample: 2);
        expect(
          r.navigation.cue.kind,
          isNot(MallCueKind.following),
          reason:
              'One returning count and image cannot revive the old decision',
        );
        r.see(
          f.book.approachViewId,
          steps,
          aligned: true,
          stationarySample: scenario == 'duplicate sample' ? 2 : 3,
        );
        expect(
          r.navigation.cue.kind == MallCueKind.following,
          scenario == 'fresh pair',
        );
        expect(r.navigation.anchorId, f.corridor.id);
        expect(r.navigation.cue.side, isNull);
      },
    );
  }
}
