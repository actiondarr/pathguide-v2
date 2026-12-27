import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

Future<MallSavedMap> recordLift(MallStore store, MallFork f) async {
  final d = f.recording;
  d.continueFrom(f.corridor.id);
  d.beginSegment(MallDirection.left);
  d.recordApproach(mallCapture(d.id, 11));
  final wait = d.finishSegment(
    name: 'West lobby',
    capture: mallCapture(d.id, 12),
  );
  d.recordLiftWait('West');
  final ground = await store.saveRecording(d);
  expect(ground.map.lifts[wait.id]!.exitId, isNull);
  final upper = MallRecording(
    id: d.id,
    name: d.name,
    floor: const MallFloor('upper', 'L7'),
    existing: ground,
  );
  final exit = upper.recordStart(
    name: 'West exit',
    facing: 'atrium',
    capture: mallCapture(d.id, 13),
  );
  upper.beginSegment(MallDirection.right);
  upper.recordApproach(mallCapture(d.id, 14));
  upper.finishSegment(
    name: 'Cafe door',
    capture: mallCapture(d.id, 15),
    door: const MallDoorDetails(
      name: 'Cafe',
      side: MallSide.left,
      detail: '701',
    ),
  );
  upper.recordStart(
    name: 'East exit',
    facing: 'atrium',
    capture: mallCapture(d.id, 16),
  );
  final shop = upper.floorShops.single;
  expect(upper.build().route(f.start.id, shop.id), isNull);
  upper.continueFrom(exit.id);
  upper.pairLift(wait.id, 'L7');
  return store.saveRecording(upper);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'same recorded lift leads independently to either upper-floor shop',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mall-lift-two-shops-',
      );
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      final f = MallFork();
      final store = await MallStore.open(root: root, vault: vault);
      final saved = await recordLift(store, f);
      final first = saved.map.search('Cafe').single;
      final firstPath = saved.map.itinerary(f.start.id, first.id)!;
      final exit = saved.map.starts[firstPath.lift!.exitId]!;
      final upper = MallRecording(
        id: saved.map.id,
        name: saved.map.name,
        floor: const MallFloor('upper', 'L7'),
        existing: saved,
      );
      upper.continueFrom(exit.id);
      upper.beginSegment(MallDirection.left);
      upper.recordApproach(mallCapture(upper.id, 17));
      upper.finishSegment(
        name: 'Bakery door',
        capture: mallCapture(upper.id, 18),
        door: const MallDoorDetails(
          name: 'Bakery',
          side: MallSide.right,
          detail: '702',
        ),
      );
      final revised = await store.saveRecording(upper);
      final reopened = await MallStore.open(root: root, vault: vault);
      final map = (await reopened.readCurrent(revised.map.id)).map;
      for (final (name, direction, side) in [
        ('Cafe', MallDirection.right, MallSide.left),
        ('Bakery', MallDirection.left, MallSide.right),
      ]) {
        final shop = map.search(name).single;
        final path = map.itinerary(f.start.id, shop.id)!;
        expect(path.lift!.exitId, firstPath.lift!.exitId);
        final wait = path.before.last;
        final door = path.after.single;
        final r = Replay(f, map: map, shop: shop.id);
        r.see(f.start.viewId, 0);
        r.see(f.start.viewId, 0);
        r.see(f.corridor.approachViewId, 3);
        r.see(f.corridor.endViewId, 6);
        r.see(wait.approachViewId, 9);
        r.see(wait.endViewId, 12);
        expect(r.navigation.cue.kind, MallCueKind.lift);
        final lift = r.navigation.cue;
        bool validAt(int ms) => r.navigation.committedCueCurrentAt(
          lift,
          r.now + Duration(milliseconds: ms),
        );
        expect(validAt(-1), isFalse);
        expect(validAt(0), isTrue);
        expect(validAt(2000), isTrue);
        expect(validAt(2001), isFalse);
        r.navigation.tick(r.now + const Duration(milliseconds: 2001));
        expect(r.navigation.cue.kind, MallCueKind.checkExit);
        expect(r.navigation.cue.direction, isNull);
        expect(r.navigation.checkingLift, isTrue);
        r.now += const Duration(seconds: 45);
        r.navigation.tick(r.now);
        r.see(
          exit.viewId,
          12,
          stationarySample: 1,
          aligned: true,
          text: ['L7'],
        );
        r.see(
          exit.viewId,
          12,
          stationarySample: 2,
          aligned: true,
          text: ['L7'],
        );
        expect(r.navigation.cue.direction, direction);
        r.see(door.approachViewId, 15);
        r.see(door.endViewId, 18, stationarySample: 3, aligned: true);
        r.see(door.endViewId, 18, stationarySample: 4, aligned: true);
        expect(r.navigation.cue.kind, MallCueKind.arrived);
        expect(r.navigation.cue.side, side);
      }
    },
  );

  test('directed lift survives encrypted reopen and gates the upper walk on sign, exit and facing', () async {
    final root = await Directory.systemTemp.createTemp('mall-lift-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final f = MallFork();
    await recordLift(await MallStore.open(root: root, vault: vault), f);
    final store = await MallStore.open(root: root, vault: vault);
    final map = (await store.read((await store.list()).single)).map;
    final shop = map.search('Cafe').single;
    final path = map.itinerary(f.start.id, shop.id)!;
    final lift = path.lift!;
    final exit = map.starts[lift.exitId]!;
    final wait = path.before.last;
    final door = path.after.single;
    expect(map.route(exit.id, f.bookShop.id), isNull);
    expect(
      map.withPassageStatus(wait.id, blocked: true).route(f.start.id, shop.id),
      isNull,
    );
    expect(
      map.withPassageStatus(door.id, blocked: true).route(f.start.id, shop.id),
      isNull,
    );
    final r = Replay(f, map: map, shop: shop.id);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    r.see(f.corridor.approachViewId, 3);
    expect(r.navigation.cue.kind, MallCueKind.prepareTurn);
    r.see(f.corridor.endViewId, 6);
    expect(r.navigation.cue.direction, MallDirection.left);
    r.see(wait.approachViewId, 9);
    expect(r.navigation.cue.direction, isNull);
    r.see(wait.endViewId, 12);
    expect(r.navigation.cue.kind, MallCueKind.lift);
    r.now += const Duration(seconds: 45);
    r.navigation.tick(r.now);
    final other = map.starts.values.last.viewId;
    var sample = 0.0;
    void reject(
      String? id, {
      bool aligned = true,
      String sign = 'L7',
      List<String>? signs,
      String? rival,
    }) {
      for (var i = 0; i < 2; i++) {
        r.see(
          id,
          12,
          stationarySample: ++sample,
          aligned: aligned,
          text: signs ?? [sign],
          competesWith: rival,
        );
        expect(r.navigation.cue.direction, isNull);
        expect(r.navigation.checkingLift, isTrue);
      }
    }

    reject(null);
    reject(wait.endViewId);
    reject(other);
    reject(exit.viewId, sign: 'L6');
    reject(exit.viewId, signs: ['L7', 'L6']);
    reject(exit.viewId, signs: ['L7', 'G/F']);
    reject(exit.viewId, signs: ['L7、L6']);
    reject(exit.viewId, aligned: false);
    reject(exit.viewId, rival: wait.endViewId);
    r.navigation.cameraPaused();
    reject(exit.viewId);
    r.navigation.seekPosition(restartCamera: true, now: r.now);
    r.see(
      exit.viewId,
      12,
      stationarySample: ++sample,
      aligned: true,
      text: ['L7'],
    );
    expect(r.navigation.cue.direction, isNull);
    r.see(exit.viewId, 12, stationarySample: ++sample, aligned: true);
    expect(r.navigation.cue.direction, MallDirection.right);
    expect(r.navigation.lastConfirmed?.id, exit.nodeId);
    r.see(door.approachViewId, 15);
    r.see(door.endViewId, 18, stationarySample: ++sample, aligned: true);
    expect(r.navigation.cue.kind, MallCueKind.checkingEntrance);
    r.see(door.endViewId, 18, stationarySample: ++sample, aligned: true);
    expect(r.navigation.cue.kind, MallCueKind.arrived);
    expect(r.navigation.cue.side, MallSide.left);
  });
}
