import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_facing.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'support/g72_facing_fixture.dart';

final _epoch = DateTime.utc(2030);
Duration _time(int ms) => Duration(milliseconds: ms);
DateTime _wall(int ms) => _epoch.add(_time(ms));

LocationFix _sample(
  int ms,
  double east, {
  int? receipt,
  double? speed = 1.2,
  double? speedAccuracy = .15,
  double? course = 90,
  double? courseAccuracy = 10,
  double accuracy = 3,
  double ageSeconds = 0,
}) => measuredDirectionFix(
  coordinate: Coordinate(22.3, 114.2 + east / 102870),
  receivedAt: _time(receipt ?? ms),
  sampledAt: _wall(ms),
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speedAccuracy,
  course: course,
  courseAccuracy: courseAccuracy,
  ageSeconds: ageSeconds,
);

WalkingCourseEvidence? _pair(
  LocationFix first,
  LocationFix latest, {
  int now = 3000,
  double direction = 90,
}) => matchingWalkingCoursePair(
  first,
  latest,
  direction,
  now: _time(now),
  wallNow: _wall(now),
);

void main() {
  test('two measured courses, low-speed errors and nearby matched leg', () {
    final first = _sample(1000, 0);
    final latest = _sample(3000, 2);
    // Accuracy circles overlap. The proof comes from the actual measured
    // course and speed, not a GPS coordinate difference.
    expect(first.coordinate.distanceTo(latest.coordinate), lessThan(6));
    final evidence = _pair(first, latest);
    expect(evidence?.bearing, 90);
    expect(evidence?.first, same(first));
    expect(evidence?.latest, same(latest));
    expect(evidence?.fresh(_time(11000), _wall(11000)), true);
    expect(evidence?.fresh(_time(11001), _wall(11001)), false);
  });

  for (final speed in [0.0, .3, .79, 3.01, double.nan, double.infinity, null]) {
    test(
      'invalid or stationary measured speed $speed cannot confer direction',
      () {
        expect(
          _pair(_sample(1000, 0, speed: speed), _sample(3000, 2, speed: speed)),
          isNull,
        );
      },
    );
  }

  for (final speedError in [-1.0, double.nan, double.infinity, 1.0, null]) {
    test('unknown or excessive speed accuracy $speedError', () {
      expect(
        _pair(_sample(1000, 0), _sample(3000, 2, speedAccuracy: speedError)),
        isNull,
      );
    });
  }

  for (final accuracy in [-1.0, double.nan, double.infinity, 20.01, null]) {
    test('unknown or excessive course accuracy $accuracy', () {
      expect(
        _pair(_sample(1000, 0), _sample(3000, 2, courseAccuracy: accuracy)),
        isNull,
      );
    });
  }

  for (final course in [
    -1.0,
    360.0,
    double.nan,
    double.infinity,
    null,
    270.0,
    150.0,
  ]) {
    test('unknown, opposite or incompatible course $course', () {
      expect(_pair(_sample(1000, 0), _sample(3000, 2, course: course)), isNull);
    });
  }

  test(
    'true measured direction is not inferred from independent GPS positions',
    () {
      expect(
        _pair(_sample(1000, 0, course: null), _sample(3000, 8, course: null)),
        isNull,
      );
      expect(
        _pair(_sample(1000, 0, speed: 0), _sample(3000, 0, speed: 0)),
        isNull,
      );
    },
  );

  test('wrapped north measurements agree but uncertain angular boundary is withheld', () {
    expect(
      _pair(
        _sample(1000, 0, course: 359),
        _sample(3000, 0, course: 1),
        direction: 0,
      ),
      isNotNull,
    );
    expect(
      _pair(
        _sample(1000, 0, course: 120, courseAccuracy: 20),
        _sample(3000, 2, course: 130, courseAccuracy: 20),
      ),
      isNull,
    );
    expect(
      _pair(
        _sample(1000, 0, course: 70, courseAccuracy: 15),
        _sample(3000, 2, course: 110, courseAccuracy: 15),
      ),
      isNull,
    );
  });

  test('old raw source, duplicate, near-duplicate or reordered receipts are not new votes', () {
    final latest = _sample(3000, 2);
    expect(_pair(latest, latest), isNull);
    expect(_pair(_sample(2999, 0), latest), isNull);
    expect(_pair(_sample(3001, 0), latest), isNull);
    expect(_pair(_sample(1000, 0, receipt: 3001), latest, now: 3001), isNull);
    expect(_pair(_sample(1000, 0), latest, now: 11001), isNull);
    expect(_pair(_sample(1000, 0), _sample(3001, 2)), isNull);
    expect(
      _pair(_sample(1000, 0), _sample(3000, 2, ageSeconds: 10.001)),
      isNull,
    );
  });

  test('callback coalescing preserves distinct real sample times only', () {
    expect(
      _pair(
        _sample(1000, 0, receipt: 3000, ageSeconds: 2),
        _sample(3000, 2, receipt: 3000),
      ),
      isNotNull,
    );
  });

  test(
    'large or backwards unambiguous measured travel vetoes apparent course',
    () {
      expect(_pair(_sample(1000, 0), _sample(3000, 100)), isNull);
      expect(
        _pair(_sample(1000, 0, accuracy: .1), _sample(3000, -6, accuracy: .1)),
        isNull,
      );
      expect(
        _pair(_sample(1000, 0, accuracy: 16), _sample(3000, 2, accuracy: 16)),
        isNull,
      );
    },
  );

  CameraFacingReading camera(
    double degrees, {
    int stamp = 1000,
    int receipt = 1000,
  }) => CameraFacingReading(
    requestId: 'camera-epoch-a',
    degrees: degrees,
    sampledAt: _wall(stamp),
    receivedAt: _time(receipt),
  );

  CameraAlignment? alignment(double degrees, double leg, {int now = 1000}) =>
      cameraAlignment(
        camera(degrees),
        leg,
        wallNow: _wall(now),
        now: _time(now),
      );

  test('optical heading describes only camera-relative route orientation', () {
    expect(alignment(359, 1), CameraAlignment.aligned);
    expect(alignment(90, 0), CameraAlignment.left);
    expect(alignment(270, 0), CameraAlignment.right);
    expect(alignment(180, 0), CameraAlignment.opposite);
    expect(alignment(25, 0), isNull);
    expect(alignment(150, 0), isNull);
    expect(alignment(double.nan, 0), isNull);
    expect(alignment(0, 360), isNull);
    // Only optical evidence, no measured movement. Static GPS cannot authorize
    // directions even when a camera is pointing toward the route.
    expect(alignment(90, 90), CameraAlignment.aligned);
    expect(
      _pair(_sample(1000, 0, speed: 0), _sample(3000, 0, speed: 0)),
      isNull,
    );
  });

  test('camera freshness independent of GPS receipt and wall-clock delay', () {
    expect(alignment(0, 0, now: 2000), CameraAlignment.aligned);
    expect(alignment(0, 0, now: 2001), isNull);
    expect(alignment(0, 0, now: 999), isNull);
    final late = camera(0, stamp: 1000, receipt: 2001);
    expect(late.fresh(_wall(2001), _time(2001)), false);
    expect(camera(0).fresh(_wall(1500), _time(2001)), false);
  });
}
