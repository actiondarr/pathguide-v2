import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/route_progress.dart';

import 'navigation_test.dart' as fixture;

class _Services extends fixture.Services {
  _Services(this.path);
  final WalkingRoute path;
  Place get target => Place(
    provider: MapProvider.apple,
    id: 'g71-real-route-identity',
    name: '測試目的地',
    address: '合成',
    coordinate: path.polyline.last,
  );
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    calculations++;
    return path;
  }
}

class _Run {
  _Run(WalkingRoute path) : gps = _Services(path);
  final _Services gps;
  final epoch = DateTime.utc(2026, 1, 1);
  late final nav = NavigationController(
    searchService: gps,
    routeService: gps,
    location: gps,
    store: fixture.MemoryStore(),
    clock: () => gps.now,
    wallClock: () => epoch.add(gps.now),
  );
  Future<void> run(Future<void> Function(_Run) body) async {
    try {
      await nav.select(gps.target);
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
    double? course,
  }) {
    gps.now += Duration(seconds: seconds);
    gps.stream.add(
      LocationFix(
        coordinate: fixture.point(x, y),
        accuracy: accuracy,
        receivedAt: gps.now,
        sampledAt: epoch.add(gps.now),
        course: course,
        courseAccuracy: course == null ? null : 3,
        speed: course == null ? null : 2,
        speedAccuracy: course == null ? null : 0.2,
      ),
    );
  }

  void hold() {
    expect(nav.hasRouteMatch, isFalse);
    expect(nav.hasDirection, isFalse);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.canConfirmEntrance, isFalse);
  }

  void walkedTo(double x) {
    put(0, 0);
    put(0, 0);
    for (var i = 2; i <= x; i += 2) {
      put(i.toDouble(), 0, course: 90);
    }
  }
}

WalkingRoute twoCorners(String entering) {
  final pts = [
    fixture.point(0),
    fixture.point(20),
    fixture.point(20, 40),
    fixture.point(60, 40),
  ];
  return WalkingRoute(
    provider: MapProvider.apple,
    id: 'g71-two-corners',
    polyline: pts,
    distance: RouteGeometry(pts).length,
    duration: 120,
    steps: [
      RouteStep(instructions: '沿第一街前進', polyline: [pts[0], pts[1]]),
      RouteStep(
        instructions: entering,
        maneuver: 'unknown',
        polyline: [pts[1], pts[2]],
      ),
      RouteStep(
        instructions: '右轉第三街',
        maneuver: 'unknown',
        polyline: [pts[2], pts[3]],
      ),
    ],
  );
}

WalkingRoute hairpin({bool split = false, double width = 8}) {
  final pts = [
    fixture.point(0),
    if (split) fixture.point(50),
    fixture.point(100),
    fixture.point(100, width),
    if (split) fixture.point(50, width),
    fixture.point(0, width),
  ];
  return WalkingRoute(
    provider: MapProvider.apple,
    id: 'g71-hairpin',
    polyline: pts,
    distance: RouteGeometry(pts).length,
    duration: 200,
    steps: [
      RouteStep(
        instructions: '沿第一街前進',
        polyline: [fixture.point(0), fixture.point(100)],
      ),
      RouteStep(
        instructions: '轉返另一方向',
        polyline: [fixture.point(100, width), fixture.point(0, width)],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Same geographic path and timestamps on both sides of the repair.
  for (final entering in [
    '左轉第二街',
    '向左轉第二街',
    '在路口左轉',
    '到路口後向左轉',
    '稍向左轉',
    '靠左前進',
    'Turn left',
    'At the junction, turn left',
    'Bear slightly left',
    'Gire a la izquierda',
    '沿第二街前進',
  ]) {
    test(
      'G71-5 completed incoming identity does not replay provider wording: $entering',
      () async {
        await _Run(twoCorners(entering)).run((r) async {
          r.walkedTo(20);
          for (var y = 2; y <= 40; y += 2) {
            r.put(20, y.toDouble(), course: 0);
          }
          for (final x in [22.0, 24.0, 26.0, 28.0, 29.0]) {
            r.put(x, 40, course: 90);
          }
          expect(r.nav.hasDirection, isTrue);
          expect(r.nav.progress!.stepIndex, 2);
          final recordedHigh = r.nav.progress!.furthestConfirmedAlong;
          for (final x in [27.0, 25.0, 23.0, 22.0]) {
            r.put(x, 40, course: 270);
          }
          r.put(22, 40, accuracy: 50);
          r.hold();
          r.put(20, 23, seconds: 8);
          r.hold();
          r.put(20, 23);
          if (!r.nav.hasRouteMatch) {
            r.hold();
          }
          r.put(20, 23);
          expect(r.nav.hasRouteMatch, isTrue);
          expect(r.nav.hasDirection, isFalse);
          expect(r.nav.progress!.stepIndex, 1);
          // The original three stationary samples cannot open walking
          // direction. Follow with explicit newly measured northward course.
          r.put(20, 24, course: 0);
          r.put(20, 25, course: 0);
          expect(r.nav.hasDirection, isTrue);
          final current = r.nav.nextInstruction();
          debugPrintSynchronously(
            'G71-5 recovered [$entering] with next=$current',
          );
          expect(r.nav.progress!.instruction, isNot(contains(entering)));
          expect(current, isNot(contains(entering)));
          expect(r.nav.progress!.furthestConfirmedAlong, recordedHigh);
          // The same physical upcoming right turn is legitimate on rewalking.
          for (var y = 27; y <= 39; y += 2) {
            r.put(20, y.toDouble(), course: 0);
          }
          expect(r.nav.hasDirection, isTrue);
          expect(r.nav.nextInstruction(), contains('右轉第三街'));
        });
      },
    );
  }
  for (final pos in [
    (90.0, 1.0),
    (90.0, 4.0),
    (99.5, 1.0),
    (99.5, 4.0),
    (99.5, 7.0),
  ]) {
    for (final split in [false, true]) {
      test('G71-6 all plausible opposite legs must stop; $pos split=$split', () async {
        await _Run(hairpin(split: split)).run((r) async {
          r.walkedTo(80);
          expect(r.nav.hasDirection, isTrue);
          final previous = r.nav.progress!.along;
          r.put(80, 0, accuracy: 50);
          r.hold();
          r.put(pos.$1, pos.$2, seconds: 20, accuracy: 13);
          r.put(pos.$1, pos.$2, accuracy: 13);
          debugPrintSynchronously(
            'G71-6 $pos split=$split held=${!r.nav.hasDirection} along=${r.nav.progress!.along} issue=${r.nav.holdReason}',
          );
          r.hold();
          expect(r.nav.progress!.along, previous);
          expect(r.nav.holdReason, NavigationHoldReason.ambiguous);
        });
      });
    }
  }
  for (final split in [false, true]) {
    test(
      'G71-6 precise matches disambiguate the same hairpin split=$split',
      () async {
        await _Run(hairpin(split: split)).run((r) async {
          r.walkedTo(80);
          r.put(80, 0, accuracy: 50);
          r.hold();
          r.put(90, 1, seconds: 20, accuracy: 3);
          r.put(90, 1, accuracy: 3);
          expect(r.nav.hasRouteMatch, isTrue);
          expect(r.nav.hasDirection, isFalse);
          expect(r.nav.progress!.along, closeTo(90, .1));
        });
      },
    );
  }

  for (final mirror in [1.0, -1.0]) {
    test(
      'G71-5 three turns, mirrored $mirror, completed second and fresh third',
      () async {
        Coordinate p(double x, double y) => fixture.point(x * mirror, y);
        final points = [p(0, 0), p(20, 0), p(20, 40), p(60, 40), p(60, 80)];
        final second = mirror > 0
            ? 'At the junction, turn right'
            : 'At the junction, turn left';
        final third = mirror > 0 ? '左轉第四街' : '右轉第四街';
        final route = WalkingRoute(
          provider: MapProvider.apple,
          id: 'g71-3turn',
          polyline: points,
          distance: RouteGeometry(points).length,
          duration: 180,
          steps: [
            RouteStep(instructions: '首段普通路名', polyline: [points[0], points[1]]),
            RouteStep(instructions: '轉第一個角', polyline: [points[1], points[2]]),
            RouteStep(instructions: second, polyline: [points[2], points[3]]),
            RouteStep(instructions: third, polyline: [points[3], points[4]]),
          ],
        );
        await _Run(route).run((r) async {
          void fix(
            double x,
            double y, {
            int sec = 1,
            double acc = 3,
            double? course,
          }) =>
              r.put(x * mirror, y, seconds: sec, accuracy: acc, course: course);
          fix(0, 0);
          fix(0, 0);
          expect(r.nav.progress!.instruction, '首段普通路名');
          for (var x = 2; x <= 20; x += 2) {
            fix(x.toDouble(), 0, course: mirror > 0 ? 90 : 270);
          }
          for (var y = 2; y <= 40; y += 2) {
            fix(20, y.toDouble(), course: 0);
          }
          for (var x = 22; x <= 60; x += 2) {
            fix(x.toDouble(), 40, course: mirror > 0 ? 90 : 270);
          }
          for (final y in [42.0, 44.0, 46.0, 48.0, 49.0]) {
            fix(60, y, course: 0);
          }
          expect(r.nav.progress!.stepIndex, 3);
          expect(r.nav.hasDirection, isTrue);
          for (final y in [47.0, 45.0, 43.0, 42.0]) {
            fix(60, y, course: 180);
          }
          fix(60, 42, acc: 50);
          r.hold();
          fix(43, 40, sec: 8);
          r.hold();
          fix(43, 40);
          fix(43, 40);
          expect(r.nav.hasRouteMatch, isTrue);
          expect(r.nav.hasDirection, isFalse);
          expect(r.nav.progress!.stepIndex, 2);
          fix(44, 40, course: mirror > 0 ? 90 : 270);
          fix(45, 40, course: mirror > 0 ? 90 : 270);
          expect(r.nav.hasDirection, isTrue);
          expect(r.nav.progress!.instruction, isNot(contains(second)));
          expect(r.nav.nextInstruction(), isNot(contains(second)));
          for (var x = 47; x <= 59; x += 2) {
            fix(x.toDouble(), 40, course: mirror > 0 ? 90 : 270);
          }
          expect(r.nav.hasDirection, isTrue);
          expect(r.nav.nextInstruction(), contains(third));
        });
        // Independent new task can still execute the SAME maneuver text. There
        // is no global text blacklist, and the first ordinary road label stays.
        await _Run(route).run((r) async {
          void fix(double x, double y, {double? course}) =>
              r.put(x * mirror, y, course: course);
          fix(0, 0);
          fix(0, 0);
          expect(r.nav.progress!.instruction, '首段普通路名');
          for (var x = 2; x <= 20; x += 2) {
            fix(x.toDouble(), 0, course: mirror > 0 ? 90 : 270);
          }
          for (var y = 2; y <= 36; y += 2) {
            fix(20, y.toDouble(), course: 0);
          }
          expect(r.nav.hasDirection, isTrue);
          expect(r.nav.nextInstruction(), contains(second));
        });
      },
    );
  }

  test('G71-6 self crossing must not infer the branch or the floor from a matching point', () async {
    final points = [
      fixture.point(0, 0),
      fixture.point(100, 100),
      fixture.point(0, 100),
      fixture.point(100, 0),
    ];
    final route = WalkingRoute(
      provider: MapProvider.apple,
      id: 'g71-cross',
      polyline: points,
      distance: RouteGeometry(points).length,
      duration: 300,
      steps: [
        for (var i = 0; i < 3; i++)
          RouteStep(
            instructions: '指向路段 $i',
            polyline: [points[i], points[i + 1]],
          ),
      ],
    );
    await _Run(route).run((r) async {
      r.put(0, 0);
      r.put(0, 0);
      for (var x = 1; x <= 30; x++) {
        r.put(x.toDouble(), x.toDouble(), course: 45);
      }
      expect(r.nav.hasDirection, isTrue);
      final old = r.nav.progress!.along;
      r.put(30, 30, accuracy: 50);
      r.hold();
      r.put(50, 50, seconds: 20, accuracy: 5);
      r.put(50, 50, accuracy: 5);
      r.hold();
      expect(r.nav.holdReason, NavigationHoldReason.ambiguous);
      expect(r.nav.progress!.along, old);
    });
  });

  test(
    'G71-6 same heading repeated after a detour cannot identify route identity',
    () async {
      final points = [
        fixture.point(0, 0),
        fixture.point(100, 0),
        fixture.point(100, 8),
        fixture.point(-20, 8),
        fixture.point(-20, 0),
        fixture.point(100, 0),
      ];
      final route = WalkingRoute(
        provider: MapProvider.apple,
        id: 'g71-repeat',
        polyline: points,
        distance: RouteGeometry(points).length,
        duration: 300,
        steps: [
          for (var i = 0; i < 5; i++)
            RouteStep(
              instructions: '不同路段 $i',
              polyline: [points[i], points[i + 1]],
            ),
        ],
      );
      await _Run(route).run((r) async {
        r.put(0, 0, accuracy: 3);
        r.put(0, 0, accuracy: 3);
        r.hold();
        expect(r.nav.holdReason, NavigationHoldReason.ambiguous);
        expect(r.nav.progress!.along, 0);
      });
    },
  );
}
