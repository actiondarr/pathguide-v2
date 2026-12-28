// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_map.dart';

import 'support/straight_fixture.dart';

class Replay {
  Replay(this.fork, {String? start, String? shop, MallMap? map})
    : navigation = MallNavigation(
        map ?? fork.map,
        startId: start ?? fork.start.id,
        shopId: shop ?? fork.bookShop.id,
      );

  final StraightFork fork;
  final MallNavigation navigation;
  int _sequence = 0;
  Duration now = Duration.zero;

  void see(
    String? view,
    int? steps, {
    String? competesWith,
    Duration age = Duration.zero,
    int? sequence,
    double? stationarySample,
    bool aligned = false,
    List<String> text = const [],
  }) {
    now += const Duration(seconds: 1);
    navigation.observe(
      MallObservation(
        sequence: sequence ?? ++_sequence,
        capturedAt: now - age,
        walkingSteps: steps,
        stationarySample: stationarySample,
        alignedEntranceView: aligned ? view : null,
        text: text,
        distances: {
          for (final reference in navigation.referenceIds)
            reference: reference == view
                ? 2
                : reference == competesWith
                ? 3
                : 20,
        },
      ),
      now: now,
    );
  }

  void toApproach() {
    see(fork.start.viewId, 0);
    see(fork.start.viewId, 0);
    see(fork.corridor.approachViewId, 3);
    expect(navigation.cue.kind, MallCueKind.prepareTurn);
    expect(navigation.cue.direction, MallDirection.right);
  }

  void toFork() {
    toApproach();
    see(fork.corridor.endViewId, 6);
    expect(navigation.cue.kind, MallCueKind.turn);
    expect(navigation.cue.direction, MallDirection.right);
  }
}

void main() {
  test('single straight', () {
    final f = StraightFork();
    final r = Replay(f);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    r.see(f.corridor.approachViewId, 3);
    print('approach ${r.navigation.cue}');
    for (int i = 0; i < 35; i++) {
      r.see(f.corridor.endViewId, 6, stationarySample: i.toDouble());
      if (i % 10 == 0) print('at $i ${r.navigation.cue}');
    }
    expect(r.navigation.cue.hold, isNot(MallHoldReason.rechecking));
  });
}
