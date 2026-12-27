import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/route_progress.dart';

// Metre-grid synthetic geometry. No provider or user coordinates.
const _scale = 6371000 * math.pi / 180;
Coordinate at(double east, [double north = 0]) =>
    Coordinate(north / _scale, east / _scale);
RouteProgress path(List<Coordinate> points, {List<int> starts = const [0]}) {
  final route = WalkingRoute(
    provider: MapProvider.apple,
    id: 'synthetic-g68',
    polyline: points,
    distance: RouteGeometry(points).length,
    duration: 200,
    steps: [
      for (var i = 0; i < starts.length; i++)
        RouteStep(instructions: 'leg $i', polyline: [points[starts[i]]]),
    ],
  );
  return RouteProgress(route, points.last);
}

ProgressUpdate tick(
  RouteProgress p,
  double x,
  double y,
  int t, {
  int? rawMs,
  double accuracy = 13,
  double ageSeconds = 0,
  bool legacy = false,
}) {
  final now = Duration(milliseconds: t);
  return p.update(
    LocationFix(
      coordinate: at(x, y),
      accuracy: accuracy,
      receivedAt: now,
      ageSeconds: ageSeconds,
      sampledAt: legacy
          ? null
          : DateTime.utc(2026).add(Duration(milliseconds: rawMs ?? t)),
    ),
    now,
  );
}

// G71-5 separates the confirmed leg identity from a provider's already
// executed entering instruction. The old fixture label 'leg 1' remains
// unchanged in the route; checking both identity and safe output is stronger
// than equating that label with an executable current instruction.
void expectEnteredLeg(RouteProgress p, ProgressUpdate update, int leg) {
  expect(update.uncertain, isFalse);
  expect(p.stepIndex, leg);
  expect(p.route.steps[leg].instructions, 'leg $leg');
  expect(update.message, '沿目前路線前進。');
  expect(p.instruction, '沿目前路線前進。');
}

RouteProgress straight() => path([at(0), at(250)]);
RouteProgress corner() => path([at(0), at(100), at(100, 100)], starts: [0, 1]);

void main() {
  group('G68 physical sampling, not callback timing', () {
    test('redelivery 100 times does not supply three off-route votes', () {
      final p = straight();
      expect(tick(p, 0, 35.1, 10).issue, RouteMatchIssue.offRoute);
      for (var i = 1; i <= 100; i++) {
        final t = 10 + i * 105;
        final r = tick(
          p,
          0,
          35.1,
          t,
          rawMs: 10,
          ageSeconds: (t - 10) * 0.00095,
        );
        expect(r.issue, RouteMatchIssue.duplicate);
        expect(r.deviated, isFalse);
      }
      expect(p.along, 0);
    });

    test('a newer bad fix retires a delayed good fix measured before it', () {
      final p = straight();
      expect(tick(p, 0, 0, 1000).uncertain, isFalse);
      expect(
        tick(p, 2, 0, 2000, accuracy: 26).issue,
        RouteMatchIssue.invalidFix,
      );
      p.resetEvidence(); // Recovery must not resurrect superseded samples.
      expect(
        tick(p, 2, 0, 2001, rawMs: 1999).issue,
        RouteMatchIssue.outOfOrder,
      );
      expect(tick(p, 2, 0, 2002, rawMs: 2000).issue, RouteMatchIssue.duplicate);
      expect(p.along, 0);
      expect(tick(p, 2, 0, 3000).uncertain, isFalse);
    });

    test('deviation time is measured between original physical samples', () {
      final p = straight();
      expect(tick(p, 0, 35.1, 1000).deviated, isFalse);
      expect(
        tick(p, 0, 35.1, 6000, rawMs: 2000, ageSeconds: 4).deviated,
        isFalse,
      );
      expect(
        tick(p, 0, 35.1, 11000, rawMs: 3000, ageSeconds: 8).deviated,
        isFalse,
      );
      expect(
        tick(p, 0, 35.1, 11500, rawMs: 11000, ageSeconds: .5).deviated,
        isTrue,
      );
    });

    test(
      'legacy clock is explicit fallback, never mixes with raw timestamps',
      () {
        final p = straight();
        expect(tick(p, 0, 0, 0, legacy: true).uncertain, isFalse);
        expect(tick(p, 1, 0, 1000, legacy: true).uncertain, isFalse);
        expect(
          tick(p, 1, 0, 1000, legacy: true).issue,
          RouteMatchIssue.duplicate,
        );
        expect(tick(p, 2, 0, 2000).uncertain, isFalse);
        expect(
          tick(p, 3, 0, 3000, legacy: true).issue,
          RouteMatchIssue.invalidFix,
        );
      },
    );
  });

  group('G68 distinct reasons without loosening the original route gates', () {
    for (final row in <(double, RouteMatchIssue?)>[
      (0, null),
      (11.9, null),
      (12.1, RouteMatchIssue.outsideCorridor),
      (34.9, RouteMatchIssue.outsideCorridor),
      (35.1, RouteMatchIssue.offRoute),
    ]) {
      test('13 m accuracy, offset ${row.$1} m', () {
        final p = straight();
        for (var i = 0; i < 3; i++) {
          final r = tick(p, 0, row.$1, 5000 * i);
          expect(r.issue, row.$2);
          expect(r.uncertain, row.$2 != null);
          expect(r.deviated, row.$2 == RouteMatchIssue.offRoute && i == 2);
        }
      });
    }
    test('15/25m accuracy and ten-second age retained', () {
      final p = straight();
      expect(
        tick(p, 0, 0, 10001, accuracy: 15, ageSeconds: 10).uncertain,
        isFalse,
      );
      expect(
        tick(p, 0, 0, 10002, accuracy: 15.01).issue,
        RouteMatchIssue.precision,
      );
      expect(
        tick(p, 0, 0, 10003, accuracy: 25).issue,
        RouteMatchIssue.precision,
      );
      expect(
        tick(p, 0, 0, 10004, accuracy: 25.01).issue,
        RouteMatchIssue.invalidFix,
      );
      expect(
        tick(p, 0, 0, 10005, ageSeconds: 10.1).issue,
        RouteMatchIssue.invalidFix,
      );
    });
    for (final d in [29, 31]) {
      test('first fix $d m along cannot enlarge the 30 m jump gate', () {
        final p = straight();
        final r = tick(p, d.toDouble(), 0, 0);
        expect(r.issue, d <= 30 ? null : RouteMatchIssue.progressJump);
        if (d > 30) expect(p.along, 0);
      });
    }
    for (final d in [110, 119, 125, 135, 145]) {
      test(
        'after a gap, $d m on a straight line uses the existing 120 m search window',
        () {
          final p = straight();
          tick(p, 0, 0, 0);
          final r = tick(p, d.toDouble(), 0, 50000);
          expect(
            r.issue,
            d <= 120 ? null : RouteMatchIssue.outsideProgressWindow,
          );
          expect(p.along, closeTo(d <= 120 ? d : 0, .05));
        },
      );
    }
    for (final spacing in [4, 8]) {
      test('parallel legs $spacing m apart have no safe automatic match', () {
        final p = path(
          [
            at(0),
            at(150),
            at(150, spacing.toDouble()),
            at(0, spacing.toDouble()),
          ],
          starts: [0, 2],
        );
        final r = tick(p, 0, spacing / 2, 0);
        expect(r.issue, RouteMatchIssue.ambiguous);
        expect(r.deviated, isFalse);
        expect(r.nearby, isFalse);
        expect(r.message, isNull);
        expect(p.along, 0);
      });
    }
  });

  group('G68 no previous-leg directions after a missed turn', () {
    test(
      'turn votes cannot bridge an outage longer than the freshness limit',
      () {
        final p = corner();
        tick(p, 0, 0, 0);
        expect(tick(p, 100, 10, 50000).awaitingTurnConfirmation, isTrue);
        expect(tick(p, 100, 10, 61000).awaitingTurnConfirmation, isTrue);
        expect(p.stepIndex, 0);
        expectEnteredLeg(p, tick(p, 100, 10, 62000), 1);
      },
    );
    test(
      'withdrawn advance prompts cannot be replayed by the progress object',
      () {
        final p = corner();
        for (var n = 0; n <= 3; n++) {
          tick(p, n * 20.0, 0, n * 10000);
        }
        expect(p.turnPrompt, isNotNull);
        expect(tick(p, 60, 20, 31000).issue, RouteMatchIssue.outsideCorridor);
        expect(p.turnPrompt, isNull);
      },
    );
    test(
      'unconfirmed post-turn projection cannot publish advanced distance',
      () {
        final p = corner();
        tick(p, 0, 0, 0);
        expect(tick(p, 100, 10, 50000).awaitingTurnConfirmation, isTrue);
        expect(p.along, 0);
        expect(p.turnPrompt, isNull);
        tick(p, 97, 0, 51000);
        expect(p.nextDistance, closeTo(3, .01));
        final before = tick(p, 98, 0, 52000);
        expect(before.message, contains('2 米'));
        expect(p.nextDistance, closeTo(2, .01));
      },
    );
    for (final d in [3, 10, 25, 40]) {
      test(
        'first sample ${d}m past turn after GPS loss releases no direction',
        () {
          final p = corner();
          // Verify the approach without moving the projection window past the gap.
          tick(p, 0, 0, 0);
          tick(p, 25, 0, 10000);
          final r = tick(p, 100, d.toDouble(), 60000);
          expect(r.awaitingTurnConfirmation, isTrue);
          expect(r.pendingStepIndex, 1);
          expect(r.uncertain, isTrue);
          expect(r.message, isNull);
          expect(p.turnPrompt, isNull);
          expect(p.stepIndex, 0);
          for (var i = 1; i <= 100; i++) {
            final duplicate = tick(
              p,
              100,
              d.toDouble(),
              60000 + i,
              rawMs: 60000,
            );
            expect(duplicate.issue, RouteMatchIssue.duplicate);
            expect(duplicate.message, isNull);
            expect(p.stepIndex, 0);
          }
          final second = tick(p, 100, d.toDouble(), 61000);
          if (d < 5) {
            expect(second.awaitingTurnConfirmation, isTrue);
            expect(p.stepIndex, 0);
          } else {
            expect(second.uncertain, isFalse);
            expect(p.stepIndex, 1);
            expectEnteredLeg(p, second, 1);
          }
        },
      );
    }
    test('missing more than one turn is not repaired by repeated dwell at one point', () {
      final p = path(
        [at(0), at(70), at(70, 20), at(120, 20)],
        starts: [0, 1, 2],
      );
      tick(p, 0, 0, 0);
      tick(p, 20, 0, 10000);
      for (var i = 0; i < 5; i++) {
        final r = tick(p, 85, 20, 60000 + 1000 * i);
        expect(r.awaitingTurnConfirmation, isTrue);
        expect(r.pendingStepIndex, isNull);
        expect(r.message, isNull);
        expect(p.turnPrompt, isNull);
        expect(p.stepIndex, 0);
        expect(p.along, closeTo(20, .01));
      }
    });
    test('genuine pre-turn fix cannot confirm a previous post-turn vote', () {
      final p = corner();
      tick(p, 0, 0, 0);
      final pending = tick(p, 100, 8, 50000);
      expect(pending.pendingStepIndex, 1);
      final before = tick(p, 97, 0, 51000);
      expect(before.pendingStepIndex, isNull);
      expect(p.stepIndex, 0);
      expect(tick(p, 100, 9, 52000).awaitingTurnConfirmation, isTrue);
      expectEnteredLeg(p, tick(p, 100, 10, 53000), 1);
    });
  });
}
