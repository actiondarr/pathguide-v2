import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'live_scene_test.dart' show Backend, full;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show RecordingSpeaker, TestLocation, TestStore;

class _Camera extends PlatformVision {
  _Camera({this.denied = false});
  final bool denied;
  final objects = StreamController<VisionFrame>.broadcast(sync: true);
  final scenes = StreamController<LiveSceneUpdate>.broadcast(sync: true);
  final configurations = <bool>[];
  int released = 0, captured = 0;
  @override
  Stream<VisionFrame> get frames => objects.stream;
  @override
  Stream<LiveSceneUpdate> get sceneUpdates => scenes.stream;
  @override
  Future<VisionSourceStatus> initialize() async => VisionSourceStatus(
    ok: !denied,
    message: denied ? '未獲相機權限，請到設定允許後重試。' : '辨識中',
  );
  @override
  Future<void> setSceneObservation(bool enabled) async {
    configurations.add(enabled);
  }

  @override
  Future<Uint8List?> captureSceneFrame() async {
    captured++;
    return Uint8List.fromList([1]);
  }

  @override
  Future<void> dispose() async {
    released++;
  }
}

void main() {
  for (final ending in [
    'health',
    'background',
    'expiry',
    'stream failure',
    'permission denied',
  ]) {
    testWidgets(
      'real familiar-route scene survives only model transition; actual $ending still stops',
      (t) async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        final denied = ending == 'permission denied';
        final camera = _Camera(denied: denied), backend = Backend();
        final location = TestLocation(), speaker = RecordingSpeaker();
        final store = TestStore()..writes = 1;
        final snapshot = await store.save('route', '測試熟路', cornerRoute());
        final settings = AppSettings.memory();
        addTearDown(settings.dispose);
        addTearDown(location.events.close);
        addTearDown(camera.objects.close);
        addTearDown(camera.scenes.close);
        var time = 0;
        await t.pumpWidget(
          MaterialApp(
            home: OutdoorReplayPage(
              snapshot: snapshot,
              settings: settings,
              location: location,
              speaker: speaker,
              clock: () => elapsed(time),
              wallClock: () => at(time),
              preview: const SizedBox(),
              sceneBackend: backend,
              visionFactory: () => camera,
            ),
          ),
        );
        await t.tap(find.text('開始重行'));
        await t.pumpAndSettle();
        final startScene = find.bySemanticsLabel('場景描述');
        final stopScene = find.bySemanticsLabel('停止描述');
        if (denied) {
          expect(stopScene, findsNothing);
          expect(camera.configurations, isEmpty);
          expect(camera.captured, 0);
          expect(backend.calls, 0);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          return;
        }

        Future<void> publish(
          String mode, {
          bool statusOnly = false,
          CameraViewIssue? issue,
        }) async {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 3)),
          );
          camera.objects.add(
            VisionFrame(
              detections: statusOnly || issue != null
                  ? []
                  : const [
                      Detection(
                        id: 7,
                        score: .95,
                        cx: .5,
                        cy: .5,
                        w: .2,
                        h: .2,
                      ),
                    ],
              inferenceMs: 20,
              frameWidth: 640,
              frameHeight: 640,
              observedAtMs: DateTime.now().millisecondsSinceEpoch,
              cameraHealth: issue ?? CameraViewIssue.clear,
              modelMode: mode,
              modelStatusOnly: statusOnly,
              observedClassIds: statusOnly
                  ? {}
                  : PilotFrameCapabilities.forMode(mode),
            ),
          );
          await t.pump();
        }

        await publish('dual_trial');
        expect(startScene, findsOneWidget);
        await t.tap(startScene);
        await t.pumpAndSettle();
        await t.tap(find.text('同意並開始'));
        await t.pumpAndSettle();
        expect(camera.configurations, [true]);
        expect(stopScene, findsOneWidget);
        expect(find.textContaining('正使用場景描述。請停留原地'), findsWidgets);
        final stoppedGps = location.stops;
        final previouslyStarted = location.starts;
        await publish('dual_restricted', statusOnly: true);
        await t.pumpAndSettle();
        expect(
          stopScene,
          findsOneWidget,
          reason: 'model-only revocation is not a camera loss',
        );
        expect(camera.configurations, [true]);
        expect(camera.released, 0);
        expect(location.stops, stoppedGps);
        expect(location.starts, previouslyStarted);
        if (ending == 'health') {
          // Synthetic but independently fresh scene evidence. The actual
          // route page may still request/receive a scene description, with
          // no real provider calls, during the brief model-only transition.
          LiveSceneUpdate scene(int sequence) => LiveSceneUpdate(
            LiveSceneSignal(
              sequence: sequence,
              luma: List.generate(64, (i) => i < 32 ? 40 : 210),
              attitude: const [0, 0, 0, 1],
              rotationRate: 0,
            ),
            null,
          );
          camera.scenes.add(scene(1));
          await t.pump();
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 300)),
          );
          camera.scenes.add(scene(2));
          await t.pumpAndSettle();
          expect(camera.captured, 1);
          expect(backend.calls, 1);
          backend.finish();
          await t.pumpAndSettle();
          expect(speaker.spoken, contains(full));
        }
        await publish('dual_restricted');
        await t.pumpAndSettle();
        expect(
          stopScene,
          findsOneWidget,
          reason: 'fresh restricted model result preserves session',
        );
        // No real backend requests are sent.
        final priorSceneCalls = ending == 'health' ? 1 : 0;
        expect(backend.calls, priorSceneCalls);
        expect(camera.captured, priorSceneCalls);

        if (ending == 'health') {
          await publish('dual_restricted', issue: CameraViewIssue.deviation);
        } else if (ending == 'background') {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await t.pump();
          expect(camera.configurations.where((x) => !x), isNotEmpty);
          // Verify the actual resumed UI without letting navigation restart.
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        } else if (ending == 'stream failure') {
          camera.objects.addError(
            PlatformException(code: 'camera_interrupted'),
          );
        } else {
          await t.pump(const Duration(milliseconds: 2000));
          await publish('primary_only', statusOnly: true);
          await t.pumpAndSettle();
          expect(stopScene, findsOneWidget);
          await t.pump(const Duration(milliseconds: 1100));
        }
        await t.pumpAndSettle();
        expect(stopScene, findsNothing);
        if (ending == 'stream failure') {
          // A fatal stream error releases the source before its observer
          // is notified. The native camera release is the scene teardown.
          expect(camera.released, greaterThan(0));
        } else {
          expect(camera.configurations.where((x) => !x), isNotEmpty);
        }
        expect(backend.calls, priorSceneCalls);
        expect(camera.captured, priorSceneCalls);
        expect(
          location.starts,
          previouslyStarted,
          reason: 'must not restart navigation by itself',
        );
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      },
    );
  }
}
