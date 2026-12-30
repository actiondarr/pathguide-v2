import 'dart:convert';

import '../route_memory/route_localizer.dart';
import 'mall_map.dart';
import 'mall_floor_evidence.dart';

enum MallCueKind {
  seeking,
  lift,
  checkExit,
  alignmentHelp,
  recovered,
  cameraPaused,
  located,
  following,
  checking,
  prepareTurn,
  turn,
  rerouted,
  unmapped,
  lost,
  passageClosed,
  arrived,
  checkingEntrance,
  ended,
}

// These change only the explanation. They never authorize a position or action.
enum MallRecoveryStep { initial, clearCamera, retry, askCompanion }

enum MallRecoveryCandidate {
  lastAnchor,
  currentPassage,
  nextAnchor,
  adjacent,
  sameFloor,
}

enum MallHoldReason {
  floorConflict,
  similarViews,
  revisitedAnchor,
  verifiedOtherFloor,
  liftTransfer,
  rechecking,
}

typedef MallCue = ({
  MallCueKind kind,
  MallHoldReason? hold,
  String? landmark,
  MallDirection? direction,
  MallSide? side,
});

class MallObservation {
  const MallObservation({
    required this.sequence,
    required this.capturedAt,
    required this.distances,
    this.walkingSteps,
    this.stationarySample,
    this.alignedEntranceView,
    this.text = const [],
    this.negativeFloorOnly = false,
  });
  final int sequence;
  final Duration capturedAt;
  final Map<String, double> distances;
  final int? walkingSteps;
  final double? stationarySample;
  final String? alignedEntranceView;
  final List<String> text;
  // Authenticated OCR survived a failed visual comparison. This observation
  // can only revoke a conflicting cue, never establish a pose or even a vote.
  final bool negativeFloorOnly;
}

typedef _Approach = ({
  MallSegment edge,
  Duration time,
  int? steps,
  bool fromSigns,
});

/// Shared by live iPhone observations and deterministic replays. Only the
/// recorded start pose and direction-specific sequences can establish position.
class MallNavigation {
  MallNavigation(
    MallMap map, {
    required this.startId,
    String? shopId,
    this.exitId,
    this.verifyEntrance = false,
    this.requireStationaryStart = false,
  }) : _map = map,
       _shopId = shopId {
    final floor = map.anchorNode(startId)?.floorId;
    if (!map.startingApproaches.contains(startId) ||
        floor == null ||
        (shopId == null) == (exitId == null) ||
        (shopId != null && !map.shops.containsKey(shopId)) ||
        (exitId != null &&
            (!map.exits.containsKey(exitId) ||
                !map.starts.containsKey(startId) ||
                !map.shops.values.any(
                  (shop) => map.returnStarts(shop.id).contains(startId),
                ) ||
                verifyEntrance ||
                map.itineraryToExit(startId, exitId!) == null)) ||
        (_targetFloor != floor && _itinerary(startId) == null)) {
      throw ArgumentError(
        'Mall routing needs a recorded start and a verified floor connection',
      );
    }
    // Keep both floors as negative controls even when only one is expected.
    referenceIds = List.unmodifiable([
      for (final id in map.floors.keys) ...map.localizationViews(id),
    ]);
    _indexFloor(map, floor);
    _plan = _route(startId);
    _set(_plan == null ? MallCueKind.unmapped : MallCueKind.seeking);
  }

  final bool verifyEntrance, requireStationaryStart;
  MallObservation? _entryCandidate;
  MallLiftLeg? _riding;
  // Keep the last verified landing's pairing until a genuine new anchor
  // replaces it. Losing that position must go back through the full lift
  // exit proof, never the generic two-image anchor path.
  MallLiftLeg? _confirmedLanding;
  MallLiftLeg? get _activeLift =>
      _riding ?? (_requiresAnchor ? _confirmedLanding : null);
  MallObservation? _exitCandidate;
  MallObservation? _stationaryCandidate;
  bool _stationaryRecheck = false;
  // These are constraints, not a new position lease. Pausing or asking for a
  // recheck must not erase a known floor conflict or a confirmed departure.
  bool _needsFloorSign = false;
  String? _departedAnchor;
  // Keep the last issued turn's baseline through expiry and intervening
  // checking cues. It can veto reuse, never authorize forward progress.
  int? _turnOriginSteps;
  bool get _atTurn =>
      cue.kind == MallCueKind.turn ||
      (cue.kind == MallCueKind.rerouted && cue.direction != null);
  ({String anchor, String edge, String view, int? mid, int steps, Duration at})?
  _recentPassage;
  MallObservation? _passageWitness;
  // A verified walk can finish traversing its already approved passage
  // before the next camera match is available. Retain only the movement
  // measured on the first unmatched observation, not later stopped steps.
  ({
    String anchor,
    String edge,
    Duration approachAt,
    Duration stoppedAt,
    int steps,
  })?
  _stoppedAdvance;
  MallObservation? _stoppedEndWitness;
  // A repeated anchor needs a fresh stationary pair with verified facing.
  MallObservation? _anchorPoseFirst;
  MallRecoveryCandidate? _seenRecoveryCandidate;
  MallRecoveryCandidate? get recoveryCandidate => _seenRecoveryCandidate;
  Duration _observedNow = Duration.zero;
  Duration? _waitingSince;
  MallRecoveryStep recoveryStepAt(Duration now) {
    final since = _waitingSince;
    if (since == null || now < since) return MallRecoveryStep.initial;
    final waited = now - since;
    if (waited >= const Duration(seconds: 30)) {
      return MallRecoveryStep.askCompanion;
    }
    if (waited >= const Duration(seconds: 15)) return MallRecoveryStep.retry;
    if (waited >= const Duration(seconds: 7)) {
      return MallRecoveryStep.clearCamera;
    }
    return MallRecoveryStep.initial;
  }

  bool _revisiting = false;
  ({Duration time, int? steps})? _revisitIncoming;
  String? _pendingShopId;
  bool get checkingLift => _activeLift != null;
  String? get liftGroup => _activeLift?.lift.group;
  String? get liftTargetFloorId => _activeLift?.targetFloorId;
  bool get confirmedStart => _incomingId != null;
  String? get anchorId => _incomingId;
  String? get currentAnchorId => _incomingId;
  String? get pendingShopId => _pendingShopId;
  bool get requiresStationaryAnchor =>
      _stationaryRecheck ||
      (_needsFloorSign && _pendingDoor == null) ||
      (_incomingId == null &&
          requireStationaryStart &&
          !verifyEntrance &&
          !isOutward);
  // OCR is captured with the SAME usable observation as its visual match.
  // A map with no saved shop signs may nevertheless be on the wrong floor.
  bool get requiresFloorText => !_ended;
  bool rejectsFloorEvidence(Iterable<String> text) {
    if (_ended || _activeLift != null) return false;
    final floor = _map.anchorNode(_incomingId ?? startId)?.floorId;
    return floor != null &&
        MallFloorEvidence.conflicts(
          _map,
          floor,
          text,
          verifiedFloorSign: _confirmedLanding?.lift.floorSign,
        );
  }

  MallMap get effectiveMap => _map;
  MallItinerary? get itinerary => _itinerary(_incomingId ?? startId);
  void _indexFloor(MallMap map, String floor) {
    _approaches.clear();
    _ends.clear();
    _intermediates.clear();
    _signs.clear();
    for (final edge in map.segments.values.where(
      (e) => map.nodes[e.fromId]?.floorId == floor,
    )) {
      _approaches[edge.approachViewId] = edge.id;
      _ends[edge.endViewId] = edge.id;
      for (var i = 0; i < edge.intermediateViewIds.length; i++) {
        _intermediates[edge.intermediateViewIds[i]] = (edge: edge.id, index: i);
      }
    }
    for (final sign in map.signs.values.where(
      (s) => map.nodes[s.nodeId]?.floorId == floor,
    )) {
      _signs[sign.viewId] = sign;
    }
  }

  static const alignmentDelay = Duration(seconds: 12);
  static const maximumFrameAge = Duration(seconds: 2);
  static const positionValidity = Duration(seconds: 5);
  static const _approachValidity = Duration(seconds: 8);
  static const _minimumSteps = 2;

  MallMap _map;
  final String startId;
  String? _shopId;
  String? get shopId => _shopId;
  final String? exitId;
  bool get isOutward => exitId != null;
  String get _targetFloor => isOutward
      ? _map.anchorNode(_map.exits[exitId]!.arrivalSegmentId)!.floorId
      : _map.shops[shopId]!.floorId;
  String get _targetName =>
      isOutward ? _map.exitName(exitId!)! : _map.shops[shopId]!.name;
  MallSide? _side(String anchor) => _map.shops[shopId]?.entrances[anchor];
  bool _terminal(String anchor) => isOutward
      ? _map.exits[exitId]?.arrivalSegmentId == anchor
      : _side(anchor) != null;
  MallItinerary? _itinerary(String anchor, {bool includeBlocked = false}) =>
      isOutward
      ? _map.itineraryToExit(anchor, exitId!, includeBlocked: includeBlocked)
      : _map.itinerary(anchor, shopId!, includeBlocked: includeBlocked);
  List<MallSegment>? _route(String anchor, {bool includeBlocked = false}) {
    final path = _itinerary(anchor, includeBlocked: includeBlocked);
    return path?.before;
  }

  /// Fresh stationary, aligned actual outward arrival only. A gate coordinate
  /// or inward start can never authorize the transition.
  bool exitConfirmed(Duration now) {
    final seen = _lastSeenAt;
    return isOutward &&
        !_ended &&
        _atDoor &&
        !_requiresAnchor &&
        _incomingId == _map.exits[exitId]?.arrivalSegmentId &&
        _map.segments[_incomingId]?.blocked == false &&
        seen != null &&
        now >= seen &&
        now - seen <= maximumFrameAge &&
        _cue.kind == MallCueKind.arrived;
  }

  late final List<String> referenceIds;
  final _approaches = <String, String>{}, _ends = <String, String>{};
  final _intermediates = <String, ({String edge, int index})>{};
  ({String edge, int index, int? steps, Duration time})? _midProgress;
  final _signs = <String, MallSign>{};
  ({MallSign sign, Duration time, int? steps})? _signCandidate;
  String? _visibleSign;
  String? get visibleSign => _visibleSign;
  bool get hasSigns => _signs.isNotEmpty;
  String? _incomingId;
  int _lastSequence = 0;
  Duration? _seekingSince;
  Duration? _lastFrameAt, _lastSeenAt, _anchorCandidateAt;
  ({String edge, Duration time})? _recoveryEnd;
  Duration? _evidenceAfter, _signSeenAt;
  String? _lastMatchedView;
  int? _anchorSteps;
  bool _requiresAnchor = true, _ended = false;
  _Approach? _approach;
  double? _followingStationarySample;
  String? _pendingDoor;
  MallObservation? _doorCandidate;
  bool _atDoor = false;
  int? _doorSteps;
  List<MallSegment>? _plan;
  late MallCue _cue;
  MallCue get cue => _cue;

  // Reaching the lift ends the walking lease. Only the verified wait
  // frame can authorize the transfer announcement, never a walking cue.
  Duration? _liftWaitAt, _otherFloorFirstAt;
  int? _liftWaitSteps;
  ({String view, MallObservation frame})? _otherLanding;

  /// Side-effect-free check for a queued direction at the native speech
  /// publication boundary. Uses the existing position lease, not the timer.
  bool committedCueCurrentAt(MallCue expected, Duration now) {
    if (expected.hold == MallHoldReason.verifiedOtherFloor) {
      final at = _otherFloorFirstAt;
      return !_ended &&
          checkingLift &&
          _cue == expected &&
          at != null &&
          now >= at &&
          now - at <= maximumFrameAge;
    }
    if (expected.kind == MallCueKind.lift) {
      final wait = _liftWaitAt;
      return !_ended &&
          checkingLift &&
          _cue == expected &&
          wait != null &&
          now >= wait &&
          now - wait <= maximumFrameAge;
    }
    final seen = _lastSeenAt;
    return !_ended &&
        !_requiresAnchor &&
        _cue == expected &&
        seen != null &&
        now >= seen &&
        now - seen <= positionValidity &&
        (!isOutward ||
            expected.kind != MallCueKind.arrived ||
            exitConfirmed(now));
  }

  /// Original door evidence, not the time the user pressed the button. A
  /// pending action must never gain a fresh five-second window at submission.
  Duration? shopArrivalObservedAt(MallCue expected, Duration now) =>
      !isOutward &&
          _atDoor &&
          expected.kind == MallCueKind.arrived &&
          committedCueCurrentAt(expected, now)
      ? _lastSeenAt
      : null;

  MallNode? get lastConfirmed =>
      _incomingId == null ? null : _map.anchorNode(_incomingId!);
  List<MallSegment>? get plan =>
      _plan == null ? null : List.unmodifiable(_plan!);
  String? get passageToReport {
    if (_ended || _atDoor || _requiresAnchor || _lastSeenAt == null) {
      return null;
    }
    return _approach?.edge.id ?? _plan?.firstOrNull?.id;
  }

  void _set(
    MallCueKind kind, {
    MallHoldReason? hold,
    String? landmark,
    MallDirection? direction,
    MallSide? side,
  }) {
    // One transition, one current instruction for sighted, spoken and
    // screen-reader output. A withdrawn turn is not an ordinary status.
    if (kind == MallCueKind.checking &&
        (_cue.direction != null ||
            _cue.kind == MallCueKind.following ||
            _cue.hold == MallHoldReason.rechecking) &&
        hold == null) {
      hold = MallHoldReason.rechecking;
    }
    final needsHelp =
        _incomingId != null &&
        (kind == MallCueKind.lost ||
            kind == MallCueKind.seeking ||
            (kind == MallCueKind.checking &&
                hold == MallHoldReason.rechecking));
    if (needsHelp) {
      _waitingSince ??= _observedNow;
    } else {
      _waitingSince = null;
    }
    _cue = (
      kind: kind,
      hold: hold,
      landmark: landmark,
      direction: direction,
      side: side,
    );
  }

  void tick(Duration now) {
    if (_ended) return;
    if (now > _observedNow) _observedNow = now;
    if (cue.hold == MallHoldReason.verifiedOtherFloor &&
        !committedCueCurrentAt(cue, now)) {
      _otherFloorFirstAt = null;
      _set(MallCueKind.checkExit);
    }
    if (cue.kind == MallCueKind.lift && !committedCueCurrentAt(cue, now)) {
      _liftWaitAt = null;
      _set(MallCueKind.checkExit);
    }
    if (cue.kind == MallCueKind.seeking) {
      final started = _seekingSince ??= now;
      if (now - started >= alignmentDelay) {
        _set(
          _incomingId == null ? MallCueKind.alignmentHelp : MallCueKind.lost,
          landmark: lastConfirmed?.name,
        );
      }
    }
    if (_signSeenAt case final seen? when now - seen > positionValidity) {
      _visibleSign = null;
    }
    if (_approach case final approach?
        when now - approach.time > _approachValidity) {
      _clearApproach();
    }
    if (_stoppedAdvance case final stopped?
        when now - stopped.approachAt > positionValidity) {
      _clearStoppedAdvance();
    }
    final last = _lastSeenAt;
    if (last == null || now - last <= positionValidity) return;
    _evidenceAfter = last + positionValidity;
    _losePosition(
      keepCue:
          cue.kind == MallCueKind.unmapped ||
          cue.kind == MallCueKind.passageClosed,
    );
  }

  void observe(MallObservation frame, {required Duration now}) {
    tick(now);
    final lastFrame = _lastFrameAt;
    if (_ended ||
        cue.kind == MallCueKind.cameraPaused ||
        frame.sequence <= _lastSequence ||
        frame.capturedAt.isNegative ||
        frame.capturedAt > now ||
        (_evidenceAfter != null && frame.capturedAt <= _evidenceAfter!) ||
        now - frame.capturedAt > maximumFrameAge ||
        (lastFrame != null && frame.capturedAt <= lastFrame)) {
      return;
    }
    if (frame.negativeFloorOnly && !rejectsFloorEvidence(frame.text)) return;
    _lastSequence = frame.sequence;
    _lastFrameAt = frame.capturedAt;
    // The existing two-frame checks use maximumFrameAge for spacing. A
    // spaced pair is not sufficient if inference or a later version check
    // makes the FIRST witness stale by the actual decision time. The current
    // frame already passed the guard above. Discard only outdated first
    // witnesses so this frame may form a NEW pair. Keep all existing matching,
    // stationary, direction, floor, step and evidence-generation checks.
    bool expiredWitness(MallObservation? candidate) =>
        candidate != null &&
        (candidate.capturedAt > now ||
            now - candidate.capturedAt > maximumFrameAge);
    if (expiredWitness(_entryCandidate)) _entryCandidate = null;
    if (expiredWitness(_stationaryCandidate)) _stationaryCandidate = null;
    if (expiredWitness(_exitCandidate)) _exitCandidate = null;
    if (expiredWitness(_doorCandidate)) _doorCandidate = null;
    // Movement after a turn can precede the first recognised view on the
    // next passage. Keep this constraint even if the frame is unmatched,
    // incomplete or contradicts the floor. It grants no route progress.
    final origin = _turnOriginSteps;
    final turnDisplaced =
        (_atTurn || origin != null) &&
        (origin == null || origin < 0 || frame.walkingSteps != origin);
    if (turnDisplaced) {
      // Even one step or a lost/reset counter breaks the original pose.
      // Keep this restriction across camera scopes without comparing their
      // counters. A verified approach on another legal edge remains usable.
      _departedAnchor = _incomingId;
      _turnOriginSteps = null;
    }
    // Never wait for a successful visual match to act on a fresh, explicit
    // floor contradiction. During a lift ride the target and waiting floors
    // are intentionally different; its dedicated paired-exit path owns OCR.
    final anchorId = _incomingId ?? startId;
    final floor = _map.anchorNode(anchorId)?.floorId;
    if ((_activeLift == null && floor == null) ||
        rejectsFloorEvidence(frame.text)) {
      final landing = _confirmedLanding != null;
      final door = _pendingDoor;
      final terminal = _terminal(anchorId) || door != null;
      _losePosition();
      if (landing) {
        _set(MallCueKind.checkExit, hold: MallHoldReason.floorConflict);
      } else if (terminal) {
        // Remember only WHICH terminal must be checked. No old arrival,
        // walking lease, first image, facing or door-side approval survives.
        _needsFloorSign = true;
        _pendingDoor = door;
        _set(
          MallCueKind.checkingEntrance,
          landmark: _targetName,
          hold: MallHoldReason.floorConflict,
        );
      } else {
        _needsFloorSign = true;
        _stationaryRecheck = true;
        _set(
          _incomingId == null ? MallCueKind.alignmentHelp : MallCueKind.lost,
          hold: MallHoldReason.floorConflict,
        );
      }
      return;
    }
    if (referenceIds.any((id) {
      final distance = frame.distances[id];
      return distance == null || !distance.isFinite || distance < 0;
    })) {
      // A partial batch cannot lend even sign progress to a later pose.
      _requireNewAnchor();
      if (checkingLift) {
        _set(MallCueKind.checkExit);
      } else if (_incomingId != null && !requiresStationaryAnchor) {
        _set(MallCueKind.lost, landmark: lastConfirmed?.name);
      }
      return;
    }
    final (globalMatch, ambiguous) = matchViews(frame.distances, referenceIds);
    if (_activeLift case final ride?) {
      _observeExit(ride, frame, now);
      return;
    }
    // A contradiction can interrupt the pair before the terminal has
    // become the current anchor. Never use that pair to confirm a different
    // location or to clear the floor conflict without a matching floor.
    if (_needsFloorSign && _pendingDoor != null) {
      final edge = _map.segments[_pendingDoor]!;
      if (!ambiguous && !edge.blocked && globalMatch == edge.endViewId) {
        _checkDoorStop(edge, frame);
      } else {
        _doorCandidate = null;
      }
      return;
    }
    if (_requiresAnchor && _incomingId != null) {
      if (ambiguous || globalMatch != _map.anchorView(_incomingId!)) {
        _anchorPoseFirst = null;
      }
      _seenRecoveryCandidate = _classifyRecovery(globalMatch, ambiguous);
      if (_recoverStoppedEnd(frame, globalMatch, ambiguous, now)) return;
      if (_resumeObservedPassage(frame, globalMatch, ambiguous, now)) return;
      // A returned fork again needs proof of incoming direction, even if
      // the first sighting followed a contradictory sign or blank frame.
      if (_departedAnchor == _incomingId &&
          globalMatch == _map.anchorView(_incomingId!) &&
          !_revisiting &&
          _confirmedLanding == null) {
        _revisiting = true;
        _stationaryRecheck = true;
        _set(
          MallCueKind.lost,
          landmark: lastConfirmed?.name,
          hold: _needsFloorSign
              ? MallHoldReason.floorConflict
              : MallHoldReason.revisitedAnchor,
        );
      }
    }
    if (requiresStationaryAnchor) {
      _observeStationaryAnchor(frame, globalMatch, ambiguous);
      return;
    }
    // Every recorded image is a negative control, including signs,
    // intermediates and other floors. A sign cannot win a pose comparison.
    final match = _map.signs.values.any((sign) => sign.viewId == globalMatch)
        ? null
        : globalMatch;
    if (_incomingId == null && (verifyEntrance || isOutward)) {
      final view = _map.anchorView(startId)!;
      final prior = _entryCandidate;
      _entryCandidate = null;
      // An aligned pair cannot prove arrival at an entrance if a fresh
      // physical floor sign contradicts its recorded floor. OCR never
      // establishes the person's current floor by itself.
      final floor = _map.anchorNode(startId)?.floorId;
      if (floor == null ||
          MallFloorEvidence.conflicts(_map, floor, frame.text)) {
        _set(MallCueKind.alignmentHelp, hold: MallHoldReason.floorConflict);
        return;
      }
      if (ambiguous) {
        _set(MallCueKind.alignmentHelp, hold: MallHoldReason.similarViews);
        return;
      }
      if (_cue.hold != null) _set(MallCueKind.seeking);
      if (matchViews(frame.distances, referenceIds).$1 != view ||
          !_validDoorFrame(view, frame) ||
          (verifyEntrance && !_map.gates.containsKey(startId)) ||
          itinerary == null) {
        return;
      }
      _entryCandidate = frame;
      if (prior != null &&
          frame.capturedAt - prior.capturedAt <= maximumFrameAge &&
          frame.stationarySample! > prior.stationarySample! &&
          !_stepsChanged(prior.walkingSteps, frame.walkingSteps)) {
        _accept(startId, frame, first: true);
      }
      return;
    }
    if (_recoveryEnd case final witness?
        when ambiguous || _map.segments[witness.edge]?.endViewId != match) {
      _recoveryEnd = null;
    }
    final sign = _matchedSign(frame);
    final anchor = _incomingId ?? startId;
    final anchorView = _map.anchorView(anchor)!;
    _visibleSign = null;
    if (ambiguous) {
      _losePosition(keepCue: _incomingId == null);
      if (_incomingId != null) {
        _set(MallCueKind.lost, hold: MallHoldReason.similarViews);
      }
      return;
    }
    final signDistance = frame.distances[sign?.viewId];
    if (match == null ||
        (sign != null &&
            signDistance != null &&
            signDistance <= RouteLocalizer.maxDistance &&
            signDistance < frame.distances[match]! + RouteLocalizer.minGap)) {
      _doorCandidate = null;
      _anchorCandidateAt = null;
      if (_atDoor &&
          (isOutward ||
              frame.stationarySample == null ||
              _stepsChanged(_doorSteps, frame.walkingSteps))) {
        _losePosition();
      }
      // A verified passage instruction is based on its actual view. An
      // unmatched frame must not keep that instruction alive.
      if (cue.kind == MallCueKind.following) {
        _stopAfterUnmatchedWalk(
          frame,
          now,
          canRemember: globalMatch == null && sign == null,
        );
        return;
      }
      // Progress without a matching pose invalidates the previously spoken
      // direction; a shop sign or extra steps alone cannot confirm a turn.
      final cueSteps = cue.kind == MallCueKind.prepareTurn
          ? _approach?.steps
          : _anchorSteps;
      if (cue.direction != null &&
          (_motionSince(cueSteps, frame.walkingSteps) ||
              (cue.kind == MallCueKind.prepareTurn &&
                  frame.walkingSteps == null) ||
              (_atTurn && turnDisplaced))) {
        _stopAfterUnmatchedWalk(
          frame,
          now,
          canRemember: globalMatch == null && sign == null,
        );
        return;
      }
      if (sign != null) _seeSign(sign, frame);
      return;
    }

    if (_pendingDoor case final door?) {
      final edge = _map.segments[door]!;
      if (!edge.blocked && match == edge.endViewId) {
        _checkDoorStop(edge, frame);
        return;
      }
      _clearApproach();
    }

    final differentView = match != _lastMatchedView;
    _lastMatchedView = match;
    final doorSide = _side(anchor);
    if (match == anchorView) {
      if (_departedAnchor == anchor && !_stationaryRecheck) {
        // After real progress on the next leg, a new sighting of its previous
        // junction may mean a return OR just a camera turned backwards.
        // Neither allows the old walking instruction or a repeat turn.
        _losePosition();
        _stationaryRecheck = true;
        _revisiting = true;
        _set(
          MallCueKind.lost,
          hold: MallHoldReason.revisitedAnchor,
          landmark: lastConfirmed?.name,
        );
        return;
      }
      _approach = null;
      _midProgress = null;
      _signCandidate = null;
      if (_terminal(anchor) && _map.segments[anchor]?.blocked == false) {
        if (_atDoor &&
            !MallFloorEvidence.conflicts(_map, _targetFloor, frame.text) &&
            _validDoorFrame(anchorView, frame) &&
            !_stepsChanged(_doorSteps, frame.walkingSteps)) {
          _lastSeenAt = frame.capturedAt;
          return;
        }
        _atDoor = false;
        if (_doorConfirmed(anchorView, frame)) {
          _accept(anchor, frame, side: doorSide, terminal: true);
        }
      } else if (_requiresAnchor) {
        _confirmAnchor(anchor, frame, now);
      } else if (_confirmedLanding != null) {
        // Simply seeing the exit FeaturePrint while moving must neither
        // manufacture a new landing proof nor reset the walking baseline.
        // A physically stationary mismatched layout invalidates the cue.
        if (cue.kind == MallCueKind.following ||
            (frame.stationarySample != null &&
                !_validDoorFrame(anchorView, frame))) {
          _losePosition();
          _set(MallCueKind.checkExit);
        } else if (_validDoorFrame(anchorView, frame) &&
            !_stepsChanged(_anchorSteps, frame.walkingSteps)) {
          _lastSeenAt = frame.capturedAt;
        }
      } else if (_atTurn) {
        // A repeated view must never move the step baseline. Only a fresh
        // stationary pose at that same step count can renew this turn.
        if (!_validDoorFrame(anchorView, frame) ||
            _anchorSteps == null ||
            frame.walkingSteps == null) {
          _losePosition();
        } else if (_freshStationaryPassage(frame, _anchorSteps)) {
          _lastSeenAt = frame.capturedAt;
        }
      } else if (cue.kind == MallCueKind.following) {
        // A single-outlet midpoint can retain an already proved walk while
        // the user stays still, never reset its departure baseline by moving
        // the step counter against the same image.
        if (_freshStationaryPassage(frame, _anchorSteps)) {
          _lastSeenAt = frame.capturedAt;
        } else if (_motionSince(_anchorSteps, frame.walkingSteps)) {
          _losePosition();
        }
      } else {
        _lastSeenAt = frame.capturedAt;
        _anchorSteps = frame.walkingSteps;
        if (cue.kind == MallCueKind.checking ||
            cue.kind == MallCueKind.prepareTurn) {
          _atAnchor();
        }
      }
      return;
    }
    _anchorCandidateAt = null;
    if (_atDoor) {
      _losePosition();
      return;
    }
    if (_intermediates[match] case final mid?) {
      _seeIntermediate(mid, frame);
      return;
    }
    final approaching = _approaches[match];
    final edge = _map.segments[approaching ?? _ends[match]];
    if (edge == null || !_eligible(edge, anchor)) {
      if (!_requiresAnchor) _losePosition();
      return;
    }
    if (edge.blocked) {
      _requireNewAnchor();
      _set(MallCueKind.passageClosed, landmark: lastConfirmed?.name);
      return;
    }
    if (approaching != null) {
      _seeApproach(edge, frame, differentView: differentView);
    } else {
      _seeEnd(edge, frame, now);
    }
  }

  void _observeExit(MallLiftLeg ride, MallObservation frame, Duration now) {
    final lift = ride.lift;
    final exit = ride.exitId;
    final view = _map.anchorView(exit)!;
    final (match, ambiguous) = matchViews(frame.distances, referenceIds);
    final prior = _exitCandidate;
    _exitCandidate = null;
    final other = _otherLanding;
    _otherLanding = null;
    _otherFloorFirstAt = null;
    final waitView = _map.anchorView(lift.waitId);
    // Announce the recorded group and floor as a separate action only while
    // the original wait-position proof is still valid. This never renews or
    // grants a walking lease, nor claims the person boarded the lift.
    if (_cue.kind == MallCueKind.lift &&
        match != null &&
        match == waitView &&
        !ambiguous &&
        _validDoorFrame(match, frame) &&
        committedCueCurrentAt(_cue, now)) {
      final waitFloor = _map.anchorNode(lift.waitId)?.floorId;
      if (waitFloor != null &&
          !_stepsChanged(_liftWaitSteps, frame.walkingSteps) &&
          !MallFloorEvidence.conflicts(_map, waitFloor, frame.text)) {
        _set(
          MallCueKind.lift,
          hold: MallHoldReason.liftTransfer,
          landmark: lastConfirmed?.name,
        );
      } else {
        _set(MallCueKind.checkExit);
      }
      return;
    }
    // Do not infer a wrong floor from a single sign, a similar image or a
    // missing expected sign. Only recognize a separately recorded landing.
    if (match != null &&
        match != view &&
        !ambiguous &&
        _validDoorFrame(match, frame)) {
      final candidates = _map.lifts.values.where(
        (l) =>
            l.exitId != null &&
            l.floorSign != null &&
            _map.anchorView(l.exitId!) == match,
      );
      final ids = candidates.map((l) => l.exitId!).toSet();
      if (ids.length == 1) {
        final floor = _map.anchorNode(ids.single)?.floorId;
        if (floor != null &&
            floor != ride.targetFloorId &&
            candidates.every(
              (l) =>
                  MallFloorEvidence.reads(l.floorSign!, frame.text) &&
                  !MallFloorEvidence.conflicts(
                    _map,
                    floor,
                    frame.text,
                    verifiedFloorSign: l.floorSign,
                  ),
            )) {
          _otherLanding = (view: match, frame: frame);
          if (other != null &&
              other.view == match &&
              now - other.frame.capturedAt <= maximumFrameAge &&
              other.frame.stationarySample! < frame.stationarySample! &&
              !_stepsChanged(other.frame.walkingSteps, frame.walkingSteps)) {
            _otherFloorFirstAt = other.frame.capturedAt;
            _set(
              MallCueKind.checkExit,
              hold: MallHoldReason.verifiedOtherFloor,
              landmark: _map.floors[floor]!.label,
            );
            return;
          }
        }
      }
    }
    if (ambiguous || match != view || !_validDoorFrame(view, frame)) {
      if (_cue.hold == MallHoldReason.liftTransfer ||
          _cue.kind != MallCueKind.lift ||
          (match != null && match != _map.anchorView(lift.waitId))) {
        _set(MallCueKind.checkExit);
      }
      return;
    }
    if (MallFloorEvidence.conflicts(
      _map,
      ride.targetFloorId,
      frame.text,
      verifiedFloorSign: lift.floorSign,
    )) {
      _set(MallCueKind.checkExit, hold: MallHoldReason.floorConflict);
      return;
    }
    _exitCandidate = frame;
    if (prior == null ||
        frame.capturedAt - prior.capturedAt > maximumFrameAge ||
        prior.stationarySample! >= frame.stationarySample! ||
        _stepsChanged(prior.walkingSteps, frame.walkingSteps) ||
        !(MallFloorEvidence.reads(lift.floorSign!, frame.text) ||
            MallFloorEvidence.reads(lift.floorSign!, prior.text))) {
      _set(MallCueKind.checkExit);
      return;
    }
    if (_pendingShopId case final target?) {
      // Replanning from a landing still needs its complete lift proof and
      // a valid route from that exact recorded direction.
      if (_map.itinerary(exit, target) == null) {
        _set(MallCueKind.unmapped, landmark: lastConfirmed?.name);
        return;
      }
      _shopId = target;
      _pendingShopId = null;
    }
    _stationaryRecheck = false;
    _stationaryCandidate = null;
    _riding = null;
    _confirmedLanding = ride;
    _exitCandidate = null;
    _indexFloor(_map, ride.targetFloorId);
    _lastMatchedView = view;
    // A lawful exit remains verified even if a subsequently closed route
    // means no way to continue. _accept will hold directions if no path.
    final terminal = _terminal(exit) && _map.segments[exit]?.blocked == false;
    _accept(
      exit,
      frame,
      first: true,
      side: terminal ? _side(exit) : null,
      terminal: terminal,
    );
  }

  void _observeStationaryAnchor(
    MallObservation frame,
    String? match,
    bool ambiguous,
  ) {
    final anchor = _incomingId ?? startId;
    final view = _map.anchorView(anchor);
    final floor = _map.anchorNode(anchor)?.floorId;
    final prior = _stationaryCandidate;
    _stationaryCandidate = null;
    if (_revisiting) {
      final incoming = _map.segments[anchor];
      if (incoming == null ||
          incoming.blocked ||
          ambiguous ||
          _map.nodes[incoming.fromId]?.floorId != floor) {
        _revisitIncoming = null;
        return;
      }
      if (match == incoming.approachViewId) {
        // A sighting at the old junction does not establish which passage
        // the person used to return. Only the recorded direction-specific
        // approach and admission to this junction can restore that turn.
        _revisitIncoming ??= (
          time: frame.capturedAt,
          steps: frame.walkingSteps,
        );
        return;
      }
      final receipt = _revisitIncoming;
      if (match != view ||
          receipt == null ||
          frame.capturedAt - receipt.time > _approachValidity ||
          !_motionSince(receipt.steps, frame.walkingSteps)) {
        _revisitIncoming = null;
        return;
      }
    }
    if (view == null ||
        floor == null ||
        ambiguous ||
        match != view ||
        !_validDoorFrame(view, frame) ||
        MallFloorEvidence.conflicts(_map, floor, frame.text)) {
      return;
    }
    if (_needsFloorSign &&
        (prior == null ||
            !MallFloorEvidence.reads(_map.floors[floor]!.label, prior.text))) {
      if (MallFloorEvidence.reads(_map.floors[floor]!.label, frame.text)) {
        _stationaryCandidate = frame;
      }
      return;
    }
    _stationaryCandidate = frame;
    if (prior == null ||
        frame.capturedAt - prior.capturedAt > maximumFrameAge ||
        prior.stationarySample! >= frame.stationarySample! ||
        _stepsChanged(prior.walkingSteps, frame.walkingSteps)) {
      return;
    }

    // Keep the original linked-entrance gate when recovering the first pose.
    if (_incomingId == null &&
        (verifyEntrance || isOutward) &&
        ((verifyEntrance && !_map.gates.containsKey(startId)) ||
            _itinerary(anchor) == null)) {
      return;
    }
    if (_pendingShopId case final target?) {
      // Never substitute the requested destination before fresh proof of the
      // actual anchor, and a route from that exact direction on current graph.
      if (_map.itinerary(anchor, target) == null) {
        _set(MallCueKind.unmapped, landmark: lastConfirmed?.name);
        return;
      }
      _shopId = target;
      _pendingShopId = null;
    }
    _stationaryRecheck = false;
    _stationaryCandidate = null;
    _lastMatchedView = view;
    _indexFloor(_map, floor);
    final terminal =
        _terminal(anchor) && _map.segments[anchor]?.blocked == false;
    _accept(
      anchor,
      frame,
      first: _incomingId == null,
      side: terminal ? _side(anchor) : null,
      terminal: terminal,
    );
  }

  void _seeIntermediate(({String edge, int index}) mid, MallObservation frame) {
    final edge = _map.segments[mid.edge];
    final anchor = _incomingId;
    if (_requiresAnchor || anchor == null) return;
    if (edge == null ||
        edge.blocked ||
        _plan?.firstOrNull?.id != edge.id ||
        _map.turn(anchor, edge.id) == null) {
      _losePosition();
      return;
    }
    final prior = _midProgress;
    if (_approach != null ||
        (prior != null &&
            (prior.edge != mid.edge || mid.index < prior.index))) {
      _losePosition();
      return;
    }
    if (prior?.index == mid.index) {
      if (cue.kind == MallCueKind.following &&
          _freshStationaryPassage(frame, prior!.steps)) {
        _lastSeenAt = frame.capturedAt;
      }
      return;
    }
    if (!_motionSince(prior?.steps ?? _anchorSteps, frame.walkingSteps)) {
      if (_atTurn && _departedAnchor == anchor) _losePosition();
      return;
    }
    if (_isDepartureSensitive(anchor)) _departedAnchor = anchor;
    _midProgress = (
      edge: mid.edge,
      index: mid.index,
      steps: frame.walkingSteps,
      time: frame.capturedAt,
    );
    // Progress evidence only. Not a new location, approach candidate, turn,
    // or permission to arrive; the original approach/end sequence is required.
    _lastSeenAt = frame.capturedAt;
    _followingStationarySample = null;
    _rememberPassage(
      edge,
      edge.intermediateViewIds[mid.index],
      mid.index,
      frame,
    );
    _set(MallCueKind.following);
  }

  // Repeated independent stationary observations may maintain an already
  // verified passage location, not manufacture motion or a new turn.
  bool _freshStationaryPassage(MallObservation frame, int? baseline) {
    // An absent counter is not a measured unchanged counter. Revoke this
    // walking cue; a returning value alone cannot revive the old decision.
    // Existing evidence rules can recover the same passage from two aligned
    // fresh still observations. This does not change the shop-door gate.
    if (baseline == null || frame.walkingSteps == null) {
      _losePosition();
      return false;
    }
    final sample = frame.stationarySample;
    if (sample == null ||
        !sample.isFinite ||
        sample < 0 ||
        (_followingStationarySample != null &&
            sample <= _followingStationarySample!) ||
        _stepsChanged(baseline, frame.walkingSteps)) {
      return false;
    }
    _followingStationarySample = sample;
    return true;
  }

  // The entire map was compared first, including ALL competing floors. The
  // ranking only explains which kind of candidate is in view; it never
  // discards a competing match, guesses incoming direction or permits a fix.
  MallRecoveryCandidate? _classifyRecovery(String? view, bool ambiguous) {
    final anchor = _incomingId;
    if (view == null || ambiguous || anchor == null) return null;
    if (view == _map.anchorView(anchor)) {
      return MallRecoveryCandidate.lastAnchor;
    }
    final next = _plan?.firstOrNull;
    if (next != null) {
      if (view == next.approachViewId ||
          next.intermediateViewIds.contains(view)) {
        return MallRecoveryCandidate.currentPassage;
      }
      if (view == next.endViewId) return MallRecoveryCandidate.nextAnchor;
    }
    if (_map
        .outgoing(anchor)
        .any((edge) => edge.orderedViewIds.contains(view))) {
      return MallRecoveryCandidate.adjacent;
    }
    final floor = _map.anchorNode(anchor)?.floorId;
    return floor != null && _map.localizationViews(floor).contains(view)
        ? MallRecoveryCandidate.sameFloor
        : null;
  }

  // A short occlusion can interrupt an already confirmed walk. Only the
  // SAME planned passage, SAME step count and its actual recorded facing
  // are recoverable in-place. The preceding walk must still be in its
  // original 5-second validity; elapsed time never substitutes for steps.
  bool _resumeObservedPassage(
    MallObservation frame,
    String? view,
    bool ambiguous,
    Duration now,
  ) {
    final r = _recentPassage, prior = _passageWitness;
    _passageWitness = null;
    if (r == null ||
        _stationaryRecheck ||
        _pendingShopId != null ||
        _confirmedLanding != null ||
        _riding != null ||
        _needsFloorSign ||
        _revisiting ||
        r.anchor != _incomingId ||
        r.edge != _plan?.firstOrNull?.id ||
        _map.turn(r.anchor, r.edge) == null ||
        _map.segments[r.edge]?.blocked != false ||
        now < r.at ||
        now - r.at > positionValidity ||
        ambiguous ||
        view != r.view ||
        frame.walkingSteps != r.steps ||
        !_validDoorFrame(r.view, frame)) {
      return false;
    }
    _passageWitness = frame;
    if (prior == null ||
        now - prior.capturedAt > maximumFrameAge ||
        prior.stationarySample! >= frame.stationarySample!) {
      return true;
    }
    final edge = _map.segments[r.edge]!;
    _requiresAnchor = false;
    _anchorCandidateAt = null;
    _lastSeenAt = frame.capturedAt;
    _lastMatchedView = view;
    _followingStationarySample = frame.stationarySample;
    if (r.mid case final i?) {
      _midProgress = (
        edge: r.edge,
        index: i,
        steps: r.steps,
        time: frame.capturedAt,
      );
    } else {
      _approach = (
        edge: edge,
        time: frame.capturedAt,
        steps: r.steps,
        fromSigns: false,
      );
    }
    _rememberPassage(edge, r.view, r.mid, frame);
    _set(MallCueKind.following);
    return true;
  }

  void _clearStoppedAdvance() {
    _stoppedAdvance = null;
    _stoppedEndWitness = null;
  }

  bool _ordinaryEnd(MallSegment edge) =>
      !_terminal(edge.id) &&
      !_map.shops.values.any((shop) => shop.entrances.containsKey(edge.id)) &&
      !_map.exits.values.any((exit) => exit.arrivalSegmentId == edge.id) &&
      !_map.lifts.values.any(
        (lift) => lift.waitId == edge.id || lift.exitId == edge.id,
      );

  void _stopAfterUnmatchedWalk(
    MallObservation frame,
    Duration now, {
    required bool canRemember,
  }) {
    final approach = _approach,
        anchor = _incomingId,
        steps = frame.walkingSteps;
    final eligible =
        canRemember &&
        !_requiresAnchor &&
        !_stationaryRecheck &&
        !_revisiting &&
        !_needsFloorSign &&
        _confirmedLanding == null &&
        _pendingShopId == null &&
        _pendingDoor == null &&
        (cue.kind == MallCueKind.following ||
            cue.kind == MallCueKind.prepareTurn) &&
        committedCueCurrentAt(cue, now) &&
        anchor != null &&
        approach != null &&
        !approach.fromSigns &&
        _lastMatchedView == approach.edge.approachViewId &&
        _plan?.firstOrNull?.id == approach.edge.id &&
        _map.turn(anchor, approach.edge.id) != null &&
        !approach.edge.blocked &&
        _ordinaryEnd(approach.edge) &&
        now >= approach.time &&
        now - approach.time <= positionValidity &&
        frame.capturedAt > approach.time &&
        _motionSince(approach.steps, steps);
    _losePosition();
    if (!eligible) return;
    _stoppedAdvance = (
      anchor: anchor,
      edge: approach.edge.id,
      approachAt: approach.time,
      stoppedAt: frame.capturedAt,
      steps: steps!,
    );
    // The last approach is behind the user's most recently measured motion.
    // Repeating that earlier view must not revive its old unchanged steps.
    _recentPassage = null;
  }

  bool _recoverStoppedEnd(
    MallObservation frame,
    String? view,
    bool ambiguous,
    Duration now,
  ) {
    final stopped = _stoppedAdvance;
    if (stopped == null) return false;
    final edge = _map.segments[stopped.edge];
    final previous = _stoppedEndWitness;
    final valid =
        !ambiguous &&
        edge != null &&
        !edge.blocked &&
        _ordinaryEnd(edge) &&
        _incomingId == stopped.anchor &&
        _plan?.firstOrNull?.id == edge.id &&
        _map.turn(stopped.anchor, edge.id) != null &&
        !_stationaryRecheck &&
        !_revisiting &&
        !_needsFloorSign &&
        _confirmedLanding == null &&
        _pendingShopId == null &&
        now - stopped.approachAt <= positionValidity &&
        frame.capturedAt > stopped.stoppedAt &&
        frame.walkingSteps == stopped.steps &&
        view == edge.endViewId &&
        _validDoorFrame(edge.endViewId, frame);
    if (!valid) {
      _clearStoppedAdvance();
      return false;
    }
    if (previous == null) {
      _stoppedEndWitness = frame;
      return true;
    }
    _clearStoppedAdvance();
    if (now - previous.capturedAt > maximumFrameAge ||
        previous.stationarySample! >= frame.stationarySample!) {
      return true;
    }
    _accept(edge.id, frame);
    // Same straight-outlet proof as ordinary progress. Unlike the generic
    // recovery status, the listener now has an explicit walking action.
    // Recovered turn, closure, lift and arrival states remain unchanged.
    final next = _plan?.firstOrNull;
    if (cue.kind == MallCueKind.recovered &&
        next != null &&
        !next.blocked &&
        _map.turn(edge.id, next.id) == MallDirection.straight) {
      _set(MallCueKind.following);
    }
    return true;
  }

  bool _isDepartureSensitive(String? anchor) =>
      anchor != null &&
      (_map.segments.containsKey(anchor) ||
          _map.outgoing(anchor, includeBlocked: true).length > 1);

  void _rememberPassage(
    MallSegment edge,
    String view,
    int? mid,
    MallObservation frame,
  ) {
    final anchor = _incomingId, steps = frame.walkingSteps;
    if (anchor == null || steps == null) return;
    _recentPassage = (
      anchor: anchor,
      edge: edge.id,
      view: view,
      mid: mid,
      steps: steps,
      at: frame.capturedAt,
    );
  }

  // A successful visual match in the wider same-floor search is not the
  // missing incoming edge of a junction. Recover only by a legal recorded
  // transition from the last anchor. No skipping an unconfirmed turn.
  bool _eligible(MallSegment edge, String anchor) =>
      (!_requiresAnchor || _incomingId != null) &&
      _map.turn(anchor, edge.id) != null;

  void _losePosition({bool keepCue = false}) {
    _requireNewAnchor();
    if (!keepCue) _set(MallCueKind.lost, landmark: lastConfirmed?.name);
  }

  MallSign? _matchedSign(MallObservation frame) {
    final (view, ambiguous) = matchViews(frame.distances, _signs.keys);
    if (ambiguous) return null;
    final visual = _signs[view];
    String normalize(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final words = frame.text.map(normalize).toSet();
    final names = _signs.values
        .where((s) => words.contains(normalize(s.name)))
        .toList();
    if (visual != null) {
      return names.isEmpty || names.contains(visual) ? visual : null;
    }
    return names.length == 1 ? names.single : null;
  }

  void _seeSign(MallSign sign, MallObservation frame) {
    _visibleSign = sign.name;
    _signSeenAt = frame.capturedAt;
    final edge = _map.segments[sign.segmentId];
    if (edge == null ||
        edge.blocked ||
        !_eligible(edge, _incomingId ?? startId)) {
      _signCandidate = null;
      return;
    }
    final prior = _signCandidate;
    if (prior?.sign.id == sign.id) return;
    _signCandidate = (
      sign: sign,
      time: frame.capturedAt,
      steps: frame.walkingSteps,
    );
    if (_approach != null && _approach!.edge.id != edge.id) _clearApproach();
    if (prior == null || prior.sign.segmentId != edge.id) return;
    if (prior.sign.order! >= sign.order!) {
      _clearApproach();
      return;
    }
    if (frame.capturedAt - prior.time > _approachValidity ||
        !_motionSince(prior.steps, frame.walkingSteps)) {
      return;
    }
    _approach = (
      edge: edge,
      time: frame.capturedAt,
      steps: frame.walkingSteps,
      fromSigns: true,
    );
    if (!_requiresAnchor) _lastSeenAt = frame.capturedAt;
  }

  // Only the previously admitted ordinary endpoint with ONE open straight
  // continuation is eligible for the explicit action below. Never infer a
  // junction's incoming direction, a door, or a lift from a repeated view.
  bool _ordinaryStraightAnchor(String anchor) {
    final edge = _map.segments[anchor];
    final next = _plan?.firstOrNull;
    return anchor == _incomingId &&
        edge != null &&
        _ordinaryEnd(edge) &&
        !edge.blocked &&
        next != null &&
        !next.blocked &&
        _map.outgoing(anchor, includeBlocked: true).length == 1 &&
        _map.turn(anchor, next.id) == MallDirection.straight &&
        _departedAnchor != anchor &&
        !_revisiting &&
        !_needsFloorSign &&
        _confirmedLanding == null &&
        _pendingShopId == null;
  }

  void _confirmAnchor(String anchor, MallObservation frame, Duration now) {
    // Reacquiring this exact junction after a pause needs facing proof.
    // Do not block a separately observed approach to another legal branch.
    final next = _plan?.firstOrNull;
    final direction = next == null ? null : _map.turn(anchor, next.id);
    final junction =
        _incomingId == anchor &&
        direction != null &&
        _announceDirection(anchor, direction);
    if (junction || _ordinaryStraightAnchor(anchor)) {
      final view = _map.anchorView(anchor)!;
      final old = _anchorPoseFirst;
      _anchorPoseFirst = null;
      final steps = frame.walkingSteps;
      if (!_validDoorFrame(view, frame) || steps == null || steps < 0) return;
      _anchorPoseFirst = frame;
      if (old == null ||
          now - old.capturedAt > maximumFrameAge ||
          old.stationarySample! >= frame.stationarySample! ||
          old.walkingSteps != steps) {
        return;
      }
      // Two freshly bound, aligned independent still views and an unchanged
      // *new-scope* step reading establish this pose. The previous walking
      // cue, old camera counter and old time are never used as proof here.
      _anchorPoseFirst = null;
      _accept(anchor, frame);
      if (cue.kind == MallCueKind.recovered &&
          _ordinaryStraightAnchor(anchor)) {
        _set(MallCueKind.following);
      }
      return;
    }
    final prior = _anchorCandidateAt;
    // This is a NEW two-frame position decision, not the lifetime of an
    // already confirmed position. The current observation was bounded above.
    if (prior == null || now - prior > maximumFrameAge) {
      _anchorCandidateAt = frame.capturedAt;
      return;
    }
    _accept(anchor, frame, first: _incomingId == null);
  }

  void _accept(
    String anchor,
    MallObservation frame, {
    bool first = false,
    bool rerouted = false,
    MallSide? side,
    bool terminal = false,
  }) {
    _anchorPoseFirst = null;
    _clearApproach();
    _signCandidate = null;
    final recovered = !first && _requiresAnchor && _incomingId != null;
    if (_confirmedLanding?.exitId != anchor) _confirmedLanding = null;
    _needsFloorSign = false;
    _departedAnchor = null;
    _turnOriginSteps = null;
    _recentPassage = null;
    _seenRecoveryCandidate = null;
    _revisiting = false;
    _revisitIncoming = null;
    _incomingId = anchor;
    _anchorSteps = frame.walkingSteps;
    _lastSeenAt = frame.capturedAt;
    _requiresAnchor = false;
    _anchorCandidateAt = null;
    final itinerary = _itinerary(anchor);
    _plan = itinerary?.before;
    if (itinerary?.legs.firstOrNull case final MallLiftLeg ride
        when ride.lift.waitId == anchor) {
      _riding = ride;
      _requireNewAnchor();
      _liftWaitAt = frame.capturedAt;
      _liftWaitSteps = frame.walkingSteps;
      _set(MallCueKind.lift, landmark: lastConfirmed?.name);
      return;
    }
    if (side != null || terminal) {
      _atDoor = true;
      _doorSteps = frame.walkingSteps;
      _set(MallCueKind.arrived, landmark: lastConfirmed?.name, side: side);
    } else {
      _atAnchor(first: first, rerouted: rerouted, recovered: recovered);
      if (_atTurn) _turnOriginSteps = _anchorSteps;
    }
  }

  bool _announceDirection(String anchor, MallDirection direction) =>
      direction != MallDirection.straight ||
      _map.outgoing(anchor, includeBlocked: true).length > 1;

  void _atAnchor({
    bool first = false,
    bool rerouted = false,
    bool recovered = false,
  }) {
    final next = _plan?.firstOrNull;
    final direction = next == null ? null : _map.turn(_incomingId!, next.id);
    final turn =
        direction != null && _announceDirection(_incomingId!, direction)
        ? direction
        : null;
    final node = lastConfirmed?.name;
    if (next == null) {
      final blocked =
          _plan == null && _route(_incomingId!, includeBlocked: true) != null;
      _set(
        blocked ? MallCueKind.passageClosed : MallCueKind.unmapped,
        landmark: node,
      );
    } else if (rerouted) {
      _set(MallCueKind.rerouted, landmark: node, direction: direction);
    } else if (turn != null) {
      _set(MallCueKind.turn, landmark: node, direction: turn);
    } else if (recovered) {
      _set(MallCueKind.recovered, landmark: node);
    } else if (!first &&
        direction == MallDirection.straight &&
        _map.segments.containsKey(_incomingId) &&
        !next.blocked) {
      // Announcing every straight midpoint is optional. Its legal action is
      // not: the directed approach + real movement + end-view proof is fresh.
      _set(MallCueKind.following);
    } else {
      _set(first ? MallCueKind.located : MallCueKind.checking, landmark: node);
    }
  }

  void _seeApproach(
    MallSegment edge,
    MallObservation frame, {
    required bool differentView,
  }) {
    _doorCandidate = null;
    _signCandidate = null;
    final previous = _approach;
    if (!differentView && previous == null) return;
    if (!differentView &&
        !_requiresAnchor &&
        cue.kind == MallCueKind.following &&
        previous?.edge.id == edge.id &&
        _freshStationaryPassage(frame, previous!.steps)) {
      // Renew only this observed approach's time. Keep the original step
      // baseline; a subsequent end must still prove actual movement.
      _lastSeenAt = frame.capturedAt;
      _approach = (
        edge: edge,
        time: frame.capturedAt,
        steps: previous.steps,
        fromSigns: false,
      );
      return;
    }
    // A direct approach photo starts its own movement baseline. Earlier
    // progress between shop signs cannot count as walking past this photo.
    if (previous?.edge.id != edge.id ||
        previous?.fromSigns == true ||
        (previous?.steps == null && frame.walkingSteps != null)) {
      _approach = (
        edge: edge,
        time: frame.capturedAt,
        steps: frame.walkingSteps,
        fromSigns: false,
      );
    }
    // Repeated matches at the same view cannot create or extend a preview
    // just because the step count has changed.
    if (!differentView || _requiresAnchor) return;
    final approachesPlanned = _plan?.firstOrNull?.id == edge.id;
    final moved = _motionSince(_anchorSteps, frame.walkingSteps);
    final upcoming = (_plan?.length ?? 0) > 1 ? _plan![1] : null;
    final direction = upcoming == null ? null : _map.turn(edge.id, upcoming.id);
    if (moved) {
      _lastSeenAt = frame.capturedAt;
      if (_isDepartureSensitive(_incomingId)) _departedAnchor = _incomingId;
    }
    if (approachesPlanned &&
        moved &&
        direction != null &&
        _announceDirection(edge.id, direction)) {
      _set(
        MallCueKind.prepareTurn,
        landmark: _map.nodes[edge.toId]!.name,
        direction: direction,
      );
    } else if (approachesPlanned && moved) {
      _rememberPassage(edge, edge.approachViewId, null, frame);
      _followingStationarySample = null;
      _set(MallCueKind.following);
    } else if (cue.kind != MallCueKind.unmapped) {
      _set(MallCueKind.checking, landmark: lastConfirmed?.name);
    }
  }

  void _seeEnd(MallSegment edge, MallObservation frame, Duration now) {
    final approach = _approach;
    if (edge.blocked ||
        approach?.edge.id != edge.id ||
        !_motionSince(approach?.steps, frame.walkingSteps)) {
      // If the end was already visible while stationary, further counts
      // against that same view cannot make the observed sequence a walk.
      _clearApproach();
      if (!_requiresAnchor && cue.kind != MallCueKind.unmapped) {
        _set(MallCueKind.checking, landmark: lastConfirmed?.name);
      }
      return;
    }
    if (_terminal(edge.id)) {
      _checkDoorStop(edge, frame);
      return;
    }
    if (_requiresAnchor && now - approach!.time > maximumFrameAge) {
      // A verified WALK may span the existing 8-second approach window.
      // After position loss, an OLD approach cannot be the first witness
      // of a new fix. It establishes only passage order/movement. Retain
      // this fresh end view and require a second fresh match at that end.
      final prior = _recoveryEnd;
      _recoveryEnd = (edge: edge.id, time: frame.capturedAt);
      if (prior == null ||
          prior.edge != edge.id ||
          now - prior.time > maximumFrameAge) {
        return;
      }
    }
    _accept(edge.id, frame, rerouted: edge.id != _plan?.firstOrNull?.id);
  }

  void _checkDoorStop(MallSegment edge, MallObservation frame) {
    // The approach and movement established the door candidate. Once stopped,
    // the pedometer may go quiet while fresh images and inertial samples continue.
    _pendingDoor = edge.id;
    _approach = null;
    if (!_needsFloorSign) _lastSeenAt = frame.capturedAt;
    if (_doorConfirmed(edge.endViewId, frame)) {
      _accept(edge.id, frame, side: _side(edge.id), terminal: true);
    }
  }

  // The pedometer may stop reporting when the user stands still at a door.
  static bool _stepsChanged(int? earlier, int? current) =>
      earlier != null && current != null && earlier != current;

  bool _validDoorFrame(String view, MallObservation frame) =>
      frame.alignedEntranceView == view &&
      frame.stationarySample?.isFinite == true &&
      frame.stationarySample! >= 0;

  bool _doorConfirmed(String view, MallObservation frame) {
    if (MallFloorEvidence.conflicts(_map, _targetFloor, frame.text)) {
      _needsFloorSign = true;
      _doorCandidate = null;
      _atDoor = false;
      _set(
        MallCueKind.checkingEntrance,
        landmark: _targetName,
        hold: MallHoldReason.floorConflict,
      );
      return false;
    }
    // As for a stationary recheck, the first aligned frame of the
    // fresh pair must positively identify the floor after a conflict.
    final previous = _doorCandidate;
    final floorVerified =
        !_needsFloorSign ||
        (previous != null &&
            MallFloorEvidence.reads(
              _map.floors[_targetFloor]!.label,
              previous.text,
            ));
    _set(
      MallCueKind.checkingEntrance,
      landmark: _targetName,
      hold: floorVerified ? null : MallHoldReason.floorConflict,
    );
    if (!_validDoorFrame(view, frame)) {
      _doorCandidate = null;
      return false;
    }
    _doorCandidate = frame;
    return floorVerified &&
        previous != null &&
        previous.alignedEntranceView == view &&
        frame.capturedAt - previous.capturedAt <= maximumFrameAge &&
        frame.stationarySample! > previous.stationarySample! &&
        !_stepsChanged(previous.walkingSteps, frame.walkingSteps);
  }

  void recheckEntrance(Duration now) {
    tick(now);
    if (!_atDoor) return;
    _atDoor = false;
    _evidenceAfter = now;
    _doorCandidate = null;
    _set(MallCueKind.checkingEntrance, landmark: _targetName);
  }

  void cameraPaused() {
    _recentPassage = null;
    _waitingSince = null;
    _interruptCamera();
    _turnOriginSteps = null;
    _set(MallCueKind.cameraPaused, landmark: lastConfirmed?.name);
  }

  bool _sameGraph(MallMap map) {
    if (map.id != _map.id) return false;
    // A changed reference/turn/floor/door graph needs a freshly loaded map
    // and camera references. Only a passage status overlay may change here.
    String graph(MallMap value) {
      final raw = value.toMap();
      raw['segments'] = [
        for (final edge in value.segments.values)
          Map<String, Object>.from(edge.toMap())..remove('blocked'),
      ];
      return jsonEncode(raw);
    }

    return graph(_map) == graph(map);
  }

  bool beginReplan(
    MallMap latest, {
    required String destinationId,
    required Duration now,
  }) {
    final anchor = _incomingId;
    if (_ended ||
        isOutward ||
        _riding != null ||
        anchor == null ||
        !_sameGraph(latest) ||
        !latest.shops.containsKey(destinationId) ||
        latest.itinerary(anchor, destinationId) == null) {
      return false;
    }
    _map = latest;
    _pendingShopId = destinationId;
    _plan = _route(anchor);
    _beginStationaryRecheck(now);
    return true;
  }

  bool cancelReplan({required Duration now}) {
    if (_ended || isOutward || _riding != null || _incomingId == null) {
      return false;
    }
    _pendingShopId = null;
    _plan = _route(_incomingId!);
    _beginStationaryRecheck(now);
    return true;
  }

  void _beginStationaryRecheck(
    Duration? now, {
    MallCueKind cue = MallCueKind.seeking,
  }) {
    _recentPassage = null;
    _waitingSince = null;
    _evidenceAfter = now ?? _lastFrameAt;
    _stationaryRecheck = true;
    _requireNewAnchor();
    _seekingSince = now;
    _set(cue, landmark: lastConfirmed?.name);
  }

  void blockPassage(String segmentId, {Duration? now}) {
    updatePassages(_map.withPassageStatus(segmentId, blocked: true), now: now);
  }

  void updatePassages(MallMap map, {Duration? now}) {
    if (!_sameGraph(map)) {
      _requireNewAnchor();
      _set(MallCueKind.cameraPaused, landmark: lastConfirmed?.name);
      return;
    }
    if (!map.segments.values.any(
      (edge) => edge.blocked != _map.segments[edge.id]?.blocked,
    )) {
      return;
    }
    _map = map;
    _plan = _route(_incomingId ?? startId);
    if (checkingLift) {
      // Hold the active transfer; a changed closure never picks a different
      // exit while the user has not verified the actual target floor.
      _evidenceAfter = now ?? _lastFrameAt;
      _requireNewAnchor();
      _set(MallCueKind.checkExit, landmark: lastConfirmed?.name);
    } else if (_incomingId != null) {
      _beginStationaryRecheck(now, cue: MallCueKind.passageClosed);
    } else {
      _evidenceAfter = now ?? _lastFrameAt;
      _requireNewAnchor();
      _set(MallCueKind.passageClosed, landmark: lastConfirmed?.name);
    }
  }

  void seekPosition({bool restartCamera = false, Duration? now}) {
    _recentPassage = null;
    _waitingSince = null;
    if (_revisiting && _map.starts.containsKey(_incomingId)) {
      // If this junction is itself a recorded starting pose, an explicit
      // recheck may use that pose as a NEW start, never an inferred turn.
      _revisiting = false;
      _departedAnchor = null;
      _stationaryRecheck = true;
    }
    _interruptCamera();
    _evidenceAfter = now ?? _lastFrameAt;
    _seekingSince = now;
    if (restartCamera) {
      _turnOriginSteps = null;
      _lastFrameAt = null;
      _lastSequence = 0;
    }
    _set(
      checkingLift ? MallCueKind.checkExit : MallCueKind.seeking,
      landmark: lastConfirmed?.name,
    );
  }

  void end() {
    _ended = true;
    _requireNewAnchor();
    _set(MallCueKind.ended);
  }

  // A camera interruption invalidates every observation. A floor dispute
  // may retain only the identity of the already approached destination door.
  // Replanning and graph changes use _requireNewAnchor directly.
  void _interruptCamera() {
    final door = _needsFloorSign ? _pendingDoor : null;
    _requireNewAnchor();
    if (door != null &&
        _pendingShopId == null &&
        _terminal(door) &&
        _map.segments[door]?.blocked == false &&
        _map.turn(_incomingId ?? startId, door) != null) {
      _pendingDoor = door;
    }
  }

  void _requireNewAnchor() {
    _clearStoppedAdvance();
    _anchorPoseFirst = null;
    _otherLanding = null;
    _otherFloorFirstAt = null;
    _revisitIncoming = null;
    _passageWitness = null;
    _liftWaitAt = null;
    _liftWaitSteps = null;
    _entryCandidate = null;
    _exitCandidate = null;
    _stationaryCandidate = null;
    _lastSeenAt = _anchorCandidateAt = null;
    _lastMatchedView = null;
    _anchorSteps = null;
    _requiresAnchor = true;
    _atDoor = false;
    _visibleSign = null;
    _signCandidate = null;
    _clearApproach();
  }

  void _clearApproach() {
    _recoveryEnd = null;
    _approach = null;
    _midProgress = null;
    _followingStationarySample = null;
    _doorCandidate = null;
    _pendingDoor = null;
  }

  static bool _motionSince(int? earlier, int? now) =>
      earlier != null &&
      earlier >= 0 &&
      now != null &&
      now - earlier >= _minimumSteps;

  static (String?, bool) matchViews(
    Map<String, double> distances,
    Iterable<String> references,
  ) {
    String? best;
    var lowest = double.infinity, second = double.infinity;
    for (final ref in references) {
      final distance = distances[ref];
      if (distance == null || !distance.isFinite || distance < 0) {
        return (null, false);
      }
      if (distance < lowest) {
        second = lowest;
        lowest = distance;
        best = ref;
      } else if (distance < second) {
        second = distance;
      }
    }
    if (lowest > RouteLocalizer.maxDistance) return (null, false);
    if (second - lowest < RouteLocalizer.minGap) return (null, true);
    return (best, false);
  }
}
