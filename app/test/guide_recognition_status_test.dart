import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/guide_recognition_status.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/vision/recognition_session.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'recognition_session_test.dart' as fixture;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'actual session state and fixed retry remain accessible at compact 2x text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      final first = fixture.Camera(), second = fixture.Camera();
      final cameras = [first, second];
      var creations = 0;
      final session = RecognitionSession(
        createSource: () => cameras[creations++],
        announcer: Announcer(speaker: NullSpeaker()),
      );
      final run = session.setRunning(true);
      await tester.pump();
      expect(
        guideRecognitionPhase(session, enabled: true, taskActive: true),
        GuideRecognitionPhase.starting,
      );
      first.ready.complete(
        const VisionSourceStatus(ok: false, message: 'permission denied'),
      );
      await run;
      expect(
        guideRecognitionPhase(session, enabled: true, taskActive: true),
        GuideRecognitionPhase.permission,
      );
      const language = AppLanguage.english;
      GuideRoundAction action(String label) => GuideRoundAction(
        label: label,
        icon: Icons.help_outline,
        onPressed: () {},
        size: GuideActionSize.compact,
      );
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2),
              ),
              child: ListenableBuilder(
                listenable: session,
                builder: (_, _) => GuideCameraStage(
                  preview: const ColoredBox(color: Colors.black),
                  title: const GuideRouteHeading(title: 'Indoor'),
                  end: action('End'),
                  help: action('SOS'),
                  repeat: action('Repeat'),
                  pause: action('Pause'),
                  more: action('More'),
                  question: action('Ask'),
                  scene: action('Scene'),
                  navigationStyle: true,
                  guidance: const Text(
                    'Turn left after the confirmed route landmark. '
                    'Keep this prolonged navigation message readable without covering other controls.',
                  ),
                  statusRibbon: GuideRecognitionStatus(
                    phase: guideRecognitionPhase(
                      session,
                      enabled: true,
                      taskActive: true,
                    ),
                    language: language,
                  ),
                  cameraStatusAction: guideRecognitionRetry(
                    session: session,
                    enabled: true,
                    taskActive: true,
                    language: language,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (final label in [
        'guide-title-backplate',
        'guide-compact-status-backplate',
      ]) {
        final panel = find.byKey(ValueKey(label));
        expect(panel, findsOneWidget);
        final decoration =
            tester.widget<DecoratedBox>(panel).decoration as BoxDecoration;
        expect(decoration.color, AppColors.background);
      }
      final retry = find.byKey(const ValueKey('guide-camera-retry'));
      expect(retry.hitTestable(), findsOneWidget);
      for (final label in [
        'End',
        'SOS',
        'Repeat',
        'Pause',
        'More',
        'Ask',
        'Scene',
      ]) {
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }
      await tester.ensureVisible(
        find.text('Camera permission required; check Settings'),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(retry);
      await tester.pump();
      second.ready.complete(
        const VisionSourceStatus(ok: true, message: 'ready'),
      );
      for (var i = 0; i < 20 && creations < 2; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(creations, 2);
      expect(first.disposed, 1);
      expect(find.byKey(const ValueKey('guide-camera-retry')), findsNothing);
      expect(find.text('Waiting for a fresh frame'), findsOneWidget);
      expect(
        guideRecognitionPhase(session, enabled: false, taskActive: true),
        GuideRecognitionPhase.off,
      );
      expect(
        guideRecognitionLabel(
          GuideRecognitionPhase.off,
          language,
          sharedRouteCameraRunning: true,
        ),
        'Object recognition off; route camera on',
      );
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await first.events.close();
      await second.events.close();
      await tester.pump();
    },
  );

  testWidgets('status reflects language and a real route camera remaining on', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: await g15CaptureTheme(tester),
        home: const Scaffold(
          body: GuideRecognitionStatus(
            phase: GuideRecognitionPhase.off,
            language: AppLanguage.chinese,
            sharedRouteCameraRunning: true,
          ),
        ),
      ),
    );
    expect(find.text('物件辨識已關閉；定位鏡頭仍開啟'), findsOneWidget);
    expect(find.text('物件辨識運作中'), findsNothing);
  });
}
