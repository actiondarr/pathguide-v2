import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/g76_fyp_navigation_role.dart';
import 'support/g76_fyp_recorded_route.dart';

void main() {
  testWidgets(
    'new recording, first fork, 3 unrecognised steps then obey stop at same step count',
    (t) async {
      final recorded = FypRouteRole(t);
      final semantics = t.ensureSemantics();
      try {
        await recorded.recordAndPublish();
        expect(recorded.publicationVisibleReceipt, isTrue);
        final b = FypNavigationRole(recorded);
        try {
          await b.setup(voiceOver: true);
          await b.reachFirstJunction();
          final old = b.path.walkingSegments[2].endViewId;
          await b.observe(null, advance: 3, still: false);
          final before = b.steps;
          await b.replayHeld('after-unrecognised-movement');
          await b.observe(old);
          await b.replayHeld('one-unchanged-fork');
          final count = b.audible.length;
          await b.observe(old);
          expect(b.steps, before);
          debugPrintSynchronously(
            'FYP-AUDIT: steps=$before, now=${b.steps}, ui=${b.instruction(indoor: true)}, output=${b.audible.skip(count).toList()}',
          );
          expect(
            b.audible.skip(count).any((e) => e.text.contains('右轉')),
            isFalse,
          );
          await b.replayHeld(
            'two-unchanged-fork-without-coming-from-verified-approach',
          );
        } finally {
          await b.closeEpisode();
        }
      } finally {
        await recorded.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
