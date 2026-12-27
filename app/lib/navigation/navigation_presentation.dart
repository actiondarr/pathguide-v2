import '../settings/app_settings.dart';
import 'navigation_models.dart';

/// One presentation of the existing task and its evidence. This is not a
/// second navigation controller, and it cannot grant a direction or arrival.
enum NavigationUserPhase {
  preparing,
  locating,
  confirmingDirection,
  walking,
  approachingTurn,
  locationUnstable,
  recoveringLocation,
  recalculating,
  needsAssistance,
  nearbyUnverified,
  checkingEntrance,
  indoor,
  paused,
  finished,
}

class NavigationPresentation {
  const NavigationPresentation._({
    required this.phase,
    required this.canRepeatWalkingDirection,
    required this.canBeginEntranceCheck,
    required this.requiresUserAction,
    required this.continuesAutomaticRecovery,
  });

  final NavigationUserPhase phase;
  final bool canRepeatWalkingDirection;
  final bool canBeginEntranceCheck;
  final bool requiresUserAction;
  final bool continuesAutomaticRecovery;

  /// Derive from current authoritative state and fresh evidence. Contradictory
  /// or inactive input fails closed. In particular, being near a map pin does
  /// not confirm a physical entrance or grant permission to walk there.
  factory NavigationPresentation.derive({
    required NavigationState state,
    required bool hasTask,
    required bool hasRouteMatch,
    required bool hasDirection,
    bool nearTurn = false,
    bool checkingEntrance = false,
    bool canCheckRecordedEntrance = false,
    bool insideGuidance = false,
    bool completed = false,
    bool blocked = false,
    bool recovering = false,
    bool recoveryTimedOut = false,
  }) {
    final active = hasTask && !blocked;
    final direction =
        active &&
        hasRouteMatch &&
        hasDirection &&
        state == NavigationState.navigating;
    final nearby = active && hasRouteMatch && state == NavigationState.nearby;
    final phase = completed && !hasTask
        ? NavigationUserPhase.finished
        : blocked
        ? NavigationUserPhase.paused
        : !hasTask
        ? NavigationUserPhase.preparing
        : insideGuidance
        ? NavigationUserPhase.indoor
        : state == NavigationState.paused
        ? NavigationUserPhase.paused
        : state == NavigationState.rerouting ||
              state == NavigationState.calculating
        ? NavigationUserPhase.recalculating
        : checkingEntrance && nearby && canCheckRecordedEntrance
        ? NavigationUserPhase.checkingEntrance
        : nearby
        ? NavigationUserPhase.nearbyUnverified
        : direction
        ? (nearTurn
              ? NavigationUserPhase.approachingTurn
              : NavigationUserPhase.walking)
        : hasRouteMatch &&
              (state == NavigationState.navigating ||
                  state == NavigationState.nearby)
        ? NavigationUserPhase.confirmingDirection
        : recoveryTimedOut || state == NavigationState.failed
        ? NavigationUserPhase.needsAssistance
        : state == NavigationState.locationPoor
        ? (recovering
              ? NavigationUserPhase.recoveringLocation
              : NavigationUserPhase.locationUnstable)
        : NavigationUserPhase.locating;
    return NavigationPresentation._(
      phase: phase,
      canRepeatWalkingDirection:
          direction &&
          (phase == NavigationUserPhase.walking ||
              phase == NavigationUserPhase.approachingTurn),
      canBeginEntranceCheck:
          nearby &&
          canCheckRecordedEntrance &&
          phase == NavigationUserPhase.nearbyUnverified,
      requiresUserAction: switch (phase) {
        NavigationUserPhase.preparing ||
        NavigationUserPhase.confirmingDirection ||
        NavigationUserPhase.needsAssistance ||
        NavigationUserPhase.nearbyUnverified ||
        NavigationUserPhase.checkingEntrance ||
        NavigationUserPhase.paused ||
        NavigationUserPhase.finished => true,
        _ => false,
      },
      continuesAutomaticRecovery:
          active &&
          switch (phase) {
            NavigationUserPhase.locating ||
            NavigationUserPhase.locationUnstable ||
            NavigationUserPhase.recoveringLocation ||
            NavigationUserPhase.recalculating => true,
            _ => false,
          },
    );
  }

  /// Status can be read at any stage. It never contains a cached turn or a
  /// command to walk. The page must obtain a new verified instruction separately.
  String status(AppLanguage language) {
    final english = language == AppLanguage.english;
    return switch (phase) {
      NavigationUserPhase.preparing =>
        english
            ? 'Check your destination and route, then start guidance.'
            : '請核對目的地同路線，再開始導航。',
      NavigationUserPhase.locating =>
        english ? 'Stand still. Checking your location.' : '請企定。正在確認你嘅位置。',
      NavigationUserPhase.confirmingDirection =>
        english
            ? 'Stand still. Location and route checked; travel direction is not confirmed. Keep the camera facing forward, or ask for help.'
            : '請企定。已核對位置同路段，但未核對行進方向。請保持鏡頭向前，或求助。',
      NavigationUserPhase.walking => english ? 'Guidance active.' : '導航中。',
      NavigationUserPhase.approachingTurn =>
        english ? 'Approaching the next turn.' : '接近下一個轉向。',
      NavigationUserPhase.locationUnstable =>
        english
            ? 'Stop. Your location is temporarily unreliable.'
            : '請停低。定位暫時唔可靠。',
      NavigationUserPhase.recoveringLocation =>
        english ? 'Stop. Checking your location again.' : '請停低。正在重新核對位置。',
      NavigationUserPhase.recalculating =>
        english ? 'Stop and wait. Recalculating the route.' : '請停低等候。正在重新計算路線。',
      NavigationUserPhase.needsAssistance =>
        english
            ? 'Stop. Your location is still not confirmed. Retry or ask for help.'
            : '請停低。仍然未能確認位置，可以重試或者求助。',
      NavigationUserPhase.nearbyUnverified =>
        english
            ? 'Near the map destination. The actual entrance has not been checked.'
            : '已接近地圖目的地，實際入口尚未核對。',
      NavigationUserPhase.checkingEntrance =>
        english
            ? 'Stand still. Keep the camera facing forward to check the recorded entrance and facing.'
            : '請企定，保持鏡頭向前，核對已錄入口同面向。',
      NavigationUserPhase.indoor => english ? 'Indoor guidance.' : '商場導航。',
      NavigationUserPhase.paused =>
        english
            ? 'Guidance paused. Resume or ask for help.'
            : '導航已暫停。你可以繼續或者求助。',
      NavigationUserPhase.finished =>
        english ? 'Guidance finished. You can return home.' : '已完成導航。你可以返回首頁。',
    };
  }
}
