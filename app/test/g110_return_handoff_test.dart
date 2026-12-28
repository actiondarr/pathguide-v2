import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_map.dart';

import 'support/mall_fixture.dart' show mallCapture, MallFork;

import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'mall_page_test.dart' show tapLabel, waitFor, photoReply, analyzeReply;
import 'route_camera_fixture.dart';
import 'navigation_test.dart' as gps;
import 'navigation_phase_b_test.dart' show controller;
import 'outdoor_route_page_test.dart' show TestLocation, RecordingSpeaker;
import 'outdoor_route_fixtures.dart' show at, elapsed;
import 'support/g15_capture.dart';
import 'support/g68_direction_fixture.dart';
import 'support/g71_test_events.dart';

// Delay only the actual final authenticated map read: all previous
// camera, map and store operations are the real implementation.
class _FinalExitReadBarrier implements MallStore {
  _FinalExitReadBarrier(this.real, this.cameraStopped);
  final MallStore real;
  final bool Function() cameraStopped;
  final entered = Completer<void>(), release = Completer<void>();
  int _afterStopReads = 0;
  bool reject = false;
  @override
  Future<MallSavedMap> readCurrent(
    String id, {
    MallCloudAccountScope? accountScope,
  }) => real.readCurrent(id, accountScope: accountScope);
  @override
  Stream<void> invalidations(MallSavedMap saved) => real.invalidations(saved);
  @override
  Stream<void> get catalogChanges => real.catalogChanges;
  @override
  int get catalogGeneration => real.catalogGeneration;
  @override
  Future<bool> isCurrent(MallSavedMap saved) async {
    final current = await real.isCurrent(saved);
    if (cameraStopped() && ++_afterStopReads == 2) {
      entered.complete();
      await release.future;
      if (reject) throw StateError('actual storage read unavailable');
    }
    return current;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ExitClock extends MallCamera {
  Duration value = const Duration(milliseconds: 500);
  @override
  Duration get now => value;
}

class ReturnHost {
  ReturnHost(this.t);
  final WidgetTester t;
  final f = ReturnFixture();
  late final MallStore store;
  late final MallSavedMap saved;
  late final OutdoorRouteStore outdoor;
  late final RouteNativeFixture native;
  final settings = AppSettings.memory();
  final destinations = gps.MemoryStore();
  final place = gps.place();
  _ExitClock? _exitClock;
  int compared = 0, sequence = 0, activeReference = 0;
  (int, int, bool)? next;
  int finished = 0;

  // All coordinates are synthetic. This merely translates the return line
  // to the exact synthetic gate, not a real user's address.
  Coordinate point(int metres) => Coordinate(22.3, 114.1 + metres / 102870);
  OutdoorTrack route({int offset = 0}) => OutdoorTrack(
    segments: [
      [
        for (int i = 0; i <= 6; i++)
          OutdoorPoint(point(offset + 60 - i * 10), at(i * 5), 3, 1.4),
      ],
    ],
    marks: const [],
    speeds: const [],
    elapsed: elapsed(40),
    hasGap: false,
    atCapacity: false,
  );
  Future<void> approve(String id, Set<int> indices) async {
    await t.runAsync(() async {
      final entry = (await outdoor.list()).routes.singleWhere(
        (e) => e.id == id,
      );
      final snapshot = await outdoor.read(entry);
      await outdoor.setReverseApproval(entry, snapshot, indices);
    });
  }

  Future<void> setup({
    bool recorded = true,
    bool alternate = false,
    bool secondVersion = false,
  }) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    t.view.physicalSize = const Size(430, 932);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await settings.setNavigationRecognition(false);
    destinations.favorites = [SavedDestination.fromPlace(place, '測試公園')];
    final root = (await t.runAsync(
      () => Directory.systemTemp.createTemp('g110-return-handoff-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final stores = (await t.runAsync(() async {
      final mall = await MallStore.open(
        root: Directory('${root.path}/mall'),
        vault: TestVault(),
      );
      final d = f.fork.recording;
      if (alternate) {
        d.continueFrom(f.fork.glasses.id);
        final gate = d.recordStart(
          name: '',
          facing: '向內',
          existingNodeId: f.fork.glasses.toId,
          capture: mallCapture(d.id, 25),
        );
        d.connectGate(
          MallGate(gate.id, point(15), accuracy: 3, stepFree: true),
        );
        d.continueFrom(f.fork.book.id);
        d.recordStart(
          name: '',
          facing: '另一方向',
          existingNodeId: f.fork.book.toId,
          capture: mallCapture(d.id, 26),
        );
        d.beginSegment(MallDirection.straight);
        d.recordApproach(mallCapture(d.id, 27));
        d.finishSegment(
          name: '',
          existingNodeId: f.fork.glasses.toId,
          capture: mallCapture(d.id, 28),
        );
        d.recordExit(gate.id);
      }
      var map = await mall.saveRecording(d);
      if (secondVersion) {
        final revision = MallRecording(
          id: map.map.id,
          name: map.map.name,
          floor: MallFork.floor,
          existing: map,
        );
        revision.continueFrom(f.fork.start.id);
        revision.beginSegment(MallDirection.straight);
        revision.recordApproach(mallCapture(revision.id, 31));
        revision.finishSegment(
          name: 'Additional annex',
          capture: mallCapture(revision.id, 32),
        );
        map = await mall.saveRecording(revision);
        expect(map.version, 2);
      }
      final outdoor = OutdoorRouteStore(
        await EncryptedRouteStore.open(
          root: Directory('${root.path}/outdoor'),
          vault: TestVault(),
          outdoor: true,
        ),
      );
      if (recorded) {
        await outdoor.save('validreturn', '測試返屋企', route());
        await outdoor.save('farreturn', '其他入口回程', route(offset: 100));
        await outdoor.save('unapprovedreturn', '未核對回程', route());
      }
      return (mall, map, outdoor);
    }))!;
    store = stores.$1;
    saved = stores.$2;
    outdoor = stores.$3;
    if (recorded) {
      await approve('validreturn', {0});
      await approve('farreturn', {0});
    }
    final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
        .readAsBytesSync();
    native = RouteNativeFixture()
      ..changeCapture = (result) {
        final sample = next;
        if (sample == null) return {'status': 'no_frame'};
        next = null;
        activeReference = sample.$1;
        final reply = photoReply(result, grid, ++sequence, steps: sample.$2);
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
    addTearDown(() => native.messenger.setMockMethodCallHandler(channel, null));
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  Future<void> open({
    bool arrived = true,
    bool expectPark = true,
    bool outdoorUnavailable = false,
    MallStore? guidanceStore,
    bool controlClock = false,
    Widget Function(Place, VoidCallback, VoidCallback)? mapBuilder,
    Widget Function(
      RouteSnapshot,
      Future<RouteSnapshot?> Function(),
      VoidCallback,
    )?
    recordedBuilder,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        theme: await g15CaptureTheme(t),
        debugShowCheckedModeBanner: false,
        home: MallReturnPage(
          settings: settings,
          store: guidanceStore ?? store,
          saved: saved,
          initialShopId: arrived ? f.fork.bookShop.id : null,
          onFinished: () => finished++,
          previewBuilder: (_) => const SizedBox(),
          destinationStore: destinations,
          openOutdoorStore: () async {
            if (outdoorUnavailable) throw StateError('offline store');
            return outdoor;
          },
          mapPageBuilder: mapBuilder,
          exitCameraFactory: controlClock
              ? () => _exitClock = _ExitClock()
              : null,
          recordedPageBuilder: recordedBuilder,
        ),
      ),
    );
    if (expectPark) {
      await waitFor(t, find.text('測試公園'));
    } else {
      await waitFor(t, find.text('最終目的地：測試公園'));
    }
    expect(find.text('未核對回程'), findsNothing);
    expect(native.calls, isEmpty);
  }

  Future<void> select(String name) async {
    await tapLabel(t, name);
    expect(find.text('開始離開商場'), findsOneWidget);
    expect(find.text('最終目的地：$name'), findsOneWidget);
    expect(native.calls, isEmpty);
    await captureG15(
      t,
      name == '測試公園'
          ? 'g110-return-confirm-map'
          : 'g110-return-confirm-recorded',
    );
    await tapLabel(t, '開始離開商場');
    await waitFor(t, find.text('暫停室內導航'));
  }

  Future<void> frame(int ref, int steps, bool stationary) async {
    final expected = compared + 1;
    if (_exitClock case final clock?) {
      clock.value += const Duration(milliseconds: 600);
    }
    next = (ref, steps, stationary);
    await t.pump(const Duration(milliseconds: 801));
    for (var i = 0; i < 160 && compared < expected; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(compared, expected);
    for (var i = 0; i < 30; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> walkToExitFirstFrame() async {
    await frame(20, 0, true);
    await frame(20, 0, true);
    await frame(20, 0, true);
    await frame(21, 3, false);
    await frame(22, 6, false);
    await frame(23, 9, false);
    await frame(24, 12, true);
  }
}

void main() {
  for (final scenario in [
    '1999',
    '2000',
    '2001',
    'expired',
    'background',
    'closed',
    'rollback',
    'read-error',
  ]) {
    testWidgets('G72 exit last asynchronous read blocks $scenario', (t) async {
      final h = ReturnHost(t);
      await h.setup(secondVersion: scenario == 'rollback');
      final barrier = _FinalExitReadBarrier(
        h.store,
        () => h.native.calls.contains('stop'),
      );
      int launches = 0;
      try {
        await h.open(
          guidanceStore: barrier,
          controlClock: true,
          mapBuilder: (place, finish, cancel) {
            launches++;
            return const Scaffold(body: Text('outdoor-launched'));
          },
        );
        await h.select('測試公園');
        await h.walkToExitFirstFrame();
        await h.frame(24, 12, true);
        await pumpToEvent(
          t,
          () => barrier.entered.isCompleted,
          'last authenticated exit read entered',
        );
        expect(launches, 0);
        final clock = h._exitClock!;
        // photoReply declares ageMs=1. The real MallCamera uses request
        // monotonic time minus that exact native age, not callback time.
        final captureStamp = clock.now - const Duration(milliseconds: 1);
        final boundary = int.tryParse(scenario);
        if (boundary != null || scenario == 'expired') {
          final age = boundary ?? 2100;
          if (boundary == null) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2100)),
            );
          }
          clock.value = captureStamp + Duration(milliseconds: age);
          debugPrint(
            'G72 EXIT original frame age before final push = ${clock.now.inMilliseconds - captureStamp.inMilliseconds}ms',
          );
        } else if (scenario == 'read-error') {
          barrier.reject = true;
        } else if (scenario == 'background') {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await t.pump();
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await t.pump();
        } else if (scenario == 'rollback') {
          final rolledBack = await t.runAsync(
            () => h.store.rollback(h.saved, 1),
          );
          expect(rolledBack!.version, 1);
          expect(rolledBack.revision, h.saved.revision + 1);
        } else {
          final closed = await t.runAsync(
            () => h.store.setPassageStatus(
              h.saved,
              h.f.outward.id,
              blocked: true,
            ),
          );
          expect(closed!.map.segments[h.f.outward.id]!.blocked, isTrue);
        }
        barrier.release.complete();
        await pumpToEvent(
          t,
          () =>
              launches > 0 ||
              find.textContaining('接續未完成').evaluate().isNotEmpty ||
              find.textContaining('路網已改變或無法讀取').evaluate().isNotEmpty,
          'handoff decision',
        );
        final allowed = boundary == 1999 || boundary == 2000;
        expect(
          launches,
          allowed ? 1 : 0,
          reason: 'Only the original live exit proof can launch',
        );
        expect(
          find.text('outdoor-launched'),
          allowed ? findsOneWidget : findsNothing,
        );
        if (!allowed && !['closed', 'rollback'].contains(scenario)) {
          expect(find.text('重新定位並繼續'), findsOneWidget);
        }
        expect(h.finished, 0);
        if (scenario == '2001') {
          // Recovery keeps the same final destination; an earlier proof
          // cannot be resurrected by the user pressing Retry.
          await tapLabel(t, '重新定位並繼續');
          await waitFor(t, find.text('暫停室內導航'));
          await h.frame(24, 12, true);
          expect(launches, 0);
          await h.frame(24, 12, true);
          await waitFor(t, find.text('outdoor-launched'));
          expect(launches, 1);
          expect(h.finished, 0);
        }
      } finally {
        if (!barrier.release.isCompleted) barrier.release.complete();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }

  testWidgets(
    'sole saved target and path preselected for known shop, no auto navigation',
    (t) async {
      final h = ReturnHost(t);
      await h.setup(recorded: false);
      await h.open(expectPark: false);
      expect(find.text('最終目的地：測試公園'), findsOneWidget);
      expect(find.textContaining('已選離店方向及出口：'), findsOneWidget);
      expect(find.text('開始離開商場'), findsOneWidget);
      expect(h.native.calls, isEmpty);
      await captureG15(t, 'g110-s2-return-unique');
      await tapLabel(t, '更改下一個目的地');
      expect(find.text('測試公園'), findsOneWidget);
      expect(find.text('開始離開商場'), findsNothing);
      await tapLabel(t, '測試公園');
      expect(find.text('開始離開商場'), findsOneWidget);
      await t.runAsync(
        () => h.store.setPassageStatus(h.saved, h.f.outward.id, blocked: true),
      );
      await tapLabel(t, '開始離開商場');
      await waitFor(t, find.textContaining('返程路線或核對資料已改變'));
      expect(h.native.calls, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'known target but multiple lawful departure and exit paths still require selection',
    (t) async {
      final h = ReturnHost(t);
      await h.setup(recorded: false, alternate: true);
      await h.open(expectPark: false);
      expect(find.text('開始離開商場'), findsNothing);
      expect(find.textContaining('另一方向'), findsOneWidget);
      expect(find.textContaining('向分叉'), findsOneWidget);
      await captureG15(t, 'g110-s2-return-ambiguous-path');
      await tapLabel(t, '書店門外 · 另一方向');
      expect(find.text('開始離開商場'), findsOneWidget);
      expect(h.native.calls, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'no arrived shop context requires selection and incomplete sources never infer unique target',
    (t) async {
      final h = ReturnHost(t);
      await h.setup(recorded: false);
      await h.open(arrived: false, outdoorUnavailable: true);
      expect(find.text('開始離開商場'), findsNothing);
      await tapLabel(t, '書店');
      expect(find.text('最終目的地：測試公園'), findsNothing);
      expect(find.text('測試公園'), findsOneWidget);
      expect(find.text('開始離開商場'), findsNothing);
      await tapLabel(t, '測試公園');
      expect(find.text('開始離開商場'), findsOneWidget);
      expect(h.native.calls, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'saved map final destination remains selected across verified exit, outdoor cancellation and fresh recheck',
    (t) async {
      final h = ReturnHost(t);
      await h.setup();
      int opens = 0;
      final services = <gps.Services>[];
      final navs = <NavigationController>[];
      await h.open(
        mapBuilder: (place, finish, cancel) {
          expect(place.toMap(), h.place.toMap());
          expect(h.native.calls.last, 'stop');
          opens++;
          final service = gps.Services();
          final nav = controller(service);
          services.add(service);
          navs.add(nav);
          return Scaffold(
            body: NavigationPage(
              settings: h.settings,
              controller: nav,
              initialDestination: place,
              returnNavigation: true,
              onReturnCancelled: cancel,
              onBack: cancel,
              onFinished: finish,
              speech: gps.SilentSpeech(),
              speaker: gps.RecordingNavigationSpeaker(),
              mapBuilder: (_, _) => const SizedBox(),
            ),
          );
        },
      );
      await captureG15(t, 'g110-return-picker-map');
      await h.select('測試公園');
      await h.walkToExitFirstFrame();
      expect(opens, 0);
      expect(h.finished, 0);
      await h.frame(24, 12, true);
      await waitFor(t, find.byType(NavigationPage));
      await waitFor(t, find.text('開始導航'));
      expect(opens, 1);
      expect(navs.single.destination!.toMap(), h.place.toMap());
      expect(services.single.starts, 0);
      await tapLabel(t, '開始導航');
      confirmSyntheticDirection(
        services.last,
        navs.last,
        course: 90,
        firstEast: 0.5,
        secondEast: 1,
      );
      await waitFor(t, find.text('暫停導航'));
      expect(services.single.starts, 1);
      await t.tap(find.byTooltip('結束導航'));
      await tapLabel(t, '確認結束');
      await waitFor(t, find.text('重新定位並繼續'));
      expect(h.finished, 0);
      expect(opens, 1);
      await tapLabel(t, '重新定位並繼續');
      await waitFor(t, find.text('暫停室內導航'));
      await h.frame(24, 12, true);
      expect(opens, 1);
      // A second fresh aligned sample authorizes the automatic handoff.
      await h.frame(24, 12, true);
      await waitFor(t, find.byType(NavigationPage));
      await waitFor(t, find.text('開始導航'));
      expect(opens, 2);
      expect(navs.last.destination!.toMap(), h.place.toMap());
      await tapLabel(t, '開始導航');
      confirmSyntheticDirection(
        services.last,
        navs.last,
        course: 90,
        firstEast: 0.5,
        secondEast: 1,
      );
      await waitFor(t, find.text('暫停導航'));
      for (var e = 10; e <= 190; e += 10) {
        services.last.now += const Duration(seconds: 10);
        emitSyntheticPosition(services.last, e.toDouble());
      }
      services.last.now += const Duration(seconds: 4);
      emitSyntheticPosition(services.last, 198);
      await t.pumpAndSettle();
      expect(h.finished, 0);
      await t.tap(find.byTooltip('完成戶外導航'));
      await tapLabel(t, '完成導航');
      await waitFor(t, find.text('重新定位並繼續'));
      expect(h.finished, 1);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      for (final service in services) {
        await t.runAsync(service.stream.close);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'recorded return must be complete and match exit; revoked approval after exit cannot reach outdoor',
    (t) async {
      final h = ReturnHost(t);
      await h.setup();
      int launches = 0;
      await h.open(
        recordedBuilder: (_, _, _) {
          launches++;
          return const Text('Unexpected outdoor launch');
        },
      );
      expect(find.text('其他入口回程'), findsNothing);
      expect(find.text('其他入口回程 · 原錄製起點'), findsOneWidget);
      expect(find.text('開始離開商場'), findsNothing);
      await h.select('測試返屋企');
      await h.walkToExitFirstFrame();
      expect(launches, 0);
      await h.approve('validreturn', {});
      await h.frame(24, 12, true);
      await waitFor(t, find.text('重新定位並繼續'));
      expect(launches, 0);
      expect(h.finished, 0);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'same verified reverse snapshot hands off to real outdoor replay, acquires GPS and only finishes verified endpoint',
    (t) async {
      final h = ReturnHost(t);
      await h.setup();
      final location = TestLocation();
      var seconds = 50;
      addTearDown(location.events.close);
      int launched = 0;
      RouteSnapshot? exact;
      Future<RouteSnapshot?> Function()? fresh;
      await h.open(
        recordedBuilder: (snapshot, refresh, finished) {
          expect(h.native.calls.last, 'stop');
          exact = snapshot;
          fresh = refresh;
          launched++;
          return OutdoorReplayPage(
            settings: h.settings,
            snapshot: snapshot,
            direction: OutdoorReplayDirection.reverse,
            startImmediately: true,
            refreshReverseApproval: refresh,
            location: location,
            speaker: RecordingSpeaker(),
            clock: () => elapsed(seconds),
            wallClock: () => at(seconds),
            onFinished: finished,
          );
        },
      );
      await captureG15(t, 'g110-return-picker-recorded');
      await h.select('測試返屋企');
      await h.walkToExitFirstFrame();
      expect(launched, 0);
      await h.frame(24, 12, true);
      await waitFor(t, find.byType(OutdoorReplayPage));
      await waitFor(t, find.textContaining('等緊精確定位'));
      expect(exact!.document.id, 'validreturn');
      expect(exact!.canReplayReverse, isTrue);
      expect((await t.runAsync(fresh!))!.manifestSha, exact!.manifestSha);
      expect(location.starts, 1);
      expect(h.finished, 0);
      Future<void> go(int time, int east, {double? course}) async {
        seconds = time;
        location.events.add(
          LocationFix(
            coordinate: h.point(east),
            accuracy: 3,
            receivedAt: elapsed(time),
            sampledAt: at(time),
            speed: course == null ? 0 : 1.4,
            speedAccuracy: .2,
            course: course,
            courseAccuracy: course == null ? null : 3,
          ),
        );
        await t.pumpAndSettle();
      }

      await go(51, 0);
      await go(52, 0);
      // Position matched alone is not a return direction. Supply two
      // independently measured movements with explicit native precision.
      await go(53, 2, course: 90);
      await go(56, 8, course: 90);
      for (final (time, east) in [(62, 20), (69, 35), (76, 50), (79, 59)]) {
        await go(time, east, course: 90);
      }
      expect(h.finished, 0);
      await go(82, 60, course: 90);
      await waitFor(t, find.text('我已核對終點，結束重行'));
      await tapLabel(t, '我已核對終點，結束重行');
      expect(h.finished, 0);
      await tapLabel(t, '完成重行');
      await waitFor(t, find.text('重新定位並繼續'));
      expect(h.finished, 1);
      await h.approve('validreturn', {});
      expect(await t.runAsync(fresh!), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
