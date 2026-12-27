import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'live_scene_test.dart' show Backend;
import 'mall_page_test.dart' show waitFor;
import 'navigation_test.dart' as gps;
import 'outdoor_route_fixtures.dart' as route;
import 'outdoor_route_page_test.dart'
    show TestLocation, TestStore, RecordingSpeaker;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';
import 'support/g68_direction_fixture.dart';
import 'support/mall_fixture.dart';

class _Camera extends PlatformVision {
  final visionEvents = StreamController<VisionFrame>.broadcast();
  final sceneEvents = StreamController<LiveSceneUpdate>.broadcast();
  final configured = <bool>[];
  int starts = 0, stops = 0;
  @override
  Stream<VisionFrame> get frames => visionEvents.stream;
  @override
  Stream<LiveSceneUpdate> get sceneUpdates => sceneEvents.stream;
  @override
  Future<VisionSourceStatus> initialize() async {
    starts++;
    return const VisionSourceStatus(ok: true, message: 'Camera fixture');
  }

  @override
  Future<void> setSceneObservation(bool enabled) async {
    configured.add(enabled);
  }

  @override
  Future<Uint8List?> captureSceneFrame() async => Uint8List(1);
  @override
  Future<void> dispose() async {
    stops++;
  }

  Future<void> close() async {
    await visionEvents.close();
    await sceneEvents.close();
  }
}

Future<void> _healthyWhileSceneWaits(WidgetTester t, _Camera cam) async {
  final base = DateTime.now().millisecondsSinceEpoch - 100;
  for (var i = 0; i < 6; i++) {
    cam.visionEvents.add(
      VisionFrame(
        observedAtMs: base + i,
        detections: const [],
        inferenceMs: 2,
        frameWidth: 100,
        frameHeight: 100,
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }
}

Future<void> _start(WidgetTester t) async {
  final action = find.bySemanticsLabel('場景描述');
  await waitFor(t, action);
  await t.tap(action);
  await t.pumpAndSettle();
  expect(find.textContaining('停低'), findsOneWidget);
  await t.tap(find.text('同意並開始'));
  await t.pumpAndSettle();
}

Future<void> _stop(WidgetTester t) async {
  await t.tap(find.bySemanticsLabel('停止描述'));
  await t.pumpAndSettle();
}

void _normal(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(430, 932);
  addTearDown(t.view.reset);
}

void main() {
  testWidgets(
    '67-3 ordinary map holds same camera, drops GPS directions, waits for explicit fresh start',
    (t) async {
      _normal(t);
      final cam = _Camera(), service = gps.Services(), backend = Backend();
      addTearDown(cam.close);
      addTearDown(service.stream.close);
      final nav = NavigationController(
        searchService: service,
        routeService: service,
        location: service,
        store: gps.MemoryStore(),
        clock: () => service.now,
        wallClock: () => syntheticNavigationWall(service),
      );
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: await g15CaptureTheme(t),
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: gps.RecordingNavigationSpeaker(),
              mapBuilder: (_, _) => const SizedBox(),
              visionFactory: () => cam,
              sceneBackend: backend,
            ),
          ),
        ),
      );
      await nav.select(gps.place());
      await nav.start();
      await t.pumpAndSettle();
      expect(nav.walkingTask, isTrue);
      confirmSyntheticDirection(
        service,
        nav,
        course: 90,
        firstEast: 1,
        secondEast: 2,
      );
      await t.pumpAndSettle();
      expect(nav.hasDirection, true);
      await _start(t);
      expect(nav.state, NavigationState.paused);
      expect(cam.starts, 1);
      expect(cam.stops, 0);
      expect(cam.configured, [true]);
      expect(nav.hasRouteMatch, false);
      expect(nav.hasDirection, isFalse);
      expect(nav.entranceFixes, isEmpty);
      await _healthyWhileSceneWaits(t, cam);
      expect(nav.state, NavigationState.paused);
      expect(find.textContaining('正使用場景描述。請停留原地。'), findsOneWidget);
      await captureG15(t, 'g67-runtime-map-stationary');
      await _stop(t);
      expect(nav.state, NavigationState.paused);
      expect(nav.hasRouteMatch, false);
      expect(nav.hasDirection, isFalse);
      expect(cam.configured, [true, false]);
      expect(backend.calls, 0);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    '67-3 familiar replay stops tracking but borrows the same camera; stop does not restart GPS',
    (t) async {
      _normal(t);
      final cam = _Camera(),
          backend = Backend(),
          loc = TestLocation(),
          store = TestStore()..writes = 1;
      addTearDown(cam.close);
      addTearDown(loc.events.close);
      final saved = await store.save(
        'synthetic',
        'Familiar fixture',
        route.cornerRoute(),
      );
      final words = RecordingSpeaker();
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: await g15CaptureTheme(t),
          home: OutdoorReplayPage(
            snapshot: saved,
            settings: AppSettings.memory(),
            location: loc,
            speaker: words,
            clock: () => route.elapsed(5),
            wallClock: () => route.at(5),
            visionFactory: () => cam,
            preview: const SizedBox(),
            sceneBackend: backend,
          ),
        ),
      );
      await t.tap(find.text('開始重行'));
      await t.pumpAndSettle();
      expect(loc.starts, 1);
      await _start(t);
      expect(loc.stops, 1);
      expect(cam.starts, 1);
      expect(cam.stops, 0);
      expect(cam.configured, [true]);
      loc.events.add(route.fix(5, 8, 0, course: 90));
      await t.pumpAndSettle();
      await _healthyWhileSceneWaits(t, cam);
      expect(find.textContaining('正使用場景描述。請停留原地。'), findsOneWidget);
      expect(loc.starts, 1);
      await captureG15(t, 'g67-runtime-familiar-stationary');
      await _stop(t);
      await t.pump(const Duration(milliseconds: 50));
      await t.pump();
      expect(
        cam.configured,
        [true, false],
        reason:
            'starts=${cam.starts}, stops=${cam.stops}, scene control=${find.bySemanticsLabel("停止描述").evaluate().length}, UI=${t.widgetList<Text>(find.byType(Text)).map((x) => x.data).whereType<String>().take(13).join("|")}',
      );
      expect(loc.starts, 1);
      expect(backend.calls, 0);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    '67-3 mall shares route camera, holds comparisons, then requires new position evidence',
    (t) async {
      _normal(t);
      final f = MallFork(), backend = Backend(), native = RouteNativeFixture();
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('g67-scene-mall-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final fixture = (await t.runAsync(() async {
        final store = await MallStore.open(root: dir, vault: TestVault());
        return (store, await store.saveRecording(f.recording));
      }))!;
      final events = <String>[];
      final config = <bool>[];
      native.messenger.setMockMethodCallHandler(
        RouteNativeFixture.events,
        (_) async => null,
      );
      native.messenger.setMockMethodCallHandler(RouteNativeFixture.methods, (
        call,
      ) async {
        final args = Map<String, Object?>.from(call.arguments as Map);
        events.add(call.method);
        return switch (call.method) {
          'start' => {...args, 'status': 'running'},
          'stop' => {...args, 'status': 'stopped'},
          'setRouteSceneObservation' => () {
            final on = args['enabled'] == true;
            config.add(on);
            return {...args, 'status': on ? 'scene_on' : 'scene_off'};
          }(),
          _ => {...args, 'status': 'no_frame'},
        };
      });
      const landmarks = MethodChannel('hk.pathguide/route_landmark');
      native.messenger.setMockMethodCallHandler(landmarks, (_) async => null);
      addTearDown(native.detach);
      addTearDown(
        () => native.messenger.setMockMethodCallHandler(landmarks, null),
      );
      final prefs = AppSettings.memory();
      await prefs.setNavigationRecognition(false);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: await g15CaptureTheme(t),
          home: MallGuidancePage(
            settings: prefs,
            store: fixture.$1,
            saved: fixture.$2,
            startId: f.start.id,
            shopId: f.bookShop.id,
            previewBuilder: (_) => const SizedBox(),
            sceneBackend: backend,
          ),
        ),
      );
      await waitFor(t, find.byType(GuideRouteHeading));
      await _start(t);
      final before = events.where((x) => x == 'captureKeyframe').length;
      await t.pump(const Duration(seconds: 5));
      await t.pump();
      expect(events.where((x) => x == 'captureKeyframe').length, before);
      expect(events.where((x) => x == 'start'), hasLength(1));
      expect(config, [true]);
      expect(find.textContaining('正使用場景描述。請停留原地。'), findsOneWidget);
      await captureG15(t, 'g67-runtime-mall-stationary');
      await _stop(t);
      expect(config, [true, false]);
      expect(backend.calls, 0);
      final status = t
          .widgetList<GuideStatus>(find.byType(GuideStatus))
          .where((s) => s.navigationCard)
          .single;
      expect(status.icon, isNot(Icons.turn_left_rounded));
      expect(status.icon, isNot(Icons.turn_right_rounded));
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
