import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'g75_mall_safety_ui_test.dart' show mallSafetyUiFixture;
import 'g75_routine_recognition_test.dart' show chair, safety;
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
  for (final reader in [false, true]) {
    testWidgets(
      'G76 indoor coexisting P0 and current routine after turn reader=$reader',
      (t) async {
        final h = mallSafetyUiFixture(t, english: false, compact: false);
        final camera = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        addTearDown(camera.events.close);
        await h.ready(reader: reader, detector: camera);
        final output = reader ? h.ax : h.tts;
        Future<void> frame(bool safetyOnly) async {
          await h.until(() => camera.events.hasListener);
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          camera.events.add(
            VisionFrame(
              detections: [if (safetyOnly) safety else chair()],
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
        }

        try {
          await frame(false);
          expect(output.where((w) => w.contains('椅')), isEmpty);
          await h.toFork();
          await h.until(() => output.any((w) => w.contains('喺呢度右轉')));
          await frame(false);
          expect(output.where((w) => w.contains('椅')), isEmpty);
          // Existing urgent label policy must remain available after the
          // steering sentence. No general object output can replace steering.
          await frame(true);
          if (reader) {
            // Native screen-reader submission does not report playback.
            // Preserve Build75's protected navigation speech interval. A
            // routine or urgent label must not obscure the turn currently
            // being spoken; a fresh P0 observation after the interval is
            // still eligible under the original policy.
            expect(output.where((w) => w.contains('垃圾桶')), isEmpty);
            final turnMessage = output.lastWhere((w) => w.contains('喺呢度右轉'));
            final quietMs = (turnMessage.runes.length * 160).clamp(3000, 10000);
            await t.runAsync(
              () => Future<void>.delayed(Duration(milliseconds: quietMs + 100)),
            );
            await frame(true);
          }
          expect(output.where((w) => w.contains('垃圾桶')), hasLength(1));
          expect(h.full, contains('喺呢度右轉'));
          await h.frame(5, steps: 9, still: false);
          await h.frame(5, steps: 9);
          await h.frame(5, steps: 9);
          expect(h.full, contains('沿已錄通道繼續行'));
          expect(output.where((w) => w.contains('椅')), isEmpty);
          if (reader) {
            final walk = output.lastWhere((w) => w.contains('沿已錄通道繼續行'));
            final quietMs = (walk.runes.length * 160).clamp(3000, 10000);
            await t.runAsync(
              () => Future<void>.delayed(Duration(milliseconds: quietMs + 100)),
            );
          }
          await frame(false);
          expect(output.where((w) => w.contains('椅')), hasLength(1));
          expect(
            (reader ? h.tts : h.ax).where(
              (w) => w.contains('椅') || w.contains('垃圾桶') || w.contains('右轉'),
            ),
            isEmpty,
          );
          debugPrint(
            'G76 indoor native/current output reader=$reader: $output',
          );
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
