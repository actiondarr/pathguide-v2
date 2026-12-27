import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_camera_preview.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'support/g68_direction_fixture.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'navigation_test.dart' as fixture;
import 'recognition_session_test.dart' as vision;

void main() {
  test(
    'last active choice survives reload and overrides stale handoff',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      expect(settings.navigationRecognition, isTrue);
      expect(settings.recognitionForTrip(false), isFalse);
      await Future.wait([
        for (final value in [false, true, false])
          settings.setNavigationRecognition(value),
      ]);
      final disk = await SharedPreferences.getInstance();
      await disk.reload();
      final reopened = await AppSettings.load();
      expect(reopened.objectSpeech, isTrue);
      expect(reopened.recognitionForTrip(true), isFalse);
      await reopened.setObjectSpeech(false);
      await reopened.setNavigationRecognition(true);
      await disk.reload();
      final again = await AppSettings.load();
      expect(again.recognitionForTrip(false), isTrue);
      expect(again.objectSpeech, isFalse);
    },
  );

  for (final failure in [null, '未獲相機權限，請到設定允許後重試。', '模型未加載']) {
    testWidgets('A1–A7 GPS and camera independence, first failure: $failure', (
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
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      await settings.setObjectSpeech(false);
      final cameras = <vision.Camera>[];
      await tester.pumpWidget(
        MaterialApp(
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
                  cameras.isEmpty && failure != null
                      ? VisionSourceStatus(ok: false, message: failure)
                      : const VisionSourceStatus(ok: true, message: 'ready'),
                );
                cameras.add(camera);
                return camera;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      final toggle = find.byType(SwitchListTile);
      void checkSwitch(Tristate value) {
        // SwitchListTile merges the switch and its label for the platform.
        final data = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((n) => n.getSemanticsData())
            .singleWhere((d) => d.label.contains('導航時辨識'));
        expect(data.flagsCollection.isToggled, value);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
      }

      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      if (failure != null) {
        expect(cameras.single.disposed, 1);
        expect(nav.hasDirection, isTrue);
        expect(find.text(failure), findsOneWidget);
        // Both the fixed main-screen action and this modal offer the same
        // operation. Only the modal control is available while it is open.
        final retry = find.descendant(
          of: find.byType(WalkingRecognitionControls),
          matching: find.widgetWithText(OutlinedButton, '重試物件辨識'),
        );
        expect(retry, findsOneWidget);
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        expect(retry.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('guide-camera-retry')).hitTestable(),
          findsNothing,
        );
        expect(
          tester.semantics
              .simulatedAccessibilityTraversal()
              .map((node) => node.getSemanticsData())
              .where(
                (data) =>
                    data.label == '重試物件辨識' &&
                    data.hasAction(SemanticsAction.tap),
              ),
          hasLength(1),
        );
        await tester.tap(retry);
        // Drain cancellation of the previous broadcast subscription before retry.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      }
      final starts = failure == null ? 1 : 2;
      expect(cameras.length, starts);
      const frame = VisionFrame(
        detections: [
          Detection(id: 7, score: .95, cx: .5, cy: .5, w: .2, h: .2),
        ],
        inferenceMs: 2,
        frameWidth: 100,
        frameHeight: 100,
      );
      await settings.setObjectSpeech(true);
      for (final accuracy in [26.0, 5.0, 26.0, 5.0]) {
        services.now += const Duration(seconds: 1);
        emitSyntheticPosition(services, 0, accuracy: accuracy);
        if (accuracy == 5) {
          expect(nav.hasDirection, isFalse);
          expect(nav.holdReason, NavigationHoldReason.firstMatch);
          services.now += const Duration(seconds: 1);
          emitSyntheticPosition(services, 0, accuracy: accuracy);
          expect(nav.hasRouteMatch, true);
          expect(nav.hasDirection, false);
          services.now += const Duration(seconds: 1);
          emitSyntheticTravel(services, 1, course: 90, accuracy: accuracy);
          expect(nav.hasDirection, false);
          services.now += const Duration(seconds: 1);
          emitSyntheticTravel(services, 2, course: 90, accuracy: accuracy);
        }
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(
          nav.state,
          accuracy == 26
              ? NavigationState.locationPoor
              : NavigationState.navigating,
        );
        expect(nav.nextInstruction().contains('距離下一步'), accuracy == 5);
        expect(cameras.length, starts);
        expect(cameras.last.disposed, 0);
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        cameras.last.events.add(frame);
        await tester.pumpAndSettle();
        expect(speaker.words, contains('畫面中央，垃圾桶'));
      }
      expect(speaker.words.where((word) => word == '畫面中央，垃圾桶'), hasLength(1));
      // Camera health is not a location or route signal.
      final cameraClock = DateTime.now().millisecondsSinceEpoch;
      Future<void> health(CameraViewIssue issue, int offset) async {
        cameras.last.events.add(
          VisionFrame(
            cameraHealth: issue,
            observedAtMs: cameraClock + offset,
            detections: frame.detections,
            inferenceMs: 2,
            frameWidth: 100,
            frameHeight: 100,
          ),
        );
        await tester.pumpAndSettle();
      }

      await health(CameraViewIssue.deviation, -2000);
      await health(CameraViewIssue.deviation, -1200);
      expect(nav.hasDirection, isTrue);
      expect(find.textContaining('手機偏離直向位置'), findsWidgets);
      services.now += const Duration(seconds: 1);
      emitSyntheticTravel(services, 3, course: 90, accuracy: 5);
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.navigating);
      expect(nav.hasDirection, isTrue);
      expect(cameras.length, starts);
      expect(cameras.last.disposed, 0);
      await health(CameraViewIssue.clear, -1000);
      await health(CameraViewIssue.clear, -500);
      expect(nav.hasDirection, isTrue);
      expect(cameras.length, starts);

      Future<void> tapText(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tapText('關閉物件播報');
      expect(settings.objectSpeech, isFalse);
      expect(nav.hasDirection, isTrue);
      expect(cameras.last.disposed, 0);
      await tapText('開啟物件播報');
      await tapText('精簡導航');
      expect(settings.navigationDetail, NavigationDetail.concise);
      await tapText('關閉');
      await repeatVerifiedNavigation(tester);
      expect(speaker.words.last, contains('距離下一步'));
      expect(speaker.words.last, isNot(contains('路線剩餘約')));
      expect(nav.hasDirection, isTrue);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tapText('詳細導航');
      await tapText('關閉');
      await repeatVerifiedNavigation(tester);
      expect(speaker.words.last, contains('路線剩餘約'));
      expect(cameras.length, starts);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      checkSwitch(Tristate.isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      checkSwitch(Tristate.isFalse);
      expect(cameras.last.disposed, 1);
      final disk = await SharedPreferences.getInstance();
      await disk.reload();
      expect(disk.getBool('navigationRecognition'), isFalse);
      expect(disk.getBool('objectSpeech'), isTrue);
      emitSyntheticPosition(services, 0, accuracy: 26);
      emitSyntheticPosition(services, 0);
      await tester.runAsync(() async {
        await nav.pause();
        await nav.start();
      });
      confirmSyntheticDirection(
        services,
        nav,
        course: 90,
        firstEast: 1,
        secondEast: 2,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(cameras, hasLength(starts));
      expect(nav.hasDirection, isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(cameras, hasLength(starts + 1));
      await disk.reload();
      expect(disk.getBool('navigationRecognition'), isTrue);
      checkSwitch(Tristate.isTrue);
      semantics.dispose();
      await tester.runAsync(nav.end);
      await tester.pumpAndSettle();
      final count = speaker.words.length;
      cameras.last.events.add(frame);
      await tester.pumpAndSettle();
      expect(speaker.words, hasLength(count));
      expect(cameras.last.disposed, 1);
      await tester.pumpWidget(const SizedBox());
      for (final camera in cameras) {
        await camera.events.close();
      }
      await tester.runAsync(services.stream.close);
    });
  }
}
