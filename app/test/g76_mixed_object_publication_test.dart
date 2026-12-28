import 'dart:async';

import "package:flutter/foundation.dart";
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/recognition_session.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'g75_routine_recognition_test.dart' show chair, safety;
import 'recognition_session_test.dart' show Camera;
import 'support/fake_menu.dart';

class _PendingSpeaker extends MenuTestSpeaker {
  Completer<void>? gate;
  int stops = 0;
  @override
  Future<void> stop() async {
    ++stops;
    await gate?.future;
  }
}

void main() {
  testWidgets(
    'G76 mixed pending routine and P0: revoke stale words, new P0 stays eligible, cooldown still applies',
    (t) async {
      final sink = _PendingSpeaker();
      final voice = SpeechCoordinator(sink);
      final cam = Camera()
        ..ready.complete(const VisionSourceStatus(ok: true, message: 'ready'));
      var now = DateTime.utc(2030);
      var allowed = true;
      final announcer = Announcer(
        speaker: voice.channel(SpeechChannel.environment),
        allowsRoutine: () => allowed,
        clock: () => now,
      );
      final session = RecognitionSession(
        createSource: () => cam,
        announcer: announcer,
        clock: () => now,
      );
      Future<void> capture(List<Detection> ds, {int millis = 400}) async {
        now = now.add(Duration(milliseconds: millis));
        cam.events.add(
          VisionFrame(
            detections: ds,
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
        sink.gate = Completer<void>();
        final prev = sink.stops;
        await capture([safety, chair()]);
        expect(sink.stops, greaterThan(prev));
        expect(sink.utterances, isEmpty);
        // App enters a turn/stop. Revocation during the actual audio
        // preparation must prevent the mixed old utterance from submitting.
        allowed = false;
        announcer.recheckRoutinePermission();
        sink.gate!.complete();
        sink.gate = null;
        await t.pump();
        await t.pump();
        expect(sink.utterances, isEmpty);
        // Only a genuinely new captured P0 may speak, and the cancelled
        // receipt cannot establish a cooldown for this new observation.
        await capture([safety, chair()]);
        expect(sink.utterances, ['畫面中央，垃圾桶']);
        expect(sink.utterances.single, isNot(contains('椅')));
        await capture([safety, chair()]);
        expect(
          sink.utterances,
          hasLength(1),
          reason: 'Existing P0 per-class cooldown still applies',
        );
        // When the actual route becomes eligible, a current routine view is
        // again available; do not replay any old frame.
        allowed = true;
        await t.pump();
        expect(sink.utterances, hasLength(1));
        await capture([safety, chair()]);
        expect(sink.utterances, ['畫面中央，垃圾桶', '畫面中央，椅']);
        debugPrint(
          'G76 actual sink mixed revocation and current object output: ${sink.utterances}',
        );
      } finally {
        if (sink.gate?.isCompleted == false) sink.gate!.complete();
        session.dispose();
        await t.pump();
        await cam.events.close();
      }
    },
  );
}
