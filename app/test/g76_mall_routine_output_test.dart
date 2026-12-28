import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'g75_mall_safety_ui_test.dart' show mallSafetyUiFixture;
import 'g75_routine_recognition_test.dart' show chair;
import 'recognition_session_test.dart' show Camera;

void main() {
  for (final stage in [
    'unknown entrance',
    'verified fork turn',
    'verified straight',
  ]) {
    testWidgets(
      'G76 indoor user hears routine object only in verified straight: $stage',
      (t) async {
        final h = mallSafetyUiFixture(t, english: false, compact: false);
        final camera = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        addTearDown(camera.events.close);
        await h.ready(reader: false, detector: camera);
        try {
          if (stage == 'verified fork turn') {
            await h.toFork();
            await h.until(() => h.tts.any((s) => s.contains('喺呢度右轉')));
          } else if (stage == 'verified straight') {
            await h.frame(1);
            await h.frame(1);
            expect(h.full, contains('直行'));
          } else {
            expect(h.turn, isFalse);
            expect(h.full, anyOf(contains('企定'), contains('核對')));
          }
          await h.until(() => camera.events.hasListener);
          final held = h.full;
          final before = h.tts.length;
          camera.events.add(
            VisionFrame(
              detections: [chair()],
              inferenceMs: 2,
              frameWidth: 720,
              frameHeight: 1280,
              cameraHealth: CameraViewIssue.clear,
              observedAtMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          for (var n = 0; n < 35; n++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await t.pump();
          }
          final sent = h.tts.skip(before).toList();
          debugPrint('G76 indoor $stage held=$held new speech=$sent');
          expect(
            sent.where((s) => s.contains('椅')).length,
            stage == 'verified straight' ? 1 : 0,
          );
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
