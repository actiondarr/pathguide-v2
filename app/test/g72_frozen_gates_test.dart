import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/route_progress.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_test.dart' as f;

const scale = 6371000 * math.pi / 180;
Coordinate at(double x, [double y = 0]) => Coordinate(y / scale, x / scale);

class GridGps extends f.Services {
  GridGps(this.points);
  final List<Coordinate> points;
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place dest) async {
    calculations++;
    if (routeFailure != null) throw routeFailure!;
    return WalkingRoute(
      provider: provider,
      id: 'grid-$calculations',
      polyline: points,
      steps: [RouteStep(instructions: '沿測試直路前進', polyline: points)],
      distance: RouteGeometry(points).length,
      duration: 240,
    );
  }

  @override
  Future<LocationFix> current() async =>
      nextFix ??
      LocationFix(coordinate: points.first, accuracy: 5, receivedAt: now);
}

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late GridGps gps;
  late NavigationController nav;
  late ManualTimer timer;
  Future<void> open({
    List<Coordinate>? points,
    bool linked = false,
    double? previewAccuracy,
    bool begin = true,
  }) async {
    gps = GridGps(points ?? [at(0), at(240)]);
    nav = NavigationController(
      searchService: gps,
      routeService: gps,
      location: gps,
      store: f.MemoryStore(),
      clock: () => gps.now,
      wallClock: () => epoch.add(gps.now),
      periodicTimer: (d, cb) => timer = ManualTimer(d, cb),
    );
    if (previewAccuracy != null) {
      gps.nextFix = LocationFix(
        coordinate: gps.points.first,
        accuracy: previewAccuracy,
        receivedAt: Duration.zero,
      );
    }
    await nav.select(
      Place(
        provider: gps.provider,
        id: linked ? 'mall/grid' : 'ordinary-grid',
        name: 'Synthetic gate',
        address: 'Synthetic',
        coordinate: gps.points.last,
      ),
    );
    if (begin) await nav.start();
  }

  tearDown(() async {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
  });
  Future<void> put(
    int t,
    double x, {
    double lateral = 0,
    double acc = 13,
    int? captured,
    bool raw = true,
    double age = 0,
  }) async {
    gps.now = Duration(milliseconds: t);
    gps.nextFix = LocationFix(
      coordinate: at(x, lateral),
      accuracy: acc,
      receivedAt: gps.now,
      sampledAt: raw ? epoch.add(Duration(milliseconds: captured ?? t)) : null,
      ageSeconds: age,
    );
    gps.stream.add(gps.nextFix!);
    await Future<void>.delayed(Duration.zero);
    expect(nav.hasDirection, isFalse);
  }

  void noCue() {
    expect(nav.hasRouteMatch, false);
    expect(nav.hasDirection, false);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.canConfirmEntrance, false);
  }

  for (final age in [9999, 10000, 10001]) {
    for (final raw in [true, false]) {
      test('G72 age $age ms raw=$raw', () async {
        await open();
        await put(1000, 0, raw: raw);
        noCue();
        await put(2000, 0, raw: raw);
        expect(nav.hasRouteMatch, true);
        gps.now = Duration(milliseconds: 2000 + age);
        expect(nav.hasRouteMatch, age <= 10000);
        timer.fire();
        expect(nav.hasRouteMatch, age <= 10000);
        if (age > 10000) {
          noCue();
          await put(12100, 0, raw: raw, captured: 3000, age: raw ? 0 : 9.1);
          noCue();
          await put(12200, 0, raw: raw);
          noCue();
          await put(12300, 0, raw: raw);
          expect(nav.hasRouteMatch, true);
        }
      });
    }
  }
  for (final a in [14.9, 15.0, 15.1]) {
    test('G72 direction precision $a', () async {
      await open();
      await put(1000, 0, acc: a);
      noCue();
      await put(2000, 0, acc: a);
      expect(nav.hasRouteMatch, a <= 15);
      if (a > 15) noCue();
    });
  }
  for (final a in [24.9, 25.0, 25.1]) {
    test('G72 planning precision $a', () async {
      await open(previewAccuracy: a, begin: false);
      expect(
        nav.state,
        a <= 25 ? NavigationState.preview : NavigationState.failed,
      );
      expect(gps.calculations, a <= 25 ? 1 : 0);
      noCue();
    });
  }
  for (final y in [11.9, 12.0, 12.1, 34.9, 35.0, 35.1]) {
    test('G72 corridor and deviation $y', () async {
      await open();
      final projection = nav.progress!.geometry.projections(at(0, y)).first;
      expect(projection.distance, closeTo(y, 1e-10));
      if (y == 12 || y == 35) expect(projection.distance, y);
      await put(1000, 0, lateral: y);
      noCue();
      await put(2000, 0, lateral: y);
      expect(nav.hasRouteMatch, y <= 12);
      if (y > 12) noCue();
      final tracker = RouteProgress(nav.route!, nav.destination!.coordinate);
      for (final i in [0, 1, 2]) {
        final t = Duration(seconds: i * 5);
        final r = tracker.update(
          LocationFix(
            coordinate: at(0, y),
            accuracy: 13,
            receivedAt: t,
            sampledAt: epoch.add(t),
          ),
          t,
        );
        expect(
          r.issue,
          y <= 12
              ? null
              : y <= 35
              ? RouteMatchIssue.outsideCorridor
              : RouteMatchIssue.offRoute,
        );
        expect(r.deviated, y > 35 && i == 2);
      }
    });
  }
  for (final d in [29.9, 30.0, 30.1]) {
    test('G72 initial window $d', () async {
      await open();
      final along = nav.progress!.geometry.projections(at(d)).first.along;
      expect(along, closeTo(d, 1e-10));
      if (d == 30) expect(along, 30);
      await put(1000, d);
      noCue();
      expect(nav.progress!.along, 0);
      await put(2000, d);
      expect(nav.hasRouteMatch, d <= 30);
      expect(nav.progress!.along, closeTo(d <= 30 ? d : 0, 1e-10));
    });
  }
  for (final d in [119.0, 120.0, 121.0]) {
    test('G72 recovery window $d', () async {
      await open();
      final along = nav.progress!.geometry.projections(at(d)).first.along;
      expect(along, closeTo(d, 1e-10));
      if (d == 120) expect(along, 120);
      await put(1000, 0, acc: 5);
      await put(2000, 0, acc: 5);
      expect(nav.hasRouteMatch, true);
      await put(3000, 0, acc: 50);
      noCue();
      await put(52000, d);
      noCue();
      expect(nav.progress!.along, 0);
      await put(53000, d);
      expect(nav.hasRouteMatch, d <= 120);
      expect(nav.progress!.along, closeTo(d <= 120 ? d : 0, 1e-10));
    });
  }
  for (final d in [19.9, 20.0, 20.1]) {
    test('G72 backward window $d', () async {
      await open();
      var t = 0;
      for (final x in [0.0, 0.0, 10.0, 20.0, 30.0, 40.0]) {
        await put(t += 5000, x, acc: 5);
      }
      expect(nav.hasRouteMatch, true);
      final anchor = nav.progress!.along;
      final point = 40 - d;
      final delta =
          anchor - nav.progress!.geometry.projections(at(point)).first.along;
      expect(delta, closeTo(d, 1e-10));
      if (d == 20) expect(delta, 20);
      await put(t += 1000, 40, acc: 50);
      noCue();
      await put(t += 50000, point, acc: 5);
      noCue();
      await put(t += 1000, point, acc: 5);
      expect(nav.hasRouteMatch, d <= 20);
    });
  }
  for (final d in [11.9, 12.0, 12.1]) {
    test('G72 linked entrance distance $d', () async {
      // Use a separate isolated geometry evaluator: entry stage still
      // requires two independent valid GPS points in the controller.
      await open(points: [at(-120), at(0)], linked: true);
      expect(at(-d).distanceTo(at(0)), closeTo(d, 1e-10));
      if (d == 12) expect(at(-d).distanceTo(at(0)), 12);
      await put(1000, -120, acc: 5);
      await put(2000, -120, acc: 5);
      expect(nav.hasRouteMatch, true);
      await put(3000, -120, acc: 50);
      await put(52000, -d, acc: 9);
      noCue();
      await put(53000, -d, acc: 9);
      expect(nav.hasRouteMatch, true);
      expect(nav.canConfirmEntrance, d <= 12);
    });
  }
  for (final a in [9.9, 10.0, 10.1]) {
    test('G72 linked entrance precision $a', () async {
      await open(points: [at(-120), at(0)], linked: true);
      await put(1000, -120, acc: 5);
      await put(2000, -120, acc: 5);
      await put(3000, -120, acc: 50);
      await put(52000, -8, acc: a);
      noCue();
      await put(53000, -8, acc: a);
      expect(nav.hasRouteMatch, true);
      expect(nav.canConfirmEntrance, a <= 10);
    });
  }
  for (final ms in [9999, 10000, 10001]) {
    test('G72 deviation acquisition span $ms ms', () async {
      await open();
      await put(1000, 0, lateral: 40);
      noCue();
      await put(6000, 0, lateral: 40);
      noCue();
      final calls = gps.calculations;
      await put(1000 + ms, 0, lateral: 40);
      noCue();
      expect(gps.calculations, calls + (ms >= 10000 ? 1 : 0));
    });
  }
  for (final ms in [40999, 41000, 41001]) {
    test(
      'G72 explicit retry still respects inclusive 30s reroute cooldown at $ms',
      () async {
        await open();
        final base = gps.calculations;
        for (final t in [1000, 6000, 11000]) {
          await put(t, 0, lateral: 40);
          noCue();
        }
        expect(gps.calculations, base + 1);
        await nav.start();
        noCue();
        for (final t in [12000, 17000, 22000, 27000, 32000, 37000]) {
          await put(t, 0, lateral: 40);
          noCue();
        }
        await put(ms, 0, lateral: 40);
        noCue();
        expect(gps.calculations, base + 1 + (ms >= 41000 ? 1 : 0));
      },
    );
  }

  test('G72 failed replan and repeated yellow presses cannot purchase another route every time', () async {
    await open();
    final base = gps.calculations;
    gps.routeFailure = const NavigationFailure(
      'offline',
      'Synthetic routing failure',
    );
    for (final t in [1000, 6000, 11000]) {
      await put(t, 0, lateral: 40);
      noCue();
    }
    expect(gps.calculations, base + 1);
    expect(nav.state, NavigationState.failed);
    final target = nav.destination, retained = nav.route;
    gps.now = const Duration(seconds: 12);
    await nav.start();
    noCue();
    expect(nav.destination, same(target));
    expect(nav.route, same(retained));
    expect(gps.calculations, base + 1);
    for (final t in [13000, 18000, 23000, 28000, 33000, 38000, 41000]) {
      await put(t, 0, lateral: 40);
      noCue();
    }
    expect(gps.calculations, base + 2);
    expect(nav.state, NavigationState.failed);
    for (final t in [42000, 43000, 44000]) {
      gps.now = Duration(milliseconds: t);
      await nav.start();
      noCue();
      expect(gps.calculations, base + 2);
    }
    for (var t = 45000; t <= 125000; t += 5000) {
      await put(t, 0, lateral: 40);
      noCue();
    }
    expect(gps.calculations, base + 2);
    expect(nav.destination, same(target));
  });
}
