import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a delayed scene capture is ignored after the camera lease changes',
    () async {
      const channel = MethodChannel('hk.pathguide/route_camera');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final sent = Completer<Map>();
      final picture = Completer<Map>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        final args = call.arguments as Map;
        switch (call.method) {
          case 'start':
            return {...args, 'status': 'running'};
          case 'stop':
            return {...args, 'status': 'stopped'};
          case 'setRouteSceneObservation':
            return {
              ...args,
              'status': args['enabled'] == true ? 'scene_on' : 'scene_off',
            };
          case 'captureRouteSceneFrame':
            sent.complete(args);
            return picture.future;
          default:
            throw StateError(call.method);
        }
      });
      final source = RouteObservationSource(supported: true);
      expect(
        await source.start(routeId: 'gate', routeVersion: 1),
        RouteCaptureStatus.running,
      );
      final old = source.sceneFeed()!;
      expect(await old.configure(true), isTrue);
      final outstanding = old.capture();
      final request = await sent.future;
      expect(await source.stop(), RouteCaptureStatus.stopped);
      expect(
        await source.start(routeId: 'shop', routeVersion: 1),
        RouteCaptureStatus.running,
      );
      picture.complete({
        ...request,
        'status': 'scene_frame',
        'bytes': Uint8List.fromList([1, 2, 3]),
      });
      expect(await outstanding, isNull);
      expect(await old.capture(), isNull);
      expect(await old.configure(true), isFalse);
      expect(
        calls.where((call) => call == 'captureRouteSceneFrame'),
        hasLength(1),
      );
      await source.stop();
    },
  );
}
