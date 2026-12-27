import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_facing.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/navigation/platform_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('g72/native-test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('G72 raw GPS wire must retain measured course accuracy', () async {
    messenger.setMockMethodCallHandler(
      methods,
      (_) async => {
        'coordinate': {'latitude': 22.3, 'longitude': 114.2},
        'accuracy': 4,
        'ageSeconds': 0,
        'sampledAtMillis': 1800000000000,
        'speed': 1.4,
        'speedAccuracy': 0.2,
        'course': 90,
        'courseAccuracy': 6,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
    final service = NativeNavigationServices(
      MapProvider.apple,
      channel: methods,
    );
    final fix = await service.current();
    expect(fix.course, 90);
    expect(fix.courseAccuracy, 6);
  });

  test(
    'native-facing owner, request, source, withdrawal and late cancel',
    () async {
      const locationWire = MethodChannel('hk.pathguide/navigation/location');
      const facingWire = MethodChannel('hk.pathguide/navigation/facing');
      final commands = <MethodCall>[];
      final calls = <MethodCall>[];
      final cancel = Completer<void>();
      messenger.setMockMethodCallHandler(methods, (c) async {
        commands.add(c);
        return null;
      });
      messenger.setMockMethodCallHandler(locationWire, (_) async => null);
      messenger.setMockMethodCallHandler(facingWire, (c) async {
        calls.add(c);
        if (c.method == 'cancel' && !cancel.isCompleted) {
          await cancel.future;
        }
        return null;
      });
      addTearDown(() {
        if (!cancel.isCompleted) cancel.complete();
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockMethodCallHandler(locationWire, null);
        messenger.setMockMethodCallHandler(facingWire, null);
      });
      final first = NativeNavigationServices(
        MapProvider.apple,
        channel: methods,
      );
      final second = NativeNavigationServices(
        MapProvider.apple,
        channel: methods,
      );
      expect(first, isA<NavigationCameraFacingService>());
      final a = first as NavigationCameraFacingService;
      final b = second as NavigationCameraFacingService;
      expect(await a.watchCameraFacing('no-location').toList(), [null]);
      expect(calls, isEmpty);
      final l1 = first.updates.listen((_) {});
      await first.start();
      final seen1 = <CameraFacingReading?>[];
      final seen2 = <CameraFacingReading?>[];
      final watch1 = a.watchCameraFacing('req-old').listen(seen1.add);
      await Future<void>.delayed(Duration.zero);
      final owner1 = commands.single.arguments['navigationSession'] as String;
      expect(calls.single.arguments, {
        'navigationSession': owner1,
        'requestId': 'req-old',
      });
      final stamp = DateTime.now().millisecondsSinceEpoch - 200;
      Future<void> push(
        String owner,
        String id,
        int ms, {
        String source = 'cameraOpticalTrueNorth',
        bool valid = true,
      }) async {
        ServicesBinding.instance.channelBuffers.push(
          facingWire.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            'navigationSession': owner,
            'requestId': id,
            'source': source,
            'sampledAtMillis': ms,
            'degrees': 90.0,
            'valid': valid,
          }),
          (_) {},
        );
        await Future<void>.delayed(Duration.zero);
      }

      await push(owner1, 'req-old', stamp);
      expect(seen1.single?.degrees, 90);
      await push(owner1, 'req-old', stamp); // duplicate is revocation
      expect(seen1.last, isNull);
      await push(owner1, 'req-old', stamp + 1, source: 'deviceTopCompass');
      expect(seen1.last, isNull);
      await push(owner1, 'req-old', stamp + 8000);
      expect(seen1.last, isNull, reason: 'Future heading cannot be used');
      await push(owner1, 'req-old', stamp + 2);
      expect(seen1.last?.requestId, 'req-old');
      await push(owner1, 'req-old', stamp + 3, valid: false);
      expect(seen1.last, isNull);
      final cancelled = watch1.cancel();
      await first.stop();
      await l1.cancel();
      final l2 = second.updates.listen((_) {});
      await second.start();
      final watch2 = b.watchCameraFacing('req-new').listen(seen2.add);
      await Future<void>.delayed(Duration.zero);
      final owner2 = commands.last.arguments['navigationSession'] as String;
      expect(owner2, isNot(owner1));
      expect(calls.map((c) => c.method), ['listen', 'cancel', 'listen']);
      await push(owner1, 'req-old', stamp + 10);
      await push(owner2, 'req-old', stamp + 11);
      expect(seen2, isEmpty);
      await push(owner2, 'req-new', stamp + 12);
      expect(seen2.single?.requestId, 'req-new');
      cancel.complete();
      await cancelled;
      await push(owner2, 'req-new', stamp + 13);
      expect(seen2, hasLength(2));
      expect(seen2.last?.degrees, 90);
      await watch2.cancel();
      await second.stop();
      await l2.cancel();
    },
  );

  test(
    'invalid optional course metadata does not destroy valid location',
    () async {
      messenger.setMockMethodCallHandler(
        methods,
        (_) async => {
          'coordinate': {'latitude': 22.3, 'longitude': 114.2},
          'accuracy': 4,
          'ageSeconds': 0,
          'sampledAtMillis': 1800000000000,
          'speed': 1.4,
          'speedAccuracy': 'not available',
          'course': 'not available',
          'courseAccuracy': 'not available',
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
      final fix = await NativeNavigationServices(
        MapProvider.apple,
        channel: methods,
      ).current();
      expect(fix.coordinate.valid, true);
      expect(fix.accuracy, 4);
      expect(fix.course, isNull);
      expect(fix.courseAccuracy, isNull);
      expect(fix.speedAccuracy, isNull);
    },
  );

  test('hung camera event stream is bounded, and fresh request may acquire after stop', () async {
    const locationWire = MethodChannel('hk.pathguide/navigation/location');
    const facingWire = MethodChannel('hk.pathguide/navigation/facing');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (_) async => null);
    messenger.setMockMethodCallHandler(locationWire, (_) async => null);
    messenger.setMockMethodCallHandler(facingWire, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(locationWire, null);
      messenger.setMockMethodCallHandler(facingWire, null);
    });
    final native = NativeNavigationServices(
      MapProvider.apple,
      channel: methods,
    );
    final location = native.updates.listen((_) {});
    await native.start();
    final source = native as NavigationCameraFacingService;
    final values = <CameraFacingReading?>[];
    var ended = 0;
    final first = source
        .watchCameraFacing('hung')
        .listen(values.add, onDone: () => ended++);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(values, isEmpty);
    expect(ended, 0);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await Future<void>.delayed(Duration.zero);
    expect(values, [null]);
    expect(ended, 1);
    expect(calls.map((c) => c.method), ['listen', 'cancel']);
    await first.cancel().timeout(const Duration(seconds: 2));
    final second = source
        .watchCameraFacing('fresh-request')
        .listen(values.add, onDone: () => ended++);
    await Future<void>.delayed(Duration.zero);
    expect(calls.last.method, 'listen');
    await native.stop();
    await Future<void>.delayed(Duration.zero);
    expect(values, [null, null]);
    expect(ended, 2);
    await second.cancel().timeout(const Duration(seconds: 2));
    await location.cancel().timeout(const Duration(seconds: 2));
  });
}
