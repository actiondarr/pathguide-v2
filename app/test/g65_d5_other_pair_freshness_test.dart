import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'g111_multi_lift_engine_test.dart' show graph;

MallMap _linkedMap() {
  final base = graph();
  return MallMap(
    id: base.id,
    name: base.name,
    floors: base.floors.values,
    nodes: base.nodes.values,
    starts: base.starts.values,
    segments: base.segments.values,
    turns: base.turns,
    shops: base.shops.values,
    signs: base.signs.values,
    lifts: base.lifts.values,
    gates: const [
      MallGate('start', Coordinate(22.3, 114.1), accuracy: 3, stepFree: true),
    ],
  );
}

void _witness(
  MallNavigation nav,
  int seq,
  String view,
  int capturedMs,
  int decisionMs,
) {
  nav.observe(
    MallObservation(
      sequence: seq,
      capturedAt: Duration(milliseconds: capturedMs),
      walkingSteps: 0,
      stationarySample: seq.toDouble(),
      alignedEntranceView: view,
      distances: {for (final id in nav.referenceIds) id: id == view ? 2 : 20},
    ),
    now: Duration(milliseconds: decisionMs),
  );
}

// Additional suspected paths identified by static inspection (Core63 report
// did not run these). Run red before extending a fix. These three paths already
// use the 2s pair maximumFrameAge; NOT ordinary 5s/8s route progression.
void main() {
  for (final age in [2000, 2001]) {
    test(
      'D5 confirmed same-boundary linked entrance two-frame decision age ${age}ms',
      () {
        final nav = MallNavigation(
          _linkedMap(),
          startId: 'start',
          shopId: 'shop3',
          verifyEntrance: true,
        );
        _witness(nav, 1, 'vgStart', 2500, 2500);
        expect(nav.confirmedStart, isFalse);
        _witness(nav, 2, 'vgStart', 4000, 2500 + age);
        expect(nav.confirmedStart, age == 2000);
        if (age > 2000) {
          expect(nav.cue.direction, isNull);
          // Fresh pair can still authorize the original entrance.
          _witness(nav, 3, 'vgStart', 4800, 4900);
          expect(nav.confirmedStart, isTrue);
          expect(nav.shopId, 'shop3');
        }
      },
    );

    test(
      'D5 confirmed same-boundary stationary re-localization two-frame decision age ${age}ms',
      () {
        final nav = MallNavigation(graph(), startId: 'start', shopId: 'shop3');
        _witness(nav, 1, 'vgStart', 500, 500);
        _witness(nav, 2, 'vgStart', 1000, 1000);
        expect(nav.confirmedStart, isTrue);
        expect(
          nav.beginReplan(
            graph(),
            destinationId: 'shop1',
            now: const Duration(milliseconds: 1100),
          ),
          isTrue,
        );
        expect(nav.shopId, 'shop3');
        expect(nav.pendingShopId, 'shop1');
        _witness(nav, 3, 'vgStart', 2500, 2500);
        expect(nav.shopId, 'shop3');
        _witness(nav, 4, 'vgStart', 4000, 2500 + age);
        if (age == 2000) {
          expect(nav.shopId, 'shop1');
          expect(nav.pendingShopId, isNull);
        } else {
          expect(nav.shopId, 'shop3');
          expect(nav.pendingShopId, 'shop1');
          expect(nav.requiresStationaryAnchor, isTrue);
          expect(nav.cue.direction, isNull);
          _witness(nav, 5, 'vgStart', 4800, 4900);
          expect(nav.shopId, 'shop1');
          expect(nav.pendingShopId, isNull);
        }
      },
    );

    test(
      'D5 confirmed same-boundary terminal door two-frame decision age ${age}ms',
      () {
        final nav = MallNavigation(graph(), startId: 'walk3', shopId: 'shop3');
        _witness(nav, 1, 'threeEnd', 2500, 2500);
        expect(nav.cue.kind, isNot(MallCueKind.arrived));
        _witness(nav, 2, 'threeEnd', 4000, 2500 + age);
        if (age == 2000) {
          expect(nav.cue.kind, MallCueKind.arrived);
          expect(nav.cue.side, MallSide.left);
        } else {
          expect(nav.cue.kind, isNot(MallCueKind.arrived));
          expect(nav.cue.direction, isNull);
          _witness(nav, 3, 'threeEnd', 4800, 4900);
          expect(nav.cue.kind, MallCueKind.arrived);
          expect(nav.cue.side, MallSide.left);
        }
      },
    );
  }
}
