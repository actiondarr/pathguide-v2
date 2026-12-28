import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/g76_fyp_recorded_route.dart';

// Build75 baseline for the new G76 FYP contract. The recording and later
// navigation role share only the persisted, actual encrypted recording.
void main() {
  testWidgets(
    'G76 companion records six-segment FYP route, recovers draft and new app searches same saved destination',
    (t) async {
      final role = FypRouteRole(t);
      final semantics = t.ensureSemantics();
      try {
        await role.recordAndPublish();
        await role.reopenNavigator();
        expect(t.takeException(), isNull);
        expect(
          role.publicationVisibleReceipt,
          isTrue,
          reason: 'G76-6: saving from a resumed draft must give a clear visible publication receipt, not silently return to the empty draft page',
        );
      } finally {
        await role.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
