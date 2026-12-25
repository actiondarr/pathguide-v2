import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/guide_recognition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/g15_capture.dart';
import 'support/h5_runtime_controls.dart';

Future<void> tap(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      100,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  for (final compact in [false, true]) {
    testWidgets(
      'runtime recognition sheet persists real choices, fixed Done and focus ($compact)',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        final settings = await AppSettings.load();
        await settings.setLanguage(
          compact ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        final semantics = t.ensureSemantics();

        var toggles = 0;
        String tr(String zh, String en) => compact ? en : zh;
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(compact ? 2 : 1),
                accessibleNavigation: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Center(
                child: GuideRecognitionSettingsAction(
                  settings: settings,
                  sceneConfigured: false,
                  tripRecognition: () => settings.navigationRecognition,
                  onTripRecognitionChanged: () => toggles++,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final action = find.byTooltip(tr('辨識設定', 'Recognition settings'));
        await tap(t, action);
        expect(
          find.byKey(const ValueKey('runtime-recognition-done')).hitTestable(),
          findsOneWidget,
        );
        await tap(t, await h5RevealSwitch(t, 'runtime-trip-recognition'));
        expect(settings.navigationRecognition, isFalse);
        expect(toggles, 1);
        await tap(t, await h5RevealSwitch(t, 'runtime-object-speech'));
        expect(settings.objectSpeech, isFalse);
        await tap(t, find.text(tr('0.8 倍速', '0.8×')));
        expect(settings.speechSpeed, SpeechSpeed.slow);
        await tap(t, find.text(tr('詳盡', 'Detailed')));
        expect(settings.sceneDetail, SceneDetail.detailed);
        final done = find.byKey(const ValueKey('runtime-recognition-done'));
        expect(done.hitTestable(), findsOneWidget);
        await captureG15(
          t,
          'h5-recognition-settings-${compact ? 'en-compact' : 'zh-normal'}',
        );
        await tap(t, done);
        expect(
          t
              .widget<GuideRoundAction>(find.byType(GuideRoundAction))
              .focusNode!
              .hasFocus,
          isTrue,
        );
        final restored = await AppSettings.load();
        addTearDown(restored.dispose);
        expect(restored.navigationRecognition, isFalse);
        expect(restored.objectSpeech, isFalse);
        expect(restored.speechSpeed, SpeechSpeed.slow);
        expect(restored.sceneDetail, SceneDetail.detailed);
        await tap(t, action);
        await h5RevealSwitch(t, 'runtime-object-speech');
        expect(
          t
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('runtime-object-speech')),
              )
              .value,
          isFalse,
        );
        await tap(t, done);
        expect(toggles, 1);
        expect(t.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}
