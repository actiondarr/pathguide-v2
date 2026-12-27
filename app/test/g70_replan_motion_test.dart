import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_test.dart' as f;

// Unlike a fixed-map stub, a successful recalculation gets new geometry
// beginning at the supplied real coordinate, just as a routing provider does.
class OriginRouting extends f.Services {
  final origins = <Coordinate>[];
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    origins.add(origin);
    return WalkingRoute(
      provider: provider,
      id: 'path-${origins.length}',
      polyline: [origin, destination.coordinate],
      steps: [
        RouteStep(
          instructions: '由新路線繼續',
          polyline: [origin, destination.coordinate],
        ),
      ],
      distance: origin.distanceTo(destination.coordinate),
      duration: origin.distanceTo(destination.coordinate),
    );
  }
}

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late OriginRouting source;
  late NavigationController controller;

  Future<void> build() async {
    source = OriginRouting();
    controller = NavigationController(
      searchService: source,
      routeService: source,
      location: source,
      store: f.MemoryStore(),
      clock: () => source.now,
      wallClock: () => epoch.add(source.now),
      periodicTimer: (period, callback) => ManualTimer(period, callback),
    );
    await controller.select(
      Place(
        provider: source.provider,
        id: 'synthetic-long-route',
        name: 'Synthetic destination',
        address: 'Synthetic',
        coordinate: f.point(2000),
      ),
    );
    await controller.start();
  }

  tearDown(() async {
    await controller.end();
    controller.dispose();
    await source.stream.close();
  });

  Future<void> send(
    int second,
    double east, [
    double north = 0,
    bool stationary = false,
  ]) async {
    source.now = Duration(seconds: second);
    source.nextFix = LocationFix(
      coordinate: f.point(east, north),
      accuracy: 10,
      sampledAt: epoch.add(source.now),
      receivedAt: source.now,
      speed: stationary ? 0 : null,
      speedAccuracy: stationary ? 0.2 : null,
    );
    source.stream.add(source.nextFix!);
    await Future<void>.delayed(Duration.zero);
  }

  for (final example in [
    'off-route',
    'outside-progress-window',
    'stationary-drift',
  ]) {
    test(
      'P0-03 adjacent-compatible cumulative drift cannot become a new route origin: $example',
      () async {
        await build();
        await send(1, 0);
        await send(2, 0);
        expect(controller.hasRouteMatch, true);
        final plans = source.origins.length, original = controller.session;
        // Each one-second step moves 22m with 10m accuracy (10+10+3 >= 22).
        // The entire ten-second sequence moves ~220m, not ~50m.
        final stationary = example == 'stationary-drift';
        final outside = example == 'outside-progress-window';
        final initialEast = outside ? 150.0 : 0.0;
        final north = outside ? 0.0 : 60.0;
        // Reliable stationary reports only permit 0.5m/s, so even a
        // nominal 3m/s position drift contradicts that stronger evidence.
        final perSecond = stationary ? 3.0 : 22.0;
        for (var s = 3; s <= 13; s++) {
          await send(s, initialEast + perSecond * (s - 3), north, stationary);
        }
        final requests = source.origins.length;
        if (stationary) {
          // Continue contradicting the same stationary speed evidence, then
          // stop the apparent drift. Rejecting individual packets must not
          // make the next rejected location a replacement stationary anchor.
          for (var s = 14; s <= 30; s++) {
            await send(s, initialEast + perSecond * (s - 3), north, true);
          }
          for (var s = 31; s <= 42; s++) {
            await send(s, initialEast + perSecond * 27, north, true);
          }
          expect(source.origins.length, plans);
        }
        final lastEast = initialEast + perSecond * (stationary ? 27 : 10);
        // If the original code erroneously bought a new route, this pair is
        // sufficient to unlock its brand-new origin. Exercise that actual path.
        await send(stationary ? 43 : 14, lastEast, north, stationary);
        await send(stationary ? 44 : 15, lastEast, north, stationary);
        debugPrint(
          'AUDIT replan drift=$example extraRequests=${requests - plans} directions=${controller.hasRouteMatch}',
        );
        expect(
          requests,
          plans,
          reason: 'No provider request from a physically inconsistent acquisition sequence.',
        );
        expect(controller.session, same(original));
        expect(controller.hasRouteMatch, isFalse);
        expect(controller.hasDirection, isFalse);
        expect(controller.entranceFixes, isEmpty);
        expect(controller.walkingTask, true);
      },
    );
  }

  for (final stationary in [false, true]) {
    test(
      'P0-03 physically plausible long loss then stable new GPS still allows one replan and a fresh pair, stationary=$stationary',
      () async {
        await build();
        await send(1, 0, 0, stationary);
        await send(2, 0, 0, stationary);
        expect(controller.hasRouteMatch, true);
        final plans = source.origins.length, original = controller.session;
        for (final s in [64, 69, 74]) {
          await send(s, 145, 0, stationary);
          expect(controller.hasRouteMatch, isFalse);
          expect(controller.hasDirection, isFalse);
          expect(controller.entranceFixes, isEmpty);
        }
        expect(source.origins, hasLength(plans + 1));
        expect(source.origins.last.distanceTo(f.point(145)), lessThan(0.1));
        expect(controller.session, isNot(same(original)));
        await send(75, 145, 0, stationary);
        expect(controller.hasRouteMatch, isFalse);
        expect(controller.hasDirection, isFalse);
        await send(76, 145, 0, stationary);
        expect(controller.hasRouteMatch, isTrue);
        expect(controller.entranceFixes, hasLength(2));
      },
    );
  }
}
