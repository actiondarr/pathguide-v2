import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/platform_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const events = MethodChannel('hk.pathguide/navigation/location');
  const methods = MethodChannel('g69/tests/location');
  final msg = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  test('R14 recorded/ordinary listener cannot seize another GPS lease; late native cancel leaves new session intact', () async {
    final incoming = <MethodCall>[],
        commands = <MethodCall>[],
        lateCancel = Completer<void>();
    msg.setMockMethodCallHandler(methods, (c) async {
      commands.add(c);
      return null;
    });
    msg.setMockMethodCallHandler(events, (c) async {
      incoming.add(c);
      if (c.method == 'cancel' && !lateCancel.isCompleted) {
        await lateCancel.future;
      }
      return null;
    });
    addTearDown(() {
      if (!lateCancel.isCompleted) lateCancel.complete();
      msg.setMockMethodCallHandler(events, null);
      msg.setMockMethodCallHandler(methods, null);
    });
    final a = NativeNavigationServices(
      MapProvider.apple,
      channel: methods,
      recordedTrack: true,
    );
    final b = NativeNavigationServices(MapProvider.apple, channel: methods);
    final sa = a.updates.listen((_) {});
    await a.start();
    await Future<void>.delayed(Duration.zero);
    final tokenA = (incoming.single.arguments as Map?)?['navigationSession'];
    expect(tokenA, isA<String>());
    expect(commands.single.arguments['navigationSession'], tokenA);
    final errors = <Object>[];
    final rejected = b.updates.listen((_) {}, onError: errors.add);
    await Future<void>.delayed(Duration.zero);
    expect(errors, isNotEmpty);
    await expectLater(b.start(), throwsA(isA<NavigationFailure>()));
    await rejected.cancel();
    expect(incoming.length, 1);
    final cancelled = sa.cancel();
    await a.stop();
    await Future<void>.delayed(Duration.zero);
    final sb = b.updates.listen((_) {});
    await b.start();
    await Future<void>.delayed(Duration.zero);
    final tokenB = (incoming.last.arguments as Map)['navigationSession'];
    expect(tokenB, isA<String>());
    expect(tokenB, isNot(tokenA));
    expect(incoming.map((v) => v.method), ['listen', 'cancel', 'listen']);
    expect(incoming[1].arguments['navigationSession'], tokenA);
    lateCancel.complete();
    await cancelled;
    await b.stop();
    await sb.cancel();
    expect(commands.last.arguments['navigationSession'], tokenB);
  });
}
