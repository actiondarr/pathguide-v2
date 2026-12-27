import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/navigation/navigation_facing.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_test.dart' as f;

const scale = 6371000 * math.pi / 180;
Coordinate m(double x, [double y = 0]) => Coordinate(y / scale, x / scale);

class FacingGps extends f.Services implements NavigationCameraFacingService {
  FacingGps(this.points);
  final List<Coordinate> points;
  final watches =
      <({String id, StreamController<CameraFacingReading?> stream})>[];
  @override
  Future<LocationFix> current() async =>
      nextFix ??
      LocationFix(coordinate: points.first, accuracy: 5, receivedAt: now);
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place dest) async {
    calculations++;
    return WalkingRoute(
      provider: provider,
      id: 'route-$calculations',
      polyline: points,
      distance: 240,
      duration: 240,
      steps: [RouteStep(instructions: '沿測試街前進', polyline: points)],
    );
  }

  @override
  Stream<CameraFacingReading?> watchCameraFacing(String requestId) {
    final c = StreamController<CameraFacingReading?>.broadcast(sync: true);
    watches.add((id: requestId, stream: c));
    return c.stream;
  }
}

void main() {
  late FacingGps gps;
  late NavigationController nav;
  late ManualTimer timer;
  Future<void> open(List<Coordinate> points, {bool linked = false}) async {
    gps = FacingGps(points);
    nav = NavigationController(
      searchService: gps,
      routeService: gps,
      location: gps,
      store: f.MemoryStore(),
      clock: () => gps.now,
      wallClock: () => epoch.add(gps.now),
      periodicTimer: (d, c) => timer = ManualTimer(d, c),
    );
    await nav.select(
      Place(
        provider: gps.provider,
        id: linked ? 'mall/facing' : 'facing',
        name: 'Synthetic',
        address: 'Synthetic',
        coordinate: points.last,
      ),
    );
    await nav.start();
  }

  tearDown(() async {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
    for (final w in gps.watches) {
      await w.stream.close();
    }
  });
  void put(
    int t,
    double x, {
    double y = 0,
    double a = 5,
    double? course,
    double? courseAcc = 3,
    double? speed = 1,
    double? speedAcc = .2,
  }) {
    gps.now = Duration(milliseconds: t);
    gps.nextFix = LocationFix(
      coordinate: m(x, y),
      accuracy: a,
      receivedAt: gps.now,
      sampledAt: epoch.add(gps.now),
      speed: speed,
      speedAccuracy: speedAcc,
      course: course,
      courseAccuracy: courseAcc,
    );
    gps.stream.add(gps.nextFix!);
  }

  void noDirection() {
    expect(nav.hasDirection, false);
    if (!nav.isNearDestination) {
      expect(nav.nextInstruction(), isNot(contains('沿測試街前進')));
    }
  }

  test('G72 route position without real travel course never grants a motion cue; camera only describes itself', () async {
    await open([m(0), m(100)]);
    put(1000, 0, speed: 0);
    put(2000, 0, speed: 0);
    expect(nav.hasRouteMatch, true);
    noDirection();
    expect(gps.watches, hasLength(1));
    final w = gps.watches.single;
    gps.now = const Duration(milliseconds: 2100);
    w.stream.add(
      CameraFacingReading(
        requestId: w.id,
        degrees: 90,
        sampledAt: epoch.add(gps.now),
        receivedAt: gps.now,
      ),
    );
    expect(nav.currentCameraAlignment, CameraAlignment.aligned);
    noDirection();
    gps.now = const Duration(milliseconds: 2200);
    w.stream.add(
      CameraFacingReading(
        requestId: w.id,
        degrees: 270,
        sampledAt: epoch.add(gps.now),
        receivedAt: gps.now,
      ),
    );
    expect(nav.currentCameraAlignment, CameraAlignment.opposite);
    noDirection();
    w.stream.add(null);
    expect(nav.currentCameraAlignment, isNull);
    noDirection();
    // A pending old sample from the same native request may arrive after
    // the null/revocation event. It must not resurrect the optical angle.
    gps.now = const Duration(milliseconds: 2300);
    w.stream.add(
      CameraFacingReading(
        requestId: w.id,
        degrees: 90,
        sampledAt: epoch.add(const Duration(milliseconds: 2101)),
        receivedAt: gps.now,
      ),
    );
    expect(nav.currentCameraAlignment, isNull);
    noDirection();
    put(3000, 1, course: 90);
    noDirection();
    put(4000, 2, course: 90);
    expect(nav.hasDirection, true);
    expect(nav.nextInstruction(), contains('測試街'));
    expect(nav.currentCameraAlignment, isNull);
    put(5000, 3, course: 90, courseAcc: null);
    expect(nav.hasRouteMatch, true);
    noDirection();
  });
  for (final bad in [
    'missing',
    'opposite',
    'poor-angle',
    'stationary',
    'future/duplicate',
  ]) {
    test(
      'G72 invalid course $bad cannot turn route match into travel authority',
      () async {
        await open([m(0), m(100)]);
        put(1000, 0, course: 90);
        if (bad == 'future/duplicate') {
          put(1000, 0, course: 90);
          expect(nav.hasRouteMatch, false);
        } else {
          put(
            2000,
            1,
            course: bad == 'missing'
                ? null
                : bad == 'opposite'
                ? 270
                : 90,
            courseAcc: bad == 'poor-angle' ? 21 : 3,
            speed: bad == 'stationary' ? 0 : 1,
          );
          expect(nav.hasRouteMatch, true);
        }
        noDirection();
      },
    );
  }
  test('G72 ordinary collinear points are one run, real east/north bend requires new travel pair', () async {
    await open([m(0), m(10), m(20), m(20, 60)]);
    put(1000, 0, course: 90);
    put(2000, 1, course: 90);
    expect(nav.hasDirection, true);
    final before = nav.progress!.confirmedRun;
    expect(nav.progress!.confirmedBearing, closeTo(90, .001));
    for (var i = 2; i <= 18; i++) {
      put(1000 + i * 1000, i.toDouble(), course: 90);
    }
    expect(nav.progress!.confirmedRun, before);
    expect(nav.hasDirection, true);
    put(23000, 20, y: 2, a: 3, course: 0);
    expect(nav.hasRouteMatch, true);
    expect(nav.progress!.confirmedRun, isNot(before));
    expect(nav.progress!.confirmedBearing, closeTo(0, .001));
    noDirection();
    put(24000, 20, y: 3, a: 3, course: 0);
    expect(nav.hasDirection, true);
    put(25000, 20, y: 2, a: 3, course: 180);
    expect(nav.hasRouteMatch, true);
    noDirection();
  });
  test('G72 U shape ambiguous after loss rejects route and camera/arrival evidence', () async {
    await open([m(0), m(100), m(100, 8), m(0, 8)]);
    put(1000, 0, a: 2, course: 90);
    put(2000, 1, a: 2, course: 90);
    expect(nav.hasDirection, true);
    put(3000, 1, a: 50, course: 90);
    expect(nav.hasRouteMatch, false);
    put(64000, 99.5, y: 4, a: 13, course: 90);
    put(65000, 99.5, y: 4, a: 13, course: 90);
    expect(nav.hasRouteMatch, false);
    noDirection();
    expect(nav.currentCameraAlignment, isNull);
    expect(nav.canCheckRecordedEntrance, false);
  });
  test(
    'G72 first travel-course sample can expire before latest GPS lease',
    () async {
      await open([m(0), m(100)]);
      put(1000, 0, course: 90);
      put(2000, 1, course: 90);
      expect(nav.hasDirection, true);
      gps.now = const Duration(milliseconds: 11001);
      expect(nav.hasRouteMatch, true);
      noDirection();
      timer.fire();
      expect(nav.hasRouteMatch, true);
      noDirection();
      put(12000, 2, course: 90);
      noDirection();
      put(13000, 3, course: 90);
      expect(nav.hasDirection, true);
    },
  );
  test('G72 linked gate only offers verification; two stationary GPS never certify walking or the actual door', () async {
    await open([m(-18), m(0)], linked: true);
    put(1000, -18, speed: 0);
    put(2000, -18, speed: 0);
    expect(nav.hasRouteMatch, true);
    noDirection();
    put(12000, -8, a: 5, speed: 1);
    put(13000, -8, a: 5, speed: 0);
    expect(nav.isNearDestination, true);
    expect(nav.canCheckRecordedEntrance, true);
    expect(nav.canCheckRecordedEntranceAt(m(80)), false);
    noDirection();
    expect(nav.entranceFixes.length, 2);
    put(14000, -8, a: 50, speed: 0);
    expect(nav.canCheckRecordedEntrance, false);
    expect(nav.entranceFixes, isEmpty);
    noDirection();
  });
}
