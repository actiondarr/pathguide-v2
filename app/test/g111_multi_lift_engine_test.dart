import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';

MallMap graph({bool direct = false, bool unpaired = false}) => MallMap(
  id: 'mall',
  name: '測試商場',
  floors: const [
    MallFloor('g', '地下'),
    MallFloor('one', 'L1'),
    MallFloor('three', 'L3'),
  ],
  nodes: const [
    MallNode('gEntry', 'g', '入口'),
    MallNode('gWait', 'g', 'A候梯'),
    MallNode('gExtra', 'g', '長走廊'),
    MallNode('gDirect', 'g', 'C候梯'),
    MallNode('oneExit', 'one', 'A出口'),
    MallNode('oneWait', 'one', 'B候梯'),
    MallNode('oneShop', 'one', '一樓店'),
    MallNode('threeExit', 'three', 'B出口'),
    MallNode('threeShop', 'three', '三樓店'),
    MallNode('threeWait', 'three', '返程候梯'),
  ],
  starts: const [
    MallStart('start', 'gEntry', '面向入口', 'vgStart'),
    MallStart('exitA', 'oneExit', '面向走廊', 'vExitA'),
    MallStart('exitB', 'threeExit', '面向店鋪', 'vExitB'),
  ],
  segments: [
    MallSegment.withIntermediateViews(
      'walkG',
      'gEntry',
      'gWait',
      'gApproach',
      'gEnd',
      intermediateViewIds: ['gMid1', 'gMid2'],
    ),
    const MallSegment('walk1', 'oneExit', 'oneWait', 'oneApproach', 'oneEnd'),
    const MallSegment(
      'walk3',
      'threeExit',
      'threeShop',
      'threeApproach',
      'threeEnd',
    ),
    const MallSegment('altShop', 'oneExit', 'oneShop', 'altApproach', 'altEnd'),
    const MallSegment(
      'backLift',
      'threeShop',
      'threeWait',
      'backApproach',
      'backEnd',
    ),
    if (direct) ...[
      const MallSegment('direct1', 'gEntry', 'gExtra', 'd1a', 'd1e'),
      const MallSegment('direct2', 'gExtra', 'gDirect', 'd2a', 'd2e'),
    ],
  ],
  turns: {
    (incomingId: 'start', outgoingId: 'walkG'): MallDirection.straight,
    (incomingId: 'exitA', outgoingId: 'walk1'): MallDirection.right,
    (incomingId: 'exitA', outgoingId: 'altShop'): MallDirection.left,
    (incomingId: 'exitB', outgoingId: 'walk3'): MallDirection.left,
    (incomingId: 'walk3', outgoingId: 'backLift'): MallDirection.straight,
    if (direct) ...{
      (incomingId: 'start', outgoingId: 'direct1'): MallDirection.left,
      (incomingId: 'direct1', outgoingId: 'direct2'): MallDirection.straight,
    },
  },
  shops: [
    MallShop('shop1', 'one', '一樓店', '', const [], const {
      'altShop': MallSide.right,
    }),
    MallShop('shop3', 'three', '三樓店', '', const [], const {
      'walk3': MallSide.left,
    }),
  ],
  signs: const [MallSign('signG', 'gEntry', '廣告', 'vSign')],
  lifts: [
    const MallLift('A', 'walkG', exitId: 'exitA', floorSign: 'L1'),
    if (unpaired)
      const MallLift('B', 'walk1')
    else
      const MallLift('B', 'walk1', exitId: 'exitB', floorSign: 'L3'),
    // A real directed cycle does not authorize its unrecorded reverse.
    const MallLift('return', 'backLift', exitId: 'start', floorSign: 'G/F'),
    if (direct)
      const MallLift('C', 'direct2', exitId: 'exitB', floorSign: 'L3'),
  ],
);

class Walk {
  Walk(
    MallMap map, {
    bool strict = false,
    String start = 'start',
    String shop = 'shop3',
  }) : nav = MallNavigation(
         map,
         startId: start,
         shopId: shop,
         requireStationaryStart: strict,
       );
  final MallNavigation nav;
  Duration now = Duration.zero;
  int sequence = 0;
  double sample = 0;
  void see(
    String? view,
    int steps, {
    bool still = false,
    String? text,
    String? rival,
    String? missing,
    bool aligned = true,
    Duration age = Duration.zero,
    double? stationarySample,
    List<String>? words,
  }) {
    now += const Duration(milliseconds: 500);
    nav.observe(
      MallObservation(
        sequence: ++sequence,
        capturedAt: now - age,
        walkingSteps: steps,
        stationarySample: still ? stationarySample ?? ++sample : null,
        alignedEntranceView: still && aligned ? view : null,
        text: words ?? (text == null ? const [] : [text]),
        distances: {
          for (final id in nav.referenceIds)
            if (id != missing)
              id: id == view
                  ? 2
                  : id == rival
                  ? 3
                  : 20,
        },
      ),
      now: now,
    );
  }

  void confirm(String view, int steps, {String? text}) {
    see(view, steps, still: true, text: text);
    see(view, steps, still: true, text: text);
  }

  void firstLift() {
    confirm('vgStart', 0);
    see('gApproach', 3);
    see('gEnd', 6);
    expect(nav.checkingLift, isTrue);
    expect(nav.liftTargetFloorId, 'one');
    expect(nav.cue.direction, isNull);
  }
}

void main() {
  test('ordered typed legs prefer fewer rides, preserve legacy singleton and directed closures', () {
    final base = graph();
    final path = base.itinerary('start', 'shop3')!;
    expect(
      path.legs.map(
        (l) => l is MallWalkLeg ? l.segment.id : (l as MallLiftLeg).lift.group,
      ),
      ['walkG', 'A', 'walk1', 'B', 'walk3'],
    );
    expect(path.liftLegs.map((l) => l.targetFloorId), ['one', 'three']);
    expect(path.walkingSegments.map((l) => l.id), ['walkG', 'walk1', 'walk3']);
    expect(
      base.route('exitB', 'shop1'),
      ['walk3', 'backLift', 'walkG', 'altShop'].map((id) => base.segments[id]),
    );
    final one = base.itinerary('start', 'shop1')!;
    expect(one.before.map((e) => e.id), ['walkG']);
    expect(one.lift!.group, 'A');
    expect(one.after.map((e) => e.id), ['altShop']);
    final direct = graph(direct: true);
    expect(direct.itinerary('start', 'shop3')!.liftLegs.single.lift.group, 'C');
    expect(
      direct
          .withPassageStatus('direct2', blocked: true)
          .itinerary('start', 'shop3')!
          .liftLegs
          .length,
      2,
    );
    expect(graph(unpaired: true).itinerary('start', 'shop3'), isNull);
    expect(
      base.withPassageStatus('walk1', blocked: true).route('start', 'shop3'),
      isNull,
    );
    expect(
      base
          .withPassageStatus('walk1', blocked: true)
          .itinerary('walk1', 'shop3'),
      isNull,
      reason: 'closed wait cannot authorize a new lift arc',
    );
    expect(base.route('exitA', 'shop3')!.map((e) => e.id), ['walk1', 'walk3']);
  });

  test('G→1→3 independently checks each lift actual floor, layout and fresh stationary pair', () {
    final w = Walk(graph())..firstLift();
    expect(w.nav.plan, isEmpty, reason: 'no walking cue beyond this lift');
    expect(
      w.nav.beginReplan(w.nav.effectiveMap, destinationId: 'shop1', now: w.now),
      isFalse,
    );
    w.confirm('vExitA', 6, text: 'L3'); // Final floor is NOT this lift.
    expect(w.nav.checkingLift, isTrue);
    w.see('vExitA', 6, still: true, text: 'L1', aligned: false);
    w.see('vExitA', 6, still: true, text: 'L1', rival: 'vExitB');
    w.see(
      'vExitA',
      6,
      still: true,
      text: 'L1',
      age: const Duration(seconds: 3),
    );
    w.confirm('vExitA', 6, text: 'L1'); // Correct first exit proof.
    expect(w.nav.checkingLift, isFalse);
    expect(w.nav.anchorId, 'exitA');
    expect(w.nav.plan!.map((e) => e.id), ['walk1']);
    expect(w.nav.cue.direction, MallDirection.right);
    w.see('oneApproach', 9);
    expect(
      w.nav.cue.direction,
      isNull,
      reason: 'no early turn across next lift',
    );
    w.see('oneEnd', 12);
    expect(w.nav.liftTargetFloorId, 'three');
    w.confirm('vExitB', 12, text: 'L1');
    expect(w.nav.checkingLift, isTrue);
    w.confirm('vExitB', 12, text: 'L3');
    expect(w.nav.checkingLift, isFalse);
    expect(w.nav.cue.direction, MallDirection.left);
    w.see('threeApproach', 15);
    w.confirm('threeEnd', 18);
    expect(w.nav.cue.kind, MallCueKind.arrived);
    expect(w.nav.cue.side, MallSide.left);
  });

  test('automatic stationary start is strict for genuine recorded arrival and terminal pose', () {
    final w = Walk(graph(), strict: true, start: 'walk3');
    w.confirm('threeApproach', 0);
    expect(w.nav.confirmedStart, isFalse);
    w.confirm('threeEnd', 0, text: 'L1');
    expect(w.nav.confirmedStart, isFalse);
    w.see('threeEnd', 0, still: true, rival: 'vSign', text: 'L3');
    w.see('threeEnd', 0, still: true, text: 'L3');
    expect(w.nav.confirmedStart, isFalse);
    w.see('threeEnd', 0, still: true, text: 'L3', aligned: false);
    w.confirm('threeEnd', 0, text: 'L3');
    expect(w.nav.anchorId, 'walk3');
    expect(w.nav.cue.kind, MallCueKind.arrived);
  });

  test('one missing global rival cannot authorize pose or complete a stationary pair', () {
    final w = Walk(graph(), strict: true);
    w.see('vgStart', 0, still: true);
    w.see('vgStart', 0, still: true, missing: 'vSign');
    w.see('vgStart', 0, still: true);
    expect(w.nav.confirmedStart, isFalse);
    w.see('vgStart', 0, still: true);
    expect(w.nav.confirmedStart, isTrue);
    w.see('gApproach', 3, missing: 'vExitB');
    w.see('gEnd', 6);
    expect(w.nav.anchorId, 'start');
    expect(w.nav.checkingLift, isFalse);
  });

  test('replan keeps old goal while pending, rejects wrong anchor, cancels only with fresh anchor', () {
    final w = Walk(graph())..confirm('vgStart', 0);
    final nav = w.nav;
    expect(
      nav.beginReplan(nav.effectiveMap, destinationId: 'shop1', now: w.now),
      isTrue,
    );
    expect(nav.pendingShopId, 'shop1');
    expect(nav.shopId, 'shop3');
    expect(nav.cue.direction, isNull);
    w.confirm('vExitA', 0, text: 'L1');
    expect(nav.shopId, 'shop3');
    expect(nav.cancelReplan(now: w.now), isTrue);
    expect(nav.pendingShopId, isNull);
    expect(nav.requiresStationaryAnchor, isTrue);
    w.see('vgStart', 0, still: true, text: 'G/F');
    expect(nav.requiresStationaryAnchor, isTrue);
    w.see('vgStart', 0, still: true, text: 'G/F');
    expect(nav.requiresStationaryAnchor, isFalse);
    expect(nav.shopId, 'shop3');
    expect(
      nav.beginReplan(nav.effectiveMap, destinationId: 'shop1', now: w.now),
      isTrue,
    );
    w.confirm('vgStart', 0, text: 'G/F');
    expect(nav.shopId, 'shop1');
    expect(nav.pendingShopId, isNull);
    expect(nav.itinerary!.liftLegs.length, 1);
    nav.blockPassage('walkG', now: w.now);
    w.see('vgStart', 0);
    w.see('vgStart', 0);
    expect(nav.requiresStationaryAnchor, isTrue);
    w.confirm('vgStart', 0);
    expect(nav.cue.kind, MallCueKind.passageClosed);
    expect(nav.cue.direction, isNull);
  });

  test('intermediates refresh bounded progress only, cannot establish new anchor or terminal', () {
    final w = Walk(graph())..confirm('vgStart', 0);
    w.see('gMid1', 3);
    expect(w.nav.anchorId, 'start');
    expect(w.nav.cue.direction, isNull);
    w.see('gMid2', 6);
    expect(w.nav.anchorId, 'start');
    w.see('gEnd', 9);
    expect(
      w.nav.anchorId,
      'start',
      reason: 'middle observations never replace approach/end pair',
    );
    expect(w.nav.checkingLift, isFalse);
    w.see('gApproach', 12);
    w.see('gEnd', 15);
    expect(w.nav.checkingLift, isTrue);
    final backwards = Walk(graph())..confirm('vgStart', 0);
    backwards.see('gMid2', 3);
    backwards.see('gMid1', 6);
    expect(backwards.nav.cue.kind, MallCueKind.lost);
    expect(backwards.nav.anchorId, 'start');
  });
}
