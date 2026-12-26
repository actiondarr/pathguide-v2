import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';

import '../navigation_test.dart' as gps;

/// A stationary phone can take two independent samples at the same coordinate.
/// The synthetic monotonic clock advances between observations, not on receipt
/// of a duplicate. Planning, a lone sample or an earlier trip never count.
void confirmSyntheticDirection(gps.Services service, NavigationController nav) {
  expect(nav.hasDirection, isFalse);
  service.now += const Duration(seconds: 1);
  service.emit(0);
  expect(nav.hasDirection, isFalse);
  expect(nav.holdReason, NavigationHoldReason.firstMatch);
  service.now += const Duration(seconds: 1);
  service.emit(0);
  expect(nav.hasDirection, isTrue);
}
