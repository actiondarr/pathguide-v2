import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Before any scroll, prove the real button and its named accessibility action
/// are reachable and all of its bounds fit inside every clipping viewport.
void expectFullyVisibleGuidedControl(WidgetTester t, String label) {
  final target = find.bySemanticsLabel(label);
  expect(target, findsOneWidget, reason: label);
  final button = find.ancestor(
    of: target,
    matching: find.byWidgetPredicate(
      (w) => w is FilledButton || w is OutlinedButton,
    ),
    matchRoot: true,
  );
  expect(button, findsOneWidget, reason: label);
  final rect = t.getRect(button);
  expect(rect.shortestSide, greaterThanOrEqualTo(48), reason: label);
  final screen = Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio);
  void checkBounds(Rect viewport) {
    // Floating-point layout coordinates may differ by a subpixel.
    expect(rect.left, greaterThanOrEqualTo(viewport.left - .01), reason: label);
    expect(rect.top, greaterThanOrEqualTo(viewport.top - .01), reason: label);
    expect(rect.right, lessThanOrEqualTo(viewport.right + .01), reason: label);
    expect(
      rect.bottom,
      lessThanOrEqualTo(viewport.bottom + .01),
      reason: label,
    );
  }

  checkBounds(screen);
  final scrolls = find.ancestor(of: button, matching: find.byType(Scrollable));
  for (final element in scrolls.evaluate()) {
    final scroll = find.byElementPredicate((e) => identical(e, element));
    final viewport = t.getRect(scroll);
    checkBounds(viewport);
    final position = t.state<ScrollableState>(scroll).position;
    debugPrint(
      'G75_FIXED_CONTROL $label button=$rect viewport=$viewport pixels=${position.pixels} max=${position.maxScrollExtent}',
    );
  }
  expect(button.hitTestable(), findsOneWidget, reason: label);
  final named = find.semantics.byPredicate((n) {
    final d = n.getSemanticsData();
    return d.label == label && d.hasAction(ui.SemanticsAction.tap);
  });
  expect(named, findsOneWidget, reason: label);
  debugPrint(
    'G75_FIXED_CONTROL_ACTION $label node=${named.evaluate().single.id} tap=true',
  );
}
