import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/ui/recognition_question_dialog.dart';

import 'support/g15_capture.dart';

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'Ask compact keyboard can exit and cancel busy interpretation ($english)',
      (t) async {
        final theme = await g15CaptureTheme(t);
        final pending = Completer<Object?>();
        bool Function()? current;
        var calls = 0;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 568);
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetViewInsets);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showDialog<RecognitionSelection>(
                    context: context,
                    builder: (_) => RecognitionQuestionDialog(
                      english: english,
                      voiceAvailable: true,
                      backLabel: english ? 'Back to guidance' : '返回導航',
                      interpret: (_, valid) {
                        calls++;
                        current = valid;
                        return pending.future;
                      },
                      beginEvidence: () =>
                          () => true,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('Open'));
        await t.pumpAndSettle();
        final input = find.byType(TextField);
        final back = find.text(english ? 'Back to guidance' : '返回導航');
        final cancel = find.text(english ? 'Cancel text analysis' : '取消文字分析');
        await t.ensureVisible(input);
        await t.enterText(input, '唔該幫我睇吓左手邊有啲乜嘢');
        t.view.viewInsets = const FakeViewPadding(bottom: 235);
        await t.pumpAndSettle();
        expect(back.hitTestable(), findsOneWidget);
        expect(input.hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
        await captureG15(t, 'u3-ask-${english ? "en" : "zh"}-keyboard');
        await t.testTextInput.receiveAction(TextInputAction.send);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        final consent = find.text(english ? 'Send question text' : '同意傳送問題文字');
        await t.ensureVisible(consent);
        await t.tap(consent);
        await t.pumpAndSettle();
        expect(calls, 1);
        expect(current!(), isTrue);
        expect(cancel.hitTestable(), findsOneWidget);
        expect(back.hitTestable(), findsOneWidget);
        await captureG15(t, 'u3-ask-${english ? "en" : "zh"}-busy');
        await t.tap(cancel);
        await t.pumpAndSettle();
        expect(current!(), isFalse);
        pending.complete(null);
        await t.pumpAndSettle();
        expect(
          find.textContaining(english ? 'Analysis cancelled' : '已取消分析'),
          findsOneWidget,
        );
        await t.tap(back);
        await t.pumpAndSettle();
        expect(find.byType(RecognitionQuestionDialog), findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
