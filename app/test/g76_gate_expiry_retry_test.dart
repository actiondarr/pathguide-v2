import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/g76_fyp_recorded_route.dart';

void main() {
  testWidgets(
    'G76 actual recorded gate expired during base read, no write and one new stationary fix retry',
    (t) async {
      final role = FypRouteRole(t, gateDelayReads: 1);
      final semantics = t.ensureSemantics();
      try {
        await role.prepareGateRecording();
        await role.linkGate();
        expect(role.gateRetryUsed, isTrue);
        await role.stage('outdoor-gate-linked-after-one-valid-retry');
        await role.host.expectNoPublished();
        expect(role.host.cloud, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await role.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'G76 second actual gate verification expiry fails; no third retry or write',
    (t) async {
      final role = FypRouteRole(t, gateDelayReads: 2);
      final semantics = t.ensureSemantics();
      try {
        await role.prepareGateRecording();
        await expectLater(
          role.linkGate(),
          throwsA(
            isA<TestFailure>().having(
              (failure) => failure.message,
              'explicit bounded retry failure',
              contains(
                'One explicit same-entrance retry failed; do not retry again',
              ),
            ),
          ),
        );
        expect(role.gateAttempts, 2);
        expect(role.gateRetryUsed, isTrue);
        final retained = await role.host.persisted();
        expect(retained.snapshot.map!.gates, isEmpty);
        await role.host.expectNoPublished();
        expect(role.host.cloud, isEmpty);
        await role.stage('gate-second-expiry-no-third-attempt');
        expect(t.takeException(), isNull);
      } finally {
        await role.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
