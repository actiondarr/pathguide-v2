import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_floor_evidence.dart';
import 'package:pathguide/mall/mall_initial_localizer.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'support/mall_fixture.dart';

MallMap twoFloors(MallFork f) => MallMap(
  id: f.map.id,
  name: f.map.name,
  floors: [...f.map.floors.values, const MallFloor('upper', 'L3')],
  nodes: [
    ...f.map.nodes.values,
    const MallNode('upper-node', 'upper', 'Upper'),
  ],
  starts: [
    ...f.map.starts.values,
    const MallStart('upper-start', 'upper-node', 'forward', 'upper-view'),
  ],
  segments: f.map.segments.values,
  turns: f.map.turns,
  shops: f.map.shops.values,
  signs: f.map.signs.values,
  unfinished: f.map.unfinished,
  gates: f.map.gates.values,
  exits: f.map.exits.values,
  lifts: f.map.lifts.values,
);

MallObservation frame(
  MallInitialLocalizer localizer,
  int seq,
  String view, {
  int? steps = 3,
  double? sample,
  List<String> words = const [],
  String? rival,
  String? omit,
  bool aligned = true,
  Duration? time,
}) => MallObservation(
  sequence: seq,
  capturedAt: time ?? Duration(seconds: seq),
  distances: {
    for (final id in localizer.referenceIds)
      if (id != omit)
        id: id == view
            ? 2
            : id == rival
            ? 3
            : 20,
  },
  stationarySample: sample ?? seq.toDouble(),
  alignedEntranceView: aligned ? view : null,
  walkingSteps: steps,
  text: words,
);
MallLocatedAnchor? see(
  MallInitialLocalizer localizer,
  MallObservation observation, {
  Duration? now,
}) => localizer.observe(observation, now: now ?? observation.capturedAt);

void main() {
  test('paired lift uses its actual recorded sign with custom floor label', () {
    final f = MallFork();
    final map = MallMap(
      id: f.map.id,
      name: f.map.name,
      floors: [...f.map.floors.values, const MallFloor('upper', '上層')],
      nodes: [
        ...f.map.nodes.values,
        const MallNode('upper-node', 'upper', 'Upper'),
      ],
      starts: [
        ...f.map.starts.values,
        const MallStart('upper-start', 'upper-node', 'front', 'upper-view'),
      ],
      segments: f.map.segments.values,
      turns: f.map.turns,
      shops: f.map.shops.values,
      signs: f.map.signs.values,
      unfinished: f.map.unfinished,
      gates: f.map.gates.values,
      exits: f.map.exits.values,
      lifts: f.map.lifts.values,
    );
    expect(MallFloorEvidence.reads('L7', ['7樓']), isTrue);
    expect(MallFloorEvidence.reads('L7', ['七樓']), isTrue);
    expect(
      MallFloorEvidence.conflicts(map, 'upper', [
        'L7',
      ], verifiedFloorSign: 'L7'),
      isFalse,
    );
    expect(
      MallFloorEvidence.conflicts(map, 'upper', [
        'L7,L3',
      ], verifiedFloorSign: 'L7'),
      isTrue,
    );
    expect(
      MallFloorEvidence.conflicts(map, 'upper', [
        '地下',
        'L7',
      ], verifiedFloorSign: 'L7'),
      isTrue,
    );
  });

  test('two distinct verified stationary images establish actual arrival, not nominal start', () {
    final f = MallFork();
    final l = MallInitialLocalizer(twoFloors(f));
    expect(
      l.eligibleViewIds,
      containsAll([f.start.viewId, f.corridor.endViewId, 'upper-view']),
    );
    final one = frame(l, 1, f.corridor.endViewId);
    final two = frame(l, 2, f.corridor.endViewId);
    expect(see(l, one), isNull);
    final result = see(l, two)!;
    expect(result.anchorId, f.corridor.id);
    expect(identical(result.first, one), isTrue);
    expect(identical(result.second, two), isTrue);
  });
  test('negative controls include other floors and all views, no truncated or approach-only anchor', () {
    final f = MallFork();
    final l = MallInitialLocalizer(twoFloors(f));
    expect(see(l, frame(l, 1, f.start.viewId, rival: 'upper-view')), isNull);
    expect(see(l, frame(l, 2, f.start.viewId, omit: 'upper-view')), isNull);
    expect(see(l, frame(l, 3, f.corridor.approachViewId)), isNull);
    expect(see(l, frame(l, 4, f.corridor.approachViewId)), isNull);
    expect(see(l, frame(l, 5, f.start.viewId)), isNull);
    expect(see(l, frame(l, 6, f.start.viewId))?.anchorId, f.start.id);
  });
  test('different facing, movement, repeated station sample, stale and out of order all clear proof', () {
    final f = MallFork();
    final l = MallInitialLocalizer(f.map);
    final v = f.start.viewId;
    expect(see(l, frame(l, 1, v, aligned: false)), isNull);
    expect(see(l, frame(l, 2, v)), isNull);
    expect(see(l, frame(l, 3, v, steps: 5)), isNull);
    expect(see(l, frame(l, 4, v, steps: 5, sample: 3)), isNull);
    expect(see(l, frame(l, 5, v), now: const Duration(seconds: 8)), isNull);
    expect(see(l, frame(l, 4, v)), isNull);
    expect(see(l, frame(l, 6, v)), isNull);
    expect(see(l, frame(l, 7, v))?.anchorId, f.start.id);
  });
  test('explicit floor conflict revokes either vote; unknown text is not location proof', () {
    final f = MallFork();
    final map = twoFloors(f);
    final l = MallInitialLocalizer(map);
    final v = f.start.viewId;
    expect(MallFloorEvidence.conflicts(map, 'g', ['L3']), isTrue);
    expect(MallFloorEvidence.conflicts(map, 'g', ['地面']), isFalse);
    expect(MallFloorEvidence.reads('L3', ['3樓']), isTrue);
    expect(MallFloorEvidence.reads('L3', ['L1']), isFalse);
    expect(see(l, frame(l, 1, v, words: ['Cafe'])), isNull);
    expect(see(l, frame(l, 2, v, words: ['L3'])), isNull);
    expect(see(l, frame(l, 3, v, words: ['路牌'])), isNull);
    expect(see(l, frame(l, 4, v, words: ['地下']))?.anchorId, f.start.id);
  });
  test('trip blocked arrival is not ordinary auto anchor but deliberate same-anchor recheck allowed', () {
    final f = MallFork();
    final m = f.map.withPassageStatus(f.corridor.id, blocked: true);
    final v = f.corridor.endViewId;
    final auto = MallInitialLocalizer(m);
    expect(auto.eligibleViewIds, isNot(contains(v)));
    expect(see(auto, frame(auto, 1, v)), isNull);
    expect(see(auto, frame(auto, 2, v)), isNull);
    final restricted = MallInitialLocalizer(m, onlyAnchor: f.corridor.id);
    expect(see(restricted, frame(restricted, 1, f.start.viewId)), isNull);
    expect(see(restricted, frame(restricted, 2, v)), isNull);
    expect(see(restricted, frame(restricted, 3, v))?.anchorId, f.corridor.id);
  });
}
