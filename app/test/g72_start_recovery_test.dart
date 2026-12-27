import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_destination_input_test.dart' show CandidateService;
import 'navigation_test.dart' as f;

class RecoveryGps extends CandidateService
    implements NavigationRecoveryLocationService {
  final queued = <Object>[];
  final refreshes = <Duration>[];
  bool blockStart = false;
  @override
  Future<LocationFix> current() async {
    if (queued.isNotEmpty) {
      final item = queued.removeAt(0);
      if (item is LocationFix) return item;
      throw item;
    }
    return nextFix ??
        LocationFix(
          coordinate: f.point(0),
          accuracy: 5,
          receivedAt: now,
          sampledAt: epoch.add(now),
        );
  }

  @override
  Future<void> start() async {
    if (blockStart) {
      throw const NavigationFailure(
        'location_denied',
        'Synthetic permission denied',
      );
    }
    await super.start();
  }

  @override
  Future<void> setRecoveryMode(bool enabled, {bool refresh = false}) async {
    if (refresh) refreshes.add(now);
  }
}

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late RecoveryGps gps;
  late NavigationController nav;
  ManualTimer? timer;
  Future<void> open() async {
    gps = RecoveryGps();
    timer = null;
    nav = NavigationController(
      searchService: gps,
      routeService: gps,
      location: gps,
      store: f.MemoryStore(),
      clock: () => gps.now,
      wallClock: () => epoch.add(gps.now),
      periodicTimer: (d, cb) => timer = ManualTimer(d, cb),
    );
    await nav.select(f.place());
    nav.selectRouteCandidate(1);
    expect(nav.route?.id, 'second');
  }

  tearDown(() async {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
  });
  Future<void> drain() => Future<void>.delayed(Duration.zero);
  LocationFix position(
    int receipt, {
    double acc = 13,
    double east = 0,
    double north = 0,
    int? captured,
  }) => LocationFix(
    coordinate: f.point(east, north),
    accuracy: acc,
    receivedAt: Duration(milliseconds: receipt),
    sampledAt: epoch.add(Duration(milliseconds: captured ?? receipt)),
    ageSeconds: (receipt - (captured ?? receipt)) / 1000,
  );
  Future<void> send(
    int receipt, {
    double acc = 13,
    double east = 0,
    double north = 0,
    int? captured,
  }) async {
    gps.now = Duration(milliseconds: receipt);
    gps.nextFix = position(
      receipt,
      acc: acc,
      east: east,
      north: north,
      captured: captured,
    );
    gps.stream.add(gps.nextFix!);
    await drain();
  }

  void noDirection() {
    expect(nav.hasRouteMatch, false);
    expect(nav.hasDirection, false);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.canConfirmEntrance, false);
  }

  Future<void> tick(int ms) async {
    gps.now = Duration(milliseconds: ms);
    timer?.fire();
    await drain();
  }

  for (final afterCalculation in [false, true]) {
    for (final timeout in [false, true]) {
      test(
        'G72-2 single start weak location afterCalculate=$afterCalculation timeout=$timeout',
        () async {
          await open();
          final place = nav.destination;
          if (afterCalculation) gps.queued.add(position(0, acc: 5));
          gps.queued.add(
            timeout
                ? const NavigationFailure('location_poor', 'Synthetic timeout')
                : position(0, acc: 50),
          );
          final task = nav.start();
          await drain();
          expect(nav.hasTask, true);
          expect(nav.walkingTask, true);
          expect(nav.destination, same(place));
          expect(nav.route?.id, 'second');
          expect(gps.starts, greaterThan(0));
          noDirection();
          final calls = gps.comparisons + gps.calculations;
          await send(1000, acc: 25.1);
          noDirection();
          await send(2000, acc: 50);
          noDirection();
          expect(gps.comparisons + gps.calculations, calls);
          await send(3000, acc: 25);
          noDirection();
          expect(nav.route?.id, 'second');
          expect(nav.destination, same(place));
          await send(3200, acc: 5, captured: 3000);
          noDirection();
          await send(4000, acc: 5);
          noDirection();
          await send(5000, acc: 5);
          expect(nav.hasRouteMatch, true);
          await task;
          expect(
            gps.comparisons + gps.calculations,
            lessThanOrEqualTo(calls + 1),
          );
        },
      );
    }
  }
  for (final event in ['end', 'background', 'denied']) {
    test(
      'G72-2 pending initial location cannot resurrect after $event',
      () async {
        await open();
        gps.queued.add(
          const NavigationFailure('location_poor', 'Synthetic unavailable'),
        );
        if (event == 'denied') gps.blockStart = true;
        final task = nav.start();
        await drain();
        noDirection();
        if (event == 'end') {
          await nav.end();
        } else if (event == 'background') {
          await nav.pause(background: true);
        } else {
          expect(nav.holdReason, NavigationHoldReason.permission);
        }
        final starts = gps.starts, calls = gps.comparisons + gps.calculations;
        await tick(31000);
        await send(32000, acc: 5);
        await send(33000, acc: 5);
        noDirection();
        expect(gps.starts, starts);
        expect(gps.comparisons + gps.calculations, calls);
        if (event == 'end') expect(nav.hasTask, false);
        if (event == 'background') expect(nav.state, NavigationState.paused);
        if (event == 'denied') {
          gps.blockStart = false;
          await send(34000, acc: 5);
          final retry = nav.start();
          await drain();
          await send(35000, acc: 5);
          noDirection();
          await send(36000, acc: 5);
          await send(37000, acc: 5);
          await send(38000, acc: 5);
          expect(nav.hasRouteMatch, true);
          await retry;
        }
        await task;
      },
    );
  }
  test(
    'G72-4 repeated yellow retry does not replenish refresh or delay help',
    () async {
      await open();
      await nav.start();
      final session = nav.session, calls = gps.comparisons + gps.calculations;
      for (final t in [1000, 2000]) {
        await send(t, acc: 5);
      }
      expect(nav.hasRouteMatch, true);
      await send(3000, acc: 50);
      noDirection();
      for (final t in [4000, 6000, 14000, 17999]) {
        await tick(t);
        await nav.start();
        await drain();
        noDirection();
      }
      await tick(18000);
      final afterRefresh = gps.refreshes.length;
      expect(afterRefresh, lessThanOrEqualTo(2));
      for (final t in [19000, 20000, 29000, 32999]) {
        await tick(t);
        await nav.start();
        await drain();
        noDirection();
      }
      await tick(33000);
      expect(nav.announcement, contains('求助'));
      for (final t in [34000, 50000, 70000]) {
        await tick(t);
        await nav.start();
        await drain();
        noDirection();
        expect(gps.refreshes, hasLength(afterRefresh));
        expect(gps.comparisons + gps.calculations, calls);
        expect(nav.session, same(session));
      }
      await send(71000, acc: 5);
      noDirection();
      await send(72000, acc: 5);
      expect(nav.hasRouteMatch, true);
    },
  );
}
