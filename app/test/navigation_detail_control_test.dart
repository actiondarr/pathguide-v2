import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_camera_preview.dart';
import 'package:pathguide/settings/app_settings.dart';

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'detail choices remain selected and reachable with double text ($english)',
      (tester) async {
        tester.view.physicalSize = const Size(340, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        await settings.setNavigationRecognition(false);
        await settings.setObjectSpeech(false);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: SingleChildScrollView(
                  child: NavigationDetailControl(settings: settings),
                ),
              ),
            ),
          ),
        );
        final concise = find.widgetWithText(
          ChoiceChip,
          english ? 'Concise guidance' : '精簡導航',
        );
        final detailed = find.widgetWithText(
          ChoiceChip,
          english ? 'Detailed guidance' : '詳細導航',
        );
        expect(tester.widget<ChoiceChip>(detailed).selected, isTrue);
        await tester.ensureVisible(concise);
        await tester.tap(concise);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(concise).selected, isTrue);
        expect(settings.navigationRecognition, isFalse);
        expect(settings.objectSpeech, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
