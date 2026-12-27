import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'navigation_destination_input_test.dart' as c;
import 'navigation_test.dart' as f;
import 'support/g68_direction_fixture.dart';

void main() {
  test(
    'single reviewed route cannot silently change before first start',
    () async {
      final service = c.CandidateService()
        ..candidates = [c.candidate('reviewed', alternate: true)];
      final nav = c.controller(service);
      addTearDown(nav.dispose);
      await nav.select(f.place());
      service.candidates = [c.candidate('changed')];
      await nav.start();
      expect(nav.state, NavigationState.preview);
      expect(nav.hasTask, isFalse);
      expect(nav.session, isNull);
      expect(service.starts, 0);
      expect(nav.message, contains('重新核對'));
      // The changed candidate was explicitly reviewed above. A new route
      // session still needs two independent GPS matches before directions.
      await nav.start();
      confirmSyntheticRouteMatch(service, nav);
      expect(nav.state, NavigationState.navigating);
      expect(service.starts, 1);
    },
  );

  test(
    'reviewed alternate survives failed GPS and cannot silently change',
    () async {
      final service = c.CandidateService();
      final nav = c.controller(service);
      addTearDown(nav.dispose);
      await nav.select(f.place());
      nav.selectRouteCandidate(1);
      service.nextFix = f.fix(0, accuracy: 100);
      final pending = nav.start();
      await Future<void>.delayed(Duration.zero);
      expect(nav.state, NavigationState.locationPoor);
      expect(nav.hasTask, true);
      expect(nav.hasDirection, false);
      expect(service.starts, 1);
      service.nextFix = null;
      service.candidates = [c.candidate('changed')];
      service.now += const Duration(seconds: 1);
      emitSyntheticPosition(service, 0);
      await pending;
      expect(nav.state, NavigationState.preview);
      expect(nav.session, isNull);
      expect(service.starts, 1);
      expect(service.awake, false);
      expect(nav.hasRouteMatch, false);
    },
  );

  test(
    'reviewed alternate survives background pause before first start',
    () async {
      final service = c.CandidateService();
      final nav = c.controller(service);
      addTearDown(nav.dispose);
      await nav.select(f.place());
      nav.selectRouteCandidate(1);
      await nav.pause(background: true);
      nav.foreground();
      service.candidates = [c.candidate('changed')];
      await nav.start();
      expect(nav.state, NavigationState.preview);
      expect(nav.session, isNull);
      expect(service.starts, 0);
      expect(nav.message, contains('重新核對'));
    },
  );
}
