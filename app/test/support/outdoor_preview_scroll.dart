import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The map claims touches on its own surface (including vertical pans).
// Scroll the real surrounding page from the outside margin, not through the map.
Future<void> scrollOutsideMapTo(WidgetTester t, Finder target) async {
  final page = find.byType(Scrollable).first;
  for (var i = 0; i < 45 && target.evaluate().isEmpty; i++) {
    final rect = t.getRect(page);
    await t.dragFrom(
      Offset(rect.left + 5, rect.center.dy + 40),
      const Offset(0, -190),
    );
    await t.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(t.element(target), alignment: 0.45);
  await t.pumpAndSettle();
}
