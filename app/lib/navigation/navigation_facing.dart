import 'dart:math' as math;

import 'navigation_models.dart';

/// A measured GPS course is a direction of travel, not body orientation, a
/// camera heading, a direction to the destination or evidence of safe passage.
class MeasuredWalkingCourse {
  const MeasuredWalkingCourse._(
    this.degrees,
    this.accuracy,
    this.speed,
    this.speedAccuracy,
  );
  final double degrees, accuracy, speed, speedAccuracy;
}

bool _validBearing(double bearing) =>
    bearing.isFinite && bearing >= 0 && bearing < 360;

double bearingDifference(double a, double b) =>
    ((b - a + 540) % 360 - 180).abs();

/// Preserve the existing replay's minimum measured walking speed and lower
/// bound. Every angular accuracy must come from the device, not the route or
/// inferred from how close coordinates are. Invalid iOS fields are unknown.
MeasuredWalkingCourse? validatedWalkingCourse(LocationFix fix) {
  final speed = fix.speed;
  final error = fix.speedAccuracy;
  final course = fix.course;
  final accuracy = fix.courseAccuracy;
  if (speed == null ||
      !speed.isFinite ||
      speed < .8 ||
      speed > 3 ||
      error == null ||
      !error.isFinite ||
      error < 0 ||
      speed - error < .35 ||
      course == null ||
      !_validBearing(course) ||
      accuracy == null ||
      !accuracy.isFinite ||
      accuracy < 0 ||
      accuracy > 20) {
    return null;
  }
  return MeasuredWalkingCourse._(course, accuracy, speed, error);
}

bool _freshCourseFix(
  LocationFix fix,
  Duration now,
  DateTime wallNow,
  NavigationRules rules,
) {
  final sampledAt = fix.sampledAt;
  if (sampledAt == null ||
      fix.receivedAt.isNegative ||
      !fix.usable(now, rules) ||
      fix.accuracy > rules.nearAccuracy ||
      wallNow.isBefore(sampledAt)) {
    return false;
  }
  final rawAge = wallNow.difference(sampledAt);
  final deliveryAge = Duration(
    microseconds: (fix.ageSeconds * Duration.microsecondsPerSecond).round(),
  );
  return rawAge <= rules.maxAge &&
      deliveryAge + (now - fix.receivedAt) <= rules.maxAge;
}

/// These TWO observations may attest to travel along an already matched leg.
/// The controller still owns task, position, motion, ambiguity and leg scope.
/// This result must never resolve ambiguity or advance route progress.
class WalkingCourseEvidence {
  const WalkingCourseEvidence._(
    this.first,
    this.latest,
    this.firstCourse,
    this.latestCourse,
    this.legBearing,
  );
  final LocationFix first, latest;
  final MeasuredWalkingCourse firstCourse, latestCourse;
  final double legBearing;
  double get bearing => latestCourse.degrees;

  bool fresh(
    Duration now,
    DateTime wallNow, {
    NavigationRules rules = const NavigationRules(),
  }) =>
      _freshCourseFix(first, now, wallNow, rules) &&
      _freshCourseFix(latest, now, wallNow, rules);
}

/// Both actual native course measurements must agree with the already
/// validated leg (including the angular uncertainty). Two stationary samples
/// or overlapping GPS circles alone are not movement; a GPS difference is
/// used below solely as a veto, never to invent a course.
///
/// Never call this as a substitute for the original G71 position gate.
WalkingCourseEvidence? matchingWalkingCoursePair(
  LocationFix first,
  LocationFix latest,
  double legBearing, {
  required Duration now,
  required DateTime wallNow,
  NavigationRules rules = const NavigationRules(),
}) {
  if (!_validBearing(legBearing) ||
      !_freshCourseFix(first, now, wallNow, rules) ||
      !_freshCourseFix(latest, now, wallNow, rules)) {
    return null;
  }
  final gap = latest.sampledAt!.difference(first.sampledAt!);
  // Batched delivery is legal. Source time, not callback receipt, must
  // distinguish both observations. A few nearly identical milliseconds are
  // insufficient for a second independent travel-course vote.
  if (gap < const Duration(milliseconds: 250) ||
      gap > rules.maxAge ||
      latest.receivedAt < first.receivedAt) {
    return null;
  }
  final a = validatedWalkingCourse(first);
  final b = validatedWalkingCourse(latest);
  if (a == null ||
      b == null ||
      bearingDifference(a.degrees, legBearing) + a.accuracy > 55 ||
      bearingDifference(b.degrees, legBearing) + b.accuracy > 55 ||
      bearingDifference(a.degrees, b.degrees) + a.accuracy + b.accuracy > 55) {
    return null;
  }
  final elapsed = gap.inMicroseconds / Duration.microsecondsPerSecond;
  final span = first.coordinate.distanceTo(latest.coordinate);
  final uncertainty = first.accuracy + latest.accuracy;
  if (span > uncertainty + elapsed * 3 ||
      span + uncertainty <
          math.min(a.speed - a.speedAccuracy, b.speed - b.speedAccuracy) *
              elapsed) {
    return null;
  }
  // If the two accuracy circles cannot overlap, their displacement does
  // provide an extra *negative* consistency check. We never turn a GPS
  // difference (even a large one) into positive course evidence.
  if (span > uncertainty && span > .01) {
    final north = latest.coordinate.latitude - first.coordinate.latitude;
    final east =
        (latest.coordinate.longitude - first.coordinate.longitude) *
        math.cos(
          (latest.coordinate.latitude + first.coordinate.latitude) *
              math.pi /
              360,
        );
    final observed = (math.atan2(east, north) * 180 / math.pi + 360) % 360;
    final angularUncertainty =
        math.asin((uncertainty / span).clamp(0.0, 1.0)) * 180 / math.pi;
    if (bearingDifference(observed, b.degrees) >
        90 + angularUncertainty + b.accuracy) {
      return null;
    }
  }
  return WalkingCourseEvidence._(first, latest, a, b, legBearing);
}

/// A true-north optical rear-camera sample, NOT the phone's top-axis compass
/// reading and NOT an observed human direction. It expires independently of
/// subsequent GPS updates. The owning controller supplies route/leg scope.
class CameraFacingReading {
  const CameraFacingReading({
    required this.requestId,
    required this.degrees,
    required this.sampledAt,
    required this.receivedAt,
  });

  final String requestId;
  final double degrees;
  final DateTime sampledAt;
  final Duration receivedAt;
  static const maximumAge = Duration(seconds: 1);

  bool fresh(DateTime wallNow, Duration now) =>
      requestId.isNotEmpty &&
      _validBearing(degrees) &&
      !wallNow.isBefore(sampledAt) &&
      wallNow.difference(sampledAt) <= maximumAge &&
      now >= receivedAt &&
      now - receivedAt <= maximumAge;
}

/// Only a description relative to the camera. No value in this enum
/// authorizes walking, turning one's body or crossing a road.
enum CameraAlignment { aligned, left, right, opposite }

CameraAlignment? cameraAlignment(
  CameraFacingReading reading,
  double legBearing, {
  required DateTime wallNow,
  required Duration now,
}) {
  if (!reading.fresh(wallNow, now) || !_validBearing(legBearing)) {
    return null;
  }
  final delta = (legBearing - reading.degrees + 540) % 360 - 180;
  if (delta.abs() <= 20) return CameraAlignment.aligned;
  if (delta.abs() >= 160) return CameraAlignment.opposite;
  if (delta.abs() < 35 || delta.abs() > 145) return null;
  return delta > 0 ? CameraAlignment.right : CameraAlignment.left;
}
