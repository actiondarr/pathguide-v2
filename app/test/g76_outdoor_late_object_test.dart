import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'g75_routine_recognition_test.dart' show chair;
import 'navigation_test.dart' as gps;
import 'recognition_session_test.dart' show Camera;
import 'support/g68_direction_fixture.dart';

void main() {
  for (final expired in [false, true]) {
    testWidgets(
      'G76 proof checked across native preparation, routine outdoor output, GPS expired=$expired',
      (t) async {
        final service = gps.Services(),
            camera = Camera()
              ..ready.complete(
                const VisionSourceStatus(ok: true, message: 'ready'),
              );
        final nav = NavigationController(
          searchService: service,
          routeService: service,
          location: service,
          store: gps.MemoryStore(),
          clock: () => service.now,
          wallClock: () => syntheticNavigationWall(service),
        );
        const ch = MethodChannel('flutter_tts');
        final api =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var arm = false;
        Completer<void>? wait;
        final spoken = <String>[];
        api.setMockMethodCallHandler(ch, (c) async {
          if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
          if (c.method == 'setSharedInstance' && arm) {
            arm = false;
            await (wait = Completer<void>()).future;
          }
          if (c.method == 'speak') {
            spoken.add(c.arguments as String);
            scheduleMicrotask(
              () => api.handlePlatformMessage(
                ch.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              ),
            );
          }
          return 1;
        });
        addTearDown(() => api.setMockMethodCallHandler(ch, null));
        final cfg = AppSettings.memory();
        await cfg.setObjectSpeech(true);
        try {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: NavigationPage(
                  settings: cfg,
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  mapBuilder: (_, _) => const SizedBox(height: 50),
                  visionFactory: () => camera,
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          await nav.select(gps.place());
          await t.pumpAndSettle();
          final start = find.byKey(const ValueKey('outdoor-preview-start'));
          await t.ensureVisible(start);
          await t.tap(start);
          await t.pumpAndSettle();
          confirmSyntheticDirection(
            service,
            nav,
            course: 90,
            firstEast: 1,
            secondEast: 2,
          );
          await t.pumpAndSettle();
          expect(nav.hasDirection, isTrue);
          expect(spoken.any((w) => w.contains('方向')), isTrue);
          arm = true;
          camera.events.add(
            VisionFrame(
              detections: [chair()],
              observedAtMs: DateTime.now().millisecondsSinceEpoch,
              inferenceMs: 2,
              frameWidth: 720,
              frameHeight: 1280,
            ),
          );
          for (var i = 0; i < 60 && wait == null; i++) {
            await t.pump();
          }
          expect(
            wait,
            isNotNull,
            reason: 'A coordinate was not used to bypass the actual Flutter/native speech call.',
          );
          // No widget period elapses and no navigation update can preempt this
          // call. Only the navigation clock advances. The object image stays new.
          if (expired) service.now += const Duration(seconds: 11);
          expect(nav.hasDirection, !expired);
          wait!.complete();
          for (var i = 0; i < 40; i++) {
            await t.pump();
          }
          final got = spoken.where((w) => w.contains('椅')).toList();
          debugPrint('G76 native held while GPS expired=$expired actual=$got');
          expect(got.length, expired ? 0 : 1);
        } finally {
          if (wait != null && !wait!.isCompleted) wait!.complete();
          await t.pumpWidget(const SizedBox());
          await t.pump();
          await camera.events.close();
          await service.stream.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
