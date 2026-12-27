import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/route_progress.dart';

import 'navigation_test.dart' as f;
import 'g68_progress_safety_test.dart' as g;

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  _controllerGeometryChecks();
  test(
    'R01 newer confirmed position replaces historical maximum before a turn',
    () {
      final p = g.corner();
      var t = 0;
      for (final x in [0, 1, 21, 41, 61, 81, 99]) {
        g.tick(p, x.toDouble(), 0, t += 5000, accuracy: 3);
      }
      g.tick(p, 99, 0, t += 1000, accuracy: 50);
      g.tick(p, 80, 0, t += 1000, accuracy: 3);
      g.tick(p, 80, 0, t += 1000, accuracy: 3);
      expect(p.nextDistance, closeTo(20, 0.1));
      expect(p.turnPrompt ?? '', isNot(contains('1 米後')));
    },
  );

  test('R02 returning to the previous leg cannot authorize the later leg', () {
    final p = g.corner();
    var t = 0;
    for (final x in [0, 1, 21, 41, 61, 81, 99]) {
      g.tick(p, x.toDouble(), 0, t += 5000, accuracy: 3);
    }
    g.tick(p, 100, 8, t += 5000, accuracy: 3);
    g.tick(p, 100, 9, t += 1000, accuracy: 3);
    expect(p.stepIndex, 1);
    g.tick(p, 100, 9, t += 1000, accuracy: 50);
    for (var i = 0; i < 2; i++) {
      final r = g.tick(p, 95, 0, t += 1000, accuracy: 3);
      expect(r.uncertain || p.stepIndex == 0, isTrue);
      expect(r.nearby, isFalse);
    }
  });

  test('R05 conflicting directions on a short 8m hairpin stop even within 40m along', () {
    final p = g.path(
      [g.at(0), g.at(100), g.at(100, 8), g.at(0, 8)],
      starts: [0, 2],
    );
    var t = 0;
    for (final x in [0, 1, 21, 41, 61, 81]) {
      g.tick(p, x.toDouble(), 0, t += 5000, accuracy: 3);
    }
    g.tick(p, 81, 0, t += 1000, accuracy: 50);
    for (var i = 0; i < 2; i++) {
      final r = g.tick(p, 90, 3.9, t += 1000, accuracy: 13);
      expect(r.issue, RouteMatchIssue.ambiguous);
      expect(r.nearby, isFalse);
      expect(r.message, isNull);
    }
  });

  for (final x in [110, 119, 125, 135, 145]) {
    test('R06: 115m vertex cannot lend a match to ${x}m after an outage', () {
      final p = g.path([g.at(0), g.at(115), g.at(250)]);
      g.tick(p, 0, 0, 0);
      g.tick(p, 0, 0, 1000);
      for (var i = 0; i < 2; i++) {
        final r = g.tick(p, x.toDouble(), 0, 51000 + 1000 * i);
        if (x > 120) {
          expect(r.issue, RouteMatchIssue.outsideProgressWindow);
          expect(p.along, closeTo(0, .05));
        } else {
          expect(r.uncertain, isFalse);
          expect(p.along, closeTo(x, .05));
        }
      }
    });
  }

  test(
    'R07: unverified fixes do not move the window or let a trip start at 87m',
    () async {
      final gps = f.Services();
      final epoch = DateTime.utc(2026, 1, 1);
      final nav = NavigationController(
        searchService: gps,
        routeService: gps,
        location: gps,
        store: f.MemoryStore(),
        clock: () => gps.now,
        wallClock: () => epoch.add(gps.now),
      );
      addTearDown(() async {
        await nav.end();
        nav.dispose();
        await gps.stream.close();
      });
      await nav.select(f.place());
      await nav.start();
      for (final x in [0, 29, 58, 87, 87]) {
        gps.now += const Duration(seconds: 1);
        gps.stream.add(
          LocationFix(
            coordinate: f.point(x.toDouble()),
            accuracy: 3,
            receivedAt: gps.now,
            sampledAt: epoch.add(gps.now),
          ),
        );
      }
      expect(nav.hasRouteMatch, isFalse);
      expect(nav.hasDirection, isFalse);
      expect(nav.progress!.along, closeTo(0, .1));
      expect(nav.canConfirmEntrance, isFalse);
    },
  );
}

// Real controller entry point. The kernel-level examples above isolate geometry;
// here both the measurement timestamp and the receipt clock are supplied.
class _CustomRoute extends f.Services {
  _CustomRoute(this.points, this.stepStarts);
  final List<Coordinate> points;
  final List<int> stepStarts;
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place place) async {
    calculations++;
    return WalkingRoute(
      provider: place.provider,
      id: 'g69-steps',
      polyline: points,
      distance: RouteGeometry(points).length,
      duration: 200,
      steps: [
        for (final s in stepStarts)
          RouteStep(
            instructions: s == 0 ? 'first street' : 'turn left, second street',
            polyline: [points[s]],
          ),
      ],
    );
  }
}

Future<void> _journey(
  List<Coordinate> line,
  List<int> starts,
  Future<void> Function(
    NavigationController nav,
    void Function(double east, double north, int ms, double accuracy) put,
  )
  body,
) async {
  final gps = _CustomRoute(line, starts);
  final epoch = DateTime.utc(2026, 1, 1);
  final nav = NavigationController(
    searchService: gps,
    routeService: gps,
    location: gps,
    store: f.MemoryStore(),
    clock: () => gps.now,
    wallClock: () => epoch.add(gps.now),
  );
  try {
    await nav.select(f.place());
    await nav.start();
    await body(nav, (east, north, ms, accuracy) {
      gps.now = Duration(milliseconds: ms);
      gps.stream.add(
        LocationFix(
          coordinate: f.point(east, north),
          accuracy: accuracy,
          receivedAt: gps.now,
          sampledAt: epoch.add(gps.now),
        ),
      );
    });
  } finally {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
  }
}

void _controllerGeometryChecks() {
  test('R07 after startup: an inconsistent moving chain cannot carry a confirmed 0m anchor to 87m', () async {
    await _journey([f.point(0), f.point(250)], [0], (nav, put) async {
      put(0, 0, 1000, 3);
      put(0, 0, 2000, 3);
      expect(nav.hasRouteMatch, true);
      var t = 2000;
      for (final x in [29, 58, 87, 87]) {
        put(x.toDouble(), 0, t += 1000, 3);
        expect(nav.hasRouteMatch, false);
        expect(nav.hasDirection, false);
        expect(nav.progress!.along, closeTo(0, .1));
      }
    });
  });
  final l = [f.point(0), f.point(100), f.point(100, 100)];
  test('R01 controller: first 80m fix cannot publish anything; second uses 20m rather than 1m', () async {
    await _journey(l, [0, 1], (nav, put) async {
      var t = 0;
      for (final x in [0, 1, 21, 41, 61, 81, 99]) {
        put(x.toDouble(), 0, t += 10000, 3);
      }
      expect(nav.hasRouteMatch, true);
      final highest = nav.progress!.furthestConfirmedAlong;
      put(99, 0, t += 1000, 50);
      put(80, 0, t += 8000, 3); // 19m return needs physical walking time.
      expect(nav.hasRouteMatch, false);
      expect(nav.hasDirection, false);
      expect(nav.entranceFixes, isEmpty);
      expect(nav.progress!.furthestConfirmedAlong, highest);
      put(80, 0, t += 1000, 3);
      expect(nav.hasRouteMatch, true);
      expect(nav.progress!.nextDistance, closeTo(20, .1));
      expect(nav.nextInstruction(), isNot(contains('1 米後')));
      expect(nav.progress!.turnPrompt ?? '', isNot(contains('1 米後')));
      expect(nav.progress!.furthestConfirmedAlong, highest);
    });
  });
  test('R02 controller: two genuinely new earlier-leg fixes recover to that leg, not the next', () async {
    await _journey(l, [0, 1], (nav, put) async {
      var t = 0;
      for (final x in [0, 1, 21, 41, 61, 81, 99]) {
        put(x.toDouble(), 0, t += 10000, 3);
      }
      put(100, 8, t += 3000, 3);
      put(100, 9, t += 1000, 3);
      expect(nav.progress!.stepIndex, 1);
      expect(nav.hasRouteMatch, true);
      put(100, 9, t += 1000, 50);
      put(95, 0, t += 8000, 3); // Return before the bend at a plausible speed.
      expect(nav.hasRouteMatch, false);
      expect(nav.hasDirection, false);
      put(95, 0, t += 1000, 3);
      expect(nav.hasRouteMatch, true);
      expect(nav.progress!.stepIndex, 0);
      expect(nav.progress!.nextDistance, closeTo(5, .1));
      expect(nav.progress!.furthestConfirmedAlong, greaterThan(108));
    });
  });
  for (final d in [110, 119, 125, 135, 145]) {
    test(
      'R06 controller after a long outage: ${d}m from the last confirmed anchor',
      () async {
        await _journey([f.point(0), f.point(115), f.point(250)], [0], (
          nav,
          put,
        ) async {
          put(0, 0, 1000, 3);
          put(0, 0, 2000, 3);
          expect(nav.hasRouteMatch, true);
          put(0, 0, 3000, 50);
          put(d.toDouble(), 0, 52000, 13);
          expect(nav.hasRouteMatch, false);
          expect(nav.hasDirection, false);
          expect(nav.progress!.along, closeTo(0, .05));
          put(d.toDouble(), 0, 53000, 13);
          expect(nav.hasRouteMatch, d <= 120);
          expect(nav.progress!.along, closeTo(d <= 120 ? d : 0, .1));
        });
      },
    );
  }
}
