import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/vision/recognition_session.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/result_summary.dart';

class Camera implements VisionSource {
  final ready = Completer<VisionSourceStatus>();
  final events = StreamController<VisionFrame>.broadcast();
  int disposed = 0;
  @override
  String get displayName => 'test camera';
  @override
  Size get frameSize => const Size(100, 100);
  @override
  int get rotationDegrees => 0;
  @override
  double threshold = .3;
  @override
  Stream<VisionFrame> get frames => events.stream;
  @override
  Future<VisionSourceStatus> initialize() => ready.future;
  @override
  Future<VisionDiagnostics?> diagnostics() async => null;
  @override
  Future<void> dispose() async {
    disposed++;
  }
}

void main() {
  test('shared guidance revokes earlier classes and answers immediately, resumes only with fresh model evidence', () async {
    final camera = Camera()
      ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
    final speaker = _Speaker();
    var now = 100000;
    final session = RecognitionSession(
      createSource: () => camera,
      announcer: Announcer(speaker: speaker),
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
    );
    await session.setRunning(true);
    addTearDown(() async {
      await session.setRunning(false);
      session.dispose();
      await camera.events.close();
    });
    Future<void> send(
      String mode, {
      bool statusOnly = false,
      int? capture,
      int offset = 0,
      bool vehicle = false,
    }) async {
      camera.events.add(
        VisionFrame(
          detections: [
            if (!statusOnly)
              Detection(
                id: vehicle ? 57 : 7,
                score: .95,
                cx: .5,
                cy: .5,
                w: .2,
                h: .2,
              ),
          ],
          modelMode: mode,
          modelStatusOnly: statusOnly,
          modelModeReason: statusOnly ? 'load' : 'ready',
          observedClassIds: statusOnly
              ? const {}
              : PilotFrameCapabilities.forMode(mode),
          observedAtMs: capture ?? now,
          modelEvidenceAgeMs: offset.toDouble(),
          inferenceMs: 3,
          frameWidth: 640,
          frameHeight: 640,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    await send('dual_trial', vehicle: true);
    expect(session.frame!.detections.single.id, 57);
    var epoch = session.evidenceEpoch;
    final stops = speaker.stops;
    now += 20;
    await send('dual_restricted', statusOnly: true);
    expect(session.ready, false);
    expect(session.frame, isNull);
    expect(session.evidenceEpoch, greaterThan(epoch));
    expect(speaker.stops, greaterThan(stops));
    expect(session.status, contains(restrictedRecognition));
    epoch = session.evidenceEpoch;
    final cancelled = speaker.stops;
    await send('dual_restricted', statusOnly: true);
    expect(session.evidenceEpoch, epoch);
    expect(speaker.stops, cancelled);
    now += 10;
    await send('dual_trial', capture: now - 15, vehicle: true);
    expect(
      session.frame,
      isNull,
      reason: 'a delayed pre-transition car must not reauthorize an answer',
    );
    await send('dual_restricted');
    expect(session.ready, true);
    expect(session.frame!.observedClassIds, hasLength(20));
    now += 20;
    await send('primary_only', capture: now - 852);
    expect(session.frame, isNull);
    expect(session.ready, false);
    now += 10;
    await send('primary_only');
    expect(session.frame!.observedClassIds, hasLength(18));
    expect(session.status, primaryRecognition);
    now += 10;
    await send('recognition_paused', statusOnly: true);
    expect(session.frame, isNull);
    expect(session.status, pausedRecognition);
    expect(session.ready, false);
    now += 10;
    await send('dual_trial', statusOnly: true);
    expect(session.frame, isNull);
    expect(session.ready, false);
    expect(session.status, waitingRecognition);
    now += 10;
    await send('dual_trial', vehicle: true);
    expect(session.frame!.detections.single.id, 57);
    expect(session.frame!.observedClassIds, hasLength(98));
  });
  test('view obstruction drops recognition; fresh clear frames recover only active owner', () async {
    final camera = Camera()
      ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
    final speaker = _Speaker();
    final session = RecognitionSession(
      createSource: () => camera,
      announcer: Announcer(speaker: speaker),
    );
    await session.setRunning(true);
    final now = DateTime.now().millisecondsSinceEpoch;
    Future<void> send(CameraViewIssue health, int offset) async {
      camera.events.add(
        VisionFrame(
          cameraHealth: health,
          observedAtMs: now + offset,
          detections: const [
            Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1),
          ],
          inferenceMs: 2,
          frameWidth: 100,
          frameHeight: 100,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    await send(CameraViewIssue.clear, -2000);
    expect(session.frame, isNotNull);
    await send(CameraViewIssue.lowDetail, -1800);
    expect(session.frame, isNull);
    expect(session.ready, isFalse);
    final stops = speaker.stops;
    await send(CameraViewIssue.lowDetail, -1100);
    expect(speaker.stops, stops); // No TTS.stop per persistently bad frame.
    expect(session.cameraHealthNotice, isNotNull);
    await send(CameraViewIssue.clear, -1500);
    expect(session.frame, isNull);
    await send(CameraViewIssue.clear, -1000);
    expect(session.frame, isNull);
    await send(CameraViewIssue.clear, -600);
    expect(session.ready, isTrue);
    expect(session.frame, isNotNull);
    await send(CameraViewIssue.deviation, -500);
    expect(session.frame, isNull);
    await session.setRunning(false);
    await send(CameraViewIssue.clear, -100);
    expect(session.ready, isFalse);
    expect(session.frame, isNull);
    expect(camera.disposed, 1);
    session.dispose();
    await camera.events.close();
  });

  test('restart ignores late permission from the released camera', () async {
    final first = Camera(), second = Camera();
    final cameras = [first, second];
    final session = RecognitionSession(
      createSource: () => cameras.removeAt(0),
      announcer: Announcer(speaker: NullSpeaker()),
    );
    final start = session.setRunning(true);
    await Future<void>.delayed(Duration.zero);
    final stop = session.setRunning(false);
    final restart = session.setRunning(true);
    expect(first.disposed, 1);
    expect(session.source, isNull);
    first.ready.complete(const VisionSourceStatus(ok: true, message: 'old'));
    await start;
    await stop;
    await Future<void>.delayed(Duration.zero);
    expect(session.source, same(second));
    expect(session.ready, isFalse);
    expect(first.events.hasListener, isFalse);
    second.ready.complete(const VisionSourceStatus(ok: true, message: 'new'));
    await restart;
    expect(session.ready, isTrue);
    expect(session.status, 'new');
    session.dispose();
    await Future<void>.delayed(Duration.zero);
    expect([first.disposed, second.disposed], [1, 1]);
    await first.events.close();
    await second.events.close();
  });

  testWidgets('delayed, duplicate and older frames cannot renew navigation', (
    tester,
  ) async {
    final camera = Camera()
      ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
    final session = RecognitionSession(
      createSource: () => camera,
      announcer: Announcer(speaker: NullSpeaker()),
    );
    await session.setRunning(true);
    final now = DateTime.now().millisecondsSinceEpoch;
    Future<void> send(int observed) async {
      camera.events.add(
        VisionFrame(
          observedAtMs: observed,
          detections: const [],
          inferenceMs: 2,
          frameWidth: 100,
          frameHeight: 100,
        ),
      );
      await tester.pump();
    }

    await send(now - 3100);
    await send(now + 5000);
    expect(session.frame, isNull);
    await send(now - 2000);
    final accepted = session.frame;
    expect(accepted, isNotNull);
    await tester.pump(const Duration(milliseconds: 400));
    await send(now - 2000);
    await send(now - 2200);
    expect(session.frame, same(accepted));
    await tester.pump(const Duration(milliseconds: 600));
    expect(session.frame, isNull);
    expect(session.ready, isFalse);
    await send(DateTime.now().millisecondsSinceEpoch);
    expect(session.ready, isTrue);
    session.dispose();
    await tester.pump();
    await camera.events.close();
  });

  for (final closeStream in [true, false]) {
    testWidgets(
      'startup stream ${closeStream ? "closure" : "error"} beats late success',
      (tester) async {
        final camera = Camera();
        final session = RecognitionSession(
          createSource: () => camera,
          announcer: Announcer(speaker: NullSpeaker()),
        );
        final start = session.setRunning(true);
        await tester.pump();
        if (closeStream) {
          await camera.events.close();
        } else {
          camera.events.addError(StateError('lost stream'));
        }
        await tester.pump();
        final failure = session.failureNotice;
        expect(failure, isNotNull);
        camera.ready.complete(
          const VisionSourceStatus(ok: true, message: 'late success'),
        );
        await start;
        expect(session.ready, isFalse);
        await tester.pump(const Duration(seconds: 4));
        expect(session.failureNotice, failure);
        session.dispose();
        await tester.pump();
        if (!closeStream) await camera.events.close();
      },
    );
  }

  testWidgets(
    'expired navigation recognition withdraws speech and recovers on a new frame',
    (tester) async {
      final camera = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      final speaker = _Speaker();
      final announcer = Announcer(speaker: speaker);
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: announcer,
      );
      await session.setRunning(true);
      const frame = VisionFrame(
        detections: [
          Detection(id: 7, score: .95, cx: .5, cy: .5, w: .2, h: .2),
        ],
        inferenceMs: 2,
        frameWidth: 100,
        frameHeight: 100,
      );
      camera.events.add(frame);
      await tester.pump();
      expect(session.frame, isNotNull);
      final stops = speaker.stops;
      await tester.pump(const Duration(seconds: 3));
      expect(session.frame, isNull);
      expect(announcer.enabled, isFalse);
      expect(speaker.stops, greaterThan(stops));
      expect(session.status, contains('結果已過期'));
      expect(session.ready, isFalse);
      camera.events.add(frame);
      await tester.pump();
      expect(session.frame, isNotNull);
      expect(session.ready, isTrue);
      expect(announcer.enabled, isTrue);
      session.dispose();
      await tester.pump();
      await camera.events.close();
    },
  );
  test(
    'late camera permission after stop cannot restart or retain frames',
    () async {
      final camera = Camera();
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: Announcer(speaker: NullSpeaker()),
      );
      final start = session.setRunning(true);
      await Future<void>.delayed(Duration.zero);
      final stop = session.setRunning(false);
      expect(
        camera.disposed,
        1,
        reason: 'Release must reach native before permission returns',
      );
      camera.ready.complete(
        const VisionSourceStatus(ok: true, message: 'ready'),
      );
      await start;
      await stop;
      camera.events.add(
        const VisionFrame(
          detections: [],
          inferenceMs: 2,
          frameWidth: 100,
          frameHeight: 100,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(session.ready, false);
      expect(session.frame, isNull);
      expect(camera.disposed, 1);
      session.dispose();
      await camera.events.close();
    },
  );
  test('disposal during initialization releases the source after permission returns', () async {
    final camera = Camera();
    final session = RecognitionSession(
      createSource: () => camera,
      announcer: Announcer(speaker: NullSpeaker()),
    );
    final start = session.setRunning(true);
    await Future<void>.delayed(Duration.zero);
    session.dispose();
    camera.ready.complete(const VisionSourceStatus(ok: true, message: 'late'));
    await start;
    await Future<void>.delayed(Duration.zero);
    expect(camera.disposed, 1);
    await camera.events.close();
  });
  test(
    'a closed camera stream clears the current result and speech eligibility',
    () async {
      final camera = Camera();
      camera.ready.complete(
        const VisionSourceStatus(ok: true, message: 'ready'),
      );
      final announcer = Announcer(speaker: NullSpeaker());
      final session = RecognitionSession(
        createSource: () => camera,
        announcer: announcer,
      );
      await session.setRunning(true);
      camera.events.add(
        const VisionFrame(
          detections: [],
          inferenceMs: 2,
          frameWidth: 100,
          frameHeight: 100,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(session.frame, isNotNull);
      await camera.events.close();
      expect(session.frame, isNull);
      expect(session.ready, isFalse);
      expect(announcer.enabled, isFalse);
      await session.setRunning(false);
      session.dispose();
    },
  );
}

class _Speaker extends NullSpeaker {
  int stops = 0;
  @override
  Future<void> stop() async {
    stops++;
  }
}
