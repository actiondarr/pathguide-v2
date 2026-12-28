import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_return_page.dart'
    show mallReturnAvailability, MallReturnAvailability;
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show waitFor, tapLabel, photoReply, analyzeReply;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';

class ReturnFixture {
  ReturnFixture() {
    final d = fork.recording;
    d.continueFrom(fork.start.id);
    d.connectGate(
      MallGate(
        fork.start.id,
        const Coordinate(22.3, 114.1),
        accuracy: 3,
        stepFree: true,
      ),
    );
    d.continueFrom(fork.book.id);
    expect(d.exitGateChoices, isEmpty);
    start = d.recordStart(
      name: '',
      facing: '向分叉',
      existingNodeId: fork.book.toId,
      capture: mallCapture(d.id, 20),
    );
    d.beginSegment(MallDirection.straight);
    d.recordApproach(mallCapture(d.id, 21));
    first = d.finishSegment(
      name: '',
      existingNodeId: fork.corridor.toId,
      capture: mallCapture(d.id, 22),
    );
    d.beginSegment(MallDirection.left);
    d.recordApproach(mallCapture(d.id, 23));
    outward = d.finishSegment(
      name: '',
      existingNodeId: fork.start.nodeId,
      capture: mallCapture(d.id, 24),
    );
    expect(d.exitGateChoices.keys, [fork.start.id]);
    exit = d.recordExit(fork.start.id);
    expect(() => d.recordExit(fork.start.id), throwsFormatException);
    map = d.build();
  }
  final fork = MallFork();
  late final MallStart start;
  late final MallSegment first, outward;
  late final MallExit exit;
  late final MallMap map;
}

class ReturnReplay {
  ReturnReplay(MallMap map, String start, String exit)
    : nav = MallNavigation(map, startId: start, exitId: exit);
  final MallNavigation nav;
  var now = Duration.zero;
  int seq = 0;
  void see(
    String view,
    int steps, {
    double? still,
    bool aligned = false,
    List<String> text = const [],
    Duration age = Duration.zero,
    String? competing,
  }) {
    now += const Duration(seconds: 1);
    nav.observe(
      MallObservation(
        sequence: ++seq,
        capturedAt: now - age,
        walkingSteps: steps,
        stationarySample: still,
        alignedEntranceView: aligned ? view : null,
        text: text,
        distances: {
          for (final id in nav.referenceIds)
            id: id == view
                ? 2
                : id == competing
                ? 3
                : 20,
        },
      ),
      now: now,
    );
  }

  void begin(MallStart start) {
    see(start.viewId, 0, aligned: true, still: 1);
    see(start.viewId, 0, aligned: true, still: 2);
  }
}

void main() {
  test('G74 distinguishes separately recorded, closed, incomplete and absent return without reversing the outward walk', () {
    final f = ReturnFixture();
    final shop = f.fork.bookShop.id;
    expect(mallReturnAvailability(f.map, shop), MallReturnAvailability.ready);
    expect(
      mallReturnAvailability(
        f.map.withPassageStatus(f.outward.id, blocked: true),
        shop,
      ),
      MallReturnAvailability.closed,
    );
    final partial = f.map.toMap()..remove('exits');
    expect(
      mallReturnAvailability(
        MallMap.fromMap(f.map.id, f.map.name, partial),
        shop,
      ),
      MallReturnAvailability.incomplete,
    );
    final old = MallFork();
    expect(
      mallReturnAvailability(old.map, old.bookShop.id),
      MallReturnAvailability.unrecorded,
    );
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('old inward gate and directed geometry do not invent a return exit', () {
    final f = MallFork();
    f.recording.continueFrom(f.start.id);
    f.recording.connectGate(
      MallGate(
        f.start.id,
        const Coordinate(22.3, 114.1),
        accuracy: 3,
        stepFree: true,
      ),
    );
    final map = f.recording.build();
    expect(map.returnStarts(f.bookShop.id), isEmpty);
    expect(map.exits, isEmpty);
    expect(map.toMap(), isNot(contains('exits')));
    expect(MallMap.fromMap(map.id, map.name, map.toMap()).exits, isEmpty);
    expect(map.routeToExit(f.book.id, f.start.id), isNull);
  });

  test(
    'exit requires actual arrival, rejects mismatched gate and duplicate',
    () {
      final f = ReturnFixture();
      expect(f.map.returnStarts(f.fork.bookShop.id), [f.start.id]);
      expect(f.map.routeToExit(f.start.id, f.exit.id)?.map((s) => s.id), [
        f.first.id,
        f.outward.id,
      ]);
      expect(f.map.routeToExit(f.fork.start.id, f.exit.id), isNull);
      expect(f.map.routeToExit(f.fork.book.id, f.exit.id), isNull);
      expect(
        () => MallNavigation(f.map, startId: f.fork.book.id, exitId: f.exit.id),
        throwsArgumentError,
      );
      final data = f.map.toMap();
      data['exits'] = [
        MallExit(f.exit.id, f.fork.start.id, f.first.id).toMap(),
      ];
      expect(
        () => MallMap.fromMap(f.map.id, f.map.name, data),
        throwsFormatException,
      );
      final blocked = f.map.withPassageStatus(f.outward.id, blocked: true);
      expect(blocked.exits[f.exit.id]!.gateStartId, f.fork.start.id);
      expect(blocked.routeToExit(f.start.id, f.exit.id), isNull);
      expect(
        blocked.routeToExit(f.start.id, f.exit.id, includeBlocked: true),
        hasLength(2),
      );
    },
  );

  test('outward exit persists via encrypted store; original shop and media retained', () async {
    final f = ReturnFixture();
    final root = await Directory.systemTemp.createTemp('g110-exit-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final store = await MallStore.open(root: root, vault: vault);
    final saved = await store.saveRecording(f.fork.recording);
    final reopened = await MallStore.open(root: root, vault: vault);
    final record = await reopened.readCurrent(saved.map.id);
    expect(record.map.toMap(), saved.map.toMap());
    expect(
      record.views.map((v) => v.imageSha),
      saved.views.map((v) => v.imageSha),
    );
    expect(record.map.route(f.fork.start.id, f.fork.bookShop.id), hasLength(2));
    expect(record.map.routeToExit(f.start.id, f.exit.id), hasLength(2));
    final extended = MallRecording(
      id: record.map.id,
      name: record.map.name,
      floor: MallFork.floor,
      existing: record,
    );
    expect(extended.build().exits[f.exit.id]!.arrivalSegmentId, f.outward.id);
  });

  test('reverse departure requires distinct aligned stationary samples and actual approach', () {
    final f = ReturnFixture();
    final r = ReturnReplay(f.map, f.start.id, f.exit.id);
    r.see(f.fork.book.endViewId, 0, aligned: true, still: 1);
    r.see(f.fork.book.endViewId, 0, aligned: true, still: 2);
    expect(r.nav.confirmedStart, isFalse);
    r.see(f.start.viewId, 0);
    r.see(f.start.viewId, 0);
    expect(r.nav.confirmedStart, isFalse);
    r.see(f.start.viewId, 0, aligned: true, still: 3);
    r.see(f.start.viewId, 1, aligned: true, still: 4);
    expect(r.nav.confirmedStart, isFalse);
    r.see(f.start.viewId, 1, aligned: true, still: 5);
    expect(r.nav.confirmedStart, isTrue);
    r.see(f.first.approachViewId, 3);
    r.see(f.first.endViewId, 6);
    expect(r.nav.cue.direction, MallDirection.left);
    r.see(f.outward.approachViewId, 9);
    // Inward facing never confirms a physical outward exit.
    r.see(f.fork.start.viewId, 12, aligned: true, still: 6);
    expect(r.nav.exitConfirmed(r.now), isFalse);
    r.see(f.outward.approachViewId, 13);
    r.see(f.outward.endViewId, 16, aligned: true, still: 7);
    expect(r.nav.exitConfirmed(r.now), isFalse);
    r.see(f.outward.endViewId, 16, aligned: true, still: 8);
    expect(r.nav.cue.kind, MallCueKind.arrived);
    expect(r.nav.cue.side, isNull);
    expect(r.nav.exitConfirmed(r.now), isTrue);
    expect(r.nav.exitConfirmed(r.now + const Duration(seconds: 3)), isFalse);
    r.nav.cameraPaused();
    expect(r.nav.exitConfirmed(r.now), isFalse);
  });

  test('outward exit blocked, stale or ambiguous cannot authorize handoff', () {
    final f = ReturnFixture();
    final r = ReturnReplay(f.map, f.start.id, f.exit.id)..begin(f.start);
    r.see(f.first.approachViewId, 3);
    r.see(f.first.endViewId, 6);
    r.see(f.outward.approachViewId, 9);
    r.see(
      f.outward.endViewId,
      12,
      aligned: true,
      still: 3,
      age: const Duration(seconds: 3),
    );
    expect(r.nav.exitConfirmed(r.now), isFalse);
    r.see(
      f.outward.endViewId,
      12,
      aligned: true,
      still: 4,
      competing: f.fork.start.viewId,
    );
    expect(r.nav.exitConfirmed(r.now), isFalse);
    r.nav.blockPassage(f.outward.id, now: r.now);
    r.see(f.outward.endViewId, 12, aligned: true, still: 5);
    r.see(f.outward.endViewId, 12, aligned: true, still: 6);
    expect(r.nav.exitConfirmed(r.now), isFalse);
  });

  test('cross floor return requires separately paired directional lift and correct exit sign', () async {
    final f = MallFork();
    f.recording.continueFrom(f.start.id);
    f.recording.connectGate(
      MallGate(
        f.start.id,
        const Coordinate(22.3, 114.1),
        accuracy: 3,
        stepFree: true,
      ),
    );
    final root = await Directory.systemTemp.createTemp('g110-return-lift-');
    addTearDown(() => root.delete(recursive: true));
    final store = await MallStore.open(root: root, vault: TestVault());
    final old = await recordLift(store, f);
    final shop = old.map.search('Cafe').single;
    final forward = old.map.itinerary(f.start.id, shop.id)!;
    final upper = MallRecording(
      id: old.map.id,
      name: old.map.name,
      floor: const MallFloor('upper', 'L7'),
      existing: old,
    );
    final departure = upper.recordStart(
      name: '',
      facing: '返升降機',
      existingNodeId: forward.after.single.toId,
      capture: mallCapture(upper.id, 20),
    );
    upper.beginSegment(MallDirection.left);
    upper.recordApproach(mallCapture(upper.id, 21));
    final wait = upper.finishSegment(
      name: '',
      existingNodeId: old.map.starts[forward.lift!.exitId]!.nodeId,
      capture: mallCapture(upper.id, 22),
    );
    upper.recordLiftWait('West');
    final upperSaved = await store.saveRecording(upper);
    final lower = MallRecording(
      id: old.map.id,
      name: old.map.name,
      floor: MallFork.floor,
      existing: upperSaved,
    );
    final lowerPose = lower.recordStart(
      name: '',
      facing: '向出口',
      existingNodeId: old.map.segments[forward.lift!.waitId]!.toId,
      capture: mallCapture(lower.id, 23),
    );
    lower.beginSegment(MallDirection.straight);
    lower.recordApproach(mallCapture(lower.id, 24));
    final outward = lower.finishSegment(
      name: '',
      existingNodeId: f.start.nodeId,
      capture: mallCapture(lower.id, 25),
    );
    final exit = lower.recordExit(f.start.id);
    expect(lower.build().itineraryToExit(departure.id, exit.id), isNull);
    lower.continueFrom(lowerPose.id);
    lower.pairLift(wait.id, '地下');
    final saved = await store.saveRecording(lower);
    final path = saved.map.itineraryToExit(departure.id, exit.id)!;
    expect(path.lift!.waitId, wait.id);
    expect(path.after.map((e) => e.id), [outward.id]);
    final r = ReturnReplay(saved.map, departure.id, exit.id)..begin(departure);
    r.see(wait.approachViewId, 3);
    r.see(wait.endViewId, 6);
    expect(r.nav.cue.kind, MallCueKind.lift);
    r.see(lowerPose.viewId, 6, aligned: true, still: 3, text: ['L7']);
    r.see(lowerPose.viewId, 6, aligned: true, still: 4, text: ['地下', 'L7']);
    expect(r.nav.checkingLift, isTrue);
    r.see(lowerPose.viewId, 6, aligned: true, still: 5, text: ['地下']);
    r.see(lowerPose.viewId, 6, aligned: true, still: 6, text: ['地下']);
    expect(r.nav.checkingLift, isFalse);
    r.see(outward.approachViewId, 9);
    r.see(outward.endViewId, 12, aligned: true, still: 7);
    r.see(outward.endViewId, 12, aligned: true, still: 8);
    expect(r.nav.exitConfirmed(r.now), isTrue);
  });

  for (final stopOk in [true, false]) {
    testWidgets(
      'outward guidance automatic transfer only after safe stop ($stopOk)',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final f = ReturnFixture();
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('g110-outward-ui-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final (store, saved) = (await tester.runAsync(() async {
          final store = await MallStore.open(root: root, vault: TestVault());
          return (store, await store.saveRecording(f.fork.recording));
        }))!;
        final grid = File(
          'test/fixtures/route_camera/synthetic-detail-grid.jpg',
        ).readAsBytesSync();
        int sequence = 0,
            activeReference = 0,
            compared = 0,
            transfers = 0,
            finishes = 0;
        (int, int, bool)? next;
        final native = RouteNativeFixture()
          ..stopStatus = stopOk ? 'stopped' : 'stop_unconfirmed'
          ..changeCapture = (result) {
            final sample = next;
            if (sample == null) return {'status': 'no_frame'};
            next = null;
            activeReference = sample.$1;
            final reply = photoReply(
              result,
              grid,
              ++sequence,
              steps: sample.$2,
            );
            final header = reply['header'] as Map;
            if (sample.$3) {
              header['stationaryHostSeconds'] = 100.0 + sequence - .05;
            } else {
              header.remove('stationaryHostSeconds');
            }
            return reply;
          };
        native.attach();
        addTearDown(native.detach);
        const channel = MethodChannel('hk.pathguide/route_landmark');
        native.messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'cancel') return null;
          final args = Map<String, Object?>.from(call.arguments as Map);
          if (call.method == 'analyze') {
            return analyzeReply(
              args,
              Uint8List.fromList(utf8.encode('feature $activeReference')),
            );
          }
          compared++;
          return {
            ...args,
            'status': 'ok',
            'distances': [
              for (final ref in args['references'] as List)
                listEquals(ref as Uint8List, args['query'] as Uint8List)
                    ? 2.0
                    : 20.0,
            ],
          };
        });
        addTearDown(
          () => native.messenger.setMockMethodCallHandler(channel, null),
        );
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(
              accessibleNavigation: true,
              supportsAnnounce: true,
            );
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  child: const Text('Return'),
                  onPressed: () => Navigator.of(context).push<MallSavedMap>(
                    MaterialPageRoute(
                      builder: (_) => MallGuidancePage(
                        settings: AppSettings.memory(),
                        store: store,
                        saved: saved,
                        startId: f.start.id,
                        exitId: f.exit.id,
                        recognize: false,
                        previewBuilder: (_) => const SizedBox(),
                        onFinished: () => finishes++,
                        onExitVerified: (context, exit, claimTransfer) async {
                          expect(native.calls.last, 'stop');
                          expect(claimTransfer(), isTrue);
                          expect(claimTransfer(), isFalse);
                          expect(exit.id, f.exit.id);
                          transfers++;
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (previewContext) => Scaffold(
                                body: TextButton(
                                  child: const Text('Outdoor return preview'),
                                  onPressed: () =>
                                      Navigator.of(previewContext).pop(),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tapLabel(tester, 'Return');
        await waitFor(tester, find.text('暫停室內導航'));
        Future<void> frame(int ref, int steps, bool stationary) async {
          final expected = compared + 1;
          next = (ref, steps, stationary);
          await tester.pump(const Duration(milliseconds: 801));
          for (var i = 0; i < 160 && compared < expected; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(compared, expected);
          // Allow async native and encrypted store operations to settle.
          for (var i = 0; i < 30; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await tester.pump(const Duration(milliseconds: 10));
          }
        }

        await frame(
          20,
          0,
          true,
        ); // initial walking acquisition invalidates first sample
        await frame(20, 0, true);
        await frame(20, 0, true);
        await frame(21, 3, false);
        await frame(22, 6, false);
        await frame(23, 9, false);
        await frame(24, 12, true);
        expect(transfers, 0);
        await frame(24, 12, true);
        if (stopOk) {
          await waitFor(tester, find.text('Outdoor return preview'));
          expect(transfers, 1);
          await tapLabel(tester, 'Outdoor return preview');
          await waitFor(tester, find.text('重新定位並繼續'));
        } else {
          expect(transfers, 0);
          await waitFor(tester, find.text('重試停止相機'));
        }
        expect(finishes, 0);
        await tester.pumpWidget(const SizedBox());
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}
