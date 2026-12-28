import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../outdoor_routes/outdoor_recorder.dart';
import '../outdoor_routes/outdoor_track.dart';
import '../l10n/navigation_text.dart';
import '../l10n/app_language.dart';
import '../settings/app_settings.dart';

import 'navigation_models.dart';
import 'navigation_facing.dart';
import 'navigation_services.dart';
import 'route_progress.dart';

/// Test doubles which do not model a device clock must opt in. A real
/// location provider never gets a new identity from callback delivery time.
abstract interface class SyntheticNavigationClock {}

enum NavigationDirectionTransition { first, recovered }

enum NavigationHoldReason {
  waiting,
  firstMatch,
  stale,
  precision,
  duplicate,
  outOfOrder,
  offLine,
  ambiguous,
  outsideProgress,
  pendingTurn,
  unavailable,
  triedReplan,
  permission,
}

// Travel budgets are upper bounds, not estimated distance walked. No position
// is ever manufactured. Each later *measured* fix is compared with earlier
// compatible evidence before it can vote for any direction, arrival or replan.
class _MotionVetoes {
  static const _walking = 3.0;
  final _bounds = <({LocationFix fix, double budget})>[];
  // Weakly keyed: retain the budget of the first pair vote without keeping
  // a growing history of raw GPS readings after the votes are discarded.
  var _budgets = Expando<double>();
  Duration? _lastTime;
  bool? _sourceClock;
  bool _lastStill = false;
  double _budget = 0;

  void clear() {
    _bounds.clear();
    _budgets = Expando<double>();
    _lastTime = null;
    _sourceClock = null;
    _lastStill = false;
    _budget = 0;
  }

  bool allows(LocationFix value, Duration at, Duration maxGap) {
    final raw = value.sampledAt != null;
    if (_sourceClock == true && !raw) return false;
    if (_sourceClock != null && raw != _sourceClock) clear();
    _sourceClock = raw;
    final last = _lastTime;
    final still = RouteProgress.reliablyStationary(value);
    if (last != null) {
      final elapsed = at - last;
      if (elapsed <= Duration.zero) return false;
      // Only independent adjacent measurements with reliable speed on BOTH
      // ends can tighten this interval. An unobserved gap or missing speed
      // means unknown, not stationary. A contradictory coordinate does not
      // erase independently measured speed or become the next position.
      final speed = still && _lastStill && elapsed <= maxGap
          ? RouteProgress.stationaryUpperSpeed
          : _walking;
      _budget +=
          elapsed.inMicroseconds / Duration.microsecondsPerSecond * speed;
    }
    _lastStill = still;
    _lastTime = at;
    for (final bound in _bounds) {
      if (bound.fix.coordinate.distanceTo(value.coordinate) >
          bound.fix.accuracy + value.accuracy + (_budget - bound.budget)) {
        return false;
      }
    }
    _budgets[value] = _budget;
    // The first observation may veto impossible travel; it never authorizes
    // a location or direction by itself. No rejected packet moves this bound.
    if (_bounds.isEmpty) _bounds.add((fix: value, budget: _budget));
    return true;
  }

  bool permitsPair(LocationFix first, LocationFix second) {
    final a = _budgets[first], b = _budgets[second];
    return a != null &&
        b != null &&
        b >= a &&
        first.coordinate.distanceTo(second.coordinate) <=
            first.accuracy + second.accuracy + (b - a);
  }

  // Storing a candidate here only adds a veto. It must never be used to
  // authorize a direction or as a planning origin. Remove mathematically
  // redundant disks even during a long succession of unconfirmed votes.
  void rememberConstraint(LocationFix value) {
    final budget = _budgets[value];
    if (budget == null) return;
    if (_bounds.any(
      (old) =>
          budget >= old.budget &&
          old.fix.coordinate.distanceTo(value.coordinate) +
                  old.fix.accuracy +
                  (budget - old.budget) <=
              value.accuracy,
    )) {
      return; // An existing constraint already implies this new constraint.
    }
    // The triangle inequality guarantees that the new uncertainty disk
    // entirely inside an old bound implies that old bound in every future
    // comparison. This is not moving an origin: the set of coordinates
    // permitted by the intersection can only shrink when adding a bound.
    _bounds.removeWhere(
      (old) =>
          budget >= old.budget &&
          old.fix.coordinate.distanceTo(value.coordinate) + value.accuracy <=
              old.fix.accuracy + (budget - old.budget),
    );
    _bounds.add((fix: value, budget: budget));
  }
}

class NavigationController extends ChangeNotifier {
  NavigationController({
    required this.searchService,
    required this.routeService,
    required this.location,
    required this.store,
    required this.clock,
    this.rules = const NavigationRules(),
    DateTime Function()? wallClock,
    @visibleForTesting
    Timer Function(Duration, void Function(Timer))? periodicTimer,
  }) : _periodicTimer = periodicTimer ?? Timer.periodic,
       wallClock = wallClock ?? DateTime.now;
  final Timer Function(Duration, void Function(Timer)) _periodicTimer;
  final PlaceSearchService searchService;
  final WalkingRouteService routeService;
  final LocationService location;
  final DestinationStore store;
  final Duration Function() clock;
  final DateTime Function() wallClock;

  // A private recording is strictly voluntary and in memory. This uses the
  // navigation subscription (never a second location stream or planned line).
  OutdoorRecorder? _familiar;
  DateTime? _familiarConsent;
  Duration? _familiarStart;
  OutdoorRecorder? get familiarRecorder => _familiar;

  bool startFamiliar() {
    if (!walkingTask || session == null || _familiar != null) return false;
    _familiarConsent = wallClock().toUtc();
    _familiarStart = clock();
    _familiar = OutdoorRecorder();
    _changed();
    return true;
  }

  void _observeFamiliar(LocationFix value) {
    final recorder = _familiar;
    final consent = _familiarConsent;
    final started = _familiarStart;
    final sample = value.sampledAt;
    if (recorder == null || consent == null || started == null) return;
    if (sample == null) {
      recorder.unavailable(permission: false);
      return;
    }
    // Never reuse the preview/starting fix or a queued pre-consent sample.
    if (!sample.isAfter(consent) || value.receivedAt < started) return;
    recorder.fix(value, clock(), wallClock().toUtc());
  }

  OutdoorTrack? takeFamiliarForReview() {
    final recorder = _familiar;
    if (recorder == null) return null;
    final track = recorder.finish(clock());
    _clearFamiliar();
    _changed();
    return track;
  }

  void _clearFamiliar() {
    _familiar = null;
    _familiarConsent = null;
    _familiarStart = null;
  }

  void discardFamiliar() {
    _clearFamiliar();
    _changed();
  }

  final NavigationRules rules;
  bool detailedGuidance = true;
  NavigationState state = NavigationState.idle;
  String message = '搜尋香港目的地，或選取此手機收藏。';
  String _lastQuery = '';
  List<Place> results = [];
  List<SavedDestination> favorites = [], recent = [];
  Place? destination;
  WalkingRoute? route;
  List<WalkingRoute> routeCandidates = const [];
  bool _mustMatchPreview = false, _explicitRouteChoice = false;
  NavigationSession? session;
  RouteProgress? progress;
  LocationFix? fix;
  LocationFix? _previousWalkingFix, _lastWalkingFix;

  NavigationHoldReason? _holdReason;
  NavigationHoldReason? get holdReason =>
      state == NavigationState.locationPoor && fix != null && !_timeFresh(fix!)
      ? NavigationHoldReason.stale
      : _holdReason;
  String? holdTextFor(AppLanguage language) =>
      state == NavigationState.locationPoor && holdReason != null
      ? _holdLabel(holdReason!, language)
      : null;
  // The most recent real stream observation is independent of a usable
  // route projection and of the displayed reading. Even an off-route or
  // imprecise observation has a finite acquisition lifetime.
  LocationFix? _latestStreamObservation;
  // A real timestamp does not make an impossible coordinate plausible.
  // Track the last motion-eligible deadline separately from raw observations.
  LocationFix? _lastMotionEligible;
  LocationFix? _firstMatch;
  int? _firstStep, _firstRun;
  // Explanatory scope only. A live on-site companion may independently
  // assess safety and lead the person while normal route checks are pending.
  // This receipt never grants a turn or walking direction.
  ({NavigationSession session, int fromStep, int candidateRun})?
  _postTurnCompanion;

  bool get canOfferPostTurnCompanion {
    final scope = _postTurnCompanion, tracker = progress, first = _firstMatch;
    return scope != null &&
        tracker != null &&
        first != null &&
        identical(session, scope.session) &&
        state == NavigationState.locationPoor &&
        !_background &&
        !_disposed &&
        holdReason == NavigationHoldReason.pendingTurn &&
        !_authorized &&
        tracker.stepIndex == scope.fromStep &&
        tracker.precisePendingForwardTurn &&
        _firstStep == scope.fromStep + 1 &&
        _firstRun == scope.candidateRun &&
        identical(fix, first) &&
        _usable(first);
  }

  WalkingCourseEvidence? _walkingCourse;
  DateTime? _courseMinSample;
  LocationFix? _lastCourseCandidate;
  int? _courseRun, _courseStep;
  StreamSubscription<CameraFacingReading?>? _facingSubscription;
  CameraFacingReading? _cameraFacing;
  String? _facingRequestId;
  DateTime? _facingFence;
  int _facingSerial = 0;
  Timer? _opticalExpiry;
  CameraAlignment? _presentedAlignment;
  Duration? _facingWaitSince;
  int _facingWaitStage = 0;

  void _resetFacingWait() {
    _facingWaitSince = null;
    _facingWaitStage = 0;
  }

  bool _facingAttempted = false, _hasEverGuided = false;
  bool get hasEverGuided => _hasEverGuided;
  bool get recoveryTimedOut => _recoveryTimedOut;
  bool _checkingReplannedRoute = false;
  bool get checkingReplannedRoute =>
      _checkingReplannedRoute &&
      state == NavigationState.locationPoor &&
      (holdReason == NavigationHoldReason.waiting ||
          holdReason == NavigationHoldReason.firstMatch);
  bool get checkingLocationAgain =>
      state == NavigationState.locationPoor &&
      _autoRefreshUsed &&
      !_recoveryTimedOut &&
      !_permissionLost &&
      (_streamEnded || location is NavigationRecoveryLocationService) &&
      (holdReason == NavigationHoldReason.waiting ||
          holdReason == NavigationHoldReason.firstMatch ||
          holdReason == NavigationHoldReason.unavailable);
  bool _authorized = false, _replanUsed = false, _streamEnded = false;
  int _replanAttemptId = 0;
  int get replanAttemptId => _replanAttemptId;

  bool get recalculatingAfterMismatch =>
      _replanUsed &&
      (state == NavigationState.rerouting ||
          state == NavigationState.locating ||
          state == NavigationState.calculating);

  bool _manualRefreshUsed = false, _manualReplanCreditUsed = false;
  // While beginning a task, retain the reviewed route and one GPS
  // subscription. A planning observation may unblock route calculation;
  // it never participates in a walking pair.
  Completer<LocationFix?>? _planningWait;
  bool _failedReplan = false;
  int _episode = 0;
  Duration? _epochMono, _highMono;
  DateTime? _epochUTC, _highUTC;
  Duration? _unmatchedSince;
  int _unmatchedCount = 0;
  int? _unmatchedStep;
  RouteMatchIssue? _unmatchedIssue;
  LocationFix? _unmatchedFix;
  // A replan is a new route from a reported position, not a way around the
  // old route's movement checks. Retain motion anchors over the full
  // deviation interval, independently of the direction/turn match votes.
  final _unmatchedMotion = <({LocationFix fix, Duration at})>[];
  final _motionVetoes = _MotionVetoes();
  Duration _motionTime(LocationFix value) => value.sampledAt == null
      ? _sampleMono(value)
      : Duration(microseconds: value.sampledAt!.microsecondsSinceEpoch);
  bool _recoveryRequested = false,
      _autoRefreshUsed = false,
      _permissionLost = false;
  int? _reopeningGeneration;
  Duration? _quietSince;
  static const _silentRefresh = Duration(seconds: 15);

  /// Never expose a lone, expired or rejected observation to mall handoff.
  List<LocationFix> get entranceFixes {
    final a = _previousWalkingFix, b = _lastWalkingFix;
    return hasRouteMatch && _usable(a) && _usable(b) ? [a!, b!] : const [];
  }

  void _resetEntranceFixes() {
    _previousWalkingFix = null;
    _lastWalkingFix = null;
  }

  String? announcement;
  int announcementId = 0, _generation = 0;
  bool _disposed = false, _background = false, _started = false;
  int? _calculationGeneration;
  bool get _calculating => _calculationGeneration != null;
  Future<void>? _shutdown;
  Duration? _lastRecalculation;
  StreamSubscription<LocationFix>? _subscription;
  Timer? _staleTimer;
  bool get hasTask =>
      destination != null && (_started || state == NavigationState.paused);
  // A trip may be waiting for GPS, recalculating or awaiting a retry.
  // None of these conditions releases a healthy detector.
  bool get walkingTask =>
      _started &&
      !_background &&
      !_disposed &&
      destination != null &&
      state != NavigationState.paused;
  bool isCurrentPositionEvidence(LocationFix value) => _usable(value);
  bool get hasCurrentPosition =>
      !_disposed &&
      !_background &&
      state != NavigationState.paused &&
      state != NavigationState.failed &&
      _usable(fix);

  bool get hasRouteMatch =>
      _authorized &&
      (state == NavigationState.navigating ||
          state == NavigationState.nearby) &&
      (state != NavigationState.nearby || _usable(_previousWalkingFix)) &&
      _usable(_lastWalkingFix) &&
      identical(fix, _lastWalkingFix);

  bool get hasDirection {
    final evidence = _walkingCourse;
    final tracker = progress;
    return hasRouteMatch &&
        evidence != null &&
        tracker != null &&
        _courseRun != null &&
        _courseRun == tracker.confirmedRun &&
        _courseStep == tracker.stepIndex &&
        identical(evidence.latest, _lastWalkingFix) &&
        evidence.fresh(clock(), wallClock().toUtc(), rules: rules);
  }

  CameraAlignment? get currentCameraAlignment {
    final reading = _cameraFacing, bearing = progress?.confirmedBearing;
    return hasRouteMatch &&
            !hasDirection &&
            !isNearDestination &&
            reading != null &&
            bearing != null
        ? cameraAlignment(
            reading,
            bearing,
            wallNow: wallClock().toUtc(),
            now: clock(),
          )
        : null;
  }

  String facingHoldTextFor(
    AppLanguage language, {
    bool companionOption = false,
  }) {
    // No sensor can establish body orientation merely from the phone.
    final en = language == AppLanguage.english;
    final direction = switch (currentCameraAlignment) {
      CameraAlignment.aligned =>
        en
            ? 'Camera aligned with the route. Walking direction is not yet verified.'
            : '鏡頭已對準路線，但未確認行走方向。',
      CameraAlignment.left =>
        en
            ? 'The route is to the left of the camera. Walking direction is not verified.'
            : '路線位於鏡頭左面，未確認行走方向。',
      CameraAlignment.right =>
        en
            ? 'The route is to the right of the camera. Walking direction is not verified.'
            : '路線位於鏡頭右面，未確認行走方向。',
      CameraAlignment.opposite =>
        en
            ? 'The camera faces opposite the route. Walking direction is not verified.'
            : '鏡頭朝向與路線相反，未確認行走方向。',
      null =>
        en
            ? 'Position matched. Walking direction is not verified.'
            : '已核對位置。未能確認行走方向。',
    };
    // This is an alternative for an on-site companion, not a direction or
    // permission to walk. The controller continues to require its original
    // independent course samples and route evidence. No companion state is
    // stored, and the page can expose this option only while matching is live.
    if (companionOption &&
        hasRouteMatch &&
        !hasDirection &&
        !isNearDestination) {
      final assisted = en
          ? 'If accompanied, ask your companion to check the surroundings first and lead you only if safe. The app has not authorized a direction.'
          : '如果有同行者，請同行者先核對現場安全，安全先由佢帶你行。App未提供任何行走方向。';
      final alone = _facingWaitStage >= 2
          ? (en
                ? 'If alone, stay where you are and use Help if needed.'
                : '冇同行者請保持原位，需要時按求助。')
          : (en
                ? 'If alone, stand still and use Help if needed.'
                : '冇同行者請企定，需要時按求助。');
      final retrying =
          _facingWaitStage == 1 &&
          currentCameraAlignment == null &&
          location is NavigationCameraFacingService;
      final detail = retrying
          ? (en ? ' Checking the camera direction again.' : '正在再試核對鏡頭朝向。')
          : '';
      return '$direction $assisted $alone$detail';
    }
    if (_facingWaitStage >= 2) {
      return en
          ? '$direction Stay where you are. Use Help if needed.'
          : '$direction請保持原位，需要時按求助。';
    }
    if (_facingWaitStage == 1 &&
        currentCameraAlignment == null &&
        location is NavigationCameraFacingService) {
      return en
          ? '$direction Checking the camera direction again.'
          : '$direction正在再試核對鏡頭朝向。';
    }
    return direction;
  }

  // Only publish a new receipt for a semantic transition, never every
  // compass sample. Capturing the presentation separately from clock reads
  // makes revocation observable even after a reading has already expired.
  void _publishFacing({bool force = false}) {
    final alignment = currentCameraAlignment;
    if (!force && alignment == _presentedAlignment) return;
    _presentedAlignment = alignment;
    message = facingHoldTextFor(AppLanguage.chinese);
    _say(message, status: true);
    _changed();
  }

  void _tickFacingWait() {
    if (!hasRouteMatch || hasDirection || isNearDestination) return;
    final since = _facingWaitSince ??= clock();
    final elapsed = clock() - since;
    if (elapsed >= _silentRefresh * 2 && _facingWaitStage < 2) {
      _facingWaitStage = 2;
      _publishFacing(force: true);
    } else if (elapsed >= _silentRefresh && _facingWaitStage == 0) {
      _facingWaitStage = 1;
      // Retry the optical sensor once, not GPS or the route service.
      // A current reading needs no replacement; it still is not travel.
      if (currentCameraAlignment == null &&
          location is NavigationCameraFacingService) {
        requestFacingCheck();
      } else {
        _publishFacing(force: currentCameraAlignment == null);
      }
    }
  }

  void _stopFacingCheck({bool allowNewAttempt = true}) {
    ++_facingSerial;
    _opticalExpiry?.cancel();
    _opticalExpiry = null;
    _presentedAlignment = null;
    _facingRequestId = null;
    _facingFence = null;
    _cameraFacing = null;
    if (allowNewAttempt) _facingAttempted = false;
    final subscription = _facingSubscription;
    _facingSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _withdrawCourse() {
    _resetFacingWait();
    _walkingCourse = null;
    _lastCourseCandidate = null;
    _courseRun = _courseStep = null;
    _stopFacingCheck();
  }

  void requestFacingCheck() {
    final service = location;
    final tracker = progress, currentSession = session;
    if (service is! NavigationCameraFacingService ||
        tracker == null ||
        currentSession == null ||
        !hasRouteMatch ||
        hasDirection ||
        isNearDestination ||
        tracker.confirmedRun == null) {
      return;
    }
    final revokeVisible = _presentedAlignment != null;
    _stopFacingCheck();
    _facingAttempted = true;
    final generation = _generation, episode = _episode;
    final run = tracker.confirmedRun, step = tracker.stepIndex;
    final serial = _facingSerial;
    final request = '$generation/$episode/$serial';
    final requestedAt = wallClock().toUtc();
    _facingRequestId = request;
    _facingFence = requestedAt;
    // Invalidate visible and queued optical guidance synchronously, without
    // waiting for the next sensor sample (the new stream may stay silent).
    if (revokeVisible || _facingWaitStage == 1) _publishFacing(force: true);
    bool valid() =>
        _valid(generation) &&
        _episode == episode &&
        identical(session, currentSession) &&
        identical(progress, tracker) &&
        _facingRequestId == request &&
        hasRouteMatch &&
        !hasDirection &&
        tracker.confirmedRun == run &&
        tracker.stepIndex == step &&
        !isNearDestination;
    void update(CameraFacingReading? reading) {
      if (!valid()) return;
      final wallNow = wallClock().toUtc();
      if (reading == null || !reading.fresh(wallNow, clock())) {
        // The native stream's null is revocation. A queued old optical
        // sample from the SAME request must not resurrect it.
        if (_facingFence == null || wallNow.isAfter(_facingFence!)) {
          _facingFence = wallNow;
        }
        _opticalExpiry?.cancel();
        _cameraFacing = null;
        _publishFacing();
        return;
      }
      if (reading.requestId != request ||
          !reading.sampledAt.isAfter(_facingFence ?? requestedAt)) {
        return;
      }
      _facingFence = reading.sampledAt.toUtc();
      _cameraFacing = reading;
      _opticalExpiry?.cancel();
      void expireAtBoundary() {
        if (!valid() || !identical(_cameraFacing, reading)) return;
        if (currentCameraAlignment == null) {
          _cameraFacing = null;
          _publishFacing();
          return;
        }
        final wallAge = wallClock().toUtc().difference(reading.sampledAt);
        final receiptAge = clock() - reading.receivedAt;
        final age = wallAge > receiptAge ? wallAge : receiptAge;
        final remains = CameraFacingReading.maximumAge - age;
        // Relative Dart timers and the camera clocks need not tick together.
        // If this fires just before expiry, re-arm it rather than abandoning
        // the last visible direction until some unrelated new sensor event.
        _opticalExpiry = Timer(
          remains + const Duration(microseconds: 1),
          expireAtBoundary,
        );
      }

      expireAtBoundary();
      _publishFacing();
    }

    try {
      _facingSubscription = (service as NavigationCameraFacingService)
          .watchCameraFacing(request)
          .listen(
            update,
            onError: (Object _) => update(null),
            onDone: () => update(null),
          );
    } catch (_) {
      update(null); // Optional sensor capability can be unavailable.
    }
  }

  void _expireTravelCourse() {
    final proof = _walkingCourse;
    if (proof == null ||
        proof.fresh(clock(), wallClock().toUtc(), rules: rules)) {
      return;
    }
    final now = clock(), wall = wallClock().toUtc();
    DateTime expiry(LocationFix fix) {
      final raw = fix.sampledAt!.toUtc().add(rules.maxAge);
      final receipt = wall.subtract(now - (_sampleMono(fix) + rules.maxAge));
      return raw.isBefore(receipt) ? raw : receipt;
    }

    final a = expiry(proof.first), b = expiry(proof.latest);
    final boundary = a.isBefore(b) ? a : b;
    if (_courseMinSample == null || boundary.isAfter(_courseMinSample!)) {
      _courseMinSample = boundary;
    }
    _walkingCourse = null;
    _lastCourseCandidate = null;
    if (hasRouteMatch && !isNearDestination) {
      message = facingHoldTextFor(AppLanguage.chinese);
      _say(message);
      _changed();
      if (!_facingAttempted) requestFacingCheck();
    }
  }

  bool _newCourseSample(LocationFix fix) {
    final stamp = fix.sampledAt;
    return stamp != null &&
        (_courseMinSample == null || stamp.isAfter(_courseMinSample!));
  }

  void _updateCourse(
    LocationFix value, {
    LocationFix? firstVote,
    int? firstRun,
    int? firstStep,
  }) {
    final tracker = progress;
    final run = tracker?.confirmedRun, bearing = tracker?.confirmedBearing;
    if (tracker == null || run == null || bearing == null) {
      _withdrawCourse();
      return;
    }
    if (_courseRun != run || _courseStep != tracker.stepIndex) {
      _withdrawCourse();
      _courseRun = run;
      _courseStep = tracker.stepIndex;
    }
    final first =
        _lastCourseCandidate ??
        (firstRun == run && firstStep == tracker.stepIndex ? firstVote : null);
    _walkingCourse =
        first == null || !_newCourseSample(first) || !_newCourseSample(value)
        ? null
        : matchingWalkingCoursePair(
            first,
            value,
            bearing,
            now: clock(),
            wallNow: wallClock().toUtc(),
            rules: rules,
          );
    _lastCourseCandidate =
        validatedWalkingCourse(value) == null || !_newCourseSample(value)
        ? null
        : value;
    if (_walkingCourse != null) {
      _resetFacingWait();
      _hasEverGuided = true;
      _stopFacingCheck();
    }
  }

  bool _timeFresh(LocationFix f) {
    final time = clock();
    if (!f.ageSeconds.isFinite ||
        f.ageSeconds < 0 ||
        f.receivedAt > time ||
        f.ageSeconds + (time - f.receivedAt).inMicroseconds / 1e6 >
            rules.maxAge.inMicroseconds / 1e6) {
      return false;
    }
    final raw = f.sampledAt;
    if (raw == null) return location is SyntheticNavigationClock;
    final age = wallClock().toUtc().difference(raw.toUtc());
    return !age.isNegative && age <= rules.maxAge;
  }

  bool _usable(LocationFix? f) =>
      f != null && _timeFresh(f) && f.usable(clock(), rules);

  static String _reasonText(NavigationHoldReason r, AppLanguage language) {
    final en = language == AppLanguage.english;
    return switch (r) {
      NavigationHoldReason.waiting =>
        en
            ? 'Waiting for a new GPS reading to check this route.'
            : '等緊新定位核對目前路線。',
      NavigationHoldReason.firstMatch =>
        en
            ? 'One reading matches. Waiting for a second new reading.'
            : '已有一個定位對上路線，等緊另一個新定位。',
      NavigationHoldReason.stale =>
        en
            ? 'The last GPS reading has expired. Waiting for a new one.'
            : '上一次定位已過時，等緊新定位。',
      NavigationHoldReason.precision =>
        en
            ? 'GPS is not accurate enough to give a direction.'
            : '定位誤差太大，未能提供方向。',
      NavigationHoldReason.duplicate =>
        en
            ? 'GPS repeated the same reading. Waiting for a new one.'
            : '手機傳返同一個定位，等緊新定位。',
      NavigationHoldReason.outOfOrder =>
        en
            ? 'This GPS reading is older than the last one. Waiting for a new one.'
            : '收到較舊嘅定位，等緊新定位。',
      NavigationHoldReason.offLine =>
        en
            ? 'GPS does not yet match the planned walking route.'
            : '定位未對上已計劃嘅步行路線。',
      NavigationHoldReason.ambiguous =>
        en
            ? 'More than one section could match. The app will not guess a direction.'
            : '附近有多段路可能吻合，暫時唔會估方向。',
      NavigationHoldReason.outsideProgress =>
        en
            ? 'GPS does not match the expected section of the route.'
            : '定位未對上預期嘅路段。',
      NavigationHoldReason.pendingTurn =>
        en
            ? 'The next section is not confirmed after the turn.'
            : '未核對轉彎後嘅路段，請等新定位。',
      NavigationHoldReason.permission =>
        en
            ? 'Precise location is unavailable. Check Location in iPhone Settings, then try locating again.'
            : '未有精確定位權限。請在 iPhone 設定核對定位權限，再試定位。',
      NavigationHoldReason.unavailable =>
        en
            ? 'No current GPS reading. Try locating again or use Help.'
            : '暫時收唔到定位。可以再試定位，或者使用求助。',
      NavigationHoldReason.triedReplan =>
        en
            ? 'The new route still does not match. Directions remain paused. You can retry or use Help.'
            : '重新計算後仍未對上路線，方向繼續暫停。可以再試定位，或者使用求助。',
    };
  }

  bool get active =>
      session != null &&
      state != NavigationState.paused &&
      state != NavigationState.failed;
  bool get busy => [
    NavigationState.searching,
    NavigationState.locating,
    NavigationState.calculating,
    NavigationState.rerouting,
  ].contains(state);
  String get locationStatus => locationStatusFor(AppLanguage.chinese);
  String locationStatusFor(
    AppLanguage language, {
    bool includeHoldReason = true,
  }) {
    if (state == NavigationState.paused || state == NavigationState.failed) {
      return appText('定位已停止。', language);
    }
    if (state == NavigationState.locating) {
      return appText('正在取得精確定位。', language);
    }
    final current = fix;
    if (state == NavigationState.locationPoor) {
      final r = current != null && !_timeFresh(current)
          ? NavigationHoldReason.stale
          : _holdReason ?? NavigationHoldReason.waiting;
      final label = includeHoldReason ? _holdLabel(r, language) : '';
      if (current == null ||
          !_timeFresh(current) ||
          !current.accuracy.isFinite ||
          current.accuracy < 0) {
        return label;
      }
      return language == AppLanguage.english
          ? 'GPS uncertainty: about ${current.accuracy.round()} metres, not distance to destination. $label'
                .trimRight()
          : '定位誤差約 ${current.accuracy.round()} 米，唔係距離目的地。$label';
    }
    if (!_usable(current)) {
      return language == AppLanguage.english
          ? 'There is no reliable current position. Directions are paused. Wait for a new fix, or use Help.'
          : '未有可靠嘅目前位置，方向已暫停。請等新定位，或者使用求助。';
    }
    return navigationAccuracyText(current!.accuracy.round(), language);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool announcementIsStatus = false;
  NavigationDirectionTransition? _directionTransition;
  String describeTransition(String instruction, AppLanguage language) {
    if (!hasDirection || progress?.turnPrompt != null) return instruction;
    final en = language == AppLanguage.english;
    return switch (_directionTransition) {
      NavigationDirectionTransition.first =>
        en
            ? 'Walking direction confirmed. $instruction'
            : '已確認行走方向。$instruction',
      NavigationDirectionTransition.recovered =>
        en ? 'Guidance resumed. $instruction' : '已恢復導航。$instruction',
      null => instruction,
    };
  }

  void _say(
    String text, {
    bool status = false,
    NavigationDirectionTransition? transition,
  }) {
    announcementIsStatus = status;
    _directionTransition = transition;
    announcement = text;
    announcementId++;
  }

  void _error(Object e) {
    message = e is NavigationFailure ? e.message : '未能完成導航操作，請重試。';
    _say(message);
  }

  bool _valid(int generation) =>
      !_disposed && !_background && generation == _generation;
  Future<void> initialize() async {
    try {
      final data = await store.load();
      if (_disposed) return;
      favorites = data.favorites;
      recent = data.recent;
    } catch (e) {
      if (!_disposed) _error(e);
    }
    _changed();
  }

  void _setDestination(Place? place) {
    _explicitRouteChoice = false;
    if (!identical(destination, place)) _clearFamiliar();
    destination = place;
    _motionVetoes.clear();
    _hasEverGuided = false;
    _checkingReplannedRoute = false;
    _courseMinSample = null;
    _failedReplan = false;
    _lastMotionEligible = null;
    _latestStreamObservation =
        null; // A different trip has no old stream lease.
    _newGate();
    _replanUsed = false;
    route = null;
    routeCandidates = const [];
    _mustMatchPreview = false;
    progress = null;
    session = null;
  }

  Future<void> rejectDestinationInput(String explanation) async {
    if (hasTask) return;
    ++_generation;
    _calculationGeneration = null;
    _setDestination(null);
    results = [];
    state = NavigationState.idle;
    message = explanation;
    _say(message);
    _changed();
    try {
      await Future.wait([
        routeService.cancelRoute(),
        searchService.cancelSearch(),
      ]);
    } catch (_) {
      // Unsupported or stale requests cannot restore an old preview.
    }
  }

  Future<void> search(String text, {Future<int>? localMatches}) async {
    final query = text.trim();
    if (query.isEmpty || hasTask) return;
    _lastQuery = query;
    final generation = ++_generation;
    _calculationGeneration = null;
    _setDestination(null);
    state = NavigationState.searching;
    results = [];
    message = '正在搜尋目的地。';
    _changed();
    try {
      await routeService.cancelRoute();
      await searchService.cancelSearch();
      if (!_valid(generation)) return;
      final found = await searchService.search(query);
      final count = found.length + (await localMatches ?? 0);
      if (!_valid(generation)) return;
      results = found;
      state = NavigationState.idle;
      message = count == 0 ? '找不到目的地，請修改名稱或地址。' : '找到 $count 個地點，請核對名稱及地址。';
      _say(message);
    } catch (e) {
      final local = await localMatches ?? 0;
      if (_valid(generation)) {
        if (local > 0) {
          state = NavigationState.idle;
          message = '找到 $local 個地點，請核對名稱及地址。';
          _say(message);
        } else {
          state = NavigationState.failed;
          _error(e);
        }
      }
    }
    _changed();
  }

  Future<void> selectSaved(SavedDestination saved) async {
    if (busy || active) return;
    _lastQuery = saved.label;
    final generation = ++_generation;
    state = NavigationState.locating;
    _changed();
    try {
      final place = await searchService.resolve(saved);
      if (_valid(generation)) await select(place);
    } catch (e) {
      if (_valid(generation)) {
        state = NavigationState.failed;
        _error(e);
        _changed();
      }
    }
  }

  Future<void> select(Place place) async {
    if (active) return;
    _lastRecalculation = null;
    _started = false;
    _setDestination(place);
    results = [];
    await _calculate(false);
  }

  Future<void> retryPreview() async {
    if (hasTask || busy) return;
    route = null;
    routeCandidates = const [];
    _mustMatchPreview = false;
    progress = null;
    await _calculate(false);
  }

  bool _linked(Place place) =>
      place.id.startsWith('mall/') || place.id.startsWith('entrance/');

  bool _validRouteFor(WalkingRoute candidate, Place place) =>
      candidate.provider == place.provider &&
      candidate.polyline.length >= 2 &&
      candidate.polyline.every((p) => p.valid) &&
      candidate.steps.isNotEmpty &&
      candidate.steps.every((s) => s.polyline.every((p) => p.valid)) &&
      candidate.distance.isFinite &&
      candidate.distance > 0 &&
      candidate.duration.isFinite &&
      candidate.duration >= 0 &&
      (!_linked(place) ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.linkedEntranceRadius) &&
      (!place.id.startsWith('coordinate/') ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.arrivalRadius) &&
      (!place.id.startsWith('coordinate/gap/') ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.linkedEntranceRadius);

  // Route IDs are provider-query-local. Compare reviewed geometry and
  // instructions conservatively, not response order or an old UUID.
  bool _sameRoute(WalkingRoute reviewed, WalkingRoute fresh) {
    bool samePoints(List<Coordinate> a, List<Coordinate> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i].distanceTo(b[i]) > 2) return false;
      }
      return true;
    }

    bool sameText(List<String> a, List<String> b) => listEquals(a, b);
    if (reviewed.provider != fresh.provider ||
        !samePoints(reviewed.polyline, fresh.polyline) ||
        !sameText(reviewed.notices, fresh.notices) ||
        reviewed.steps.length != fresh.steps.length) {
      return false;
    }
    for (var i = 0; i < reviewed.steps.length; i++) {
      final a = reviewed.steps[i], b = fresh.steps[i];
      if (a.instructions != b.instructions ||
          a.notice != b.notice ||
          a.maneuver != b.maneuver ||
          !samePoints(a.polyline, b.polyline)) {
        return false;
      }
    }
    return true;
  }

  Future<List<WalkingRoute>> _candidateRoutes(
    Coordinate origin,
    Place place, {
    required bool alternatives,
  }) async {
    final service = routeService;
    final candidates = alternatives && service is AlternativeWalkingRouteService
        ? await (service as AlternativeWalkingRouteService)
              .calculateAlternatives(origin, place)
        : [await service.calculate(origin, place)];
    final accepted = <WalkingRoute>[];
    for (final candidate in candidates) {
      if (_validRouteFor(candidate, place) &&
          !accepted.any(
            (previous) =>
                previous.id == candidate.id || _sameRoute(previous, candidate),
          )) {
        accepted.add(candidate);
      }
    }
    if (accepted.isEmpty) {
      if (candidates.isNotEmpty &&
          candidates.every((r) => r.provider != place.provider)) {
        throw const NavigationFailure('invalid_data', '路線來源不符，請重新搜尋。');
      }
      if (_linked(place)) {
        throw const NavigationFailure('invalid_data', '步行路線未能到達已錄入口，請重新搜尋。');
      }
      throw const NavigationFailure('no_route', '未取得完整步行路線，請重試。');
    }
    return List.unmodifiable(accepted);
  }

  void _useRoute(WalkingRoute selected, Place place) {
    _resetEntranceFixes();
    route = selected;
    progress = RouteProgress(
      selected,
      place.coordinate,
      rules: rules,
      linkedEntrance: _linked(place),
    );
  }

  void selectRouteCandidate(int index) {
    final place = destination;
    if (state != NavigationState.preview ||
        hasTask ||
        place == null ||
        index < 0 ||
        index >= routeCandidates.length) {
      return;
    }
    _explicitRouteChoice = routeCandidates.length > 1;
    _useRoute(routeCandidates[index], place);
    message = '請核對目的地、地址及路線，再開始導航。';
    _changed();
  }

  static String? _failureCode(Object error) => switch (error) {
    NavigationFailure(:final code) => code,
    PlatformException(:final code) => code,
    _ => null,
  };

  Future<LocationFix?> _planningPosition(
    int generation, {
    required bool begin,
  }) async {
    LocationFix? value;
    try {
      value = await location.current();
    } catch (error) {
      if (!begin || _failureCode(error) != 'location_poor') rethrow;
    }
    if (!_valid(generation)) return null;
    if (value != null && _usable(value)) return value;
    if (!begin) {
      throw const NavigationFailure(
        'location_poor',
        '定位暫時不足，請到較開揚位置重試，並開啟精確定位。',
      );
    }
    _withdraw();
    fix = null;
    final waiting = Completer<LocationFix?>();
    _planningWait = waiting;
    _setHold(NavigationHoldReason.waiting);
    try {
      // Once acquired, keep the same live location stream through planning
      // and walking. Do not start another hardware owner for a late packet.
      if (_subscription == null || _streamEnded) {
        await _listen(generation);
      } else {
        await _mode(true);
      }
      if (!_valid(generation)) return null;
      return await waiting.future;
    } finally {
      if (identical(_planningWait, waiting)) _planningWait = null;
    }
  }

  void _cancelPlanningWait() {
    final pending = _planningWait;
    _planningWait = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
  }

  void _acceptPlanningFix(LocationFix value) {
    final waiting = _planningWait;
    if (waiting == null || waiting.isCompleted) return;
    final reason = _validateIdentity(value, precision: rules.maxAccuracy);
    if (reason != null) {
      if (reason == NavigationHoldReason.precision && _timeFresh(value)) {
        fix = value;
      }
      _setHold(
        _recoveryTimedOut && reason == NavigationHoldReason.stale
            ? NavigationHoldReason.unavailable
            : reason,
      );
      return;
    }
    // This fix can be used to request a plan, not a walking direction.
    fix = value;
    waiting.complete(value);
    _changed();
  }

  Future<void> _calculate(bool begin, {LocationFix? replanOrigin}) async {
    final place = destination;
    if (place == null || _calculating || _disposed || _background) return;
    // Every reviewed preview (including a single candidate) remains binding
    // until the first successful start. A retry or background pause must not
    // turn a reviewed route into an unreviewed automatic route choice.
    // An already-started walk can still recalculate after a deviation.
    final reviewed =
        begin &&
            (_explicitRouteChoice ||
                (_mustMatchPreview && replanOrigin == null))
        ? route
        : null;
    final generation = ++_generation;
    _calculationGeneration = generation;
    _newGate(resetRecovery: !begin);
    announcement = null;
    announcementId++;
    state = NavigationState.locating;
    message = '正在取得目前位置。';
    _changed();
    try {
      await _shutdown;
      if (!_valid(generation)) return;
      final current =
          replanOrigin ?? await _planningPosition(generation, begin: begin);
      if (!_valid(generation) || current == null) return;
      if (!_usable(current)) {
        throw const NavigationFailure(
          'location_poor',
          '定位暫時不足，請到較開揚位置重試，並開啟精確定位。',
        );
      }
      _rememberPlanning(current);
      fix = current;
      state = NavigationState.calculating;
      message = '正在計算步行路線。';
      // The old stop/replan receipt may have expired while the prior GPS
      // owner stopped. Issue a current receipt for this actual calculation.
      // The view deduplicates submitted wording within the same attempt.
      if (replanOrigin != null) {
        _say('定位持續未對上原路線，正在重新計算路線。');
      }
      _changed();
      final candidates = await _candidateRoutes(
        current.coordinate,
        place,
        alternatives: !begin || reviewed != null,
      );
      if (!_valid(generation)) return;
      routeCandidates = candidates;
      if (!begin) _mustMatchPreview = true;
      var found = candidates.first;
      if (reviewed != null) {
        final matches = candidates
            .where((candidate) => _sameRoute(reviewed, candidate))
            .toList();
        if (matches.length != 1) {
          _useRoute(found, place);
          _started = false;
          _mustMatchPreview = true;
          state = NavigationState.preview;
          message = '路線已更新，請重新核對再開始。';
          _say(message);
          await _stopLocation();
          return;
        }
        found = matches.single;
      }
      if (begin) {
        final latest = await _planningPosition(generation, begin: true);
        if (!_valid(generation) || latest == null) return;
        if (latest.coordinate.distanceTo(current.coordinate) > 30) {
          throw const NavigationFailure('origin_changed', '計算期間起點已改變，請重新取得路線。');
        }
        _useRoute(found, place);
        fix = latest;
        _failedReplan = false;
        _checkingReplannedRoute = replanOrigin != null;
        session = NavigationSession(
          id: generation,
          destination: place,
          route: found,
        );
        // Planning fixes can describe the preview, never a walking direction.
        _newGate(resetRecovery: false);
        _rememberPlanning(latest);
        state = NavigationState.locationPoor;
        _setHold(NavigationHoldReason.waiting, forceAnnouncement: true);
        if (_subscription == null || _streamEnded) {
          await _listen(generation);
        }
        if (!_valid(generation)) return;
        // Keep the reviewed route binding until the first verified walking pair.
        // A saved gate by itself is not the final shop. Do not replay it as
        // an ordinary destination without verified local graph context.
        if (place.id.startsWith('mall/') || place.id.startsWith('entrance/')) {
          return;
        }
        recent.removeWhere((p) => p.matchesPlace(place));
        recent.insert(
          0,
          SavedDestination.fromPlace(
            place,
            place.provider == MapProvider.google
                ? (_lastQuery.isEmpty ? '最近目的地' : _lastQuery)
                : place.name,
          ),
        );
        recent = recent.take(10).toList();
        unawaited(_persist());
      } else {
        _useRoute(found, place);
        state = NavigationState.preview;
        message = '請核對目的地、地址及路線，再開始導航。';
        _say(message);
      }
    } catch (e) {
      if (_valid(generation)) {
        session = null;
        _failedReplan =
            replanOrigin != null && route != null && progress != null;
        if (begin && _denied(e)) {
          _permissionLost = true;
          _setHold(NavigationHoldReason.permission, forceAnnouncement: true);
        } else {
          state = NavigationState.failed;
          _error(e);
        }
        await _stopLocation();
      }
    } finally {
      if (_calculationGeneration == generation) _calculationGeneration = null;
      _changed();
    }
  }

  // Always recalculate from a new fix: preview origins and paused sessions can move.
  Future<void> start() {
    if (destination == null || _background || _disposed) {
      return Future<void>.value();
    }
    if (_planningWait != null ||
        (session != null &&
            (state == NavigationState.locationPoor ||
                (state == NavigationState.nearby && !canConfirmEntrance)))) {
      return _retryExisting();
    }
    if (_calculating) return Future<void>.value();
    if (hasRouteMatch) {
      if (!hasDirection && !isNearDestination) requestFacingCheck();
      return Future<void>.value();
    }
    if (_failedReplan && route != null && progress != null) {
      // A provider failure cannot turn a yellow retry into an immediate
      // unbounded route purchase. Recover on the last reviewed route first.
      _failedReplan = false;
      session = NavigationSession(
        id: _generation,
        destination: destination!,
        route: route!,
      );
      _streamEnded = true;
      return _retryExisting();
    }
    if (!_started || state == NavigationState.paused) _resetRecovery();
    _started = true;
    return _calculate(true);
  }

  void _clearUnmatched() {
    _unmatchedSince = null;
    _unmatchedCount = 0;
    _unmatchedStep = null;
    _unmatchedIssue = null;
    _unmatchedFix = null;
    _unmatchedMotion.clear();
  }

  void _withdraw({bool geometry = true, bool clearUnmatched = true}) {
    _authorized = false;
    _firstMatch = null;
    _firstStep = _firstRun = null;
    _postTurnCompanion = null;
    _withdrawCourse();
    _resetEntranceFixes();
    if (geometry) {
      progress?.resetEvidence();
    } else {
      progress?.withdrawMatchedRun();
    }
    if (clearUnmatched) _clearUnmatched();
  }

  void _resetRecovery() {
    _quietSince = clock();
    _autoRefreshUsed = false;
    _manualRefreshUsed = false;
    _manualReplanCreditUsed = false;
    _replanUsed = false;
    _recoveryTimedOut = false;
  }

  void _newGate({bool resetRecovery = true}) {
    ++_episode;
    if (resetRecovery) _resetRecovery();
    _permissionLost = false;
    // A retry/route change withdraws votes but does not erase their expiry.
    // Only an independent valid acquisition can replace that deadline.
    _withdraw();
    _epochMono = clock();
    _epochUTC = wallClock().toUtc();
    _holdReason = null;
    _pendingHoldSpeech = null;
  }

  Duration _sampleMono(LocationFix f) =>
      f.receivedAt -
      Duration(
        microseconds: (f.ageSeconds * Duration.microsecondsPerSecond).round(),
      );

  void _rememberPlanning(LocationFix f) {
    final raw = f.sampledAt;
    if (raw != null) {
      if (!raw.isAfter(wallClock().toUtc()) &&
          (_highUTC == null || raw.isAfter(_highUTC!))) {
        _highUTC = raw;
      }
    } else if (location is SyntheticNavigationClock && f.ageSeconds.isFinite) {
      final observation = _sampleMono(f);
      if (_highMono == null || observation > _highMono!) {
        _highMono = observation;
      }
    }
  }

  NavigationHoldReason? _validateIdentity(LocationFix f, {double? precision}) {
    final raw = f.sampledAt;
    if (raw != null) {
      if (raw.isAfter(wallClock().toUtc())) return NavigationHoldReason.stale;
      if (_highUTC != null && !raw.isAfter(_highUTC!)) {
        return raw.isAtSameMomentAs(_highUTC!)
            ? NavigationHoldReason.duplicate
            : NavigationHoldReason.outOfOrder;
      }
      _highUTC = raw;
      if (_epochUTC != null && !raw.isAfter(_epochUTC!)) {
        return NavigationHoldReason.stale;
      }
    } else {
      if (location is! SyntheticNavigationClock ||
          !f.ageSeconds.isFinite ||
          f.ageSeconds < 0 ||
          f.receivedAt > clock()) {
        return NavigationHoldReason.stale;
      }
      final time = _sampleMono(f);
      if (_highMono != null && time <= _highMono!) {
        return time == _highMono!
            ? NavigationHoldReason.duplicate
            : NavigationHoldReason.outOfOrder;
      }
      _highMono = time;
      if (_epochMono != null && time <= _epochMono!) {
        return NavigationHoldReason.stale;
      }
    }
    if (!_timeFresh(f)) return NavigationHoldReason.stale;
    if (!_usable(f) || f.accuracy > (precision ?? rules.nearAccuracy)) {
      return NavigationHoldReason.precision;
    }
    return null;
  }

  // A callback received after a loss is not necessarily a measurement made
  // after it. Keep the high-water marks from previous epochs as well.
  void _lostEvidence({DateTime? boundary, Duration? elapsedBoundary}) {
    ++_episode;
    final utc = boundary ?? wallClock().toUtc();
    final mono = elapsedBoundary ?? clock();
    if (_epochUTC == null || utc.isAfter(_epochUTC!)) _epochUTC = utc;
    if (_epochMono == null || mono > _epochMono!) _epochMono = mono;
    // Leave the acquisition deadline intact when a vote is lost. Do not
    // let a future, duplicate or invalid packet erase or extend that lease.
    _withdraw();
  }

  void _expireEvidence(LocationFix expired) {
    final wasExplainingPostTurn = _postTurnCompanion != null;
    // Anchor the boundary to the earliest actual expiry, not to a delayed
    // timer tick. A genuinely fresh callback can still be the first new vote.
    final now = clock(), wall = wallClock().toUtc();
    final monotonicExpiry = _sampleMono(expired) + rules.maxAge;
    var overdue = now - monotonicExpiry;
    if (expired.sampledAt case final at?) {
      final rawOverdue = wall.difference(at.toUtc().add(rules.maxAge));
      if (rawOverdue > overdue) overdue = rawOverdue;
    }
    if (overdue.isNegative) overdue = Duration.zero;
    // A route-match failure may already have withdrawn authorisation and
    // the first vote. Its actual stream observation still expires and closes
    // that acquisition epoch. Planning-only fixes do not establish walking
    // evidence, and their expiry must not create a new stream boundary.
    if (_latestStreamObservation != null ||
        _lastMotionEligible != null ||
        _authorized ||
        _firstMatch != null) {
      _lostEvidence(
        boundary: wall.subtract(overdue),
        elapsedBoundary: now - overdue,
      );
    }
    if (identical(expired, _lastMotionEligible) ||
        (identical(expired, _latestStreamObservation) &&
            _lastMotionEligible != null &&
            !_timeFresh(_lastMotionEligible!))) {
      _lastMotionEligible = null;
    }
    if (identical(expired, _latestStreamObservation)) {
      _latestStreamObservation = null; // Expiry consumed exactly once.
    }
    fix = null;
    _setHold(
      NavigationHoldReason.stale,
      forceAnnouncement: wasExplainingPostTurn,
    );
    if (!_permissionLost) unawaited(_mode(true));
  }

  LocationFix? get _expiredObservation {
    final last = _latestStreamObservation ?? fix,
        eligible = _lastMotionEligible;
    if (last != null && !_timeFresh(last)) return last;
    if (eligible != null && !_timeFresh(eligible)) return eligible;
    return null;
  }

  LocationFix? get _expiredEvidence {
    final expired = _expiredObservation, first = _previousWalkingFix;
    if (expired != null) return expired;
    if (state == NavigationState.nearby &&
        first != null &&
        !_timeFresh(first)) {
      return first;
    }
    return null;
  }

  Future<void> _mode(bool enable, {bool refresh = false}) async {
    final service = location;
    if (service is! NavigationRecoveryLocationService) return;
    if (!refresh && _recoveryRequested == enable) return;
    _recoveryRequested = enable;
    try {
      await (service as NavigationRecoveryLocationService).setRecoveryMode(
        enable,
        refresh: refresh,
      );
    } catch (_) {
      // A hardware request is never position evidence. Normal updates continue
      // if the platform cannot supply a stationary refresh.
    }
  }

  Future<void> _retryExisting() async {
    final generation = _generation;
    final permissionRetry = _permissionLost;
    // User retry always withdraws prior cues and old acquisition votes.
    // It cannot restart the continuous loss clock or replenish automatic
    // refresh/reroute budget. Allow one explicit additional attempt at
    // replanning after the original cooldown (G68 reviewed behavior).
    _lostEvidence();
    if (_replanUsed && !_manualReplanCreditUsed) {
      _manualReplanCreditUsed = true;
      _replanUsed = false;
    }
    fix = null;
    final allowRefresh = !_manualRefreshUsed || permissionRetry;
    _permissionLost = false;
    _setHold(
      _recoveryTimedOut
          ? NavigationHoldReason.unavailable
          : NavigationHoldReason.waiting,
      forceAnnouncement: allowRefresh,
    );
    final reopen = _streamEnded || _subscription == null;
    if (!allowRefresh && !reopen) return;
    if (allowRefresh) _manualRefreshUsed = true;
    if (reopen) {
      // Reacquire a stopped subscription without inventing another explicit
      // refresh allowance after the one permitted retry has been consumed.
      await _reopenStream(generation, refresh: allowRefresh);
    } else {
      await _mode(true, refresh: true);
    }
  }

  static bool _denied(Object error) {
    final code = _failureCode(error);
    return code == 'location_denied' ||
        code == 'location_permission_changed' ||
        code == 'location_disabled';
  }

  Future<void> _reopenStream(int generation, {bool refresh = true}) async {
    if (!_valid(generation) ||
        _permissionLost ||
        _reopeningGeneration == generation) {
      return;
    }
    _reopeningGeneration = generation;
    try {
      await _listen(generation, refresh: refresh);
    } catch (error) {
      if (_valid(generation)) {
        _streamEnded = true;
        _permissionLost = _denied(error);
        _setHold(
          _permissionLost
              ? NavigationHoldReason.permission
              : NavigationHoldReason.unavailable,
        );
      }
    } finally {
      if (_reopeningGeneration == generation) _reopeningGeneration = null;
    }
  }

  Future<void> _listen(int generation, {bool refresh = false}) async {
    await _subscription?.cancel();
    if (!_valid(generation)) return;
    _streamEnded = false;
    final owned = _subscription = location.updates.listen(
      (value) {
        if (!_valid(generation) ||
            (session?.id != generation && _planningWait == null) ||
            _permissionLost) {
          return;
        }
        if (_planningWait != null) {
          _acceptPlanningFix(value);
          return;
        }
        _observeFamiliar(value);
        _update(value);
      },
      onError: (Object e) {
        if (!_valid(generation)) return;
        _permissionLost = _permissionLost || _denied(e);
        _familiar?.unavailable(permission: _permissionLost);
        fix = null;
        _lostEvidence();
        _setHold(
          _permissionLost
              ? NavigationHoldReason.permission
              : NavigationHoldReason.unavailable,
        );
        if (!_permissionLost) {
          unawaited(_mode(true));
        } else {
          _cancelPlanningWait();
          unawaited(_stopLocation());
        }
      },
      onDone: () {
        if (!_valid(generation)) return;
        _streamEnded = true;
        _familiar?.unavailable(permission: _permissionLost);
        fix = null;
        _lostEvidence();
        _setHold(
          _permissionLost
              ? NavigationHoldReason.permission
              : NavigationHoldReason.unavailable,
        );
      },
    );
    await location.start();
    if (!_valid(generation)) {
      // An older start may complete after a different trip acquired GPS.
      // Only release hardware if that later acquisition does not own it.
      if (_subscription == null || identical(_subscription, owned)) {
        await _stopLocation();
      }
      return;
    }
    if (_permissionLost || !identical(_subscription, owned)) return;
    if (!_authorized) await _mode(true, refresh: refresh);
    if (!_valid(generation) ||
        _permissionLost ||
        !identical(_subscription, owned)) {
      return;
    }
    await location.keepAwake(true);
    if (!_valid(generation) ||
        _permissionLost ||
        !identical(_subscription, owned)) {
      if (_subscription == null || identical(_subscription, owned)) {
        await location.keepAwake(false);
      }
      return;
    }
    _staleTimer?.cancel();
    _staleTimer = _periodicTimer(const Duration(seconds: 1), (_) {
      if (!_valid(generation)) return;
      _familiar?.tick(clock());
      final expired = _expiredEvidence;
      if (expired != null) _expireEvidence(expired);
      _expireTravelCourse();
      if (_cameraFacing != null && currentCameraAlignment == null) {
        _cameraFacing = null;
        _publishFacing();
      }
      _tickFacingWait();
      // Exactly one additional acquisition attempt if the source is silent.
      // Merely redelivering cached data does not reset the watchdog.
      if (state == NavigationState.locationPoor &&
          !_permissionLost &&
          (session?.id == generation || _planningWait != null)) {
        final since = _quietSince ??= clock();
        final quiet = clock() - since;
        if (quiet >= _silentRefresh && !_autoRefreshUsed) {
          _autoRefreshUsed = true;
          if (quiet < _silentRefresh * 2 && checkingLocationAgain) {
            _say(message, status: true);
            _changed();
          }
          if (_streamEnded) {
            unawaited(_reopenStream(generation));
          } else {
            unawaited(_mode(true, refresh: true));
          }
        }
        if (quiet >= _silentRefresh * 2 && !_recoveryTimedOut) {
          _recoveryTimedOut = true;
          // Keep the real diagnosis rather than reporting 'no reading' when
          // many new but imprecise readings continue to arrive.
          final reason = switch (_holdReason) {
            NavigationHoldReason.precision ||
            NavigationHoldReason.ambiguous ||
            NavigationHoldReason.offLine ||
            NavigationHoldReason.outsideProgress ||
            NavigationHoldReason.pendingTurn ||
            NavigationHoldReason.triedReplan => _holdReason!,
            _ => NavigationHoldReason.unavailable,
          };
          _setHold(reason, forceAnnouncement: true);
        } else if (_pendingHoldSpeech == _holdReason &&
            _pendingHoldSpeech != null &&
            (_lastHoldSpeech == null ||
                clock() - _lastHoldSpeech! >= const Duration(seconds: 8))) {
          _setHold(_pendingHoldSpeech!);
        }
      }
    });
  }

  Duration? _lastHoldSpeech;
  NavigationHoldReason? _pendingHoldSpeech;
  bool _recoveryTimedOut = false;
  String _holdLabel(NavigationHoldReason reason, AppLanguage lang) {
    final reasonText = _reasonText(reason, lang);
    if (!_recoveryTimedOut ||
        reason == NavigationHoldReason.permission ||
        reason == NavigationHoldReason.unavailable ||
        reason == NavigationHoldReason.triedReplan) {
      return reasonText;
    }
    return lang == AppLanguage.english
        ? '$reasonText Directions are paused. Stop and use Help if needed.'
        : '$reasonText 方向繼續暫停。請停低，需要時使用求助。';
  }

  void _setHold(NavigationHoldReason reason, {bool forceAnnouncement = false}) {
    _quietSince ??= clock();
    final wasGuiding =
        state == NavigationState.navigating || state == NavigationState.nearby;
    final previous = _holdReason;
    if (previous != reason) _pendingHoldSpeech = reason;
    state = NavigationState.locationPoor;
    _holdReason = reason;
    message = _holdLabel(reason, AppLanguage.chinese);
    final now = clock();
    if (forceAnnouncement ||
        wasGuiding ||
        (_pendingHoldSpeech == reason &&
            (reason == NavigationHoldReason.triedReplan ||
                reason == NavigationHoldReason.permission ||
                _lastHoldSpeech == null ||
                (now - _lastHoldSpeech! >= const Duration(seconds: 8))))) {
      _pendingHoldSpeech = null;
      _lastHoldSpeech = now;
      _say(message);
    }
    _changed();
  }

  /// The evidence has to consistently disagree in the same way. An ambiguous
  /// projection, stale/duplicate timestamp or imprecise fix cannot buy a replan.
  bool _qualifiesForReplan(
    RouteMatchIssue? issue,
    LocationFix f, {
    int? pendingStep,
  }) {
    if (!(issue == RouteMatchIssue.offRoute ||
        issue == RouteMatchIssue.outsideCorridor ||
        issue == RouteMatchIssue.outsideProgressWindow ||
        issue == RouteMatchIssue.progressJump ||
        issue == RouteMatchIssue.pendingTurn)) {
      _clearUnmatched();
      return false;
    }
    final last = _unmatchedFix;
    final now = f.sampledAt != null
        ? Duration(microseconds: f.sampledAt!.microsecondsSinceEpoch)
        : _sampleMono(f);
    final lastTime = last == null
        ? null
        : (last.sampledAt == null
              ? _sampleMono(last)
              : Duration(microseconds: last.sampledAt!.microsecondsSinceEpoch));
    if (last == null ||
        lastTime == null ||
        issue != _unmatchedIssue ||
        pendingStep != _unmatchedStep ||
        now - lastTime > rules.maxAge ||
        (last.sampledAt == null) != (f.sampledAt == null)) {
      _clearUnmatched();
      _unmatchedSince = now;
      _unmatchedIssue = issue;
      _unmatchedStep = pendingStep;
    } else {
      // Adjacent accuracy allowances alone can accumulate arbitrarily large
      // fictitious displacement. Check a rolling deviation-length history:
      // spend endpoint accuracy only once per interval, not at every step.
      bool plausible(LocationFix previous, Duration at) {
        final elapsed = now - at;
        return elapsed > Duration.zero &&
            _motionVetoes.permitsPair(previous, f);
      }

      if (!plausible(last, lastTime) ||
          _unmatchedMotion.any((p) => !plausible(p.fix, p.at))) {
        // The inconsistent packet itself must not seed the next interval.
        _clearUnmatched();
        return false;
      }
    }
    // Keep a bounded set of recorded motion anchors at quarter-second
    // intervals, including the one just before the 10s window. Every
    // callback is still checked against the previous measurement too.
    while (_unmatchedMotion.length > 1 &&
        now - _unmatchedMotion[1].at >= rules.deviationTime) {
      _unmatchedMotion.removeAt(0);
    }
    if (_unmatchedMotion.isEmpty ||
        now - _unmatchedMotion.last.at >= const Duration(milliseconds: 250)) {
      _unmatchedMotion.add((fix: f, at: now));
    }
    _unmatchedFix = f;
    ++_unmatchedCount;
    return _unmatchedCount >= 3 &&
        now - _unmatchedSince! >= rules.deviationTime;
  }

  bool _mutuallyConsistent(LocationFix? first, LocationFix second) {
    if (first == null ||
        !_usable(first) ||
        !_usable(second) ||
        (first.sampledAt == null) != (second.sampledAt == null)) {
      return false;
    }
    final elapsed = first.sampledAt != null
        ? second.sampledAt!.difference(first.sampledAt!)
        : _sampleMono(second) - _sampleMono(first);
    return elapsed > Duration.zero &&
        elapsed <= rules.maxAge &&
        _motionVetoes.permitsPair(first, second);
  }

  void _update(LocationFix value) {
    if (state != NavigationState.navigating &&
            state != NavigationState.nearby &&
            state != NavigationState.locationPoor ||
        progress == null) {
      return;
    }
    // A new live sample may replace the oldest arrival vote when the latest
    // vote remains fresh. With no new sample the timer withdraws the first
    // expired vote, and the getter never exposes the gap to a caller.
    final wasExplainingPostTurn = _postTurnCompanion != null;
    _expireTravelCourse();
    final wasGivingDirection = hasDirection;
    final hadGuidedBefore = _hasEverGuided;
    final expired = _expiredObservation;
    if (expired != null) _expireEvidence(expired);
    if (_permissionLost) return;
    final tracker = progress!;
    final oldPostTurn = canOfferPostTurnCompanion ? _postTurnCompanion : null;
    // Evaluate the previous verified receipt before storing the new fix.
    // Once the new fix is stored, it cannot borrow the prior direction.
    final wasAtVerifiedTurn =
        hasDirection && tracker.nextDistance == 0 && tracker.turnPrompt != null;
    final fromStep = tracker.stepIndex;
    final currentSession = session;
    final invalid = _validateIdentity(value);
    if (invalid != null) {
      // A new receipt of old data cannot replace the previously displayed
      // accuracy, renew its lease, or build a new route/entrance vote.
      if (invalid == NavigationHoldReason.precision && _timeFresh(value)) {
        fix = value;
      } else if (invalid == NavigationHoldReason.stale) {
        fix = null;
      }
      if (_authorized || _firstMatch != null) {
        _lostEvidence();
      } else {
        _withdraw();
      }
      // A poor-accuracy observation can explain the hold to the user; it
      // does not extend the lifetime of the last eligible observation.
      final noise =
          invalid == NavigationHoldReason.duplicate ||
          invalid == NavigationHoldReason.outOfOrder ||
          invalid == NavigationHoldReason.stale;
      _setHold(
        _recoveryTimedOut && noise ? NavigationHoldReason.unavailable : invalid,
        forceAnnouncement: wasExplainingPostTurn,
      );
      unawaited(_mode(true));
      return;
    }
    fix = value;
    _latestStreamObservation = value;
    // Apply the SAME acquisition and physical-evidence gate before a fix
    // can vote for a turn, a new route, arrival, replay or an indoor handoff.
    // Withdrawing route votes or changing route IDs does not erase this
    // trip's movement history. Only a real sample can restore direction.
    if (!_motionVetoes.allows(value, _motionTime(value), rules.maxAge)) {
      fix = null; // Do not geocode a physically contradictory coordinate.
      _withdraw();
      _setHold(
        NavigationHoldReason.outsideProgress,
        forceAnnouncement: wasExplainingPostTurn,
      );
      unawaited(_mode(true));
      return;
    }
    _lastMotionEligible = value;
    final update = tracker.observeForNavigation(
      value,
      clock(),
      authorized: _authorized,
      pairedWithStep: _mutuallyConsistent(_firstMatch, value)
          ? _firstStep
          : null,
    );
    final issue = update.issue;
    if (update.uncertain || issue != null) {
      final replan = _qualifiesForReplan(
        issue,
        value,
        pendingStep: update.pendingStepIndex,
      );
      _withdraw(geometry: false, clearUnmatched: false);
      if (issue == RouteMatchIssue.pendingTurn &&
          update.pendingStepIndex != null) {
        _motionVetoes.rememberConstraint(value);
        _firstMatch = value;
        _firstStep = update.pendingStepIndex;
        _firstRun = update.candidateRun;
        if (currentSession != null &&
            !replan &&
            update.pendingStepIndex == fromStep + 1 &&
            update.candidateRun != null &&
            tracker.precisePendingForwardTurn &&
            (wasAtVerifiedTurn ||
                oldPostTurn != null &&
                    identical(currentSession, oldPostTurn.session) &&
                    fromStep == oldPostTurn.fromStep &&
                    update.candidateRun == oldPostTurn.candidateRun)) {
          _postTurnCompanion = (
            session: currentSession,
            fromStep: fromStep,
            candidateRun: update.candidateRun!,
          );
        }
      }
      final reason = switch (issue) {
        RouteMatchIssue.duplicate => NavigationHoldReason.duplicate,
        RouteMatchIssue.outOfOrder => NavigationHoldReason.outOfOrder,
        RouteMatchIssue.precision => NavigationHoldReason.precision,
        RouteMatchIssue.ambiguous => NavigationHoldReason.ambiguous,
        RouteMatchIssue.progressJump ||
        RouteMatchIssue.motionInconsistent ||
        RouteMatchIssue.outsideProgressWindow =>
          NavigationHoldReason.outsideProgress,
        RouteMatchIssue.pendingTurn => NavigationHoldReason.pendingTurn,
        _ => NavigationHoldReason.offLine,
      };
      _setHold(
        _replanUsed && replan ? NavigationHoldReason.triedReplan : reason,
        forceAnnouncement:
            wasExplainingPostTurn != (_postTurnCompanion != null),
      );
      unawaited(_mode(true));
      if (replan && !_replanUsed) unawaited(_reroute(value));
      return;
    }
    _postTurnCompanion = null;
    _clearUnmatched();
    final wasNearby = state == NavigationState.nearby;
    if (wasNearby && !update.nearby) {
      _withdraw();
      _setHold(NavigationHoldReason.waiting);
      unawaited(_mode(true));
      return;
    }
    final recovering = !_authorized;
    final firstCourseVote = recovering ? _firstMatch : null;
    final firstCourseRun = recovering ? _firstRun : null;
    final firstCourseStep = recovering ? _firstStep : null;
    if (recovering) {
      final first = _firstMatch;
      if (!_mutuallyConsistent(first, value) ||
          _firstStep != (update.candidateStepIndex ?? tracker.stepIndex)) {
        _motionVetoes.rememberConstraint(value);
        _firstMatch = value;
        _firstStep = update.candidateStepIndex ?? tracker.stepIndex;
        _firstRun = update.candidateRun;
        _setHold(
          NavigationHoldReason.firstMatch,
          forceAnnouncement: wasExplainingPostTurn,
        );
        unawaited(_mode(true));
        return;
      }
      _previousWalkingFix = first;
      _motionVetoes.rememberConstraint(first!);
      _firstMatch = null;
      _firstStep = _firstRun = null;
      _authorized = true;
      _checkingReplannedRoute = false;
      _mustMatchPreview = false;
      _pendingHoldSpeech = null;
      _recoveryTimedOut = false;
      _autoRefreshUsed = false;
      _manualRefreshUsed = false;
      _manualReplanCreditUsed = false;
      _quietSince = null;
      _replanUsed = false;
      _holdReason = null;
      unawaited(_mode(false));
    } else {
      _previousWalkingFix = _lastWalkingFix;
    }
    _motionVetoes.rememberConstraint(value);
    _lastWalkingFix = value;
    state = update.nearby ? NavigationState.nearby : NavigationState.navigating;
    _updateCourse(
      value,
      firstVote: firstCourseVote,
      firstRun: firstCourseRun,
      firstStep: firstCourseStep,
    );
    if (isNearDestination) {
      _resetFacingWait();
      _stopFacingCheck();
      message = '已接近目的地，請確認入口。';
      if (!wasNearby || recovering) _say(message);
    } else if (!hasDirection) {
      // Geometry may still be reliable. This state cannot speak or display
      // a walk/turn cue or make an old queued instruction current again.
      message = facingHoldTextFor(AppLanguage.chinese);
      _facingWaitSince ??= clock();
      if (recovering || wasGivingDirection) {
        _say(message, status: !wasGivingDirection);
      }
      if (!_facingAttempted) requestFacingCheck();
    } else {
      message = '導航中。';
      if (!wasGivingDirection || recovering) {
        _say(
          nextInstruction(),
          transition: hadGuidedBefore
              ? NavigationDirectionTransition.recovered
              : NavigationDirectionTransition.first,
        );
      } else if (update.message != null) {
        _say(
          update.message == tracker.instruction
              ? nextInstruction()
              : update.message!,
        );
      }
    }
    _changed();
  }

  Future<void> _reroute(LocationFix origin) async {
    if (_replanUsed ||
        _calculating ||
        !_usable(origin) ||
        (_lastRecalculation != null &&
            clock() - _lastRecalculation! < rules.recalculateCooldown)) {
      return;
    }
    _replanUsed = true;
    _replanAttemptId++;
    _lastRecalculation = clock();
    _newGate(resetRecovery: false);
    final generation = ++_generation;
    state = NavigationState.rerouting;
    _say('可能已偏離路線，正在重新計算。');
    session = null;
    _changed();
    _shutdown = _stopLocation();
    await _shutdown;
    if (!_valid(generation)) return;
    await _calculate(true, replanOrigin: origin);
  }

  bool get isNearDestination =>
      state == NavigationState.nearby &&
      session != null &&
      hasRouteMatch &&
      entranceFixes.length == 2;

  /// Historical API: this is only permission to ask the user to confirm
  /// an arrival, NOT proof of a shop/door, or authorization to hand off.
  bool get canConfirmEntrance => isNearDestination;

  bool get canCheckRecordedEntrance =>
      destination != null &&
      canCheckRecordedEntranceAt(destination!.coordinate);
  bool canCheckRecordedEntranceAt(Coordinate entrance) =>
      isNearDestination &&
      (progress?.remaining ?? double.infinity) <= rules.linkedEntranceRadius &&
      entranceFixes.every(
        (f) =>
            f.accuracy > 0 &&
            f.accuracy <= rules.linkedEntranceAccuracy &&
            f.coordinate.distanceTo(entrance) <= rules.linkedEntranceRadius,
      );

  String nextInstruction({
    AppLanguage language = AppLanguage.chinese,
    bool automatic = false,
  }) {
    if (isNearDestination) {
      return appText('已接近目的地，請確認入口。確認入口後可結束導航。', language);
    }
    if (!hasDirection) {
      if (hasRouteMatch) return facingHoldTextFor(language);
      return appText('暫時沒有有效的下一步指示，請繼續定位或重試。', language);
    }
    final p = progress!;
    if (p.turnPromptFor(language) case final turn?) return turn;
    // Automatic speech gives the current verified guidance. Detailed trip
    // statistics are available from the screen or a deliberate request.
    if (automatic) return p.guidanceFor(language);
    return navigationNextText(
      p.guidanceFor(language),
      p.nextDistance.round(),
      p.remaining.round(),
      detailed: detailedGuidance,
      language: language,
    );
  }

  Future<String> currentPosition({
    AppLanguage language = AppLanguage.chinese,
  }) async {
    final generation = _generation;
    final episode = _episode;
    final current = fix;
    if (current == null || !hasCurrentPosition) {
      return appText('定位暫時不足，無法確認目前位置。', language);
    }
    String? address;
    try {
      address = await location
          .address(current.coordinate)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
    } catch (_) {
      /* Position remains useful without geocoding. */
    }
    if (!_valid(generation) ||
        state == NavigationState.paused ||
        state == NavigationState.failed ||
        episode != _episode ||
        !identical(fix, current) ||
        !_usable(current)) {
      return appText('定位已變更或導航已暫停，請重新查詢目前位置。', language);
    }
    return navigationPositionText(
      address: address,
      accuracy: current.accuracy.round(),
      remaining: progress == null || !hasDirection
          ? null
          : progress!.remaining.round(),
      language: language,
    );
  }

  Future<void> pause({bool background = false}) async {
    _newGate();
    ++_generation;
    _background = background;
    _calculationGeneration = null;
    final hadTask = destination != null;
    if (hadTask) {
      state = NavigationState.paused;
      message = background ? '已切到背景，導航已暫停。返回後請按繼續導航。' : '導航已暫停。';
    } else {
      state = NavigationState.idle;
      message = '搜尋已取消，可重新輸入目的地。';
    }
    announcement = null;
    announcementId++;
    _shutdown = Future.wait([
      _stopLocation(),
      routeService.cancelRoute(),
      searchService.cancelSearch(),
    ]).then((_) {});
    _changed();
    await _shutdown;
    _changed();
  }

  void foreground() {
    _background = false;
  }

  Future<void> end() async {
    _clearFamiliar();
    await pause();
    _setDestination(null);
    fix = null;
    _started = false;
    state = NavigationState.idle;
    message = '導航已結束。';
    _changed();
  }

  Future<void> _stopLocation() async {
    _cancelPlanningWait();
    _withdrawCourse();
    // If GPS stops for pause, background, failure or reroute, do not bridge
    // the unobserved segment. It can only be reviewed/saved as a draft.
    _familiar?.unavailable(permission: false);
    _recoveryRequested = false; // native stop releases this temporary mode
    _staleTimer?.cancel();
    _staleTimer = null;
    final subscription = _subscription;
    _subscription = null;
    // Detach the old listener first. Only a provider that guarantees
    // synchronous detachment and native token-isolated cancellation may
    // release an old cancellation acknowledgement asynchronously. Its real
    // hardware stop and wake-lock release are still awaited. Unknown or
    // shared-channel providers keep the strict original cancellation wait.
    final cancellation = subscription?.cancel();
    final tokenized = location is NavigationTokenizedAcquisition;
    if (tokenized && cancellation != null) {
      unawaited(
        cancellation.catchError((Object _) {
          // A late transport acknowledgement cannot revive this generation.
        }),
      );
    }
    await Future.wait([
      if (!tokenized && cancellation != null) cancellation,
      location.stop(),
      location.keepAwake(false),
    ]);
  }

  Future<void> favorite(String label) async {
    final place = destination;
    if (place == null || label.trim().isEmpty) return;
    await _saveFavorites([
      ...favorites.where((p) => !p.matchesPlace(place)),
      SavedDestination.fromPlace(place, label.trim()),
    ]);
  }

  Future<void> removeFavorite(SavedDestination p) =>
      _saveFavorites(favorites.where((v) => !v.matchesSaved(p)).toList());

  Future<void> _saveFavorites(List<SavedDestination> next) async {
    try {
      await store.save(next, recent);
      if (!_disposed) favorites = next;
    } catch (_) {
      if (!_disposed) {
        message = '地點未能儲存，請重試。';
        _say(message);
      }
    }
    _changed();
  }

  Future<void> renameFavorite(SavedDestination p, String label) async {
    if (label.trim().isEmpty) return;
    final i = favorites.indexOf(p);
    if (i < 0) return;
    favorites[i] = SavedDestination(
      provider: p.provider,
      id: p.id,
      label: label.trim(),
      savedAt: p.savedAt,
      applePlace: p.applePlace,
    );
    await _persist();
    _changed();
  }

  Future<void> clearSaved() async {
    favorites = [];
    recent = [];
    await _persist();
    _changed();
  }

  Future<void> _persist() async {
    try {
      await store.save(favorites, recent);
    } catch (_) {
      if (!_disposed) {
        message = '地點未能儲存，請重試。';
        _changed();
      }
    }
  }

  @override
  void dispose() {
    _clearFamiliar();
    _disposed = true;
    ++_generation;
    unawaited(_stopLocation());
    unawaited(routeService.cancelRoute());
    unawaited(searchService.cancelSearch());
    super.dispose();
  }
}

String destinationQuery(String transcript) => transcript
    .trim()
    .replaceFirst(RegExp(r'^(?:唔該[，,\s]*)?(?:我想去|帶我去|我要去)[，,\s]*'), '')
    .trim();
