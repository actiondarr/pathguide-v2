import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/ui/guide_scene_action.dart';

import 'live_scene_test.dart' show Backend;
import 'support/fake_menu.dart';

class _SlowOutput extends MenuTestSpeaker {
  final delayedStop = Completer<void>();
  bool held = true;
  int stopping = 0;
  @override
  Future<void> stop() async {
    stopping++;
    if (held) await delayedStop.future;
  }

  void release() {
    held = false;
    if (!delayedStop.isCompleted) delayedStop.complete();
  }
}

void main() {
  for (final stale in [true, false]) {
    testWidgets(
      '67-3 pending native audio rechecks actual scene age before submission (stale=$stale)',
      (t) async {
        final output = _SlowOutput(),
            backend = Backend(),
            stream = StreamController<LiveSceneUpdate>.broadcast();
        final voice = SpeechCoordinator(output);
        var now = DateTime.utc(2026, 12, 1);
        final identity = Object();
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GuideSceneAction(
                settings: AppSettings.memory(),
                voice: voice,
                taskCurrent: () => true,
                allowObjects: (_) {},
                backend: backend,
                clock: () => now,
                input: (
                  identity: identity,
                  updates: stream.stream,
                  configure: (enabled) async => true,
                  capture: () async => Uint8List.fromList([42]),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.byTooltip('場景描述'));
        await t.pumpAndSettle();
        await t.tap(find.text('同意並開始'));
        await t.pumpAndSettle();
        for (var i = 1; i <= 3; i++) {
          now = now.add(const Duration(milliseconds: 150));
          stream.add(
            LiveSceneUpdate(
              LiveSceneSignal(
                sequence: i,
                luma: List.generate(64, (x) => x < 32 ? 40 : 180),
                attitude: [0, 0, math.sin(0), math.cos(0)],
                rotationRate: 0,
              ),
              null,
            ),
          );
          await t.pump();
        }
        expect(backend.calls, 1);
        backend.finish();
        await t.pump();
        expect(output.stopping, greaterThan(0));
        expect(output.utterances, isEmpty);
        if (stale) now = now.add(const Duration(milliseconds: 1001));
        output.release();
        await t.pump();
        await t.pump();
        expect(output.utterances, stale ? isEmpty : hasLength(1));
        await t.tap(find.byTooltip('停止描述'));
        await t.pumpAndSettle();
        await t.pumpWidget(const SizedBox());
        await stream.close();
      },
    );
  }
  testWidgets(
    '67-3 delayed configure cannot leave native observation enabled after cancellation',
    (t) async {
      final ack = Completer<bool>(),
          stream = StreamController<LiveSceneUpdate>.broadcast(),
          backend = Backend();
      final events = <bool>[], identity = Object();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GuideSceneAction(
              settings: AppSettings.memory(),
              voice: SpeechCoordinator(MenuTestSpeaker()),
              taskCurrent: () => true,
              allowObjects: (_) {},
              backend: backend,
              input: (
                identity: identity,
                updates: stream.stream,
                configure: (enabled) async {
                  events.add(enabled);
                  return enabled ? await ack.future : true;
                },
                capture: () async => Uint8List(1),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byTooltip('場景描述'));
      await t.pumpAndSettle();
      await t.tap(find.text('同意並開始'));
      await t.pumpAndSettle();
      expect(events, [true]);
      await t.tap(find.byTooltip('停止描述'));
      await t.pumpAndSettle();
      expect(events, [true, false]);
      ack.complete(true);
      await t.pumpAndSettle();
      expect(events, [true, false, false]);
      expect(backend.calls, 0);
      await t.pumpWidget(const SizedBox());
      await stream.close();
    },
  );
}
