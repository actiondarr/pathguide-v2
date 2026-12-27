import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> h5Repeat(WidgetTester t, String label) async {
  // Navigation's visible short caption is Repeat; its full current action
  // label is the tooltip/semantics. The caller still chooses direction vs
  // status deliberately, never silently falling back to an old command.
  final tooltip = find.byTooltip(label);
  final target = tooltip.evaluate().isNotEmpty ? tooltip : find.text(label);
  expect(target, findsOneWidget, reason: 'The current repeat action is $label');
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<Finder> h5RevealSwitch(WidgetTester t, String key) async {
  final tile = find.byKey(ValueKey(key));
  if (tile.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      tile,
      100,
      scrollable: find
          .descendant(
            // More remains mounted underneath the recognition sheet.
            of: find.ancestor(
              of: find.byKey(const ValueKey('runtime-recognition-done')),
              matching: find.byType(BottomSheet),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }
  final control = find.descendant(of: tile, matching: find.byType(Switch));
  expect(control, findsOneWidget);
  await t.ensureVisible(control);
  await t.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget);
  expect(t.widget<Switch>(control).value, t.widget<SwitchListTile>(tile).value);
  return control;
}

Future<void> h5OpenAndClose(WidgetTester t, {bool english = false}) async {
  final label = english ? 'Recognition settings' : '辨識設定';
  final toolbar = find.byTooltip(label);
  final nested = toolbar.evaluate().isEmpty;
  if (nested) {
    await t.tap(find.byTooltip(english ? 'More actions' : '更多操作'));
    await t.pumpAndSettle();
  }
  final action = nested ? find.widgetWithText(OutlinedButton, label) : toolbar;
  expect(action.hitTestable(), findsOneWidget);
  await t.tap(action);
  await t.pumpAndSettle();
  await h5RevealSwitch(t, 'runtime-object-speech');
  final done = find.byKey(const ValueKey('runtime-recognition-done'));
  expect(done.hitTestable(), findsOneWidget);
  await t.tap(done);
  await t.pumpAndSettle();
  expect(action.hitTestable(), findsOneWidget);
  if (nested) {
    final close = find.text(english ? 'Close' : '關閉');
    if (close.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        close,
        160,
        scrollable: find.byType(Scrollable).last,
      );
    }
    await t.ensureVisible(close);
    await t.tap(close);
    await t.pumpAndSettle();
  }
  expect(t.takeException(), isNull);
}
