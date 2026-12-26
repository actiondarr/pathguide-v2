import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/guide_recognition_settings.dart';
import 'package:pathguide/ui/guide_recognition_status.dart';

void main() {
  testWidgets(
    'compact replay model unavailable and long direction-ready note retain all control targets and scrollable guidance',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      final settings = AppSettings.memory(language: AppLanguage.english);
      addTearDown(settings.dispose);
      final semantics = t.ensureSemantics();
      final pressed = <String>[];
      GuideRoundAction action(String label, IconData icon) => GuideRoundAction(
        label: label,
        icon: icon,
        onPressed: () => pressed.add(label),
      );
      const longNote =
          'The companion confirmed this original connection, with no measured GPS direction. Recheck your actual position and next section orientation before continuing. A historical route does not guarantee current passage.';
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2),
              ),
              child: GuideCameraStage(
                preview: const ColoredBox(color: Colors.black),
                title: const GuideRouteHeading(
                  title: 'Familiar Routes',
                  destination: 'Bridge fixture with a very long name',
                ),
                end: action('End replay', Icons.close),
                help: action('Pause guidance and get help', Icons.sos),
                repeat: GuideRecognitionSettingsAction(
                  settings: settings,
                  sceneConfigured: false,
                ),
                pause: action('Recheck my location', Icons.my_location),
                more: action('More actions', Icons.more_horiz),
                question: action('Ask about the view', Icons.mic),
                scene: action(
                  'Scene descriptions unavailable',
                  Icons.center_focus_strong,
                ),
                navigationStyle: true,
                statusRibbon: const GuideRecognitionStatus(
                  phase: GuideRecognitionPhase.unavailable,
                  language: AppLanguage.english,
                ),
                cameraStatusAction: guideCameraRetryButton(
                  language: AppLanguage.english,
                  onPressed: () => pressed.add('Retry object recognition'),
                ),
                guidance: Column(
                  children: [
                    const Text(longNote),
                    FilledButton(
                      onPressed: () => pressed.add('Confirmed direction'),
                      child: const Text('Confirm next section direction'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final label in [
        'End replay',
        'Pause guidance and get help',
        'Recognition settings',
        'Recheck my location',
        'More actions',
        'Ask about the view',
        'Scene descriptions unavailable',
        'Retry object recognition',
      ]) {
        expect(
          find.byTooltip(label).hitTestable(),
          findsOneWidget,
          reason: label,
        );
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      final retry = find.byKey(const ValueKey('guide-camera-retry'));
      expect(retry.hitTestable(), findsOneWidget);
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(pressed, contains('Retry object recognition'));
      final dock = find.byKey(const ValueKey('guide-primary-controls'));
      final before = t.getRect(dock);
      final info = find.byKey(const ValueKey('guide-camera-scroll'));
      expect(t.getSize(info).height, greaterThan(0));
      final direction = find.widgetWithText(
        FilledButton,
        'Confirm next section direction',
      );
      await t.ensureVisible(direction);
      await t.pumpAndSettle();
      expect(direction.hitTestable(), findsOneWidget);
      await t.tap(direction);
      await t.pumpAndSettle();
      expect(pressed, contains('Confirmed direction'));
      expect(t.getRect(dock), before);
      expect(t.takeException(), isNull);
      semantics.dispose();
    },
  );
}
