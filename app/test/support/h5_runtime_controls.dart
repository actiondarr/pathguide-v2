import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> h5Repeat(WidgetTester t, String label) async {
  final direct = find.text(label).hitTestable();
  if (direct.evaluate().isEmpty) {
    await t.tap(find.byTooltip('更多操作'));
    await t.pumpAndSettle();
  }
  final target = find.text(label);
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
            of: find.byType(BottomSheet),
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
  final action = find.byTooltip(english ? 'Recognition settings' : '辨識設定');
  expect(action.hitTestable(), findsOneWidget);
  await t.tap(action);
  await t.pumpAndSettle();
  await h5RevealSwitch(t, 'runtime-object-speech');
  final done = find.byKey(const ValueKey('runtime-recognition-done'));
  expect(done.hitTestable(), findsOneWidget);
  await t.tap(done);
  await t.pumpAndSettle();
  expect(action.hitTestable(), findsOneWidget);
  expect(t.takeException(), isNull);
}
