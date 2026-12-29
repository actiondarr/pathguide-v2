import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'support/g68_direction_fixture.dart';

import 'navigation_test.dart' as fixture;
import 'recognition_session_test.dart' as vision;
import 'support/g15_capture.dart';

void main() {
  testWidgets('navigation owns one camera; pause and background release it', (
    tester,
  ) async {
    final services = fixture.Services();
    final nav = NavigationController(
      searchService: services,
      routeService: services,
      location: services,
      store: fixture.MemoryStore(),
      clock: () => services.now,
      wallClock: () => syntheticNavigationWall(services),
    );
    await nav.select(fixture.place());
    await nav.start();
    confirmSyntheticDirection(
      services,
      nav,
      course: 90,
      firstEast: 1,
      secondEast: 2,
    );
    final speaker = fixture.RecordingNavigationSpeaker();
    final settings = AppSettings.memory();
    await settings.setObjectSpeech(false);
    final cameras = <vision.Camera>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: await g15CaptureTheme(tester),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: NavigationPage(
            settings: settings,
            controller: nav,
            speech: fixture.SilentSpeech(),
            speaker: speaker,
            mapBuilder: (_, _) => const SizedBox(height: 50),
            visionFactory: () {
              final camera = vision.Camera();
              camera.ready.complete(
                const VisionSourceStatus(ok: true, message: 'ready'),
              );
              cameras.add(camera);
              return camera;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('AI 助手'));
    await tester.pumpAndSettle();
    expect(find.text('暫停並開啟 AI 助手'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-camera')), findsNothing);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.text('關閉'));
    await tester.pumpAndSettle();
    expect(cameras.length, 1);
    expect(find.text('等候最新辨識畫面'), findsOneWidget);
    await captureG15(tester, 'u2-outdoor-waiting');
    const frame = VisionFrame(
      detections: [Detection(id: 7, score: .95, cx: .5, cy: .5, w: .2, h: .2)],
      inferenceMs: 2,
      frameWidth: 100,
      frameHeight: 100,
    );
    cameras.single.events.add(frame);
    await tester.pumpAndSettle();
    expect(speaker.words, isNot(contains('畫面中央，垃圾桶')));
    expect(find.text('物件辨識運作中'), findsOneWidget);
    await settings.setObjectSpeech(true);
    cameras.single.events.add(frame);
    await tester.pumpAndSettle();
    expect(speaker.words, contains('畫面中央，垃圾桶'));
    await settings.setObjectSpeech(false);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(speaker.words.last, contains('結果已過期'));
    expect(find.text('辨識畫面已過期'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('guide-camera-retry')).hitTestable(),
      findsOneWidget,
    );
    await captureG15(tester, 'u2-outdoor-expired');
    await repeatVerifiedNavigation(tester);
    expect(speaker.words.last, contains('距離下一步'));
    await tester.runAsync(() async {
      await nav.pause();
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    expect(cameras.single.disposed, 1);
    await tester.runAsync(() async {
      await nav.start();
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(cameras.length, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(cameras.last.disposed, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(cameras.length, 2); // Navigation must be explicitly resumed.
    await tester.pumpWidget(const SizedBox());
    for (final camera in cameras) {
      await camera.events.close();
    }
  });
}
