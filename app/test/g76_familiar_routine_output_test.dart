import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'g75_routine_recognition_test.dart' show chair;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestStore, TestLocation, RecordingSpeaker;
import 'recognition_session_test.dart' show Camera;

void main() {
  for (final stage in [
    'await position',
    'verified straight',
    'verified approaching turn',
  ]) {
    testWidgets('G76 familiar route: routine object yield for $stage', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final loc = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(loc.events.close);
      final store = TestStore()..writes = 1;
      final snap = await store.save(
        'synthetic',
        '錄製測試',
        routeWith([
          (0, 0),
          (25, 0),
          (50, 0),
          (75, 0),
          (100, 0),
          (100, 25),
          (100, 50),
        ]),
      );
      final cfg = AppSettings.memory();
      final cam = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      addTearDown(cam.events.close);
      await cfg.setObjectSpeech(true);
      var sec = 0;
      try {
        await t.pumpWidget(
          MaterialApp(
            home: OutdoorReplayPage(
              snapshot: snap,
              settings: cfg,
              location: loc,
              speaker: speaker,
              clock: () => elapsed(sec),
              wallClock: () => at(sec),
              visionFactory: () => cam,
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('開始重行'));
        await t.pumpAndSettle();
        Future<void> pos(int time, int x, {double? course}) async {
          sec = time;
          loc.events.add(
            fix(
              sec,
              x,
              0,
              speed: course == null ? 0 : 1.4,
              course: course,
              courseAccuracy: course == null ? null : 3,
            ),
          );
          await t.pump();
          await t.pumpAndSettle();
        }

        if (stage != 'await position') {
          await pos(1, 0);
          await pos(2, 0);
          await pos(5, 4, course: 90);
          await pos(8, 8, course: 90);
          expect(
            speaker.spoken.any((s) => s.contains('已對上實錄軌跡')),
            isTrue,
            reason: speaker.spoken.toString(),
          );
        }
        if (stage == 'verified approaching turn') {
          for (var x = 10; x <= 90; x += 2) {
            await pos(x, x, course: 90);
          }
          expect(
            speaker.spoken.any((s) => s.contains('轉')),
            isTrue,
            reason: speaker.spoken.toString(),
          );
        }
        expect(cam.events.hasListener, isTrue);
        final before = speaker.spoken.length;
        cam.events.add(
          VisionFrame(
            detections: [chair()],
            inferenceMs: 2,
            frameWidth: 720,
            frameHeight: 1280,
            cameraHealth: CameraViewIssue.clear,
            observedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await t.pump();
        await t.pumpAndSettle();
        final sent = speaker.spoken.skip(before).toList();
        debugPrint(
          'G76 familiar $stage before=${speaker.spoken.take(before).toList()} new=$sent',
        );
        expect(
          sent.where((s) => s.contains('椅')).length,
          stage == 'verified straight' ? 1 : 0,
        );
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    });
  }
}
