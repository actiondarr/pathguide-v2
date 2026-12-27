import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Pump the widget microtasks and the real file/platform scheduler together.
/// No synthetic sensor time passes unless the caller advances it. The deadline
/// only reports a missing event; it never substitutes for its completion.
Future<void> pumpToEvent(
  WidgetTester tester,
  bool Function() observed,
  String event, {
  bool runWidgetTimers = false,
}) async {
  final guard = Stopwatch()..start();
  var previous = Duration.zero;
  while (!observed()) {
    if (guard.elapsed > const Duration(seconds: 15)) {
      throw TimeoutException('Missing test event: $event');
    }
    final elapsed = guard.elapsed;
    // Only idle-poll scenarios need widget timers. Let the app use its real
    // 800 ms polling cadence; storage-only waits never artificially age a fix.
    await tester.pump(runWidgetTimers ? elapsed - previous : Duration.zero);
    previous = elapsed;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
  }
  await tester.pump();
}
