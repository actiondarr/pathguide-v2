import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/ui/guide_scene_action.dart';

import 'live_scene_test.dart' show Backend;
import 'support/fake_menu.dart';

void main() {
  testWidgets(
    '67-3 actual guidance scene: wait for stopped user and request consent before any capture',
    (t) async {
      final stream = StreamController<LiveSceneUpdate>.broadcast();
      var captures = 0;
      final calls = <bool>[];
      final backend = Backend();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GuideSceneAction(
              settings: AppSettings.memory(),
              voice: SpeechCoordinator(MenuTestSpeaker()),
              backend: backend,
              taskCurrent: () => true,
              allowObjects: (_) {},
              input: (
                identity: Object(),
                updates: stream.stream,
                configure: (enabled) async {
                  calls.add(enabled);
                  return true;
                },
                capture: () async {
                  captures++;
                  return Uint8List(1);
                },
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byTooltip('場景描述'));
      await t.pumpAndSettle();
      expect(find.textContaining('停低'), findsOneWidget);
      expect(find.textContaining('Qwen'), findsOneWidget);
      expect(captures, 0);
      expect(backend.calls, 0);
      expect(calls, isEmpty);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(captures, 0);
      expect(backend.calls, 0);
      expect(calls, isEmpty);
      await t.pumpWidget(const SizedBox());
      await stream.close();
    },
  );
}
