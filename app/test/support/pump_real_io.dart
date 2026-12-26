import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Wait for a real, authenticated store operation while the widget's fake
/// clock keeps moving. pumpAndSettle alone never guarantees disk I/O finished.
Future<void> waitForRealIo(
  WidgetTester tester,
  bool Function() completed, {
  required String description,
}) async {
  for (var attempt = 0; attempt < 1200 && !completed(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(completed(), isTrue, reason: description);
}

/// A real writer/read may share the serial storage queue with a pending UI
/// operation. Awaiting it wholly in runAsync prevents that UI operation from
/// advancing. Start it there but let both scheduler zones make progress.
Future<T> realIoWhilePumping<T>(
  WidgetTester tester,
  Future<T> Function() operation,
) async {
  late T result;
  Object? failure;
  StackTrace? stack;
  var done = false;
  await tester.runAsync(() async {
    unawaited(
      Future.sync(operation)
          .then<void>(
            (value) => result = value,
            onError: (Object error, StackTrace trace) {
              failure = error;
              stack = trace;
            },
          )
          .whenComplete(() => done = true),
    );
  });
  await waitForRealIo(
    tester,
    () => done,
    description: 'The genuine repository operation must complete',
  );
  if (failure != null) Error.throwWithStackTrace(failure!, stack!);
  return result;
}
