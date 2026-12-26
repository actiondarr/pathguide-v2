import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'captured_route_store_test.dart' show TestVault;

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'g111_multi_lift_engine_test.dart' show graph;
import 'mall_navigation_test.dart' show Replay;
import 'support/mall_fixture.dart';

// Independent Build65 acceptance witnesses, using the actual navigation engine.
Duration ms(int n) => Duration(milliseconds: n);
void input(MallNavigation n, int seq, int capture, int decision) {
  n.observe(
    MallObservation(
      sequence: seq,
      capturedAt: ms(capture),
      walkingSteps: 0,
      alignedEntranceView: 'vgStart',
      stationarySample: seq.toDouble(),
      distances: {
        for (final id in n.referenceIds) id: id == 'vgStart' ? 2 : 20,
      },
    ),
    now: ms(decision),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['strict', 'manual', 'resume']) {
    for (final age in [2000, 2001, 5001]) {
      test('D5 independent first age=$age mode=$mode', () {
        final n = MallNavigation(
          graph(direct: true),
          startId: 'start',
          shopId: 'shop3',
          requireStationaryStart: mode != 'manual',
        );
        if (mode == 'resume') {
          input(n, 1, 600, 600);
          input(n, 2, 1100, 1100);
          expect(n.confirmedStart, true);
          n.cameraPaused();
          n.seekPosition(restartCamera: true, now: ms(1800));
        }
        final t2 = age > 4000 ? 6500 : 4000;
        input(n, 3, 2500, 2500);
        expect(n.cue.direction, isNull);
        input(n, 4, t2, 2500 + age);
        debugPrint(
          'AUDIT age=$age mode=$mode strictNow=${n.requiresStationaryAnchor} cue=${n.cue} goal=${n.shopId}',
        );
        expect(n.shopId, 'shop3');
        expect(
          n.cue.direction != null,
          age <= 2000,
          reason: 'Requested 2s acceptance across two-frame starts and recovery. Check ordinary 5s path separately.',
        );
        if (age > 2000) {
          input(n, 5, 2800 + age, 2950 + age);
          expect(n.cue.direction, isNotNull);
        }
      });
    }
  }
  for (final age in [2000, 2001, 5001]) {
    test(
      '66-1 explicit retry and expiry: fresh first vote at decision $age',
      () {
        final n = MallNavigation(
          graph(direct: true),
          startId: 'start',
          shopId: 'shop3',
        );
        input(n, 1, 500, 500);
        input(n, 2, 900, 900);
        expect(n.cue.direction, isNotNull);
        n.tick(ms(5900));
        expect(n.cue.direction, isNotNull);
        n.tick(ms(5901));
        expect(n.cue.direction, isNull);
        n.seekPosition(now: ms(6100));
        input(n, 3, 6200, 6200);
        input(n, 4, 6200 + age - 500, 6200 + age);
        expect(n.cue.direction != null, age <= 2000);
        if (age > 2000) {
          input(n, 5, 6500 + age, 6550 + age);
          expect(n.cue.direction, isNotNull);
        }
      },
    );
  }
  test(
    'fresh end witness after lost-position approach is not an old 8s fix',
    () {
      final f = MallFork(), r = Replay(f)..toApproach();
      r.now += const Duration(seconds: 6);
      r.navigation.tick(r.now);
      expect(r.navigation.cue.direction, isNull);
      r.see(f.corridor.approachViewId, 10);
      r.now += const Duration(milliseconds: 1001);
      r.see(f.corridor.endViewId, 13); // Matched approach now 2001ms old.
      expect(r.navigation.cue.direction, isNull);
      r.see(
        f.corridor.endViewId,
        13,
      ); // Two fresh end views + same lawful walk.
      expect(r.navigation.cue.direction, isNotNull);
    },
  );
  test('66-1 catalog closure receipt cannot be substituted at the same id/version/revision', () async {
    final root = await Directory.systemTemp.createTemp('g66-closure-receipt-');
    addTearDown(() => root.delete(recursive: true));
    final store = await MallStore.open(root: root, vault: TestVault());
    final f = MallFork(), first = await store.saveRecording(f.recording);
    expect(await store.isCurrent(first), isTrue);
    final closed = await store.setPassageStatus(
      first,
      f.corridor.id,
      blocked: true,
    );
    expect(closed.catalogClosures[f.corridor.id], isTrue);
    expect(await store.isCurrent(closed), isTrue);
    final missingClosure = MallSavedMap(
      closed.map,
      closed.version,
      closed.revision,
      closed.views,
      closed.media,
    );
    expect(await store.isCurrent(missingClosure), isFalse);
    final wrongClosure = MallSavedMap(
      closed.map,
      closed.version,
      closed.revision,
      closed.views,
      closed.media,
      catalogClosures: {f.corridor.id: false},
    );
    expect(await store.isCurrent(wrongClosure), isFalse);
  });
}
