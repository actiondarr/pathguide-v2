import 'package:flutter/material.dart';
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
  for (final allowed in [false, true]) {
    testWidgets(
      'G76 real Start: new routine observation in ${allowed ? "verified straight" : "unverified stop"}',
      (t) async {
        final service = gps.Services();
        final nav = NavigationController(
          searchService: service,
          routeService: service,
          location: service,
          store: gps.MemoryStore(),
          clock: () => service.now,
          wallClock: () => syntheticNavigationWall(service),
        );
        final out = gps.RecordingNavigationSpeaker();
        final camera = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        final settings = AppSettings.memory();
        await settings.setObjectSpeech(true);
        try {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: NavigationPage(
                  settings: settings,
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  speaker: out,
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
          expect(start.hitTestable(), findsOneWidget);
          await t.tap(start);
          await t.pumpAndSettle();
          if (allowed) {
            confirmSyntheticDirection(
              service,
              nav,
              course: 90,
              firstEast: 1,
              secondEast: 2,
            );
            await t.pumpAndSettle();
          }
          expect(nav.hasDirection, allowed);
          expect(nav.walkingTask, isTrue);
          expect(camera.events.hasListener, isTrue);
          final prev = out.words.length;
          camera.events.add(
            VisionFrame(
              detections: [chair()],
              cameraHealth: null,
              observedAtMs: DateTime.now().millisecondsSinceEpoch,
              inferenceMs: 2,
              frameWidth: 720,
              frameHeight: 1280,
            ),
          );
          await t.pump();
          await t.pumpAndSettle();
          final sent = out.words.skip(prev).toList();
          debugPrint(
            'G76 outdoor real Start nav=${nav.state} direction=${nav.hasDirection} before=${out.words.take(prev).toList()} new=$sent',
          );
          expect(sent.where((s) => s.contains('椅')).length, allowed ? 1 : 0);
          if (!allowed) {
            // After the unrelated on-site companion has independently
            // established safety, supply real distinct course samples using
            // the original direction gate. This must not replay a pending
            // old frame; only a new observation is allowed to speak.
            confirmSyntheticDirection(
              service,
              nav,
              course: 90,
              firstEast: 1,
              secondEast: 2,
            );
            await t.pumpAndSettle();
            expect(nav.hasDirection, isTrue);
            expect(out.words.where((w) => w.contains('椅')), isEmpty);
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            camera.events.add(
              VisionFrame(
                detections: [chair()],
                observedAtMs: DateTime.now().millisecondsSinceEpoch,
                inferenceMs: 2,
                frameWidth: 720,
                frameHeight: 1280,
              ),
            );
            await t.pump();
            await t.pumpAndSettle();
            expect(out.words.where((w) => w.contains('椅')), hasLength(1));
            debugPrint(
              'G76 recovered outdoor new frame, no old queue: ${out.words}',
            );
          }
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.pump();
          await camera.events.close();
          await service.stream.close();
        }
      },
    );
  }
}
