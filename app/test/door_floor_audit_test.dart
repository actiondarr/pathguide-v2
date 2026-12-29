import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:pathguide/mall/mall_return_page.dart';

import 'g75_mall_safety_ui_test.dart' show IndoorSafetyUi;

void main() {
  for (final action in ['finish', 'return', 'positive']) {
    testWidgets('door arrival conflict then $action', (t) async {
      final h = IndoorSafetyUi(t, english: false, compact: false);
      await h.ready(reader: false);
      try {
        await h.atDoor();
        h.tts.clear();
        for (var i = 0; i < 6; i++) {
          await h.frame(6, steps: 12, signs: ['L9']);
          h.noArrival();
        }
        debugPrintSynchronously('FLOOR $action: ${h.full} tts=${h.tts}');
        h.tts.clear();
        for (var i = 0; i < 2; i++) {
          await h.frame(
            6,
            steps: 12,
            signs: action == 'positive' ? ['G/F'] : [],
          );
          if (i == 0) h.noArrival();
        }
        final saysArrived = find
            .textContaining(h.arrivalWords)
            .evaluate()
            .isNotEmpty;
        debugPrintSynchronously(
          'RECOVERY $action: arrived=$saysArrived tts=${h.tts}',
        );
        if (action != 'positive') {
          expect(h.tts.join(), isNot(contains(h.arrivalWords)));
          h.noArrival();
        }
        if (saysArrived) {
          await h.tapText(action == 'return' ? h.returnTrip : h.finish);
          for (
            var i = 0;
            i < 70 &&
                h.completed == 0 &&
                find.byType(MallReturnPage).evaluate().isEmpty;
            i++
          ) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await t.pump(const Duration(milliseconds: 10));
          }
        }
        final opened = find.byType(MallReturnPage).evaluate().isNotEmpty;
        debugPrintSynchronously(
          'COMMIT $action: completed=${h.completed} return=$opened',
        );
        expect([
          saysArrived,
          h.completed > 0,
          opened,
        ], action == 'positive' ? [true, true, false] : [false, false, false]);
      } finally {
        await h.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
