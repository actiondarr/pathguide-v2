import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'g70_replan_motion_test.dart' show OriginRouting;
import 'navigation_test.dart' as f;

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late OriginRouting gps;
  late NavigationController nav;
  late ManualTimer timer;
  Future<void> open([double length = 200, String id = 'mall/test']) async {
    gps = OriginRouting();
    nav = NavigationController(
      searchService: gps,
      routeService: gps,
      location: gps,
      store: f.MemoryStore(),
      clock: () => gps.now,
      wallClock: () => epoch.add(gps.now),
      periodicTimer: (p, cb) => timer = ManualTimer(p, cb),
    );
    await nav.select(
      Place(
        provider: gps.provider,
        id: id,
        name: '商場',
        address: 'Test',
        coordinate: f.point(length),
      ),
    );
    await nav.start();
    expect(nav.session, isNotNull);
  }

  tearDown(() async {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
  });
  Future<void> send(
    int receipt, {
    int? sample,
    double x = 0,
    double y = 0,
    double acc = 10,
    double? speed,
    double? speedError,
    double? reportedAge,
  }) async {
    gps.now = Duration(milliseconds: receipt);
    final ms = sample ?? receipt;
    gps.nextFix = LocationFix(
      coordinate: f.point(x, y),
      accuracy: acc,
      sampledAt: epoch.add(Duration(milliseconds: ms)),
      receivedAt: gps.now,
      ageSeconds: reportedAge ?? (receipt - ms) / 1000,
      speed: speed,
      speedAccuracy: speedError,
    );
    gps.stream.add(gps.nextFix!);
    await Future<void>.delayed(Duration.zero);
  }

  void stop({String? why}) {
    expect(nav.hasRouteMatch, isFalse, reason: why);
    expect(nav.hasDirection, isFalse);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.canConfirmEntrance, isFalse);
    expect(nav.nextInstruction(), contains('沒有有效'));
    expect(nav.walkingTask, isTrue);
  }

  for (final tick in [true, false]) {
    for (final candidate in [true, false]) {
      for (final invalid in [
        'future',
        'duplicate',
        'order',
        'old',
        'precision',
        'flood',
      ]) {
        test(
          'G71-2 $invalid, candidate=$candidate timer=$tick, acquisition fence survives withdrawal',
          () async {
            await open();
            await send(1000);
            await send(2000);
            expect(nav.hasRouteMatch, isTrue);
            await send(3000, y: 22);
            stop();
            if (candidate) {
              await send(3200);
              stop();
            }
            final last = candidate ? 3200 : 3000;
            switch (invalid) {
              case 'future':
                await send(3400, sample: 3401, reportedAge: 0);
              case 'duplicate':
                await send(3400, sample: last);
              case 'order':
                await send(3400, sample: 2990);
              case 'old':
                await send(3400, sample: -7000);
              case 'precision':
                await send(3400, acc: 50);
              case 'flood':
                for (var i = 0; i < 100; i++) {
                  await send(3400 + i, sample: last);
                }
            }
            stop();
            gps.now = const Duration(milliseconds: 13401);
            if (tick) timer.fire();
            await send(13500, sample: 4000);
            stop();
            await send(13600, sample: 5000);
            stop();
            await send(14000);
            stop();
            await send(15000);
            expect(nav.hasRouteMatch, isTrue);
          },
        );
      }
    }
  }
  for (final tick in [true, false]) {
    for (final reset in ['future', 'motion', 'manual', 'background']) {
      test(
        'G71 distinct clocks: $reset, exact 13.201s expiry, timer=$tick',
        () async {
          await open();
          await send(1000);
          await send(2000);
          expect(nav.hasRouteMatch, isTrue);
          await send(3000, y: 22);
          stop();
          await send(3200);
          stop();
          gps.now = const Duration(milliseconds: 3400);
          switch (reset) {
            case 'future':
              await send(3400, sample: 3401, reportedAge: 0);
            case 'motion':
              await send(3400, x: 180);
            case 'manual':
              await nav.start();
            case 'background':
              await nav.pause(background: true);
              nav.foreground();
              await nav.start();
          }
          stop();
          gps.now = const Duration(milliseconds: 13201);
          if (tick) timer.fire();
          await send(13300, sample: 4000);
          stop();
          await send(13400, sample: 5000);
          stop();
          await send(13500);
          stop();
          await send(13600);
          expect(nav.hasRouteMatch, isTrue);
        },
      );
    }
  }
  test('G71-4 matching and entrance cannot reuse the observations that bought a genuine reroute', () async {
    await open(1000, 'mall/synthetic/selected-shop');
    await send(1000);
    await send(2000);
    expect(nav.hasRouteMatch, isTrue);
    final destination = nav.destination, initial = nav.session;
    for (final time in [64000, 69000, 74000]) {
      await send(time, x: 145);
      stop();
    }
    expect(nav.session, isNot(same(initial)));
    expect(nav.destination, same(destination));
    await send(74500, x: 145, sample: 72900);
    stop();
    await send(74600, x: 145, sample: 73100);
    stop();
    await send(75000, x: 145);
    stop();
    await send(76000, x: 146);
    expect(nav.hasRouteMatch, isTrue);
    expect(nav.entranceFixes, hasLength(2));
  });
  for (final row in [
    (40.0, 22.0, 31.0, 10.0),
    (45.0, 22.0, 31.0, 10.0),
    (60.0, 29.0, 43.0, 15.0),
  ]) {
    for (final still in [true, false]) {
      test('G71-3 startup short ${row.$1}m acc=${row.$4}, stationary=$still', () async {
        await open(row.$1);
        final outputs = <bool>[], arrival = <bool>[], proofs = <int>[];
        for (final (i, x) in [0.0, row.$2, row.$3, row.$3].indexed) {
          await send(
            1000 * (i + 1),
            x: x,
            acc: row.$4,
            speed: still ? 0 : null,
            speedError: still ? 0.2 : null,
          );
          outputs.add(nav.hasRouteMatch);
          expect(nav.hasDirection, isFalse);
          arrival.add(nav.canConfirmEntrance);
          proofs.add(nav.entranceFixes.length);
        }
        if (still && row.$4 == 10) {
          expect(
            outputs[1],
            isFalse,
            reason:
                '22m exceeds 20.5m stationary limit: $outputs; arrivals=$arrival',
          );
        }
        // The second observation may still fit the uncertainty at 15m or if speed was missing.
        expect(
          outputs.sublist(2),
          [false, false],
          reason:
              'cumulative movement: $outputs; arrivals=$arrival; entrance=$proofs',
        );
        expect(arrival, everyElement(false));
        stop();
      });
    }
  }
  for (final a in [10.0, 13.0, 15.0]) {
    for (final step in [22.0, if (a == 15) 29.0]) {
      for (final still in [true, false]) {
        test(
          'G71-3 cumulative drift $step/second acc=$a stationary=$still',
          () async {
            await open();
            await send(
              1000,
              acc: a,
              speed: still ? 0 : null,
              speedError: still ? 0.2 : null,
            );
            await send(
              2000,
              acc: a,
              speed: still ? 0 : null,
              speedError: still ? 0.2 : null,
            );
            expect(nav.hasRouteMatch, isTrue);
            for (var i = 1; i * step <= 199; i++) {
              await send(
                2000 + i * 1000,
                x: i * step,
                acc: a,
                speed: still ? 0 : null,
                speedError: still ? 0.2 : null,
              );
              if (i >= 2) stop(why: 'after ${i * step}m');
            }
          },
        );
      }
    }
  }
  for (final jump in [true, false]) {
    for (final sign in [1, -1]) {
      test(
        'G71-4 off-route motion cannot launder untrusted origin: jump=$jump mirror=$sign',
        () async {
          await open(2000);
          await send(1000);
          await send(2000);
          expect(nav.hasRouteMatch, isTrue);
          final original = nav.session, plans = gps.origins.length;
          if (jump) {
            for (final i in [3, 8, 13, 14, 15]) {
              await send(i * 1000, x: 198, y: 60.0 * sign);
            }
          } else {
            for (var i = 3; i <= 27; i++) {
              await send(
                i * 1000,
                x: i <= 13 ? (i - 3) * 22.0 : 220,
                y: 60.0 * sign,
              );
            }
          }
          expect(
            gps.origins.length,
            plans,
            reason:
                'new route built; direction=${nav.hasRouteMatch}; entrance=${nav.entranceFixes.length}',
          );
          expect(nav.session, same(original));
          stop();
        },
      );
    }
  }
  for (final speed in [0, 1, 2]) {
    for (final hasSpeed in [false, true]) {
      test(
        'G71 legitimate independent ${speed}m/s walk, speed available=$hasSpeed',
        () async {
          await open(60);
          for (var i = 0; i <= 60; i++) {
            await send(
              1000 * (i + 1),
              x: (speed * i).clamp(0, 60).toDouble(),
              acc: i % 3 == 0 ? 7 : 8,
              speed: hasSpeed ? speed.toDouble() : null,
              speedError: hasSpeed ? 0.2 : null,
            );
            if (i >= 1) {
              expect(nav.hasRouteMatch, isTrue, reason: 'independent fix $i');
            }
          }
          expect(nav.canConfirmEntrance, speed != 0);
        },
      );
    }
  }
}
