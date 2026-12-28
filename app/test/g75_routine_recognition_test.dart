import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/recognition_session.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'recognition_session_test.dart' show Camera;
import 'support/fake_menu.dart';

Detection chair({double x = .5, double y = .5}) => Detection(
  id: 111,
  score: .95,
  cx: x,
  cy: y,
  w: .1,
  h: .1,
  conditionalSpeechConfirmed: true,
  conditionalSpeechScore: .92,
);

const safety = Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1);

class _GateSpeaker extends MenuTestSpeaker {
  Completer<void>? gate;
  int stops = 0;
  @override
  Future<void> stop() async {
    ++stops;
    await gate?.future;
  }
}

void main() {
  for (final mode in [null, 'dual_trial']) {
    testWidgets(
      'G75 unchanged routine object stays quiet; fresh reappearance is eligible; mode=$mode',
      (t) async {
        final camera = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        final speaker = MenuTestSpeaker();
        var now = DateTime.utc(2026, 12, 29);
        final session = RecognitionSession(
          createSource: () => camera,
          announcer: Announcer(speaker: speaker, clock: () => now),
          clock: () => now,
        );
        Future<void> capture(
          List<Detection> detections, {
          Set<int> classes = const {111, 7},
        }) async {
          const interval = Duration(milliseconds: 400);
          now = now.add(interval);
          camera.events.add(
            VisionFrame(
              detections: detections,
              cameraHealth: CameraViewIssue.clear,
              observedAtMs: now.millisecondsSinceEpoch,
              observedClassIds: mode == null ? null : classes,
              modelMode: mode,
              inferenceMs: 20,
              frameWidth: 720,
              frameHeight: 1280,
            ),
          );
          await t.pump(interval);
          await t.pump();
        }

        try {
          await session.setRunning(true);
          await capture([chair()]);
          expect(speaker.utterances, ['畫面中央，椅']);
          // More than two existing repeat cooldown periods of genuine
          // independent, valid frames, with the same qualified image footprint.
          for (int i = 0; i < 30; ++i) {
            if (mode != null && i.isOdd) {
              // Another detector sampled other classes. This is not evidence
              // the chair has disappeared!
              await capture([], classes: const {7});
            } else {
              await capture([chair()]);
            }
          }
          expect(speaker.utterances, ['畫面中央，椅']);
          expect(session.ready, isTrue);
          await capture([]);
          await capture([]);
          await capture([chair()]);
          expect(speaker.utterances, ['畫面中央，椅', '畫面中央，椅']);
          // Real motion or new bounding evidence does not bypass cooldown.
          await capture([chair(y: .72)]);
          expect(speaker.utterances, hasLength(2));
          for (var i = 0; i < 14; ++i) {
            await capture([chair(y: .72)]);
          }
          expect(speaker.utterances, hasLength(3));
        } finally {
          session.dispose();
          await t.pump();
          await camera.events.close();
        }
      },
    );
  }

  testWidgets('G75 preserves periodic existing safety label and expiry', (
    t,
  ) async {
    final camera = Camera()
      ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
    final speaker = MenuTestSpeaker();
    var now = DateTime.utc(2026, 12, 29);
    final session = RecognitionSession(
      createSource: () => camera,
      announcer: Announcer(speaker: speaker, clock: () => now),
      clock: () => now,
    );
    try {
      await session.setRunning(true);
      for (var i = 0; i < 15; ++i) {
        now = now.add(const Duration(milliseconds: 400));
        camera.events.add(
          VisionFrame(
            detections: const [safety],
            cameraHealth: CameraViewIssue.clear,
            observedAtMs: now.millisecondsSinceEpoch,
            inferenceMs: 20,
            frameWidth: 720,
            frameHeight: 1280,
          ),
        );
        await t.pump(const Duration(milliseconds: 400));
        await t.pump();
      }
      expect(speaker.utterances, ['畫面中央，垃圾桶', '畫面中央，垃圾桶']);
      await t.pump(const Duration(milliseconds: 3001));
      expect(session.frame, isNull);
      expect(speaker.utterances, hasLength(2));
    } finally {
      session.dispose();
      await t.pump();
      await camera.events.close();
    }
  });

  testWidgets(
    'G75 routine cue queued at the real speech boundary cannot resume old camera view',
    (t) async {
      final output = _GateSpeaker();
      var now = DateTime.utc(2026, 12, 29);
      final voice = SpeechCoordinator(output);
      final camera = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      final announcer = Announcer(
        speaker: voice.channel(SpeechChannel.environment),
        clock: () => now,
      );
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: announcer,
        clock: () => now,
      );
      Future<void> capture(Detection d) async {
        now = now.add(const Duration(milliseconds: 400));
        camera.events.add(
          VisionFrame(
            detections: [d],
            modelMode: 'dual_trial',
            observedClassIds: const {111},
            observedAtMs: now.millisecondsSinceEpoch,
            inferenceMs: 10,
            frameWidth: 720,
            frameHeight: 1280,
          ),
        );
        await t.pump();
        await t.pump();
      }

      try {
        await session.setRunning(true);
        await t.pump();
        output.gate = Completer<void>();
        final oldStops = output.stops;
        await capture(chair());
        expect(output.stops, greaterThan(oldStops));
        expect(output.utterances, isEmpty);
        await capture(chair(y: .72));
        output.gate!.complete();
        output.gate = null;
        await t.pump();
        await t.pump();
        expect(
          output.utterances,
          isEmpty,
          reason:
              'old camera view no longer current at the actual sound boundary',
        );
        await capture(chair(y: .72));
        expect(output.utterances, ['畫面中央，椅']);
      } finally {
        if (output.gate?.isCompleted == false) output.gate!.complete();
        session.dispose();
        await t.pump();
        await camera.events.close();
      }
    },
  );

  test('G75 an unobserved model category is not absence and P0 repeat remains available', () async {
    final speaker = MenuTestSpeaker();
    var now = DateTime.utc(2026, 12, 29);
    final announcer = Announcer(speaker: speaker, clock: () => now);
    Future<void> send(List<Detection> dets, Set<int> observed) async {
      now = now.add(const Duration(milliseconds: 500));
      announcer.observeFrame(
        dets,
        observedAtMs: now.millisecondsSinceEpoch,
        observedClassIds: observed,
      );
      if (announcer.onFrame(
            dets,
            validFor: const Duration(milliseconds: 850),
          ) !=
          null) {
        await announcer.lastSpeech;
      }
    }

    await send([chair()], {111});
    for (int n = 0; n < 14; n++) {
      // Never turn model alternation into a false disappearance.
      if (n.isEven) {
        await send([safety], {7});
      } else {
        await send([chair()], {111});
      }
    }
    expect(speaker.utterances.where((s) => s.contains('椅')), hasLength(1));
    expect(speaker.utterances.where((s) => s.contains('垃圾桶')), hasLength(2));
  });
}
