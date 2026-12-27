import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/route_progress.dart';

import 'navigation_test.dart' as f;

// All locations are metre-offset synthetic fixtures. Each reading has its own
// sample time (not callback jitter) and feeds the real navigation controller.
class _Route extends f.Services {
  _Route(this.points, this.stepPoints, this.instructions);
  final List<Coordinate> points, stepPoints;
  final List<String> instructions;
  Place get goal => Place(
    provider: MapProvider.apple,
    id: 'g70-goal',
    name: '測試目的地',
    address: '合成測試地點',
    coordinate: points.last,
  );
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    calculations++;
    return WalkingRoute(
      provider: destination.provider,
      id: 'g70-route',
      polyline: points,
      distance: RouteGeometry(points).length,
      duration: 200,
      steps: [
        for (var i = 0; i < stepPoints.length; i++)
          RouteStep(instructions: instructions[i], polyline: [stepPoints[i]]),
      ],
    );
  }
}

class _Trip {
  _Trip(this.gps);
  final _Route gps;
  final epoch = DateTime.utc(2026, 1, 1);
  late final nav = NavigationController(
    searchService: gps,
    routeService: gps,
    location: gps,
    store: f.MemoryStore(),
    clock: () => gps.now,
    wallClock: () => epoch.add(gps.now),
  );
  Future<void> run(Future<void> Function(_Trip) body) async {
    try {
      await nav.select(gps.goal);
      await nav.start();
      await body(this);
    } finally {
      await nav.end();
      nav.dispose();
      await gps.stream.close();
    }
  }

  void put(
    double x,
    double y, {
    int seconds = 1,
    double accuracy = 3,
    double? speed,
    double? speedAccuracy,
    double? course,
  }) {
    gps.now += Duration(seconds: seconds);
    gps.stream.add(
      LocationFix(
        coordinate: f.point(x, y),
        accuracy: accuracy,
        receivedAt: gps.now,
        sampledAt: epoch.add(gps.now),
        speed: speed ?? (course == null ? null : 2),
        speedAccuracy: speedAccuracy ?? (course == null ? null : .2),
        course: course,
        courseAccuracy: course == null ? null : 3,
      ),
    );
  }

  void held() {
    expect(nav.hasRouteMatch, isFalse);
    expect(nav.hasDirection, isFalse);
    expect(nav.canConfirmEntrance, isFalse);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.nextInstruction(), isNot(contains('已接近目的地')));
  }
}

_Trip _straight([double end = 200]) =>
    _Trip(_Route([f.point(0), f.point(end)], [f.point(0)], ['沿測試街前進']));
_Trip _corner(List<Coordinate> points) =>
    _Trip(_Route(points, [f.point(0), f.point(100)], ['沿測試街前進', '左轉進入第二街']));
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('P0-01 two completed turns, lost GPS, returning before second turn must not repeat first left turn', () async {
    final trip = _Trip(
      _Route(
        [f.point(0), f.point(20), f.point(20, 40), f.point(60, 40)],
        [f.point(0), f.point(20), f.point(20, 40)],
        ['沿測試街前進', '左轉進入第二街', '右轉進入第三街'],
      ),
    );
    await trip.run((t) async {
      t.put(0, 0);
      t.put(0, 0);
      for (var x = 2; x <= 20; x += 2) {
        t.put(x.toDouble(), 0, course: 90);
      }
      for (var y = 2; y <= 40; y += 2) {
        t.put(20, y.toDouble(), course: 0);
      }
      for (final x in [22, 24, 26, 28, 29]) {
        t.put(x.toDouble(), 40, course: 90);
      }
      expect(t.nav.hasRouteMatch, isTrue);
      expect(t.nav.hasDirection, isTrue);
      expect(t.nav.progress!.stepIndex, 2);
      final high = t.nav.progress!.furthestConfirmedAlong;
      t.put(29, 40, accuracy: 50);
      t.held();
      t.put(20, 35, seconds: 8);
      t.held();
      t.put(20, 35);
      debugPrintSynchronously(
        'G70 P0-01 second recovery: direction=${t.nav.hasRouteMatch} step=${t.nav.progress!.stepIndex} next=${t.nav.nextInstruction()}',
      );
      if (t.nav.hasRouteMatch) {
        expect(t.nav.progress!.stepIndex, 1);
        expect(t.nav.progress!.nextDistance, closeTo(5, .1));
        expect(t.nav.nextInstruction(), isNot(contains('左轉進入第二街')));
        expect(t.nav.progress!.instruction, isNot(contains('左轉進入第二街')));
      } else {
        t.held();
      }
      t.put(20, 35);
      expect(t.nav.hasRouteMatch, isTrue);
      expect(t.nav.hasDirection, isFalse);
      t.put(20, 36, course: 0);
      t.put(20, 37, course: 0);
      expect(t.nav.hasDirection, isTrue);
      expect(t.nav.nextInstruction(), contains('右轉進入第三街'));
      expect(t.nav.progress!.furthestConfirmedAlong, high);
    });
  });
  for (final accuracy in [3.0, 10.0, 13.0, 15.0]) {
    test(
      'P0-03 $accuracy m GPS; repeated 22m/s drift cannot create route progress or arrival',
      () async {
        await _straight().run((t) async {
          t.put(0, 0, accuracy: accuracy);
          t.put(0, 0, accuracy: accuracy);
          expect(t.nav.hasRouteMatch, isTrue);
          final statuses = <String>[];
          for (final x in [22, 44, 66, 88, 110, 132, 154, 176, 198, 198]) {
            t.put(x.toDouble(), 0, accuracy: accuracy);
            statuses.add(
              '$x:${t.nav.progress!.along.toStringAsFixed(1)}/${t.nav.hasRouteMatch}/${t.nav.canConfirmEntrance}',
            );
          }
          debugPrintSynchronously('G70 P0-03 accuracy=$accuracy $statuses');
          expect(t.nav.progress!.along, closeTo(0, .1));
          t.held();
        });
      },
    );
  }
  test('P0-03 reliable stationary speed and 29m/s measured creep conflict', () async {
    await _straight().run((t) async {
      for (final x in [0, 0, 29, 58, 87, 87]) {
        t.put(x.toDouble(), 0, accuracy: 15, speed: 0, speedAccuracy: .5);
      }
      debugPrintSynchronously(
        'G70 P0-03 stationary: ${t.nav.progress!.along} direction=${t.nav.hasRouteMatch}',
      );
      expect(t.nav.progress!.along, closeTo(0, .1));
      t.held();
    });
  });
  test('P0-03 lower-speed persistent measured drift cannot repeatedly spend GPS accuracy', () async {
    await _straight().run((t) async {
      t.put(0, 0, accuracy: 10);
      t.put(0, 0, accuracy: 10);
      for (var x = 9; x <= 198; x += 9) {
        t.put(x.toDouble(), 0, accuracy: 10);
      }
      t.put(198, 0, accuracy: 10);
      debugPrintSynchronously(
        'G70 P0-03 accumulated 9m/s: ${t.nav.progress!.along} direction=${t.nav.hasRouteMatch}',
      );
      expect(t.nav.progress!.along, lessThan(40));
      t.held();
    });
  });
  for (final speed in [null, 0.0, 2.0]) {
    test(
      'P0-03 normal 2m/s walk with varying accuracy and speed=$speed (unknown or unreliable speed is not stationary)',
      () async {
        await _straight().run((t) async {
          t.put(
            0,
            0,
            accuracy: 3,
            speed: speed,
            speedAccuracy: speed == 2 ? 0.5 : -1,
          );
          t.put(
            0,
            0,
            accuracy: 3,
            speed: speed,
            speedAccuracy: speed == 2 ? 0.5 : -1,
          );
          for (var x = 2; x <= 100; x += 2) {
            t.put(
              x.toDouble(),
              0,
              accuracy: [3.0, 10.0, 13.0, 15.0][x ~/ 2 % 4],
              speed: speed,
              speedAccuracy: speed == 2 ? 0.5 : -1,
              course: speed == 2 ? 90 : null,
            );
            expect(t.nav.hasRouteMatch, isTrue, reason: 'normal walk at $x');
            expect(t.nav.hasDirection, speed == 2 && x >= 4);
          }
          expect(t.nav.progress!.along, closeTo(100, .1));
        });
      },
    );
  }
  for (final split in [false, true]) {
    test(
      'P1-02 identical 90 degree corner split=$split, six valid fixes 4m before the bend',
      () async {
        final pts = [
          f.point(0),
          if (split) ...[f.point(96), f.point(98)],
          f.point(100),
          if (split) f.point(100, 2),
          f.point(100, 100),
        ];
        await _corner(pts).run((t) async {
          t.put(0, 0);
          t.put(0, 0);
          for (var x = 2; x <= 96; x += 2) {
            t.put(x.toDouble(), 0);
          }
          for (var i = 0; i < 6; i++) {
            t.put(96, 0);
          }
          debugPrintSynchronously(
            'G70 P1-02 split=$split direction=${t.nav.hasRouteMatch} next=${t.nav.nextInstruction()}',
          );
          expect(t.nav.hasRouteMatch, isTrue);
          expect(t.nav.progress!.nextDistance, closeTo(4, .1));
          expect(t.nav.progress!.turnPrompt, contains('左轉進入第二街'));
          expect(t.nav.hasDirection, isFalse);
          t.put(97, 0, course: 90);
          t.put(98, 0, course: 90);
          expect(t.nav.hasDirection, isTrue);
          expect(t.nav.nextInstruction(), contains('左轉進入第二街'));
        });
      },
    );
  }
  for (final y in [1.0, 3.9, 7.0]) {
    test(
      'P1-02 antiparallel branches 8m apart, accuracy13m, distances $y/${8 - y} must remain ambiguous',
      () async {
        final trip = _Trip(
          _Route(
            [f.point(0), f.point(100), f.point(100, 8), f.point(0, 8)],
            [f.point(0), f.point(100, 8)],
            ['沿測試街前進', '轉返另一方向'],
          ),
        );
        await trip.run((t) async {
          t.put(0, 0);
          t.put(0, 0);
          for (var x = 2; x <= 80; x += 2) {
            t.put(x.toDouble(), 0);
          }
          expect(t.nav.hasRouteMatch, isTrue);
          final high = t.nav.progress!.along;
          t.put(80, 0, accuracy: 50);
          t.held();
          t.put(90, y, seconds: 20, accuracy: 13);
          t.put(90, y, accuracy: 13);
          debugPrintSynchronously(
            'G70 P1-02 parallel y=$y direction=${t.nav.hasRouteMatch} reason=${t.nav.holdReason}',
          );
          t.held();
          expect(t.nav.progress!.along, high);
          expect(t.nav.holdReason, NavigationHoldReason.ambiguous);
        });
      },
    );
  }
  test(
    'P1-02 precise independent matches can disambiguate 8m apart branches',
    () async {
      final trip = _Trip(
        _Route(
          [f.point(0), f.point(100), f.point(100, 8), f.point(0, 8)],
          [f.point(0), f.point(100, 8)],
          ['沿測試街前進', '轉返另一方向'],
        ),
      );
      await trip.run((t) async {
        t.put(0, 0);
        t.put(0, 0);
        for (var x = 2; x <= 80; x += 2) {
          t.put(x.toDouble(), 0);
        }
        t.put(80, 0, accuracy: 50);
        t.put(90, 1, seconds: 20, accuracy: 3);
        t.put(90, 1, accuracy: 3);
        expect(t.nav.hasRouteMatch, isTrue);
        expect(t.nav.progress!.along, closeTo(90, .1));
      });
    },
  );
  for (final accuracy in [10.0, 13.0, 15.0]) {
    test(
      'P0-03 reverse 19m/s drift within -20m window cannot rewind trusted anchor; accuracy=$accuracy',
      () async {
        await _straight(400).run((t) async {
          t.put(0, 0, accuracy: accuracy);
          t.put(0, 0, accuracy: accuracy);
          for (var x = 2; x <= 198; x += 2) {
            t.put(x.toDouble(), 0, accuracy: accuracy);
          }
          expect(t.nav.hasRouteMatch, isTrue);
          final anchor = t.nav.progress!.along;
          for (final x in [179, 160, 141, 122, 103, 84, 65, 46, 27, 8, 8]) {
            t.put(x.toDouble(), 0, accuracy: accuracy);
          }
          debugPrintSynchronously(
            'G70 reverse 19m/s accuracy=$accuracy along=${t.nav.progress!.along} direction=${t.nav.hasRouteMatch}',
          );
          expect(t.nav.progress!.along, anchor);
          t.held();
        });
      },
    );
  }
  test('P0-03 reverse 22m/s from 198m cannot repeatedly rewind even across the -20m window', () async {
    await _straight(400).run((t) async {
      t.put(0, 0, accuracy: 13);
      t.put(0, 0, accuracy: 13);
      for (var x = 2; x <= 198; x += 2) {
        t.put(x.toDouble(), 0, accuracy: 13);
      }
      final anchor = t.nav.progress!.along;
      for (final x in [176, 154, 132, 110, 88, 66, 44, 22, 0, 0]) {
        t.put(x.toDouble(), 0, accuracy: 13);
        t.held();
      }
      expect(t.nav.progress!.along, anchor);
    });
  });
  test('P0-03 reverse 9m/s exceeds cumulative interval before it can spend more uncertainty', () async {
    await _straight(400).run((t) async {
      t.put(0, 0, accuracy: 10);
      t.put(0, 0, accuracy: 10);
      for (var x = 2; x <= 180; x += 2) {
        t.put(x.toDouble(), 0, accuracy: 10);
      }
      for (var x = 171; x >= 0; x -= 9) {
        t.put(x.toDouble(), 0, accuracy: 10);
      }
      debugPrintSynchronously(
        'G70 reverse 9m/s along=${t.nav.progress!.along} direction=${t.nav.hasRouteMatch}',
      );
      expect(t.nav.progress!.along, greaterThan(140));
      t.held();
    });
  });
  test('P0-03 reliable stationary speed and repeated backward measured movement cannot authorize rewind', () async {
    await _straight(400).run((t) async {
      t.put(0, 0, accuracy: 15);
      t.put(0, 0, accuracy: 15);
      for (var x = 2; x <= 100; x += 2) {
        t.put(x.toDouble(), 0, accuracy: 15);
      }
      t.put(100, 0, accuracy: 15, speed: 0, speedAccuracy: .5);
      t.put(100, 0, accuracy: 15, speed: 0, speedAccuracy: .5);
      final anchor = t.nav.progress!.along;
      // 19m remains inside the original backward window, so the movement
      // veto, not a tighter window, must reject the sequence.
      for (final x in [81, 62, 43, 24, 5, 5]) {
        t.put(x.toDouble(), 0, accuracy: 15, speed: 0, speedAccuracy: .5);
      }
      expect(t.nav.progress!.along, anchor);
      t.held();
    });
  });
  test('P0-03 rapid 19m backward GPS correction is withheld, plausible fresh recovery at 80m remains usable', () async {
    await _corner([f.point(0), f.point(100), f.point(100, 100)]).run((t) async {
      t.put(0, 0);
      t.put(0, 0);
      for (var x = 2; x <= 98; x += 2) {
        t.put(x.toDouble(), 0);
      }
      t.put(99, 0);
      final anchor = t.nav.progress!.along;
      t.put(99, 0, accuracy: 50);
      t.put(80, 0);
      t.held();
      t.put(80, 0);
      t.held();
      debugPrintSynchronously(
        'G70 short 19m reverse held at ${t.nav.progress!.along}',
      );
      expect(t.nav.progress!.along, anchor);
      t.put(80, 0, seconds: 5);
      t.held();
      t.put(80, 0);
      expect(t.nav.hasRouteMatch, isTrue);
      expect(t.nav.progress!.along, closeTo(80, .1));
      expect(t.nav.progress!.nextDistance, closeTo(20, .1));
    });
  });
  test('P0-03 valid 19m backward recovery after eight seconds still confirms the correct earlier position', () async {
    await _corner([f.point(0), f.point(100), f.point(100, 100)]).run((t) async {
      t.put(0, 0);
      t.put(0, 0);
      for (var x = 2; x <= 98; x += 2) {
        t.put(x.toDouble(), 0);
      }
      t.put(99, 0);
      t.put(99, 0, accuracy: 50);
      t.put(80, 0, seconds: 8);
      t.held();
      t.put(80, 0);
      expect(t.nav.hasRouteMatch, isTrue);
      expect(t.nav.progress!.nextDistance, closeTo(20, .1));
      expect(t.nav.progress!.furthestConfirmedAlong, closeTo(99, .1));
    });
  });
  for (final uncertainty in [null, 3.0]) {
    test(
      'P0-03 inaccurate or missing speed accuracy $uncertainty is not evidence of stationary position',
      () async {
        await _straight().run((t) async {
          t.put(0, 0, accuracy: 3, speed: 0, speedAccuracy: uncertainty);
          t.put(0, 0, accuracy: 3, speed: 0, speedAccuracy: uncertainty);
          for (var x = 2; x <= 30; x += 2) {
            t.put(
              x.toDouble(),
              0,
              accuracy: 3,
              speed: 0,
              speedAccuracy: uncertainty,
            );
            expect(t.nav.hasRouteMatch, isTrue);
          }
          expect(t.nav.progress!.along, closeTo(30, .1));
        });
      },
    );
  }
  test('P0-03 reliable stationary speed cumulatively conflicts even with apparent 2m/s walking, unlike unknown speed', () async {
    await _straight().run((t) async {
      t.put(0, 0, accuracy: 3, speed: 0, speedAccuracy: .5);
      t.put(0, 0, accuracy: 3, speed: 0, speedAccuracy: .5);
      for (var x = 2; x <= 30; x += 2) {
        t.put(x.toDouble(), 0, accuracy: 3, speed: 0, speedAccuracy: .5);
      }
      debugPrintSynchronously(
        'G70 reliable stationary conflict despite 2m/s along=${t.nav.progress!.along}',
      );
      expect(t.nav.progress!.along, lessThan(10));
      t.held();
    });
  });
  test('public projection contract retains every recorded segment on an identical subdivided straight route', () {
    final geometry = RouteGeometry([
      f.point(0),
      f.point(20),
      f.point(40),
      f.point(60),
    ]);
    final candidates = geometry.projections(f.point(31, 2));
    expect(candidates.map((p) => p.segment), orderedEquals([1, 2, 0]));
    expect(candidates.map((p) => p.along), [
      closeTo(31, .1),
      closeTo(40, .1),
      closeTo(20, .1),
    ]);
    expect(geometry.align(f.point(5), 35), closeTo(40, .1));
  });
}
