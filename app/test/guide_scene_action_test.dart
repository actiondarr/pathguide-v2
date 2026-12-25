import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/scene/live_scene_signal.dart';
import 'package:pathguide/scene/live_scene_controller.dart';
import 'package:pathguide/ui/guide_scene_copy.dart';
import 'package:pathguide/scene/scene_backend.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/ui/guide_scene_action.dart';

import 'support/fake_menu.dart';
import 'support/g15_capture.dart';

class _NoRequests implements SceneBackend {
  int calls = 0;
  @override
  Future<SceneReply> describe(
    Uint8List jpeg,
    String requestId, {
    bool Function()? isCurrent,
  }) async {
    calls++;
    throw StateError('A sample request was not expected');
  }
}

void main() {
  test('scene reasons come from evidence; stop stays accessible; zero requests', () {
    final backend = _NoRequests();
    final controller = LiveSceneController(capture: () async => null, backend: backend, speaker: MenuTestSpeaker());
    addTearDown(controller.dispose);
    ({String label, String? hint}) copy({bool ready = true, bool running = false, bool configured = true, bool permission = false, bool english = true}) =>
      guideSceneCopy(english: english, configured: configured, running: running, ready: ready, scene: controller, permissionDenied: permission);
    expect(copy(configured: false, permission: true).label, 'Scene descriptions unavailable');
    expect(copy(permission: true).hint, contains('camera access'));
    expect(copy(ready: false).label, 'Scene descriptions not ready');
    controller.failure = 'unavailable';
    expect(copy().hint, contains('cause is not confirmed'));
    expect(copy().hint, isNot(contains('connection')));
    controller.failure = 'network-request-failed';
    expect(copy().label, 'Retry scene descriptions');
    expect(copy().hint, contains('Check the connection'));
    expect(guideSceneMayStart(controller), isTrue);
    controller.stopReason = 'daily-count';
    controller.restricted = true;
    expect(guideSceneMayStart(controller), isFalse);
    expect(copy(english: false).label, '場景描述已到用量上限');
    expect(copy(running: true).label, 'Stop descriptions');
    expect(copy(running: true).hint, contains('limit reached'));
    controller.stopReason = 'window-expired';
    expect(copy().hint, contains('not authorised'));
    controller.failure = ''; controller.stopReason = null; controller.usageUnknown = true;
    expect(copy().hint, contains('Usage for the last request is unknown'));
    expect(backend.calls, 0);
  });

  testWidgets('same-camera descriptions require consent and stop on demand', (
    tester,
  ) async {
    final backend = _NoRequests();
    final updates = StreamController<LiveSceneUpdate>.broadcast();
    final list = <bool>[];
    final objectSpeech = <bool>[];
    final input = (
      identity: Object(),
      updates: updates.stream,
      configure: (bool enabled) async {
        list.add(enabled);
        return true;
      },
      capture: () async => null as Uint8List?,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuideSceneAction(
            settings: AppSettings.memory(),
            voice: SpeechCoordinator(MenuTestSpeaker()),
            taskCurrent: () => true,
            allowObjects: objectSpeech.add,
            input: input,
            backend: backend,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('場景描述'));
    await tester.pumpAndSettle();
    expect(list, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(list, isEmpty);
    await tester.tap(find.byTooltip('場景描述'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同意並開始'));
    await tester.pumpAndSettle();
    expect(list, [true]);
    expect(objectSpeech.last, isFalse);
    await tester.tap(find.byTooltip('停止描述'));
    await tester.pumpAndSettle();
    expect(list, [true, false]);
    expect(objectSpeech.last, isTrue);
    expect(backend.calls, 0);
    await tester.pumpWidget(const SizedBox());
    await updates.close();
  });
  testWidgets('disabled scene has truthful label and never configures camera', (
    t,
  ) async {
    final updates = StreamController<LiveSceneUpdate>.broadcast();
    final toggles = <bool>[];
    final theme = await g15CaptureTheme(t);
    final handle = t.ensureSemantics();
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: GuideSceneAction(
            settings: AppSettings.memory(),
            voice: SpeechCoordinator(MenuTestSpeaker()),
            taskCurrent: () => true,
            allowObjects: (_) {},
            input: (
              identity: Object(),
              updates: updates.stream,
              configure: (bool value) async {
                toggles.add(value);
                return true;
              },
              capture: () async => null as Uint8List?,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('場景描述未啟用'), findsOneWidget);
    expect(
      t.getSemantics(find.bySemanticsLabel('場景描述未啟用')).getSemanticsData().hint,
      contains('未啟用'),
    );
    expect(t.widget<IconButton>(find.byType(IconButton)).onPressed, isNull);
    expect(toggles, isEmpty);
    handle.dispose();
    await t.pumpWidget(const SizedBox());
    await updates.close();
  });
}
