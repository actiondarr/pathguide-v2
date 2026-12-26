import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/scene/scene_backend.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/ui/guide_scene_action.dart';
import 'package:pathguide/ui/guide_scene_copy.dart';

import 'support/fake_menu.dart';

class _NoCloud implements SceneBackend {
  int calls = 0;
  @override
  Future<SceneReply> describe(
    Uint8List jpeg,
    String requestId, {
    bool Function()? isCurrent,
  }) async {
    calls++;
    throw StateError('No cloud call allowed');
  }
}

void main() {
  for (final english in [false, true]) {
    test(
      '67-3: stationary consent describes local vs cloud and fresh recovery ($english)',
      () {
        final body = guideSceneConsent(english: english, navigation: true);
        for (final term
            in english
                ? ['Stop', 'Qwen', 'photo', 'position', 'directions']
                : ['停低', 'Qwen', '相片', '位置', '方向']) {
          expect(body, contains(term));
        }
        expect(
          guideSceneConsent(english: english, navigation: false),
          isNot(contains(english ? 'Trip directions pause' : '導航方向會暫停')),
        );
      },
    );
  }
  testWidgets(
    '67-3: cancel leaves route alone, consent holds before camera, wait fallback never resumes directions',
    (t) async {
      final backend = _NoCloud();
      final stream = StreamController<LiveSceneUpdate>.broadcast();
      final order = <String>[];
      final objects = <bool>[];
      final input = (
        identity: Object(),
        updates: stream.stream,
        configure: (bool enabled) async {
          order.add('camera:$enabled');
          return true;
        },
        capture: () async => null as Uint8List?,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GuideSceneAction(
              input: input,
              settings: AppSettings.memory(),
              voice: SpeechCoordinator(MenuTestSpeaker()),
              taskCurrent: () => true,
              allowObjects: objects.add,
              backend: backend,
              onStationaryChanged: (value) {
                order.add('hold:$value');
              },
            ),
          ),
        ),
      );
      await t.tap(find.byTooltip('場景描述'));
      await t.pumpAndSettle();
      expect(order, isEmpty);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(order, isEmpty);
      await t.tap(find.byTooltip('場景描述'));
      await t.pumpAndSettle();
      await t.tap(find.text('同意並開始'));
      await t.pumpAndSettle();
      expect(order, ['hold:true', 'camera:true']);
      expect(objects.last, false);
      await t.pump(const Duration(seconds: 5));
      await t.pump();
      expect(objects.last, true);
      expect(order, ['hold:true', 'camera:true']);
      expect(backend.calls, 0);
      await t.tap(find.byTooltip('停止描述'));
      await t.pumpAndSettle();
      expect(order, ['hold:true', 'camera:true', 'camera:false', 'hold:false']);
      expect(objects.last, true);
      await t.pumpWidget(const SizedBox());
      await stream.close();
    },
  );
}
