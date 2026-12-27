import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_presentation.dart';

void main() {
  NavigationPresentation presentation(
    NavigationState state, {
    bool task = true,
    bool route = false,
    bool direction = false,
    bool near = false,
    bool entrance = false,
    bool checking = false,
    bool indoor = false,
    bool complete = false,
    bool blocked = false,
    bool recover = false,
    bool timedOut = false,
  }) => NavigationPresentation.derive(
    state: state,
    hasTask: task,
    hasRouteMatch: route,
    hasDirection: direction,
    nearTurn: near,
    canCheckRecordedEntrance: entrance,
    checkingEntrance: checking,
    insideGuidance: indoor,
    completed: complete,
    blocked: blocked,
    recovering: recover,
    recoveryTimedOut: timedOut,
  );

  final cases =
      <
        (
          String,
          NavigationPresentation Function(),
          NavigationUserPhase,
          bool,
          bool,
        )
      >[
        (
          'selected route; not started',
          () => presentation(NavigationState.preview, task: false),
          NavigationUserPhase.preparing,
          false,
          false,
        ),
        (
          'started; no location',
          () => presentation(NavigationState.locating),
          NavigationUserPhase.locating,
          false,
          true,
        ),
        (
          'two locations but no travel evidence',
          () => presentation(NavigationState.navigating, route: true),
          NavigationUserPhase.confirmingDirection,
          false,
          false,
        ),
        (
          'verified movement',
          () => presentation(
            NavigationState.navigating,
            route: true,
            direction: true,
          ),
          NavigationUserPhase.walking,
          true,
          false,
        ),
        (
          'verified movement nearing turn',
          () => presentation(
            NavigationState.navigating,
            route: true,
            direction: true,
            near: true,
          ),
          NavigationUserPhase.approachingTurn,
          true,
          false,
        ),
        (
          'initial weak location',
          () => presentation(NavigationState.locationPoor),
          NavigationUserPhase.locationUnstable,
          false,
          true,
        ),
        (
          'automatic recovery in progress',
          () => presentation(NavigationState.locationPoor, recover: true),
          NavigationUserPhase.recoveringLocation,
          false,
          true,
        ),
        (
          'route recalculation',
          () => presentation(NavigationState.rerouting),
          NavigationUserPhase.recalculating,
          false,
          true,
        ),
        (
          'continuous recovery timed out',
          () => presentation(NavigationState.locationPoor, timedOut: true),
          NavigationUserPhase.needsAssistance,
          false,
          false,
        ),
        (
          'near map pin; no physical arrival',
          () => presentation(
            NavigationState.nearby,
            route: true,
            direction: true,
          ),
          NavigationUserPhase.nearbyUnverified,
          false,
          false,
        ),
        (
          'begin recorded entrance check only',
          () => presentation(
            NavigationState.nearby,
            route: true,
            entrance: true,
            checking: true,
          ),
          NavigationUserPhase.checkingEntrance,
          false,
          false,
        ),
        (
          'actual indoor task',
          () => presentation(
            NavigationState.paused,
            indoor: true,
            blocked: false,
          ),
          NavigationUserPhase.indoor,
          false,
          false,
        ),
        (
          'pause overrides older valid evidence',
          () => presentation(
            NavigationState.navigating,
            route: true,
            direction: true,
            blocked: true,
          ),
          NavigationUserPhase.paused,
          false,
          false,
        ),
        (
          'explicit completed task',
          () => presentation(NavigationState.idle, task: false, complete: true),
          NavigationUserPhase.finished,
          false,
          false,
        ),
      ];
  for (final c in cases) {
    test(c.$1, () {
      final p = c.$2();
      expect(p.phase, c.$3);
      expect(p.canRepeatWalkingDirection, c.$4);
      expect(p.continuesAutomaticRecovery, c.$5);
      for (final language in [AppLanguage.chinese, AppLanguage.english]) {
        expect(p.status(language), isNotEmpty);
        if (!p.canRepeatWalkingDirection) {
          expect(p.status(language), isNot(contains('轉左')));
          expect(p.status(language), isNot(contains('Turn left')));
          expect(p.status(language), isNot(contains('向前行')));
        }
      }
    });
  }
  test('inconsistent direction and stale or paused route cannot open turns or entrance', () {
    for (final state in NavigationState.values) {
      final p = presentation(
        state,
        direction: true,
        entrance: true,
        checking: true,
        near: true,
      );
      expect(p.canRepeatWalkingDirection, isFalse, reason: state.name);
      expect(p.canBeginEntranceCheck, isFalse, reason: state.name);
    }
    final p = presentation(NavigationState.nearby, route: true, entrance: true);
    expect(p.canBeginEntranceCheck, isTrue);
    expect(p.canRepeatWalkingDirection, isFalse);
    expect(p.status(AppLanguage.english), contains('not been checked'));
  });
  test('late completion signal cannot hide a new live task', () {
    final p = presentation(
      NavigationState.navigating,
      route: true,
      direction: true,
      complete: true,
    );
    expect(p.phase, NavigationUserPhase.walking);
  });
}
