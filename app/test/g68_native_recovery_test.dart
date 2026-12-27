import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/navigation/platform_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('g68/native-recovery-test');
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'currentLocation'
          ? {
              'coordinate': {'latitude': 22.3, 'longitude': 114.1},
              'accuracy': 13.0,
              'ageSeconds': 3.0,
              'sampledAtMillis': 1800000000123,
            }
          : null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('only an active ordinary iOS session can request dense updates; stop revokes its token', () async {
    final service = NativeNavigationServices(
      MapProvider.apple,
      channel: channel,
    );
    // Dynamic so the same fixture also runs against the unchanged Build67 baseline.
    final dynamic location = service;
    await location.setRecoveryMode(true, refresh: true);
    expect(calls, isEmpty);
    await service.start();
    await location.setRecoveryMode(true);
    await location.setRecoveryMode(true, refresh: true);
    await location.setRecoveryMode(false);
    await service.stop();
    await location.setRecoveryMode(true, refresh: true);
    expect(calls.map((c) => c.method), [
      'startLocation',
      'setLocationRecovery',
      'setLocationRecovery',
      'setLocationRecovery',
      'stopLocation',
    ]);
    final token = calls.first.arguments['navigationSession'];
    expect(token, isA<String>());
    expect(
      calls.every((c) => c.arguments['navigationSession'] == token),
      isTrue,
    );
    expect(calls[2].arguments['refresh'], isTrue);
    expect(calls[3].arguments['enabled'], isFalse);
    await service.start();
    expect(calls.last.arguments['navigationSession'], isNot(token));
    await service.stop();
  });

  test('recorded sessions keep their recording flag and use scoped identity; Android commands unchanged', () async {
    for (final service in [
      NativeNavigationServices(
        MapProvider.apple,
        channel: channel,
        recordedTrack: true,
      ),
      NativeNavigationServices(MapProvider.google, channel: channel),
    ]) {
      calls.clear();
      await service.start();
      expect(calls.single.method, 'startLocation');
      final token = calls.single.arguments['navigationSession'];
      expect(token, service.recordedTrack ? isA<String>() : isNull);
      expect(service, isNot(isA<NavigationRecoveryLocationService>()));
      expect(
        calls.single.arguments['recordedTrack'],
        service.recordedTrack ? true : null,
      );
      await service.stop();
      expect(calls.last.arguments['navigationSession'], token);
    }
  });

  test('a late one-shot reply cannot revive a cancelled request or replace a new one', () async {
    final oldFix = Completer<Map<String, Object>>();
    final newFix = Completer<Map<String, Object>>();
    var currentCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'currentLocation') {
        return ++currentCalls == 1 ? oldFix.future : newFix.future;
      }
      return null;
    });
    final service = NativeNavigationServices(
      MapProvider.apple,
      channel: channel,
    );
    final first = service.current();
    final cancelled = expectLater(
      first,
      throwsA(
        isA<NavigationFailure>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    final token = calls.single.arguments['fixSession'];
    expect(token, isA<String>());
    await service.stop();
    expect(calls.last.arguments['fixSession'], token);
    final second = service.current();
    await Future<void>.delayed(Duration.zero);
    expect(calls.last.arguments['fixSession'], isNot(token));
    const packet = {
      'coordinate': {'latitude': 22.3, 'longitude': 114.1},
      'accuracy': 13.0,
      'ageSeconds': 0.0,
      'sampledAtMillis': 1800000000123,
    };
    oldFix.complete(packet);
    await cancelled;
    newFix.complete(packet);
    expect((await second).sampledAt!.millisecondsSinceEpoch, 1800000000123);
  });

  test(
    'platform uses the acquisition time unchanged, not current callback time',
    () async {
      final service = NativeNavigationServices(
        MapProvider.apple,
        channel: channel,
      );
      final first = await service.current();
      final second = await service.current();
      expect(first.sampledAt!.millisecondsSinceEpoch, 1800000000123);
      expect(second.sampledAt, first.sampledAt);
      expect(first.accuracy, 13);
      expect(first.ageSeconds, 3);
    },
  );
}
