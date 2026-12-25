import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/ui/guide_live_question.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/recognition_session.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'recognition_session_test.dart' show Camera;

void main() {
  test('invalid route context and expired observed frame cannot revive', () {
    var now = 1000, routeEpoch = 1;
    final guard = expiringGuideValidity(
      observedAtMs: 1000,
      clock: () => now,
      current: () => routeEpoch == 1,
    );
    expect(guard(), isTrue);
    routeEpoch++;
    expect(guard(), isFalse);
    routeEpoch = 1;
    expect(guard(), isFalse);
    final expired = expiringGuideValidity(
      observedAtMs: 1000,
      clock: () => now,
      current: () => true,
    );
    now = 4000;
    expect(expired(), isFalse);
    now = 1005;
    expect(expired(), isFalse);
  });

  testWidgets(
    'ready needs same live owner and fresh healthy inference even empty',
    (tester) async {
      var now = 10000;
      final camera = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: Announcer(speaker: NullSpeaker()),
        speakObjects: () => false,
        clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      );
      await session.setRunning(true);
      expect(session.ready, isTrue);
      expect(guideQuestionReady(session, taskCurrent: true), isFalse);
      camera.events.add(
        VisionFrame(
          detections: const [],
          inferenceMs: 1,
          frameWidth: 100,
          frameHeight: 100,
          cameraHealth: CameraViewIssue.clear,
          observedAtMs: now,
        ),
      );
      await tester.pump();
      expect(guideQuestionReady(session, taskCurrent: true), isTrue);
      expect(guideQuestionReady(session, taskCurrent: false), isFalse);
      now += 3000;
      expect(guideQuestionReady(session, taskCurrent: true), isFalse);
      session.dispose();
      await tester.pump();
      unawaited(camera.events.close());
    },
  );

  testWidgets(
    'real local question expires across navigation cue or camera-health break',
    (tester) async {
      final camera = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      const base = 100000;
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: Announcer(speaker: NullSpeaker()),
        speakObjects: () => false,
        clock: () => DateTime.fromMillisecondsSinceEpoch(base),
      );
      await session.setRunning(true);
      Future<void> frame(CameraViewIssue issue, int offset) async {
        camera.events.add(
          VisionFrame(
            cameraHealth: issue,
            observedAtMs: base + offset,
            detections: const [
              Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1),
            ],
            inferenceMs: 1,
            frameWidth: 100,
            frameHeight: 100,
          ),
        );
        await tester.pump();
      }

      await frame(CameraViewIssue.clear, -2000);
      final settings = AppSettings.memory();
      int routeEpoch = 0;
      GuideQuestionAnswer? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final snapshot = routeEpoch;
                  answer = await askLiveGuideQuestion(
                    context,
                    session: session,
                    settings: settings,
                    voiceAvailable: false,
                    taskCurrent: () => snapshot == routeEpoch,
                    clock: () => base,
                  );
                },
                child: const Text('Ask guide'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ask guide'));
      await tester.pumpAndSettle();
      routeEpoch++;
      await tester.tap(find.text('中間有咩？'));
      await tester.pumpAndSettle();
      expect(answer, isNull);
      await frame(CameraViewIssue.clear, -1000);
      await tester.tap(find.text('Ask guide'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('中間有咩？'));
      await tester.pumpAndSettle();
      expect(answer?.text, contains('垃圾桶'));
      expect(answer!.isCurrent(), isTrue);
      await frame(CameraViewIssue.lowDetail, -800);
      expect(answer!.isCurrent(), isFalse);
      await frame(CameraViewIssue.clear, -600);
      await frame(CameraViewIssue.clear, -200);
      expect(answer!.isCurrent(), isFalse);
      session.dispose();
      await tester.pump();
      unawaited(camera.events.close());
    },
  );
}
