import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/frame_region.dart';
import 'package:pathguide/vision/platform_contract.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'support/yolo26_fixture.dart';

import 'route_camera_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('A4 permission denied at the platform boundary is distinct from a model error', () async {
    const method = MethodChannel(kVisionChannel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(method, (call) async {
      calls.add(call.method);
      if (call.method == 'startPreview') {
        return {'started': false, 'error': '相機權限已被拒絕；可在設定的私隱與保安中重新允許'};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(method, null));
    final source = PlatformVision();
    final result = await source.initialize();
    expect(result.ok, isFalse);
    expect(result.message, contains('相機權限'));
    await source.dispose();
    expect(calls, ['startPreview', 'release']);
  });

  test('B1 B3 B8 B9 existing route stream, fresh upright boxes and scoped stop', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final native = RouteNativeFixture();
    final models = Directory.systemTemp.createTempSync('route-objects-');
    final messenger = native.messenger;
    const vision = MethodChannel(kVisionChannel);
    final visionCalls = <String>[];
    messenger.setMockMethodCallHandler(vision, (call) async {
      visionCalls.add(call.method);
      return call.method == 'modelDir' ? models.path : null;
    });
    native.attach();
    addTearDown(() {
      native.detach();
      messenger.setMockMethodCallHandler(vision, null);
      models.deleteSync(recursive: true);
    });
    final route = RouteObservationSource(supported: true);
    final statuses = <RouteCaptureStatus>[];
    final listener = route.events.listen(statuses.add);
    expect(
      await route.start(routeId: 'indoor', routeVersion: 1, trackWalking: true),
      RouteCaptureStatus.running,
    );
    final camera = native.current!;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(RouteNativeFixture.methods, (
      call,
    ) async {
      calls.add(call);
      final args = call.arguments as Map;
      expect(args['session'], camera['session']);
      expect(args['generation'], camera['generation']);
      if (call.method == 'startObjects') {
        return {
          'loaded': true,
          'classes': 18,
          'inputSize': 640,
          ...y26Metadata(dual: y26HasAux(args), loaded: true),
        };
      }
      return {...camera, 'status': 'stopped'};
    });
    final frames = <VisionFrame>[];
    final tokens = <String>{};
    for (var cycle = 0; cycle < 2; cycle++) {
      final source = PlatformVision(routeFeed: route.objectFeed());
      final subscription = source.frames.listen(frames.add);
      final initialized = await source.initialize();
      final args =
          calls.lastWhere((c) => c.method == 'startObjects').arguments as Map;
      expect(args['classIds'], orderedEquals(y26PrimaryIds));
      expect(args['model'], endsWith('/yolo26s-pathguide.tflite'));
      expect((args['tensorContract'] as Map)['inputLayout'], 'NCHW');
      expect(args['threshold'], .3);
      expect(args.containsKey('dualTrialPaths'), dualModelTrialEnabled);
      if (dualModelTrialEnabled) {
        final paths = args['dualTrialPaths'] as Map;
        expect(paths.keys.toSet(), {
          'yolo26s-pathguide.tflite',
          'yolo26n-coco.tflite',
        });
        expect(
          paths.values.every((path) => File(path as String).existsSync()),
          isTrue,
        );
      }
      expect(
        initialized.ok,
        isTrue,
        reason: initialized.error ?? initialized.message,
      );
      final id = args['objectId'] as String;
      expect(tokens.add(id), isTrue);
      void send(
        int sequence, {
        String? token,
        int rotation = 90,
        int? generation,
        int age = 0,
      }) {
        ServicesBinding.instance.channelBuffers.push(
          RouteNativeFixture.events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...camera,
            'status': 'objects',
            'objectId': token ?? id,
            'generation': generation ?? camera['generation'],
            'sequence': sequence,
            'rotationDegrees': rotation,
            'observedAtMs': DateTime.now().millisecondsSinceEpoch - age,
            'frameWidth': 1280,
            'frameHeight': 720,
            'inferenceMs': 1.2,
            ...y26Metadata(dual: dualModelTrialEnabled),
            'detections': [
              // A COCO car and a pedestrian cannot be
              // inferred from a primary-only observation, even with a valid box.
              for (final disabled in [57, 6])
                {
                  'id': disabled,
                  'score': .99,
                  'cx': .5,
                  'cy': .5,
                  'w': .2,
                  'h': .2,
                },
              for (final cx in [.2, .5, .8])
                {'id': 7, 'score': .95, 'cx': cx, 'cy': .5, 'w': .1, 'h': .1},
            ],
          }),
          (_) {},
        );
      }

      send(1, token: cycle == 0 ? 'stale' : tokens.first);
      send(1, generation: 0);
      send(1, rotation: 270);
      send(90, age: 3100);
      send(91, age: -5000);
      send(2);
      send(2);
      send(1);
      await Future<void>.delayed(Duration.zero);
      expect(frames, hasLength(cycle + 1));
      expect(
        source.classIds.toSet(),
        (dualModelTrialEnabled ? y26DualIds : y26PrimaryIds).toSet(),
      );
      expect(frames.last.observedClassIds, y26PrimaryIds.toSet());
      expect(frames.last.detections.map(FrameRegion.of), [
        FrameRegion.left,
        FrameRegion.center,
        FrameRegion.right,
      ]);
      expect(source.frameSize, const Size(720, 1280));
      final mapped = mapDetectionsToScreen(
        detections: frames.last.detections,
        fit: DisplayFit.contain(
          frame: source.frameSize,
          view: const Size(400, 220),
        ),
      );
      expect(mapped, hasLength(3));
      expect(mapped.first.rect.center.dx, closeTo(162.875, .01));
      expect(mapped[1].rect.center.dx, closeTo(200, .01));
      expect(mapped.last.rect.center.dx, closeTo(237.125, .01));
      await source.dispose();
      await subscription.cancel();
      expect(calls.last.method, 'stopObjects');
      expect((calls.last.arguments as Map)['objectId'], id);
    }
    expect(visionCalls, ['modelDir', 'modelDir']);
    expect(calls.map((c) => c.method), [
      'startObjects',
      'stopObjects',
      'startObjects',
      'stopObjects',
    ]);
    expect(statuses, isEmpty);
    await route.stop();
    await listener.cancel();
  });
}
