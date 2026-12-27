import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import '../navigation_test.dart' as gps;

DateTime syntheticNavigationWall(gps.Services service) =>
    DateTime.utc(2026, 1, 1).add(service.now);

void emitSyntheticPosition(
  gps.Services service,
  double east, {
  double north = 0,
  double accuracy = 5,
}) {
  service.stream.add(
    LocationFix(
      coordinate: gps.point(east, north),
      accuracy: accuracy,
      receivedAt: service.now,
      sampledAt: syntheticNavigationWall(service),
    ),
  );
}

/// Course is explicitly supplied by a test exercising motion. This helper
/// never guesses it from a route or gives a non-motion fixture direction.
void emitSyntheticTravel(
  gps.Services service,
  double east, {
  required double course,
  double north = 0,
  double accuracy = 5,
  double speed = 1,
  double speedAccuracy = .2,
  double courseAccuracy = 3,
}) {
  service.stream.add(
    LocationFix(
      coordinate: gps.point(east, north),
      accuracy: accuracy,
      receivedAt: service.now,
      sampledAt: syntheticNavigationWall(service),
      course: course,
      courseAccuracy: courseAccuracy,
      speed: speed,
      speedAccuracy: speedAccuracy,
    ),
  );
}

void confirmSyntheticRouteMatch(
  gps.Services service,
  NavigationController nav,
) {
  expect(nav.hasRouteMatch, isFalse);
  expect(nav.hasDirection, isFalse);
  service.now += const Duration(seconds: 1);
  emitSyntheticPosition(service, 0);
  expect(nav.hasRouteMatch, isFalse);
  expect(nav.hasDirection, isFalse);
  expect(nav.holdReason, NavigationHoldReason.firstMatch);
  service.now += const Duration(seconds: 1);
  emitSyntheticPosition(service, 0);
  expect(nav.hasRouteMatch, isTrue);
  expect(nav.hasDirection, isFalse);
}

void confirmSyntheticDirection(
  gps.Services service,
  NavigationController nav, {
  required double course,
  required double firstEast,
  required double secondEast,
  double firstNorth = 0,
  double secondNorth = 0,
}) {
  confirmSyntheticRouteMatch(service, nav);
  service.now += const Duration(seconds: 1);
  emitSyntheticTravel(service, firstEast, course: course, north: firstNorth);
  expect(nav.hasRouteMatch, isTrue);
  expect(nav.hasDirection, isFalse);
  service.now += const Duration(seconds: 1);
  emitSyntheticTravel(service, secondEast, course: course, north: secondNorth);
  expect(nav.hasDirection, isTrue);
}

/// G72 primary repeat is a real, reachable, semantic button, not a submenu.
Future<void> repeatVerifiedNavigation(WidgetTester t) async {
  final target = find.byTooltip('重聽下一步');
  expect(target.hitTestable(), findsOneWidget);
  expect(find.bySemanticsLabel('重聽下一步'), findsOneWidget);
  await t.tap(target);
  await t.pumpAndSettle();
}
