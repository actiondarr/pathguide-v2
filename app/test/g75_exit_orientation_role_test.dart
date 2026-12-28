import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'g110_return_handoff_test.dart' show ReturnHost;
import 'mall_page_test.dart' show tapLabel, waitFor;

void main() {
  testWidgets(
    'G75 real return UI: wrong inward photo at outward threshold; stationary role does not invent progress',
    (t) async {
      final h = ReturnHost(t);
      var outdoors = 0;
      await h.setup(recorded: false);
      await h.open(
        expectPark: false,
        controlClock: true,
        mapBuilder: (_, _, _) {
          outdoors++;
          return const SizedBox();
        },
      );
      String card() => t
          .widget<GuideStatus>(
            find.descendant(
              of: find.byType(MallGuidancePage),
              matching: find.byWidgetPredicate(
                (w) => w is GuideStatus && w.navigationCard,
              ),
            ),
          )
          .message;
      bool stopped(String message) => [
        '請企定',
        '請停低',
        '方向提示已暫停',
        '方向提示已停',
        '步行提示已停',
        '暫停方向',
      ].any(message.contains);
      int lastSteps = 0;
      Future<void> observe(int ref, int steps, {bool still = true}) async {
        final before = card();
        if (stopped(before)) {
          expect(steps, lastSteps, reason: 'Must obey real stop cue: $before');
          expect(still, isTrue);
        }
        final beforeCompared = h.compared;
        await h.frame(ref, steps, still);
        expect(
          h.compared,
          beforeCompared + 1,
          reason: 'Actual native compare-channel receipt required',
        );
        lastSteps = steps;
      }

      try {
        await tapLabel(t, '開始離開商場');
        await waitFor(t, find.text('暫停室內導航'));
        await observe(20, 0);
        await observe(20, 0);
        await observe(21, 3, still: false);
        await observe(22, 6, still: false);
        await observe(23, 9, still: false);
        await observe(24, 12);
        expect(outdoors, 0);
        // A wrong facing at the physical threshold breaks the proof. The
        // user merely turns the camera back; there are NO invented steps.
        await observe(1, 12);
        expect(outdoors, 0);
        expect(h.finished, 0);
        expect(stopped(card()), isTrue);
        for (var i = 0; i < 3; i++) {
          await observe(24, 12);
          expect(outdoors, 0);
          expect(h.finished, 0);
          expect(stopped(card()), isTrue);
        }
        expect(find.byType(NavigationPage), findsNothing);
        expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
        debugPrintSynchronously(
          'G75 wrong outward pose: 3 new stationary images; no new steps, no route transfer, still held',
        );
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
