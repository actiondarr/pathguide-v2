import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'same session two actual lift waits and fresh exits, one version only',
    () async {
      final root = await Directory.systemTemp.createTemp('g60-lift-session-');
      addTearDown(() => root.delete(recursive: true));
      final store = await MallStore.open(root: root, vault: TestVault());
      final journal = await MallDraftJournal.open(
        root: root,
        vault: TestVault(),
      );
      final d = MallRecording(
        id: 'g60-mall',
        name: 'Mall',
        floor: const MallFloor('g', 'G'),
      );
      final session = await MallGuidedSession.begin(d, store, journal);
      final start = d.recordStart(
        name: 'Entrance',
        facing: 'forward',
        capture: mallCapture(d.id, 1),
      );
      d.beginSegment(MallDirection.straight);
      d.recordApproach(mallCapture(d.id, 2));
      final waitA = d.finishSegment(
        name: 'A wait',
        capture: mallCapture(d.id, 3),
      );
      d.recordLiftWait('A');
      session.pendingLiftWaitId = waitA.id;
      await session.checkpoint();
      expect(await store.list(), isEmpty);
      expect(() => d.selectLiftFloor(waitA.id, 'G'), throwsFormatException);
      expect(d.floor.id, 'g');
      expect(() => d.selectLiftFloor(waitA.id, '地下'), throwsFormatException);
      d.selectLiftFloor(waitA.id, 'L2');
      expect(d.floor.label, 'L2');
      d.selectLiftFloor(waitA.id, 'L1');
      expect(
        d.floors.map((floor) => floor.label),
        unorderedEquals(['G', 'L1']),
      );
      expect(d.incomingId, isNull);
      expect(() => d.pairLift(waitA.id, 'L1'), throwsFormatException);
      await session.checkpoint();
      final restored = await MallGuidedSession.restore(
        session.entry,
        store,
        journal,
      );
      final r = restored.recording;
      expect(r.floor.label, 'L1');
      expect(r.incomingId, isNull);
      expect(restored.pendingLiftWaitId, waitA.id);
      final exitA = r.recordStart(
        name: 'A exit',
        facing: 'forward',
        capture: mallCapture(r.id, 4),
      );
      r.pairLift(waitA.id, 'L1');
      restored.pendingLiftWaitId = null;
      await restored.checkpoint();
      expect(r.previewMap().lifts[waitA.id]!.exitId, exitA.id);
      r.beginSegment(MallDirection.straight);
      r.recordApproach(mallCapture(r.id, 5));
      final waitB = r.finishSegment(
        name: 'B wait',
        capture: mallCapture(r.id, 6),
      );
      r.recordLiftWait('B');
      restored.pendingLiftWaitId = waitB.id;
      await restored.checkpoint();
      r.selectLiftFloor(waitB.id, 'L3');
      await restored.checkpoint();
      final exitB = r.recordStart(
        name: 'B exit',
        facing: 'forward',
        capture: mallCapture(r.id, 7),
      );
      r.pairLift(waitB.id, 'L3');
      restored.pendingLiftWaitId = null;
      await restored.checkpoint();
      r.beginSegment(MallDirection.straight);
      r.recordApproach(mallCapture(r.id, 8));
      r.finishSegment(
        name: 'Shop entrance',
        capture: mallCapture(r.id, 9),
        door: const MallDoorDetails(name: 'Shop', side: MallSide.right),
      );
      final map = r.build();
      expect(map.lifts[waitB.id]!.exitId, exitB.id);
      expect(map.floors.length, 3);
      expect(
        map.segments.values.every(
          (e) => map.nodes[e.fromId]!.floorId == map.nodes[e.toId]!.floorId,
        ),
        isTrue,
      );
      expect(await store.list(), isEmpty);
      final saved = await restored.publish();
      expect(saved.version, 1);
      expect((await store.list()).single.versions, [1]);
      expect(
        saved.map
            .itinerary(start.id, saved.map.shops.values.single.id)!
            .liftLegs
            .length,
        2,
      );
      await restored.discardJournal();
    },
  );
  test('previous floor pending sign reserves only its own floor and binds same-name shop on that floor', () {
    final d = MallRecording(
      id: 'g60-sign',
      name: 'Mall',
      floor: const MallFloor('g', 'G'),
    );
    d.recordStart(
      name: 'Entrance',
      facing: 'forward',
      capture: mallCapture(d.id, 1),
    );
    d.beginSegment(MallDirection.straight);
    d.recordApproach(mallCapture(d.id, 2));
    d.finishSegment(
      name: 'G Shop',
      capture: mallCapture(d.id, 3),
      door: const MallDoorDetails(name: 'Same Shop', side: MallSide.right),
    );
    final sign = d.recordSign(mallCapture(d.id, 4));
    d.confirmSignName(sign.id, 'Same Shop');
    d.beginSegment(MallDirection.straight);
    d.recordApproach(mallCapture(d.id, 5));
    final wait = d.finishSegment(name: 'A wait', capture: mallCapture(d.id, 6));
    d.recordLiftWait('A');
    d.selectLiftFloor(wait.id, 'L1');
    expect(
      d.remainingViews,
      64,
    ); // the G pending sign does not consume L1 capacity
    d.recordStart(
      name: 'A exit',
      facing: 'forward',
      capture: mallCapture(d.id, 7),
    );
    d.pairLift(wait.id, 'L1');
    expect(d.remainingViews, 63);
    expect(
      () => d.selectLiftFloor(wait.id, 'L3'),
      throwsFormatException,
    ); // already paired
    d.beginSegment(MallDirection.straight);
    d.recordApproach(mallCapture(d.id, 8));
    d.finishSegment(
      name: 'L1 Shop',
      capture: mallCapture(d.id, 9),
      door: const MallDoorDetails(name: 'Same Shop', side: MallSide.left),
    );
    d.reviewSign(sign.id, 'Same Shop');
    final map = d.build(), linked = d.build().signs[sign.id]!;
    expect(map.shops[linked.shopId]!.floorId, 'g');
    expect(map.shops.values.where((s) => s.name == 'Same Shop').length, 2);
  });
}
