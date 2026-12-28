import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/g76_fyp_navigation_role.dart';
import 'support/g76_fyp_recorded_route.dart';

void main() {
  testWidgets(
    'G76 FYP full role: recorded by companion, new user obeys outdoor and indoor instructions',
    (t) async {
      final role = FypRouteRole(t);
      final semantics = t.ensureSemantics();
      try {
        await role.recordAndPublish();
        final nav = FypNavigationRole(role);
        await nav.setup();
        await nav.walkToGate();
        await nav.normalIndoor();
        expect(
          role.publicationVisibleReceipt,
          isTrue,
          reason: 'G76-6 clear truthful saved-route receipt',
        );
        expect(t.takeException(), isNull);
      } finally {
        await role.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  for (final compact in [false, true]) {
    testWidgets(
      'G76 indoor-only independent role: same UI-created graph, obeys straight landmarks and two turns, compact=$compact',
      (t) async {
        final role = FypRouteRole(t, compact: compact);
        final semantics = t.ensureSemantics();
        try {
          await role.recordAndPublish();
          final nav = FypNavigationRole(role);
          await nav.setup(voiceOver: true);
          await nav.openIndoorOnly();
          await nav.normalIndoor();
          expect(
            role.publicationVisibleReceipt,
            isTrue,
            reason: 'G76-6 clear truthful saved-route receipt',
          );
        } finally {
          await role.close();
          semantics.dispose();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  testWidgets(
    'G76 actual recorded route negative episodes D04 D09 D10 D11 D12 D13 D17 D18',
    (t) async {
      final recorded = FypRouteRole(t);
      final semantics = t.ensureSemantics();
      final failures = <String>[];
      try {
        // A creates the map ONCE. Every independent B episode below starts
        // a new physical app shell against that exact encrypted publication.
        await recorded.recordAndPublish();
        final cases = <String, Future<void> Function(FypNavigationRole)>{
          'D09': (b) => b.oldForkCounterexample(),
          'D10-adjacent-positive': (b) => b.adjacentAnchorRecovery(),
          'D10': (b) => b.skippedAnchorCounterexample(),
          'D11': (b) => b.occlusionAndWrongFloor(),
          'D12': (b) => b.wrongFloorCounterexample(),
          'D13': (b) => b.similarDoorCounterexample(),
          'D17': (b) => b.backgroundRecovery(),
          'D18': (b) => b.expiredArrivalCounterexample(),
          'D04': (b) => b.replanCounterexample(),
        };
        for (final episode in cases.entries) {
          final b = FypNavigationRole(recorded);
          try {
            await b.setup(
              voiceOver: episode.key == 'D09' || episode.key == 'D17',
            );
            await episode.value(b);
            expect(t.takeException(), isNull);
            debugPrintSynchronously(
              'G76-EPISODE PASS ${episode.key} map=${recorded.saved.map.id}',
            );
          } catch (e, stack) {
            // Retain the original failed episode while the other independent
            // scenarios can be tested. The suite is RED if any episode fails.
            failures.add('${episode.key}: $e');
            debugPrintSynchronously(
              'G76-EPISODE FAIL ${episode.key}: $e\n$stack',
            );
          } finally {
            await b.closeEpisode();
          }
        }
        expect(
          recorded.publicationVisibleReceipt,
          isTrue,
          reason: 'G76-6 visible saved-route receipt',
        );
        expect(
          failures,
          isEmpty,
          reason: 'G76 independent episode failures must remain red',
        );
      } finally {
        await recorded.close();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
