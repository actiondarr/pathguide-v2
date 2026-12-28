import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_dialogs.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'mall_page_test.dart' show field;
import 'support/g15_capture.dart';

void main() {
  for (final en in [false, true]) {
    for (final size in [(320.0, 1.0), (320.0, 2.0), (430.0, 1.0)]) {
      final (width, scale) = size;
      testWidgets(
        'actual editable point form: keyboard, semantics and confirmation at ${width}px scale=$scale ${en ? "en" : "zh"}',
        (t) async {
          final settings = AppSettings.memory(
            language: en ? AppLanguage.english : AppLanguage.chinese,
          );
          final doc = t.ensureSemantics();
          try {
            addTearDown(settings.dispose);
            final theme = await g15CaptureTheme(t);
            t.view.devicePixelRatio = 1;
            t.view.physicalSize = Size(width, width == 320 ? 568 : 932);
            addTearDown(t.view.reset);
            MallPointEntry? accepted;
            await t.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: ElevatedButton(
                      child: const Text('open'),
                      onPressed: () async {
                        accepted = await showDialog<MallPointEntry>(
                          context: context,
                          builder: (_) => MallPointDialog(
                            settings: settings,
                            kind: MallPointKind.waypoint,
                            nodes: [],
                            shops: [],
                            photoLabels: [],
                            nearbySignLabels: [],
                            fallbackName: en ? 'G/F junction 1' : '地下分叉1',
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
            await t.tap(find.text('open'));
            await t.pumpAndSettle();
            final input = field(en ? 'Position name' : '位置名稱');
            final confirm = find.text(en ? 'Confirm and record' : '確認記低');
            await t.ensureVisible(input);
            expect(
              t.widget<TextField>(input).controller!.text,
              en ? 'G/F junction 1' : '地下分叉1',
            );
            await t.showKeyboard(input);
            t.view.viewInsets = const FakeViewPadding(bottom: 204);
            await t.pumpAndSettle();
            await t.enterText(input, en ? 'Lift lobby' : '升降機大堂');
            expect(t.testTextInput.isVisible, isTrue);
            expect(t.takeException(), isNull);
            final cancel = find.text(en ? 'Cancel' : '取消');
            await t.ensureVisible(cancel);
            await t.pumpAndSettle();
            expect(
              cancel.hitTestable(),
              findsOneWidget,
              reason: 'Cancel remains reachable above visible keyboard.',
            );
            expect(t.testTextInput.isVisible, isTrue);
            await t.ensureVisible(confirm);
            await t.pumpAndSettle();
            expect(
              confirm.hitTestable(),
              findsOneWidget,
              reason: 'Confirm remains reachable above visible keyboard.',
            );
            await captureG15(
              t,
              'g73-form-keyboard-${en ? "en" : "zh"}-${width.toInt()}-scale${scale.toInt()}',
            );
            await t.testTextInput.receiveAction(TextInputAction.done);
            t.view.viewInsets = FakeViewPadding.zero;
            await t.pumpAndSettle();
            expect(
              accepted,
              isNull,
              reason: 'Typing must not commit a location.',
            );
            await t.ensureVisible(confirm);
            await t.pumpAndSettle();
            expect(confirm.hitTestable(), findsOneWidget);
            await t.tap(confirm);
            await t.pumpAndSettle();
            expect(accepted?.name, en ? 'Lift lobby' : '升降機大堂');
            expect(t.takeException(), isNull);
          } finally {
            doc.dispose();
          }
        },
      );
    }
  }
}
