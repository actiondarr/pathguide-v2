import 'dart:async';

import 'package:flutter/material.dart';

import '../navigation/platform_navigation.dart';
import '../navigation/navigation_models.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/recording_storage_check.dart';
import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import '../ui/guide_design.dart';
import 'mall_camera.dart';
import 'mall_guided_session.dart';
import 'mall_floor_evidence.dart';
import 'mall_gate_place_picker.dart';
import 'mall_candidate_recording.dart';
import 'mall_entrance_alignment.dart';
import 'mall_map.dart';
import 'mall_record_dialogs.dart';
import 'mall_recording.dart';
import 'mall_store.dart';
import 'mall_topology_page.dart';
import 'mall_widgets.dart';

/// Projection of the existing session; never serialized and never starts a camera.
enum _CompanionPhase {
  startingCamera,
  stoppingCamera,
  stopUnconfirmed,
  paused,
  checkStart,
  ready,
  walking,
  reviewingCandidates,
  approaching,
  endpoint,
  checkReturn,
  transfer,
  exit,
  reviewing,
  saving,
  saved,
}

class MallRecordPage extends StatefulWidget {
  const MallRecordPage({
    super.key,
    required this.settings,
    required this.recording,
    required this.store,
    this.previewBuilder,
    this.guidedSession,
    this.startImmediately = false,
    this.checkStorage,
    this.repairBaseline,
    this.repairDescription,
  });

  final AppSettings settings;
  final MallRecording recording;
  final MallStore store;
  final WidgetBuilder? previewBuilder;
  final MallGuidedSession? guidedSession;
  final MallMap? repairBaseline;
  final String? repairDescription;
  final bool startImmediately;
  final Future<void> Function()? checkStorage;

  @override
  State<MallRecordPage> createState() => _MallRecordPageState();
}

class _MallRecordPageState extends State<MallRecordPage>
    with RecordingStorageCheck<MallRecordPage> {
  @override
  Future<void> Function()? get injectedStorageCheck => widget.checkStorage;
  @override
  Future<void> checkDeviceRecordingStorage() =>
      widget.store.checkRecordingStorage();
  @override
  String storageText(String zh, String en) => t(zh, en);
  late final _camera = MallCamera()..addListener(_changed);
  bool _busy = false, _reviewing = false, _wasRunning = false;
  bool _checkpointBlocked = false, _publicationUnconfirmed = false;
  bool _savingDraft = false, _verifyingDraft = false;
  MallGuidedSession? get _guided => widget.guidedSession;
  bool get _guidedMode => _guided != null;
  MallLift? get _pendingLift {
    final waitId = _guided?.pendingLiftWaitId;
    return waitId == null
        ? null
        : draft.lifts
              .where((lift) => lift.waitId == waitId && lift.exitId == null)
              .firstOrNull;
  }

  bool get _targetFloorSelected {
    final lift = _pendingLift;
    return lift != null && draft.node(lift.waitId)?.floorId != draft.floor.id;
  }

  bool _published = false;
  String? _notice;
  MallDoorDetails? _recordedDoor;
  bool _smartSelectionPending = false, _smartCompleted = false;
  bool get _needsTopologyReview =>
      _guidedMode || _smartCompleted || draft.newIntermediateCount > 0;
  String get _destinationPhotoHint => t(
    '企喺目的地外嘅實際停靠點，保持行近時嘅方向，影入左右兩邊有分別嘅固定景物。如有人遮住通道或地標，等佢行開再拍。',
    'Stand at the actual stopping point outside the destination. Keep facing the way you approached and include distinctive fixed features on both sides. If people block the view, wait for them to move away before taking the photo.',
  );
  MallRecording get draft => widget.recording;
  AppSettings get settings => widget.settings;
  String t(String zh, String en) => mallText(settings, zh, en);

  MallCandidateBuffer? _candidates;
  Timer? _candidateTimer;
  Future<void>? _candidatePoll;
  int _candidateRun = 0;
  bool _collecting = false, _candidateReview = false;
  String? _candidateHint;
  MallRecordingImageIssue? _candidateIssue;
  final _reviewValid = ValueNotifier(false);
  // Presentation-only choice, never a GPS fix or a stored gate. The map's
  // actual gates remain the authority, including after a draft is reopened.
  final _indoorsOnlyStarts = <String>{};

  bool get _offerEntranceLink {
    final id = draft.incomingId;
    if (!_guidedMode ||
        id == null ||
        !draft.atStart ||
        draft.direction != null ||
        draft.currentOutdoorGate != null ||
        _pendingLift != null ||
        !_camera.running) {
      return false;
    }
    // A lift exit or a separately recorded store departure is not presumed
    // to be an outdoor mall entrance. The optional More action is retained.
    final node = draft.node(id);
    return node != null &&
        !draft.lifts.any((lift) => lift.exitId == id) &&
        !draft.floorShops.any(
          (shop) => shop.entrances.keys.any(
            (arrival) => draft.node(arrival)?.id == node.id,
          ),
        );
  }

  bool get _indoorsOnlyChosen => _indoorsOnlyStarts.contains(draft.incomingId);

  void _chooseIndoorsOnly() {
    final id = draft.incomingId;
    if (!_offerEntranceLink || id == null || _busy) return;
    setState(() {
      _notice = null;
      _indoorsOnlyStarts.add(id);
    });
  }

  Widget _entranceLinkCue() {
    final label = _indoorsOnlyChosen
        ? t(
            '未連接戶外入口。只可由已錄室內起點開始。',
            'No outdoor entrance linked. Start only at a recorded indoor point.',
          )
        : t(
            '想由室外導航入商場？請喺呢個入口連接戶外位置。',
            'Want outdoor navigation into this mall? Link the outdoor position at this entrance.',
          );
    final compact = _compactActions;
    final visible = compact
        ? (_indoorsOnlyChosen
              ? t('只可室內開始', 'Indoor starts only.')
              : t('由戶外入商場？', 'Link outdoors?'))
        : label;
    return Semantics(
      key: const ValueKey('guided-entrance-link-cue'),
      liveRegion: true,
      child: Text(
        visible,
        semanticsLabel: label,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  Widget _entranceLinkActions() {
    final connect = _button(
      '連接戶外入口',
      'Link outdoor entrance',
      _connectGate,
      visibleZh: '連接戶外',
      visibleEn: 'Link outdoors',
      filled: true,
    );
    if (_indoorsOnlyChosen) return connect;
    return Row(
      spacing: 8,
      children: [
        Expanded(child: connect),
        Expanded(
          child: _button(
            '只錄室內路線',
            'Record indoors only',
            _chooseIndoorsOnly,
            visibleZh: '只錄室內',
            visibleEn: 'Indoor only',
          ),
        ),
      ],
    );
  }

  bool _bound(MallCandidateBuffer buffer) =>
      mounted &&
      _pendingLift == null &&
      _camera.running &&
      buffer.generation == _camera.generation &&
      draft.id == buffer.routeId &&
      draft.baseRevision + 1 == buffer.routeVersion &&
      draft.incomingId == buffer.incomingId &&
      draft.direction == buffer.direction &&
      !draft.hasApproach;

  void _startCandidates() {
    final incoming = draft.incomingId, direction = draft.direction;
    if (_busy ||
        _pendingLift != null ||
        _collecting ||
        _candidateReview ||
        !_camera.running ||
        incoming == null ||
        direction == null ||
        draft.hasApproach) {
      return;
    }
    _candidates = MallCandidateBuffer(
      routeId: draft.id,
      routeVersion: draft.baseRevision + 1,
      generation: _camera.generation,
      incomingId: incoming,
      direction: direction,
    );
    final run = ++_candidateRun;
    setState(() {
      _notice = null;
      _collecting = true;
    });
    _scheduleCandidate(run, immediately: true);
  }

  void _scheduleCandidate(int run, {bool immediately = false}) {
    if (!mounted || !_collecting || run != _candidateRun) return;
    _candidateTimer = Timer(
      immediately ? Duration.zero : const Duration(milliseconds: 800),
      () {
        // One capture+analysis at a time. Schedule only after the old job has
        // completed; never queue a backlog or open a second camera.
        final work = _pollCandidate(run);
        _candidatePoll = work;
        unawaited(
          work.whenComplete(() {
            if (identical(_candidatePoll, work)) _candidatePoll = null;
            _scheduleCandidate(run);
          }),
        );
      },
    );
  }

  Future<void> _pollCandidate(int run) async {
    final buffer = _candidates;
    if (!mounted || !_collecting || run != _candidateRun) return;
    if (buffer == null || !_bound(buffer)) {
      _invalidateCandidates();
      if (mounted) setState(() {});
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      _invalidateCandidates();
      if (mounted) setState(() {});
      return;
    }
    final sample = await _camera.captureCandidate();
    if (!mounted || run != _candidateRun || !_collecting || !_bound(buffer)) {
      return;
    }
    if (sample != null) {
      final identicalPhoto = buffer.frames.any(
        (item) =>
            item.capture.analysis.imageSha == sample.capture.analysis.imageSha,
      );
      final kept = buffer.add(sample);
      _candidateIssue = null;
      _candidateHint = !kept && identicalPhoto
          ? t(
              '畫面同上一張重複，未加多張。',
              'This view is already held. No extra photo added.',
            )
          : null;
    } else {
      _candidateIssue = _camera.recordingImageIssue;
      _candidateHint = _imageHintFor(_candidateIssue);
    }
    // An invalid new frame is not a candidate. Previously accepted pictures
    // are historical within the same explicitly chosen directed segment;
    // review still needs a fresh current clear view before any selection.
    if (mounted) setState(() {});
  }

  // Synchronous invalidation also hides any open review immediately. The UI
  // may cancel a native request but cannot make a late reply a new candidate.
  void _invalidateCandidates() {
    ++_candidateRun;
    _candidateTimer?.cancel();
    _candidateTimer = null;
    _collecting = false;
    _candidateReview = false;
    _candidateHint = null;
    _candidateIssue = null;
    _candidates?.clear();
    _candidates = null;
    _reviewValid.value = false;
  }

  Future<void> _cancelCandidates() async {
    final work = _candidatePoll;
    _invalidateCandidates();
    await _camera.cancelCandidate();
    if (work != null) await work;
    if (mounted) setState(() {});
  }

  Future<void> _reviewCandidates({MallPointKind? arrivedAt}) async {
    final buffer = _candidates;
    if (_busy || !_collecting || buffer == null || !_bound(buffer)) return;
    final scope = _captureScope;
    final run = ++_candidateRun, work = _candidatePoll;
    _candidateTimer?.cancel();
    _candidateTimer = null;
    bool valid = false;
    await _act(() async {
      _collecting = false;
      _candidateReview = true;
      await _camera.cancelCandidate();
      if (work != null) await work;
      if (!mounted ||
          run != _candidateRun ||
          !_bound(buffer) ||
          buffer.frames.isEmpty ||
          !await _camera.candidateViewCurrent(buffer.frames.last) ||
          !mounted ||
          run != _candidateRun ||
          !_bound(buffer)) {
        _invalidateCandidates();
        _notice = t(
          '未有可覆核嘅清晰候選。請手動拍攝到達前嘅畫面。',
          'No clear candidates to review. Photograph the view ahead manually before arrival.',
        );
        return;
      }
      _reviewValid.value = true;
      valid = true;
    });
    if (!valid || !mounted || run != _candidateRun || !_bound(buffer)) return;
    final selection = await showDialog<MallCandidateSelection>(
      context: context,
      builder: (_) => _MallCandidateReviewDialog(
        settings: settings,
        buffer: buffer,
        valid: _reviewValid,
        recommend: _guidedMode,
        arrivedAt: arrivedAt,
        extraLimit: _guidedMode ? draft.remainingViews.clamp(0, 2) : 2,
      ),
    );
    if (!mounted) return;
    await _act(() async {
      if (selection == null) {
        _invalidateCandidates();
        return;
      }
      final chosen = buffer.frames
          .where((f) => identical(f.capture, selection.approach))
          .firstOrNull;
      if (run != _candidateRun ||
          !_reviewValid.value ||
          !_bound(buffer) ||
          chosen == null ||
          !selection.intermediate.every(
            (capture) =>
                buffer.frames.any((f) => identical(f.capture, capture)),
          ) ||
          ModalRoute.of(context)?.isCurrent != true ||
          !await _camera.candidateViewCurrent(buffer.frames.last) ||
          !mounted ||
          run != _candidateRun ||
          !_bound(buffer)) {
        _invalidateCandidates();
        _notice = t(
          '候選已過期。請手動拍攝到達前嘅畫面。',
          'Candidates expired. Photograph the view ahead manually before arrival.',
        );
        return;
      }
      try {
        if (!await _canApply(scope) ||
            !mounted ||
            run != _candidateRun ||
            !_bound(buffer) ||
            !_reviewValid.value ||
            !await _camera.candidateViewCurrent(buffer.frames.last) ||
            !mounted ||
            run != _candidateRun ||
            !_bound(buffer)) {
          return;
        }
        _applyCandidateSelection(selection);
      } finally {
        _invalidateCandidates();
      }
    });
  }

  bool _finishingAtLandmark = false;
  Future<void> _arrivedWithCandidates(MallPointKind kind) async {
    // This action is an explicit declaration that the companion is standing at
    // the endpoint. It never infers arrival from a candidate photo or a clock.
    if (_finishingAtLandmark ||
        !_guidedMode ||
        !_collecting ||
        _candidates?.frames.isNotEmpty != true ||
        _busy) {
      return;
    }
    final original = draft,
        session = _guided,
        generation = _camera.generation,
        origin = draft.incomingId,
        direction = draft.direction,
        floor = draft.floor.id;
    _finishingAtLandmark = true;
    try {
      await _reviewCandidates(arrivedAt: kind);
      if (!mounted ||
          !_smartSelectionPending ||
          !identical(original, draft) ||
          !identical(_guided, session) ||
          !_camera.running ||
          _camera.generation != generation ||
          draft.floor.id != floor ||
          draft.incomingId != origin ||
          draft.direction != direction ||
          !draft.hasApproach ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      // Explicit review of historical approach is complete. Now obtain a new
      // endpoint image and require the ordinary point/door confirmation.
      await _point(kind);
    } finally {
      _finishingAtLandmark = false;
    }
  }

  Future<void> _arriveAtLift({required bool automatic}) async {
    final origin = draft.incomingId;
    final floor = draft.floor.id;
    final generation = _camera.generation;
    final session = _guided;
    final recording = draft;
    if (!_guidedMode || _busy || !_camera.running) return;
    if (automatic) {
      await _arrivedWithCandidates(MallPointKind.waypoint);
    } else {
      await _point(MallPointKind.waypoint);
    }
    // Cancellation, stale images, changed camera, failed draft save or a
    // declined endpoint never open the lift workflow. The same confirmed
    // endpoint still requires the ordinary physical waiting-point check.
    if (!mounted ||
        _busy ||
        _checkpointBlocked ||
        _publicationUnconfirmed ||
        _published ||
        !_camera.running ||
        _camera.generation != generation ||
        !identical(session, _guided) ||
        !identical(recording, draft) ||
        draft.floor.id != floor ||
        draft.incomingId == origin ||
        !draft.atArrival ||
        draft.direction != null ||
        draft.lifts.any((lift) => lift.waitId == draft.incomingId) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _lift();
  }

  // Store no pictures or topology until the companion records and confirms
  // the real endpoint. Earlier confirmed images are never arrival evidence.
  void _applyCandidateSelection(MallCandidateSelection selection) {
    draft.recordSelectedApproaches(
      selection.approach,
      intermediate: selection.intermediate,
    );
    _smartSelectionPending = true;
  }

  void _changed() {
    if (!mounted) return;
    if (_wasRunning && !_camera.running) {
      _invalidateCandidates();
      unawaited(_camera.cancelCandidate());
      final unfinished = draft.direction != null;
      _recordedDoor = null;
      _smartSelectionPending = false;
      draft.interruptCapture(discardUnanchoredSigns: _guidedMode);
      if (unfinished) {
        _notice = t(
          '相機已停，已保留未完成路段嘅起點及方向，要重拍呢段。請返到已錄位置重新核實面向。',
          'Camera stopped. Start and direction retained. Recapture this passage. Return to a recorded position and verify your facing.',
        );
      }
    }
    _wasRunning = _camera.running;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    beginStorageCheck();
  }

  @override
  void recordingStorageReady() {
    if (widget.startImmediately && _guidedMode) {
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          !_camera.supported ||
          _pendingLift != null ||
          (WidgetsBinding.instance.lifecycleState != null &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed)) {
        return;
      }
      unawaited(
        _act(
          () => _camera.start(
            draft.id,
            draft.baseRevision + 1,
            monitorHealth: true,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _invalidateCandidates();
    _reviewValid.dispose();
    _camera.removeListener(_changed);
    _camera.dispose();
    super.dispose();
  }

  Future<void> _checkpoint() async {
    final session = _guided;
    if (session == null || _published) return;
    try {
      if (mounted) {
        setState(() {
          _savingDraft = true;
          _verifyingDraft = false;
        });
      }
      await session.checkpoint(
        onVerifying: () {
          if (mounted) setState(() => _verifyingDraft = true);
        },
      );
      _checkpointBlocked = false;
    } on RouteStoreFailure {
      _checkpointBlocked = true;
      await _cancelCandidates();
      if (_camera.running) await _camera.stop();
      _notice = t(
        '錄路進度未能確認儲存。請重試；未有建立正式路網。',
        'Recording progress could not be confirmed. Retry; no map has been published.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _savingDraft = false;
          _verifyingDraft = false;
        });
      }
    }
  }

  String _saveStatus() {
    if (_published) return t('正式路線已儲存', 'Published route saved');
    if (_publicationUnconfirmed) {
      return t(
        '正式儲存結果未確認，唔好重複發布',
        'Publication outcome unknown. Do not publish again.',
      );
    }
    if (_verifyingDraft) return t('正在核對草稿保存結果', 'Verifying the draft save');
    if (_savingDraft) return t('正在保存草稿', 'Saving the draft');
    if (_checkpointBlocked) {
      return t(
        '保存未確認：今次修改未能證實已儲存',
        'Draft save not confirmed: latest changes are unverified',
      );
    }
    if (draft.hasApproach || _collecting || _candidateReview) {
      return t(
        '有未保存相片，已核對步驟保留喺草稿',
        'Unsaved photos; previously confirmed steps remain in the draft',
      );
    }
    return t(
      '上次已核對步驟：草稿已保存，未發布',
      'Last confirmed steps: draft saved, not published',
    );
  }

  Future<void> _act(
    FutureOr<void> Function() action, {
    bool allowBlocked = false,
  }) async {
    if (_busy ||
        ((_checkpointBlocked || _publicationUnconfirmed) && !allowBlocked) ||
        _published) {
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on RouteStoreFailure catch (failure) {
      _notice = switch (failure.problem) {
        RouteProblem.capacity => t(
          '路網儲存空間已滿。',
          'The local mall map storage limit has been reached.',
        ),
        RouteProblem.conflict => t(
          '路網已有更新。請返回商場頁重開最新版本。',
          'This map has been updated. Reopen the latest version from the mall page.',
        ),
        _ => t('儲存未能確認，請重試。', 'Save could not be confirmed. Retry.'),
      };
    } on FormatException catch (failure) {
      _notice = switch (failure.message) {
        'Same position' => t(
          '起點同終點相同，請改揀實際終點。',
          'Choose a different end position from the start.',
        ),
        'Repeated position image' ||
        'Approach and arrival need different views' => t(
          '畫面重複。請用另一個固定地標重拍。',
          'Repeated view. Retake with a different fixed landmark.',
        ),
        'Mall reference limit' => t(
          '本樓層或商場已達參考相片上限，可以儲存已錄路段。',
          'This floor or mall has reached its reference limit. You can save recorded passages.',
        ),
        'Mall candidate limit' => t(
          '沿途候選超出本樓層或商場相片上限。請手動拍攝到達前嘅畫面，保留基本路段。',
          'Extra candidates exceed the floor or mall limit. Photograph the view ahead manually before arrival to keep the basic passage.',
        ),
        'Invalid ordered candidates' || 'Interrupted segment' => t(
          '候選及終點未能核對為同一次連續錄路。請重拍到達前嘅畫面，再拍實際到達點。',
          'Candidates and endpoint could not be verified as one continuous recording. Photograph the view before arrival and the actual endpoint again.',
        ),
        'Retake ordered passage together' => t(
          '有序路段唔可以單獨重拍一張。請重新錄製整段，原相保留。',
          'An ordered passage cannot be retaken one view at a time. Record the entire passage again; original views are retained.',
        ),
        'Verify a different floor' => t(
          '請核對實際到達嘅另一樓層，未有建立接駁。',
          'Verify a different actual floor. No connection was created.',
        ),
        'Check the shop name and unit' => t(
          '請核對目的地名稱。同層同名目的地要填舖號或者附近路標。',
          'Check the destination name. Add a unit number or nearby landmark if another destination on this floor has the same name.',
        ),
        _ => t(
          '請核對位置，對準有分別嘅畫面再拍。',
          'Check the position and capture a different view.',
        ),
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  (String, String?, MallDirection?, MallPointKind)? _retryWordsFor;
  MallPointWords? _retryWords;

  String? _suggestPointName(MallPointKind kind, {MallLift? lift}) {
    if (!_guidedMode || kind == MallPointKind.door) return null;
    final label = draft.floor.label;
    final stem = lift != null
        ? t('$label${lift.group}升降機出口', '$label ${lift.group} lift exit')
        : kind == MallPointKind.start
        ? t('$label入口', '$label entrance ')
        : t('$label分叉', '$label junction ');
    final existing = draft.floorNodes.map((n) => n.name).toSet();
    var n = 1;
    while (existing.contains('$stem$n')) {
      n++;
    }
    return '$stem$n';
  }

  /// Snapshot the actual active recorder and the evidence-bearing step.
  /// This never restores a location after backgrounding or exchanging maps.
  Object get _captureScope => (
    draft,
    _guided,
    _guided?.entry.revision,
    _camera.generation,
    draft.floor.id,
    draft.incomingId,
    draft.direction,
    draft.hasApproach,
    _guided?.pendingLiftWaitId,
  );
  Future<bool> _canApply(Object token) async {
    bool live() =>
        mounted &&
        !_published &&
        ModalRoute.of(context)?.isCurrent == true &&
        _camera.running &&
        _captureScope == token;
    if (!live()) return false;
    await _guided?.verifyBase();
    return live();
  }

  Future<void> _point(MallPointKind kind) async {
    if (_busy || !_camera.running) return;
    final scope = (draft.floor.id, draft.incomingId, draft.direction, kind);
    final generation = _camera.generation;
    final token = _captureScope;
    MallCapture? captured;
    await _act(() async {
      final image = await _takePhoto(text: true);
      if (image == null || !mounted) return;
      if (kind == MallPointKind.door) {
        final layout = await MallEntranceAlignment.decode(image.frame.bytes);
        if (!mounted || !_camera.running || !draft.hasApproach) return;
        if (!layout.matches(layout)) {
          _notice = t(
            '呢張相未能分辨左右。$_destinationPhotoHint',
            'This photo cannot distinguish left from right. $_destinationPhotoHint',
          );
          return;
        }
      }
      captured = image;
    });
    final image = captured;
    if (!mounted ||
        image == null ||
        _camera.generation != generation ||
        !_camera.running ||
        (draft.floor.id, draft.incomingId, draft.direction, kind) != scope) {
      return;
    }
    final from = draft.incomingId;
    final values = await showDialog<MallPointEntry>(
      context: context,
      builder: (context) => MallPointDialog(
        settings: settings,
        kind: kind,
        doorsToReview: draft.doorsToReview,
        nodes: draft.floorNodes.toList(),
        shops: draft.floorShops.toList(),
        photoLabels: image.recognizedLabels,
        guidedDoorSide: _guidedMode,
        guidedFloor: _guidedMode ? draft.floor.label : null,
        guidedOrigin: _guidedMode && from != null
            ? draft.node(from)?.name
            : null,
        suggestFirstLabel: !_guidedMode,
        confirmDoorOnSide: _finishingAtLandmark && kind == MallPointKind.door,
        fallbackName: _suggestPointName(kind),
        previousWords: _retryWordsFor == scope ? _retryWords : null,
        nearbySignLabels: kind == MallPointKind.door
            ? draft.currentPassageSignLabels.toSet().toList()
            : const [],
      ),
    );
    if (!mounted || values == null) return;
    await _act(() async {
      if (_guidedMode && !await _canApply(token)) {
        _retryWordsFor = scope;
        _retryWords = (
          name: values.name,
          detail: values.door?.detail ?? '',
          aliases: values.door?.aliases.join(', ') ?? '',
        );
        _notice = kind == MallPointKind.start
            ? t(
                '相機或位置已變，呢個起點未記低。請返到現場重拍。',
                'The camera or place changed. This start was not recorded. Return and retake the photo.',
              )
            : t(
                '相機或位置已變。今次未記低終點。返回同一起點重拍這段，可再用已輸入的文字。',
                'The camera or place changed. The endpoint was not recorded. Return to the same start and recapture this passage to reuse your text.',
              );
        return;
      }
      if (kind == MallPointKind.start) {
        if (_guidedMode &&
            (!_camera.running ||
                _camera.generation != generation ||
                (draft.floor.id, draft.incomingId, draft.direction, kind) !=
                    scope)) {
          _retryWordsFor = scope;
          _retryWords = (name: values.name, detail: '', aliases: '');
          _notice = t(
            '相機或位置已變，呢個起點未記低。請返到現場重拍。',
            'The camera or place changed. This start was not recorded. Return and retake the photo.',
          );
          return;
        }
        draft.recordStart(
          name: values.name,
          facing: mallStartFacing(settings, values.facing),
          capture: image,
          existingNodeId: values.existingNodeId,
        );
        _recordedDoor = null;
        if (!_camera.running) {
          draft.interruptCapture(discardUnanchoredSigns: _guidedMode);
          _notice = t(
            '起點已記低。開返相機後，可以由已錄位置繼續。',
            'The start is recorded. Reopen the camera to continue from the recorded position.',
          );
        }
      } else {
        if (!_camera.running ||
            _camera.generation != generation ||
            !draft.hasApproach ||
            (draft.floor.id, draft.incomingId, draft.direction, kind) !=
                scope) {
          _retryWordsFor = scope;
          _retryWords = (
            name: values.name,
            detail: values.door?.detail ?? '',
            aliases: values.door?.aliases.join(', ') ?? '',
          );
          _notice = t(
            '相機已中斷。今次未記低終點。返回同一起點重拍這段，可再用已輸入的文字。',
            'Camera interrupted. The endpoint was not recorded. Return to the same start and recapture this passage to reuse your text.',
          );
          return;
        }
        draft.finishSegment(
          name: values.name,
          capture: image,
          existingNodeId: values.existingNodeId,
          door: values.door,
        );
        _smartCompleted = _smartCompleted || _smartSelectionPending;
        _smartSelectionPending = false;
        _recordedDoor = values.door;
        _retryWords = null;
        _retryWordsFor = null;
      }
      await _checkpoint();
    });
  }

  String? get _imageHint => _imageHintFor(_camera.recordingImageIssue);
  String? _imageHintFor(MallRecordingImageIssue? issue) => switch (issue) {
    MallRecordingImageIssue.deviation => t(
      '手機未直放，請直放胸前。',
      'Phone tilted. Hold it upright.',
    ),
    MallRecordingImageIssue.shake => t(
      '鏡頭晃動，請企定再影。',
      'Camera moving. Stand still and try again.',
    ),
    MallRecordingImageIssue.unavailable => t(
      '未能核對鏡頭狀態。請企定再試。',
      'Camera status could not be checked. Stand still and retry.',
    ),
    MallRecordingImageIssue.dark => t(
      '畫面太暗。請對準光線充足嘅固定位置。',
      'The view is too dark. Aim at a well-lit fixed place.',
    ),
    MallRecordingImageIssue.bright => t(
      '畫面太光。避開直射燈光再拍。',
      'The view is too bright. Turn away from glare and retake.',
    ),
    MallRecordingImageIssue.lowDetail => t(
      '畫面細節太少。請對準清楚嘅固定地標。',
      'Too little detail. Aim at a distinct fixed landmark.',
    ),
    MallRecordingImageIssue.stale => t(
      '畫面已過期，請企定，重新拍攝。',
      'The view is too old. Stand still and retake.',
    ),
    MallRecordingImageIssue.changed => t(
      '鏡頭畫面已變，請企定再試。',
      'The camera view changed. Stand still and retry.',
    ),
    MallRecordingImageIssue.analysis => t(
      '相片未完成核對，未有保存。請再拍。',
      'The photo could not be checked. Nothing was saved. Retake it.',
    ),
    MallRecordingImageIssue.noFrame => t(
      '未收到即時畫面。請檢查相機後再拍。',
      'No live frame. Check the camera and retake.',
    ),
    null => null,
  };

  // A compact action cue remains above the fixed dock. Use the full actual
  // reason for screen readers; do not announce a generic duplicate every
  // frame or pretend the existing luma check recognizes blur/occlusion.
  Widget _candidateQualityCue(MallRecordingImageIssue issue) {
    final narrowLarge =
        MediaQuery.sizeOf(context).width < 360 &&
        MediaQuery.textScalerOf(context).scale(16) > 22;
    final short = switch (issue) {
      MallRecordingImageIssue.deviation => t(
        '手機直放再影',
        narrowLarge ? 'Upright.' : 'Hold upright.',
      ),
      MallRecordingImageIssue.shake ||
      MallRecordingImageIssue.changed ||
      MallRecordingImageIssue.stale ||
      MallRecordingImageIssue.unavailable => t(
        '企定再試',
        narrowLarge ? 'Stop.' : 'Stand still.',
      ),
      MallRecordingImageIssue.dark => t(
        '改善光線',
        narrowLarge ? 'Too dark' : 'Improve light.',
      ),
      MallRecordingImageIssue.bright => t(
        '避開強光',
        narrowLarge ? 'Bright.' : 'Avoid glare.',
      ),
      MallRecordingImageIssue.lowDetail => t(
        '對準固定地標',
        narrowLarge ? 'Landmark' : 'Aim at landmark.',
      ),
      MallRecordingImageIssue.analysis => t(
        '重新拍攝',
        narrowLarge ? 'Retake.' : 'Retake photo.',
      ),
      MallRecordingImageIssue.noFrame => t(
        '檢查相機',
        narrowLarge ? 'Camera?' : 'Check camera.',
      ),
    };
    return Semantics(
      key: const ValueKey('guided-recording-quality'),
      liveRegion: true,
      child: Text(
        short,
        semanticsLabel: _imageHintFor(issue),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  Future<MallCapture?> _takePhoto({bool text = false}) async {
    final result = await _camera.photograph(includeText: text);
    if (result == null && mounted && _notice == null) {
      _notice = _camera.running
          ? _imageHint ??
                t(
                  '未影到清楚畫面。企定同對準清楚景物，再拍一次。',
                  'No usable image. Stand still, face a clear feature and try again.',
                )
          : t(
              '相機已停，請開返相機再拍。',
              'The camera stopped. Reopen it to take the photo.',
            );
    }
    return result;
  }

  /// Only a physically checked return can become the next recording origin.
  /// List selection and looking at a historical photo do not change the draft.
  Future<bool> _verifyReturn(String value) async {
    final original = draft;
    final session = _guided;
    final floor = draft.floor.id, incoming = draft.incomingId;
    final generation = _camera.generation;
    final revision = session?.entry.revision;
    final image = draft.returnReference(value);
    final target = draft.node(value);
    final approach = draft.approaches[value];
    if (target == null || approach == null || image == null || image.isEmpty) {
      return false;
    }
    bool current() =>
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(original, draft) &&
        identical(_guided, session) &&
        _camera.running &&
        _camera.generation == generation &&
        draft.floor.id == floor &&
        draft.incomingId == incoming &&
        draft.direction == null &&
        _pendingLift == null &&
        _guided?.entry.revision == revision &&
        draft.approaches[value] == approach &&
        identical(image, draft.returnReference(value));
    void interrupted() {
      if (mounted) {
        setState(
          () => _notice = t(
            '錄路位置、相機或路線版本已變更。請重新核對，未有接駁新路段。',
            'The recording position, camera or map version changed. Check again; no passage was connected.',
          ),
        );
      }
    }

    if (!current()) {
      interrupted();
      return false;
    }
    // Only offer a comparison when the authenticated reference actually
    // decodes. A non-empty byte array does not guarantee a visible photo.
    var failed = false;
    await precacheImage(
      MemoryImage(image),
      context,
      onError: (error, stack) => failed = true,
    );
    if (!mounted || !current()) {
      interrupted();
      return false;
    }
    if (failed) {
      setState(
        () => _notice = t(
          '開唔到原相，未能核對位置。請揀其他已錄位置。',
          'Cannot open the reference photo. Choose another recorded position.',
        ),
      );
      return false;
    }
    // Keep the original target and both explicit confirmations on one modal
    // route. Step one never changes the record or confirms the current pose.
    var checking = false;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          final heading = checking
              ? t('核對現場位置及面向', 'Check your position and facing')
              : t('返回已錄位置', 'Return to the recorded position');
          final place = '${draft.floor.label} · ${target.name}';
          // Reset the scroll offset at each decision. Keep the reference and
          // the full instructions before the actions at any text scale.
          return Dialog(
            key: ValueKey(
              checking ? 'mall-return-confirm' : 'mall-return-target',
            ),
            insetPadding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Image.memory(
                    image,
                    height: 144,
                    fit: BoxFit.contain,
                    semanticLabel: t(
                      '原本錄製嘅位置及面向',
                      'Recorded position and facing direction',
                    ),
                  ),
                  Semantics(
                    header: true,
                    namesRoute: true,
                    child: Text(
                      '$heading\n$place',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    approach.isStart
                        ? approach.label
                        : t(
                            '原本由${approach.label}行過嚟',
                            'Originally approached from ${approach.label}',
                          ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      checking
                          ? t(
                              '對照現場：係咪同一樓層、同一位置，而且面向相片所示方向？呢個係由你親自核對，唔係自動定位。',
                              'Compare the scene with the photo. Are the floor, place and facing the same? This is your check, not automatic positioning.',
                            )
                          : t(
                              '請先行返相片所示嘅位置，再面向相同方向。揀位置唔代表已到達。',
                              'Return to the place in the photo and face the same way. Selecting it does not confirm arrival.',
                            ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => Navigator.pop(
                      context,
                      checking ? 'unsure' : 'reselect',
                    ),
                    child: Text(
                      checking
                          ? t('未能確定', 'Not sure')
                          : t('選擇其他位置', 'Choose another position'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () {
                      if (checking) {
                        Navigator.pop(context, 'verified-on-site');
                      } else {
                        refresh(() => checking = true);
                      }
                    },
                    child: Text(
                      checking
                          ? t(
                              '位置及面向相同，繼續',
                              'Same position and facing, continue',
                            )
                          : t('我已到達，開始核對', 'I’m here, check position'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result != 'verified-on-site') {
      _returnReselect = result == 'reselect';
      return false;
    }
    if (!mounted || !current()) {
      interrupted();
      return false;
    }
    try {
      if (session != null) await session.verifyBase();
      if (!current()) {
        interrupted();
        return false;
      }
      // A clear current frame checks the camera only. It is never a claim
      // that an image matcher localized the companion or recognized a floor.
      final checkedAt = _camera.now;
      final live = await _camera.captureCandidate();
      if (!current()) {
        interrupted();
        return false;
      }
      if (live == null ||
          !await _camera.candidateViewCurrent(live) ||
          !current()) {
        if (mounted) {
          setState(
            () => _notice = t(
              '未能取得清楚嘅即時畫面。企定再核對，未有接駁新路段。',
              'No clear current view. Stand still and check again; no passage was connected.',
            ),
          );
        }
        return false;
      }
      if (session != null) await session.verifyBase();
      final ageMs = (live.capture.frame.observation['ageMs'] as num).toDouble();
      if (!current() ||
          !await _camera.observationStillCurrent(
            live.capture.frame,
            checkedAt - Duration(microseconds: (ageMs * 1000).ceil()),
          ) ||
          !current()) {
        interrupted();
        return false;
      }
      return true;
    } on RouteStoreFailure {
      interrupted();
      return false;
    }
  }

  bool _returnActive = false, _returnReselect = false;
  Future<void> _continueFrom({String? excludeApproachId}) async {
    final generation = _camera.generation,
        floorId = draft.floor.id,
        incoming = draft.incomingId;
    if (_busy || _returnActive || !_camera.running || draft.direction != null) {
      return;
    }
    _returnActive = true;
    try {
      do {
        if (!mounted) return;
        _returnReselect = false;
        final value = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(t('揀要返回嘅已錄位置', 'Choose where to return')),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Text(
                  t(
                    '選擇位置唔會自動定位。返到現場後，另外核對位置及面向。',
                    'Selecting a position does not locate you automatically. Verify the place and facing after you get there.',
                  ),
                ),
              ),
              for (final entry in draft.approaches.entries)
                if (entry.key != excludeApproachId)
                  Builder(
                    builder: (context) {
                      final original = draft.returnReference(entry.key);
                      final shopNames = draft.floorShops
                          .where(
                            (shop) => shop.entrances.containsKey(entry.key),
                          )
                          .map((s) => s.name)
                          .join('、');
                      return SimpleDialogOption(
                        onPressed: original == null
                            ? null
                            : () => Navigator.pop(context, entry.key),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.value.isStart
                                    ? '${draft.node(entry.key)!.name}，${entry.value.label}'
                                    : t(
                                        '${draft.node(entry.key)!.name}，由${entry.value.label}行過嚟嘅方向',
                                        '${draft.node(entry.key)!.name}, facing as you approach from ${entry.value.label}',
                                      ),
                              ),
                              Text(
                                [
                                  draft.floor.label,
                                  if (shopNames.isNotEmpty) shopNames,
                                  original == null
                                      ? t(
                                          '冇原相，唔可以用呢個位置',
                                          'Original photo missing; unavailable',
                                        )
                                      : t(
                                          '選擇後可核對原相',
                                          'Select to inspect original photo',
                                        ),
                                ].join(' · '),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('取消', 'Cancel')),
              ),
            ],
          ),
        );
        if (!mounted ||
            value == null ||
            !_camera.running ||
            generation != _camera.generation ||
            floorId != draft.floor.id ||
            incoming != draft.incomingId ||
            draft.direction != null ||
            _pendingLift != null) {
          return;
        }
        if (!await _verifyReturn(value)) {
          if (_returnReselect && mounted && _camera.generation == generation) {
            continue;
          }
          return;
        }
        if (!mounted || !_camera.running || generation != _camera.generation) {
          return;
        }
        await _act(() {
          draft.continueFrom(value);
          _smartSelectionPending = false;
          _recordedDoor = null;
        });
        return;
      } while (_returnReselect);
    } finally {
      _returnActive = false;
    }
  }

  Future<void> _photographSign() async {
    MallSignDraft? recorded;
    final token = _captureScope;
    await _act(() async {
      final image = await _takePhoto(text: true);
      if (image != null && mounted && await _canApply(token)) {
        recorded = draft.recordSign(image);
        await _checkpoint();
      }
    });
    final sign = recorded;
    if (!mounted || sign == null || _checkpointBlocked) return;
    final namingScope = _captureScope;
    final name = await _askSignName(sign, duringRecording: true);
    if (!mounted) return;
    await _act(() async {
      if (name != null) {
        if (!await _canApply(namingScope)) return;
        draft.confirmSignName(sign.id, name);
        await _checkpoint();
      }
      if (_checkpointBlocked) return;
      if (_camera.running) {
        _notice = _guidedMode && draft.direction != null
            ? t(
                '店招暫存，完成本段後先會保留。',
                'Sign held temporarily; retained when this passage is completed.',
              )
            : name == null
            ? t('店招已記低，可以喺儲存前覆核。', 'Sign recorded for review before saving.')
            : t('已記低店招「$name」。', 'Recorded the sign “$name”.');
      }
    });
  }

  Future<String?> _askSignName(
    MallSignDraft sign, {
    bool duringRecording = false,
  }) => showDialog<String>(
    context: context,
    builder: (_) => MallSignNameDialog(
      settings: settings,
      sign: sign,
      duringRecording: duringRecording,
    ),
  );

  Future<void> _reviewSign(MallSignDraft sign) async {
    final original = draft,
        session = _guided,
        revision = _guided?.entry.revision;
    final name = await _askSignName(sign);
    bool current() =>
        mounted &&
        !_published &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(draft, original) &&
        identical(_guided, session) &&
        _guided?.entry.revision == revision &&
        draft.pendingSigns.contains(sign);
    if (mounted && name != null) {
      await _act(() async {
        if (!current()) return;
        await session?.verifyBase();
        if (!current()) return;
        draft.reviewSign(sign.id, name);
        await _checkpoint();
      });
    }
  }

  Future<void> _connect() async {
    final scope = _captureScope;
    final incoming = draft.incomingId;
    final choice = await showDialog<(String, MallDirection)>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(
          t('面向已核實來向，揀現場出口', 'Face the verified direction and choose the exit'),
        ),
        children: [
          for (final edge in draft.connectionsToVerify)
            for (final (direction, _, _) in mallDirectionButtons)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, (edge.id, direction)),
                child: Text(
                  t(
                    '${mallDirection(settings, direction)}，接往 ${draft.node(edge.id)!.name}',
                    '${mallDirection(settings, direction)} to ${draft.node(edge.id)!.name}',
                  ),
                ),
              ),
        ],
      ),
    );
    if (!mounted ||
        !_camera.running ||
        incoming != draft.incomingId ||
        choice == null) {
      return;
    }
    await _act(() async {
      if (!await _canApply(scope) ||
          !draft.connectionsToVerify.any((edge) => edge.id == choice.$1)) {
        return;
      }
      draft.verifyConnection(choice.$1, choice.$2);
      await _checkpoint();
    });
  }

  Widget _button(
    String zh,
    String en,
    VoidCallback? action, {
    bool filled = false,
    String? visibleZh,
    String? visibleEn,
  }) {
    final label = t(zh, en);
    final compact = _compactActions;
    final visible = visibleZh != null || visibleEn != null
        ? t(visibleZh ?? zh, visibleEn ?? en)
        : compact && settings.language == AppLanguage.english
        ? switch (en) {
            'Capture fixed position or junction' => 'Fixed point / junction',
            'Capture destination entrance' => 'Destination entrance',
            'Photograph the view before arrival'
                when _guidedMode && _collecting =>
              'Take photo',
            'Photograph the view before arrival' => 'Before-arrival photo',
            'At the junction or landmark' => 'At junction',
            'At the shop entrance' => 'At shop',
            'At the lift waiting point' => 'At lift',
            'Capture lift waiting point' => 'Lift waiting photo',
            'Start automatic capture along route' => 'Auto capture',
            'Stop capture and choose route photos' => 'Choose photos',
            'Keep start and direction, review route' => 'Keep draft & review',
            'Continue recording from here' when _guidedMode => 'From here',
            'Continue recording from here' => 'Continue here',
            'Finish recording and review route' when _guidedMode => 'Review',
            'Finish recording and review route' => 'Review route',
            'Start recording camera' => 'Start camera',
            'Confirm arrival on another floor' when _guidedMode =>
              'Confirm floor',
            'Start exit recording camera' when _guidedMode => 'Exit camera',
            'Capture lift exit' when _guidedMode => 'Exit photo',
            'Cancel lift connection' when _guidedMode => 'Cancel lift',
            'Finish recording and review unpaired lift' when _guidedMode =>
              'Review map',
            'Retry stopping camera' when _guidedMode => 'Retry stop',
            'Resume unpaired lift' when _guidedMode => 'Resume lift',
            'Change actual floor reached' when _guidedMode => 'Change floor',
            'Continue after reaching a recorded position' when _guidedMode =>
              'Saved point',
            'Continue after reaching a recorded position' =>
              'Continue at saved point',
            _ => label,
          }
        : compact && _guidedMode && _collecting
        ? switch (zh) {
            '已到分叉或固定地標' => '到分叉／地標',
            '已到店門' => '到店門',
            '已到升降機' => '到升降機',
            '停止取景，揀沿路相片' => '揀沿路相',
            '拍攝到達前嘅畫面' => '手動拍攝',
            _ => label,
          }
        : label;
    final child = Text(
      visible,
      semanticsLabel: label,
      textAlign: TextAlign.center,
    );
    final onPressed = _busy ? null : action;
    final button = filled
        ? FilledButton(
            style: compact
                ? FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: _guidedMode && _collecting ? 4 : 6,
                    ),
                  )
                : null,
            onPressed: onPressed,
            child: child,
          )
        : OutlinedButton(
            style: compact
                ? OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: _guidedMode && _collecting ? 4 : 6,
                    ),
                  )
                : null,
            onPressed: onPressed,
            child: child,
          );
    return visible == label
        ? button
        : Tooltip(message: label, excludeFromSemantics: true, child: button);
  }

  bool get _compactActions =>
      MediaQuery.textScalerOf(context).scale(16) > 22 ||
      MediaQuery.sizeOf(context).width < 360;

  Widget _shutter(String zh, String en, VoidCallback onPressed) {
    if (_compactActions) {
      return _button(zh, en, onPressed, filled: true);
    }
    return GuideRoundAction(
      icon: Icons.camera_alt_outlined,
      label: t(zh, en),
      onPressed: _busy ? null : onPressed,
      size: GuideActionSize.camera,
    );
  }

  Future<void> _captureApproach() => _act(() async {
    final token = _captureScope;
    await _cancelCandidates();
    if (!mounted || !_camera.running) return;
    final image = await _takePhoto();
    if (image != null &&
        mounted &&
        _camera.running &&
        draft.direction != null &&
        await _canApply(token)) {
      draft.recordApproach(image);
      _smartSelectionPending = false;
    }
  });

  // An arrival and a departure are different camera poses at the same
  // physical node. Never use the arrival image to invent a reverse approach.
  MallNode? get _departureNode {
    final incoming = draft.incomingId;
    if (incoming == null || !draft.atArrival || draft.direction != null) {
      return null;
    }
    final node = draft.node(incoming);
    if (node == null ||
        !draft.floorShops.any(
          (shop) => shop.entrances.keys.any(
            (arrival) => draft.node(arrival)?.id == node.id,
          ),
        )) {
      return null;
    }
    return node;
  }

  Future<void> _continueAtDoor() async {
    if (!_guidedMode) {
      setState(() => _recordedDoor = null);
      return;
    }
    final oldDoor = _recordedDoor, scope = _captureScope;
    if (oldDoor == null || !_camera.running || _busy) return;
    final actual = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('由${oldDoor.name}繼續', 'Continue from ${oldDoor.name}')),
        scrollable: true,
        content: Text(
          t(
            '請企喺啱啱錄低嘅店門，保持到店時嘅面向。已經轉身就要另拍離開方向；原有路段唔會自動變成返程。',
            'Stand at the recorded doorway facing as you approached. If you have turned around, record a separate departure. The existing passage does not become a return route.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          if (_departureNode != null)
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(t('已轉身，另錄離開方向', 'I turned around, record departure')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('仍在店門，面向不變', 'Still at the door, facing unchanged')),
          ),
        ],
      ),
    );
    if (!mounted || actual == null || !identical(oldDoor, _recordedDoor)) {
      return;
    }
    bool accepted = false;
    await _act(() async {
      if (!await _canApply(scope) || !identical(oldDoor, _recordedDoor)) return;
      accepted = true;
      if (actual) _recordedDoor = null;
    });
    if (accepted && !actual && mounted) await _recordDeparture();
  }

  Future<void> _recordDeparture() async {
    final scope = _captureScope;
    final incoming = draft.incomingId;
    final node = _departureNode;
    if (node == null || !_camera.running || _busy) return;
    final name = node.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(t('另錄離開方向', 'Record a separate departure')),
        content: Text(
          t(
            '請企喺 $name 原本停靠嘅同一實際位置，轉向你真正要離開嘅方向，手機朝前。確認後拍攝一張新相。原有到店方向及路段保留；離開路線須另錄或核實接駁。',
            'Stand at the exact recorded stopping point at $name. Turn to the actual direction you will leave and aim the phone forward. Confirm to take a new photo. The existing approach is retained; record or verify a separate departure route.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('已面向離開方向，拍攝', 'Facing departure direction, capture')),
          ),
        ],
      ),
    );
    bool current() =>
        mounted &&
        _camera.running &&
        draft.incomingId == incoming &&
        draft.direction == null &&
        _departureNode?.id == node.id;
    if (confirmed != true || !current()) return;
    await _act(() async {
      final image = await _takePhoto();
      if (image == null ||
          !current() ||
          !await _canApply(scope) ||
          !current()) {
        return;
      }
      draft.recordStart(
        name: name,
        facing: mallStartFacing(settings, MallDirection.straight),
        capture: image,
        existingNodeId: node.id,
      );
      _recordedDoor = null;
      _notice = t(
        '已另錄 $name 嘅離開方向，請揀下一段實際行走方向。原有到店路線保留。',
        'A separate departure from $name is recorded. Choose the actual next direction. The existing approach is retained.',
      );
      await _checkpoint();
    });
  }

  Future<void> _recordOutdoorExit() async {
    final scope = _captureScope;
    final incoming = draft.incomingId;
    final choices = draft.exitGateChoices;
    if (!_camera.running || _busy || choices.isEmpty) return;
    final gateId = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(t('選擇已核實戶外入口', 'Choose the verified outdoor gate')),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              t(
                '只列出同目前已錄到達位置相符嘅入口。',
                'Only gates at the current recorded arrival position are listed.',
              ),
            ),
          ),
          for (final entry in choices.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, entry.key),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Text(
                [
                  entry.value,
                  if (draft.approaches[entry.key] case final approach?)
                    approach.label,
                  if (draft.exitGate(entry.key) case final gate?)
                    '${gate.coordinate.latitude.toStringAsFixed(6)}, ${gate.coordinate.longitude.toStringAsFixed(6)} · ±${gate.accuracy.ceil()} m',
                ].join(' · '),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
        ],
      ),
    );
    if (!mounted || gateId == null) return;
    bool current() =>
        mounted &&
        _camera.running &&
        draft.incomingId == incoming &&
        draft.direction == null &&
        draft.exitGateChoices.containsKey(gateId);
    if (!current()) return;
    final name = choices[gateId]!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(t('確認實際戶外出口', 'Confirm actual outdoor exit')),
        content: Text(
          t(
            '請確認你已沿啱啱錄製嘅路段實際行到 $name，站喺同一戶外入口嘅實際位置，面向商場外。鏡頭已記錄行向出口嘅到達畫面，而唔係朝商場內嘅起點相片。',
            'Confirm you physically walked the passage just recorded to $name, are at the same outdoor gate, and face out of the mall. The recorded arrival view must face the way out, not be the existing inward-facing start photo.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('已實際到達並面向戶外', 'At the actual gate, facing outdoors')),
          ),
        ],
      ),
    );
    if (confirmed != true || !current()) return;
    await _act(() async {
      // Core validates same node, actual arrival and verified gate.
      if (!await _canApply(scope) || !current()) return;
      draft.recordExit(gateId);
      _recordedDoor = null;
      _notice = t(
        '已記錄戶外出口：$name。路線未儲存。',
        'Outdoor exit recorded: $name. The route is not saved yet.',
      );
      await _checkpoint();
    });
  }

  Future<void> _connectGate() => _act(() async {
    final scope = _captureScope;
    final id = draft.incomingId;
    if (id == null || !draft.atStart) return;
    LocationFix? fix;
    try {
      fix = await NativeNavigationServices(MapProvider.apple).current();
    } catch (_) {
      // A failed location request must leave an existing link untouched.
    }
    if (!mounted ||
        id != draft.incomingId ||
        !_camera.running ||
        scope != _captureScope) {
      return;
    }
    if (fix == null ||
        !fix.usable(navigationNow(), const NavigationRules()) ||
        fix.accuracy > 10 ||
        fix.accuracy <= 0) {
      _notice = t(
        '入口定位未夠準確。請核對精確定位權限，企喺入口再試。',
        'Cannot verify this entrance. Check Precise Location and retry at the gate.',
      );
      return;
    }
    final point = fix.coordinate;
    final generation = _camera.generation;
    final previous = draft.currentOutdoorGate;
    // A changed physical gate must be paired again. A routine reconfirmation
    // at the same pose does not silently clear the companion's mapping.
    var venue =
        previous != null &&
            previous.coordinate.distanceTo(point) <=
                const NavigationRules().linkedEntranceRadius
        ? previous.appleVenueId
        : null;
    Place? selectedPlace;
    var accessible = previous?.stepFree ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(
            t(
              '核實入口 ${draft.node(id)!.name}',
              'Verify entrance ${draft.node(id)!.name}',
            ),
          ),
          content: Column(
            children: [
              Text(
                '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)} · ±${fix!.accuracy.ceil()} m',
              ),
              Text(
                t(
                  '請確認正站在已錄入口，面向商場內。儲存後會使用此座標規劃戶外步行。',
                  'Confirm you are at the recorded entrance facing inside. This coordinate will be used for walking directions.',
                ),
              ),
              if (venue != null)
                Text(
                  t(
                    '已配對地圖商場${selectedPlace == null ? '' : '：${selectedPlace!.name}'}。確認前請核對係同一商場。',
                    'Map mall paired${selectedPlace == null ? '' : ': ${selectedPlace!.name}'}. Check it is the same mall before confirming.',
                  ),
                ),
              TextButton(
                onPressed: () async {
                  final choice = await showDialog<Place>(
                    context: context,
                    builder: (_) => MallGatePlacePicker(
                      initialQuery: draft.name,
                      gate: point,
                      service: NativeNavigationServices(MapProvider.apple),
                      tr: t,
                    ),
                  );
                  if (context.mounted && choice != null) {
                    update(() {
                      selectedPlace = choice;
                      venue = choice.appleVenueId;
                    });
                  }
                },
                child: Text(
                  venue == null
                      ? t('選填：配對地圖上嘅商場', 'Optional: pair the mall on the map')
                      : t('更改地圖配對', 'Change map pairing'),
                ),
              ),
              if (venue != null)
                TextButton(
                  onPressed: () => update(() {
                    venue = null;
                    selectedPlace = null;
                  }),
                  child: Text(t('取消地圖配對', 'Remove map pairing')),
                ),
              CheckboxListTile(
                value: accessible,
                onChanged: (v) => update(() => accessible = v == true),
                title: Text(t('已核實入口無梯級', 'Verified step-free entrance')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('確認連接', 'Link entrance')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || !_camera.running || draft.incomingId != id) {
      return;
    }
    // The confirmation dialog or a map search may have outlived the original
    // observation. Do not save an old point or a pose from a restarted camera.
    if (!fix.usable(navigationNow(), const NavigationRules())) {
      try {
        fix = await NativeNavigationServices(MapProvider.apple).current();
      } catch (_) {
        fix = null;
      }
    }
    if (!mounted ||
        !_camera.running ||
        generation != _camera.generation ||
        draft.incomingId != id ||
        fix == null ||
        !fix.usable(navigationNow(), const NavigationRules()) ||
        fix.accuracy <= 0 ||
        fix.accuracy > const NavigationRules().linkedEntranceAccuracy ||
        point.distanceTo(fix.coordinate) >
            const NavigationRules().linkedEntranceRadius ||
        (selectedPlace != null &&
            selectedPlace!.coordinate.distanceTo(fix.coordinate) >
                const NavigationRules().linkedEntranceRadius)) {
      _notice = t(
        '入口位置或相機狀態已變，未更改入口。企喺原入口再核對。',
        'The position or camera changed. The entrance was not changed. Check again at the same entrance.',
      );
      return;
    }
    // Checking the saved draft may take longer than the GPS fix is valid.
    // Never attach expired evidence or put its notice on a different recorder.
    if (!await _canApply(scope) ||
        !mounted ||
        !_camera.running ||
        scope != _captureScope ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (!fix.usable(navigationNow(), const NavigationRules())) {
      _notice = t(
        '入口定位已過期，未更改入口。請企喺同一入口，再連接戶外入口。',
        'The entrance location expired. The entrance was not changed. Stay at the same entrance and link it again.',
      );
      return;
    }
    draft.connectGate(
      MallGate(
        id,
        fix.coordinate,
        accuracy: fix.accuracy,
        stepFree: accessible,
        appleVenueId: venue,
      ),
    );
    _notice = t(
      '已連接戶外入口。路線未儲存。',
      'Outdoor entrance linked. The route is not saved yet.',
    );
    await _checkpoint();
  });

  Widget _guidedDialogLabel(String zh, String en, String shortEnglish) {
    final label = t(zh, en);
    return Text(
      _guidedMode && _compactActions && settings.language == AppLanguage.english
          ? shortEnglish
          : label,
      semanticsLabel: label,
    );
  }

  Future<void> _lift([MallLift? waiting]) async {
    if (_guidedMode && waiting != null) return;
    final arrival = draft.incomingId;
    final generation = _camera.generation, floorId = draft.floor.id;
    String value = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: waiting == null && _guidedMode
            ? _guidedDialogLabel(
                '確認目前位置係候梯點',
                'Confirm lift waiting point',
                'Lift wait',
              )
            : Text(
                waiting == null
                    ? t('確認目前位置係候梯點', 'Confirm lift waiting point')
                    : t(
                        '確認同一組升降機 ${waiting.group} 嘅出口及面向',
                        'Confirm exit and facing for lift ${waiting.group}',
                      ),
              ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_guidedMode && waiting == null)
              Text(
                t(
                  '第 1 步：核對候梯位置。現場樓層：${draft.floor.label}。企喺已拍攝嘅候梯點，對照升降機組別。',
                  'Step 1: check the waiting point. Actual floor: ${draft.floor.label}. Stand at the recorded spot and check the lift group on site.',
                ),
              ),
            if (waiting != null)
              Text(
                t(
                  '出口參照必須拍到目的層獨有嘅固定樓層標示，唔可以用按鈕。',
                  'Include a unique fixed floor sign in the exit view. Never use a button.',
                ),
              ),
            MallEditableLabel(
              label: waiting == null
                  ? t('升降機組別', 'Lift group')
                  : t('現場樓層牌文字', 'Text on the floor sign at this location'),
              options: waiting == null
                  ? draft.lifts.map((lift) => lift.group).toSet()
                  : const [],
              suggestionLabel: t('揀已錄升降機組別', 'Choose a recorded lift group'),
              onChanged: (s) => value = s.trim(),
            ),
            if (waiting == null)
              Text(
                t(
                  '對照現場指示牌。係同一組先重用名稱；另一組請輸入新名。',
                  'Check the sign here. Reuse the name only for the same lift group. Enter a new name for a different group.',
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: waiting == null && _guidedMode
                ? _guidedDialogLabel(
                    '確認候梯位置',
                    'Confirm waiting point',
                    'Confirm wait',
                  )
                : Text(
                    waiting == null
                        ? t('確認候梯位置', 'Confirm waiting point')
                        : t('確認出口樓層及面向', 'Confirm exit floor and facing'),
                  ),
          ),
        ],
      ),
    );
    if (!mounted ||
        ok != true ||
        !_camera.running ||
        arrival != draft.incomingId ||
        generation != _camera.generation ||
        floorId != draft.floor.id) {
      return;
    }
    await _act(() async {
      if (_guided case final session?) {
        await session.verifyBase();
        if (!mounted ||
            !_camera.running ||
            _camera.generation != generation ||
            arrival != draft.incomingId ||
            floorId != draft.floor.id) {
          return;
        }
      }
      if (waiting == null) {
        draft.recordLiftWait(value);
        if (_guidedMode) {
          await _enterLiftTransition(arrival!);
          return;
        }
      } else {
        draft.pairLift(waiting.waitId, value);
      }
      _notice = waiting == null
          ? t(
              '已記低候梯點。儲存後補錄目的層出口起點。',
              'Waiting point recorded. Save and add the exit start on the target floor.',
            )
          : t('已配對，請錄往店舖嘅路段。', 'Paired. Record the walk to the shop.');
      await _checkpoint();
    });
  }

  MallLift? get _currentUnpairedWait {
    final incoming = draft.incomingId;
    return !_guidedMode ||
            incoming == null ||
            !draft.atArrival ||
            draft.direction != null
        ? null
        : draft.lifts
              .where((lift) => lift.waitId == incoming && lift.exitId == null)
              .firstOrNull;
  }

  Future<void> _enterLiftTransition(String waitId) async {
    final session = _guided;
    if (session == null ||
        _currentUnpairedWait?.waitId != waitId ||
        !_camera.running) {
      return;
    }
    session.pendingLiftWaitId = waitId;
    _notice = t(
      '已確認候梯位置。請停止取景後乘升降機，到達另一樓層再錄出口。',
      'Waiting point confirmed. Stop capture, take the lift, then record the exit at the other floor.',
    );
    await _checkpoint();
    if (_checkpointBlocked || !mounted) return;
    await _cancelCandidates();
    if (!await _camera.stop()) {
      _notice = t(
        '相機未確認停止。請重試停止先至繼續。',
        'Camera stop not confirmed. Retry stopping before continuing.',
      );
    }
  }

  Future<void> _resumeUnpairedLift() async {
    final wait = _currentUnpairedWait;
    if (wait == null || _busy || !_camera.running) return;
    // Incoming is the explicitly chosen actual recorded wait, not an arbitrary
    // old exit start. Companion attests the actual wait before a new lift trip.
    final generation = _camera.generation;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: _guidedDialogLabel(
          '繼續未配對升降機 ${wait.group}',
          'Resume unpaired lift ${wait.group}',
          'Resume lift',
        ),
        content: Text(
          t(
            '請確認已實際返到 ${draft.node(wait.waitId)!.name}，保持錄製時嘅面向，先乘搭同一組升降機。',
            'Confirm you physically returned to ${draft.node(wait.waitId)!.name}, facing as recorded, before taking this same lift.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: _guidedDialogLabel(
              '確認候梯位置',
              'Confirm waiting point',
              'Confirm wait',
            ),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirm != true ||
        !_camera.running ||
        _camera.generation != generation ||
        _currentUnpairedWait?.waitId != wait.waitId) {
      return;
    }
    await _act(() => _enterLiftTransition(wait.waitId));
  }

  Future<void> _startLiftExitCamera() async {
    if (_pendingLift == null ||
        !_targetFloorSelected ||
        !_camera.supported ||
        _camera.running ||
        _camera.status == RouteCaptureStatus.stopUnconfirmed) {
      return;
    }
    await _camera.start(draft.id, draft.baseRevision + 1, monitorHealth: true);
  }

  List<String> _quickFloorChoices(MallLift lift) {
    final source = draft.floorLabel(lift.waitId);
    final choices = <String>[];
    for (final label in [
      ...draft.floors.map((f) => f.label),
      t('地下', 'G/F'),
      'L1',
      'L2',
      'L3',
    ]) {
      if (MallFloorEvidence.sameFloorLabel(source, label) ||
          choices.any(
            (prior) => MallFloorEvidence.sameFloorLabel(prior, label),
          )) {
        continue;
      }
      choices.add(label);
      if (choices.length == 4) break;
    }
    return choices;
  }

  Future<void> _chooseLiftFloor([String? onSiteFloor]) async {
    final wait = _pendingLift;
    if (_busy ||
        wait == null ||
        _camera.running ||
        _camera.status == RouteCaptureStatus.stopUnconfirmed) {
      return;
    }
    final original = draft,
        session = _guided,
        revision = _guided?.entry.revision,
        generation = _camera.generation;
    final sourceId = draft.node(wait.waitId)!.floorId;
    final source = draft.floors.singleWhere((floor) => floor.id == sourceId);
    final known = draft.floors.where((floor) => floor.id != sourceId).toList();
    if (onSiteFloor != null &&
        !_quickFloorChoices(wait).contains(onSiteFloor)) {
      return;
    }
    String selected = 'new', typed = '';
    final target =
        onSiteFloor ??
        await showDialog<String>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              scrollable: true,
              title: _guidedDialogLabel(
                '確認已到達另一樓層',
                'Confirm actual arrival on another floor',
                'Confirm floor',
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    t(
                      '請實際乘搭啱啱記錄嘅 ${wait.group}，離開升降機後喺出口核對樓層。同名唔代表同一組；升降機按鈕唔係樓層證據。',
                      'Take the lift you just recorded (${wait.group}). Verify the floor at its landing. A matching lift name or a lift button does not verify the group or floor.',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: selected,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: t('實際到達樓層', 'Actual floor reached'),
                    ),
                    items: [
                      for (final floor in known)
                        DropdownMenuItem(
                          value: floor.id,
                          child: Text(floor.label),
                        ),
                      DropdownMenuItem(
                        value: 'new',
                        child: Text(t('新增樓層', 'Add a floor')),
                      ),
                    ],
                    onChanged: (value) =>
                        update(() => selected = value ?? 'new'),
                  ),
                  if (selected == 'new')
                    MallEditableLabel(
                      label: t('樓層名稱', 'Floor name'),
                      initial: typed,
                      suggestionLabel: t(
                        '揀常見樓層名稱',
                        'Choose a common floor label',
                      ),
                      options: [t('地下', 'G/F'), 'L1', 'L2', 'L3'].where(
                        (label) => !draft.floors.any(
                          (f) =>
                              MallFloorEvidence.sameFloorLabel(f.label, label),
                        ),
                      ),
                      onChanged: (value) => update(() => typed = value.trim()),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(t('取消', 'Cancel')),
                ),
                FilledButton(
                  onPressed: selected == 'new' && !MallMap.validLabel(typed)
                      ? null
                      : () => Navigator.pop(
                          dialog,
                          selected == 'new'
                              ? typed
                              : known
                                    .singleWhere((f) => f.id == selected)
                                    .label,
                        ),
                  child: _guidedDialogLabel(
                    '已到達此樓層，繼續錄製',
                    'At this floor, continue recording',
                    'Continue',
                  ),
                ),
              ],
            ),
          ),
        );
    if (!mounted ||
        target == null ||
        _pendingLift?.waitId != wait.waitId ||
        _camera.running) {
      return;
    }
    await _act(() async {
      bool current() =>
          mounted &&
          !_published &&
          ModalRoute.of(context)?.isCurrent == true &&
          identical(original, draft) &&
          identical(_guided, session) &&
          _guided?.entry.revision == revision &&
          generation == _camera.generation &&
          !_camera.running &&
          _pendingLift?.waitId == wait.waitId;
      if (!current()) return;
      await session?.verifyBase();
      if (!current()) return;
      // A spelling alias of the same physical source floor is not a lift trip.
      if (MallFloorEvidence.sameFloorLabel(source.label, target)) {
        throw const FormatException('Verify a different floor');
      }
      final aliases = known
          .where((f) => MallFloorEvidence.sameFloorLabel(f.label, target))
          .toList();
      if (aliases.length > 1) {
        throw const FormatException('Verify a different floor');
      }
      draft.selectLiftFloor(wait.waitId, aliases.firstOrNull?.label ?? target);
      await _checkpoint();
      if (_checkpointBlocked || !mounted) return;
      _notice = t(
        '已選現場樓層。請拍攝固定樓層牌及面向。',
        'Actual floor selected. Capture the fixed floor sign and facing.',
      );
      await _startLiftExitCamera();
    });
  }

  Future<void> _changeLiftFloor() async {
    final wait = _pendingLift;
    if (wait == null || !_targetFloorSelected || _busy) return;
    bool stopped = false;
    await _act(() async {
      await _cancelCandidates();
      stopped = await _camera.stop();
    });
    if (mounted && stopped && _pendingLift?.waitId == wait.waitId) {
      await _chooseLiftFloor();
    }
  }

  Future<void> _captureLiftExit() async {
    final wait = _pendingLift;
    if (_busy || wait == null || !_targetFloorSelected || !_camera.running) {
      return;
    }
    final generation = _camera.generation, floorId = draft.floor.id;
    bool current() =>
        mounted &&
        _camera.running &&
        _camera.generation == generation &&
        _pendingLift?.waitId == wait.waitId &&
        draft.floor.id == floorId &&
        _targetFloorSelected &&
        !_checkpointBlocked;
    MallCapture? captured;
    await _act(() async {
      final image = await _takePhoto(text: true);
      if (image == null || !current()) return;
      final layout = await MallEntranceAlignment.decode(image.frame.bytes);
      if (!current()) return;
      if (!layout.matches(layout)) {
        _notice = t(
          '出口畫面未能分辨左右，請對準固定樓層牌及易認景物重拍。',
          'Exit view cannot distinguish facing. Retake with a fixed floor sign and distinctive features.',
        );
        return;
      }
      captured = image;
    });
    final image = captured;
    if (!mounted || image == null || !current()) return;
    final recognizedFloorSigns = image.recognizedLabels
        .where(
          (label) => MallFloorEvidence.sameFloorLabel(draft.floor.label, label),
        )
        .toList();
    String sign =
        recognizedFloorSigns.length == 1 &&
            !MallFloorEvidence.conflicts(
              draft.previewMap(),
              floorId,
              image.recognizedLabels,
              verifiedFloorSign: recognizedFloorSigns.single,
            )
        ? recognizedFloorSigns.single
        : '';
    final entry = await showDialog<MallLiftExitEntry>(
      context: context,
      builder: (_) => MallPointDialog(
        settings: settings,
        kind: MallPointKind.start,
        nodes: draft.floorNodes.toList(),
        shops: draft.floorShops.toList(),
        photoLabels: image.recognizedLabels,
        nearbySignLabels: const [],
        fallbackName: _suggestPointName(MallPointKind.start, lift: wait),
        liftExit: MallLiftExitEvidence(
          group: wait.group,
          floorLabel: draft.floor.label,
          photoBytes: image.frame.bytes,
          recognizedLabels: image.recognizedLabels,
          initialSign: sign,
        ),
      ),
    );
    if (!mounted || entry == null) return;
    final values = entry.point;
    sign = entry.sign;
    final manualAttested = entry.manualAttested;
    if (!current()) {
      setState(
        () => _notice = t(
          '相機已中斷，請重新拍攝升降機出口。',
          'Camera interrupted. Capture the lift exit again.',
        ),
      );
      return;
    }
    await _act(() async {
      await _guided!.verifyBase();
      if (!current()) return;
      if (!MallMap.validLabel(sign) ||
          (!MallFloorEvidence.reads(sign, image.recognizedLabels) &&
              !manualAttested) ||
          MallFloorEvidence.conflicts(
            draft.previewMap(),
            floorId,
            image.recognizedLabels,
            verifiedFloorSign: sign,
          )) {
        _notice = t(
          '樓層牌未能核對，或畫面有其他樓層。未配對，請重新拍攝。',
          'Floor sign could not be verified or another floor is visible. Not paired. Retake the exit.',
        );
        return;
      }
      // Only this freshly captured and confirmed start may pair this wait.
      // There is no await between the new start, actual link and clearing pending.
      draft.recordStart(
        name: values.name,
        facing: mallStartFacing(settings, values.facing),
        capture: image,
        existingNodeId: values.existingNodeId,
      );
      draft.pairLift(wait.waitId, sign);
      _guided!.pendingLiftWaitId = null;
      _recordedDoor = null;
      await _checkpoint();
      if (!_checkpointBlocked) {
        _notice = t(
          '已配對 ${wait.group}，可以繼續錄製呢層路線。',
          'Lift ${wait.group} paired. Continue recording on this floor.',
        );
      }
    });
  }

  Future<void> _cancelLiftTransition() async {
    final wait = _pendingLift;
    if (wait == null || _busy) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: _guidedDialogLabel(
          '取消升降機接駁？',
          'Cancel lift connection?',
          'Cancel lift?',
        ),
        content: Text(
          t(
            '保留已錄候梯位置，唔會建立跨樓層連接。繼續前要重新核對現場位置。',
            'Keep the recorded waiting point without creating a floor connection. Verify your physical position before continuing.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('繼續接駁', 'Keep pairing')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: _guidedDialogLabel(
              '保留候梯位置並取消',
              'Keep waiting point and cancel',
              'Cancel lift',
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true || _pendingLift?.waitId != wait.waitId) {
      return;
    }
    await _act(() async {
      await _cancelCandidates();
      if (!await _camera.stop() || !mounted) return;
      draft.interruptCapture(discardUnanchoredSigns: true);
      _guided!.pendingLiftWaitId = null;
      await _checkpoint();
      if (!_checkpointBlocked) {
        _notice = t(
          '候梯位置保留，未配對。請重新核對現場位置。',
          'Waiting point retained, unpaired. Verify physical position again.',
        );
      }
    });
  }

  ({List<Widget> details, List<Widget> actions}) _liftRecordingStep(
    MallLift lift,
  ) {
    final busy =
        _camera.status == RouteCaptureStatus.starting ||
        _camera.status == RouteCaptureStatus.stopping;
    final unconfirmed = _camera.status == RouteCaptureStatus.stopUnconfirmed;
    final selected = _targetFloorSelected;
    return (
      details: <Widget>[
        Semantics(
          header: true,
          child: Text(
            selected
                ? t(
                    '第 3 步：核對出口 · ${lift.group}',
                    'Step 3: verify the exit · ${lift.group}',
                  )
                : t(
                    '第 2 步：轉換樓層 · ${lift.group}',
                    'Step 2: travel in the lift · ${lift.group}',
                  ),
          ),
        ),
        Text(
          t(
            '由 ${draft.floorLabel(lift.waitId)} 出發；未配對，暫不可跨樓層導航。',
            'From ${draft.floorLabel(lift.waitId)}; not paired, no cross-floor guidance yet.',
          ),
        ),
        if (selected)
          _nextStep(
            '已選 ${draft.floor.label}。請實際站喺升降機出口，對準固定樓層牌及清晰面向。',
            '${draft.floor.label} selected. Stand at the lift landing and aim at the fixed floor sign with a clear facing.',
          )
        else
          _nextStep(
            '確認相機停止後乘升降機。實際到達另一層先揀樓層。',
            'Take the lift only after camera capture stops. Choose the floor after actual arrival.',
          ),
        if (!busy && !unconfirmed && !selected && !_camera.running) ...[
          Text(
            t(
              '離開升降機、睇清楚現場樓層牌先揀。以下唔係自動定位；揀完仍須拍攝出口核對。其他樓層用「確認已到達另一樓層」。',
              'After leaving the lift, read the fixed floor sign and select its floor. These are not location estimates. You must then photograph and verify the exit. For another floor, choose “Confirm actual arrival on another floor”.',
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final label in _quickFloorChoices(lift))
                ActionChip(
                  onPressed: _busy ? null : () => _chooseLiftFloor(label),
                  label: Text(
                    t('我已到 $label', 'I’m at $label'),
                    semanticsLabel: t(
                      '已離開升降機，現場樓層牌係 $label',
                      'I have left the lift and the floor sign here reads $label',
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (mallCameraStatus(settings, _camera.status) case final status?)
          Semantics(liveRegion: true, child: Text(status)),
        if (selected && !busy && !unconfirmed)
          _button('更改實際到達樓層', 'Change actual floor reached', _changeLiftFloor),
      ],
      actions: <Widget>[
        if (!busy) ...[
          if (unconfirmed || (!selected && _camera.running))
            _button(
              '重試停止相機',
              'Retry stopping camera',
              () => _act(() async {
                await _camera.stop();
              }),
              filled: true,
            )
          else if (!selected)
            _button(
              '確認已到達另一樓層',
              'Confirm arrival on another floor',
              _chooseLiftFloor,
              filled: true,
            )
          else if (_camera.running)
            _shutter('拍攝升降機出口', 'Capture lift exit', _captureLiftExit)
          else
            _button(
              '開啟出口錄路相機',
              'Start exit recording camera',
              _camera.supported ? _startLiftExitCamera : null,
              filled: true,
            ),
          if (!unconfirmed) ...[
            _button('取消升降機接駁', 'Cancel lift connection', _cancelLiftTransition),
            _button(
              '完成錄製，檢查未接通嘅升降機',
              'Finish recording and review unpaired lift',
              _finishRecording,
            ),
          ],
        ],
      ],
    );
  }

  Future<void> _retake() async {
    final scope = _captureScope;
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(
          t(
            '只替換所選參照。請返回原位，保持原來面向。',
            'Replace only the selected view. Return to its original position and facing.',
          ),
        ),
        children: [
          for (final view in draft.references)
            Builder(
              builder: (context) {
                final (label, kind) = draft.referenceLabel(view)!;
                final role = switch (kind) {
                  'start' => t('起點', 'Start'),
                  'approach' => t('到達前', 'Before arrival'),
                  'intermediate' => t('沿途參照', 'Earlier reference'),
                  _ => t('停靠或分叉', 'Stop or junction'),
                };
                final canRetake = draft.canRetakeReference(view);
                return SimpleDialogOption(
                  onPressed: canRetake
                      ? () => Navigator.pop(context, view)
                      : null,
                  child: Text(
                    canRetake
                        ? '$role · $label'
                        : '$role · $label · ${t('須重錄整段', 'Retake entire passage')}',
                  ),
                );
              },
            ),
        ],
      ),
    );
    if (!mounted || id == null || !_camera.running) return;
    await _act(() async {
      final image = await _takePhoto();
      if (image == null || !mounted || !_camera.running) return;
      final layout = await MallEntranceAlignment.decode(image.frame.bytes);
      if (!mounted || !_camera.running) return;
      if (!layout.matches(layout)) {
        _notice = t('未能分辨左右，原相保留。', 'Facing unclear. Original retained.');
        return;
      }
      if (!await _canApply(scope) || !draft.canRetakeReference(id)) return;
      draft.replaceReference(id, image);
      _recordedDoor = null;
      _notice = t('已替換，請覆核後儲存。', 'View replaced. Review before saving.');
      await _checkpoint();
    });
  }

  Future<void> _cancelPassage() async {
    if (draft.hasApproach) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            t('放棄呢段未儲存嘅相片？', 'Discard unsaved photos for this passage?'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('繼續錄路', 'Keep recording')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('放棄改動', 'Discard changes')),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    await _act(() async {
      draft.cancelSegment(discardUnanchoredSigns: _guidedMode);
      _smartSelectionPending = false;
      await _checkpoint();
    });
  }

  Future<void> _undoLastLeaf() async {
    final id = draft.undoableLeafId, session = _guided;
    if (id == null || session == null || _returnActive) return;
    final label = draft.node(id)?.name;
    if (label == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('撤銷剛錄嘅末段？', 'Undo the last unpublished passage?')),
        content: Text(
          t(
            '今次草稿去到「$label」嘅末段、末點相片同隨段新建嘅店門會移除。正式路網同舊版本不變。重新錄之前要核對實際位置同面向。',
            'This removes the last draft passage to “$label”, its end-point photos and any shop door created with it. Published routes and history stay unchanged. Recheck your actual position and facing before recording.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('保留', 'Keep')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('確認撤銷未發布末段', 'Confirm undo of unpublished passage')),
          ),
        ],
      ),
    );
    if (!mounted ||
        approved != true ||
        draft.undoableLeafId != id ||
        !_camera.running) {
      return;
    }
    await _act(() async {
      await session.verifyBase();
      if (!mounted || !_camera.running || draft.undoableLeafId != id) return;
      draft.undoLastLeaf(id);
      _recordedDoor = null;
      _smartCompleted = false;
      _smartSelectionPending = false;
      await _checkpoint();
      if (mounted && !_checkpointBlocked) {
        _notice = t(
          '已撤銷未發布末段。請重新核對實際位置同面向。',
          'Unpublished passage undone. Recheck your actual position and facing.',
        );
      }
    });
  }

  Future<void> _moreRecordingActions() async {
    if (_collecting || _candidateReview) await _cancelCandidates();
    if (!mounted || !_camera.running) return;
    final incoming = draft.incomingId;
    final direction = draft.direction;
    final actions = <(String, String, FutureOr<void> Function())>[
      if (_guidedMode && !_returnActive && draft.undoableLeafId != null)
        ('撤銷上一個未發布末段', 'Undo last unpublished passage', _undoLastLeaf),
      if (incoming != null) ('拍沿路店招', 'Photograph a sign', _photographSign),
      if (draft.hasApproach)
        ('重拍到達前嘅畫面', 'Retake the before-arrival view', _captureApproach),
      if (direction != null) ('取消呢段', 'Discard this passage', _cancelPassage),
      if (direction == null) ...[
        if (incoming != null)
          (
            '到達已錄位置後繼續',
            'Continue after reaching a recorded position',
            _continueFrom,
          ),
        if (draft.atStart) ('連接戶外入口', 'Link outdoor entrance', _connectGate),
        if (!_guidedMode &&
            draft.atArrival &&
            !draft.lifts.any((l) => l.waitId == incoming))
          ('記錄升降機候梯點', 'Record lift waiting point', () => _lift()),
        if (!_guidedMode && draft.atStart)
          for (final l in draft.lifts)
            if (l.exitId == null &&
                draft.node(l.waitId)!.floorId != draft.floor.id)
              (
                '配對升降機 ${l.group} · ${draft.floorLabel(l.waitId)} · ${draft.node(l.waitId)!.name}',
                'Pair lift ${l.group} · ${draft.floorLabel(l.waitId)} · ${draft.node(l.waitId)!.name}',
                () => _lift(l),
              ),
        if (draft.references.isNotEmpty)
          ('重拍已錄參照', 'Retake a recorded view', _retake),
        ('加起點', 'Add starting point', () => _point(MallPointKind.start)),
      ],
    ];
    final choice = await showDialog<FutureOr<void> Function()>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t('更多操作', 'More actions')),
        children: [
          for (final (zh, en, action) in actions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, action),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Text(t(zh, en)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('返回錄路', 'Back to recording')),
          ),
        ],
      ),
    );
    if (!mounted ||
        _busy ||
        !_camera.running ||
        incoming != draft.incomingId ||
        direction != draft.direction ||
        choice == null) {
      return;
    }
    await choice();
  }

  Widget _nextStep(String zh, String en, {String? narrowEnglish}) {
    final label = t(zh, en);
    final narrowLarge =
        MediaQuery.sizeOf(context).width < 360 &&
        MediaQuery.textScalerOf(context).scale(16) > 22;
    final visible =
        narrowLarge &&
            settings.language == AppLanguage.english &&
            narrowEnglish != null
        ? narrowEnglish
        : label;
    return Semantics(
      liveRegion: true,
      child: Text(
        visible,
        semanticsLabel: visible != label ? label : null,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  Widget _turnRecordingCue(MallDirection direction) {
    final left = direction == MallDirection.left;
    final label = left
        ? t(
            '已選下一段左轉。請轉向左邊通道，鏡頭向前再繼續。',
            'Left selected. Face the left passage, then continue with the camera forward.',
          )
        : t(
            '已選下一段右轉。請轉向右邊通道，鏡頭向前再繼續。',
            'Right selected. Face the right passage, then continue with the camera forward.',
          );
    final visible = _compactActions
        ? (left ? t('轉向左邊通道', 'Face left.') : t('轉向右邊通道', 'Face right.'))
        : label;
    return Semantics(
      liveRegion: true,
      child: Text(
        visible,
        semanticsLabel: label,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }

  Future<void> _beginDirection(MallDirection direction, {String? from}) async {
    if (_pendingLift != null || _returnActive || _busy) return;
    if (from != null) {
      _returnActive = true;
      _returnReselect = false;
      bool accepted = false;
      try {
        accepted = await _verifyReturn(from);
      } finally {
        _returnActive = false;
      }
      if (!accepted) {
        if (_returnReselect && mounted && _camera.running) {
          await _continueFrom();
        }
        return;
      }
    }
    final token = _captureScope;
    final generation = _camera.generation;
    await _act(() async {
      if (_guided case final session?) {
        await session.verifyBase();
        if (!mounted ||
            !_camera.running ||
            generation != _camera.generation ||
            _captureScope != token ||
            ModalRoute.of(context)?.isCurrent != true ||
            _pendingLift != null) {
          return;
        }
      }
      if (from != null) draft.continueFrom(from);
      _smartSelectionPending = false;
      draft.beginSegment(direction);
      await _checkpoint();
    });
    if (_guidedMode &&
        !_checkpointBlocked &&
        mounted &&
        _camera.running &&
        draft.direction == direction) {
      _startCandidates();
    }
  }

  Widget _chooseDirection() => Row(
    spacing: 8,
    children: [
      for (final (direction, _, _) in mallDirectionButtons)
        Expanded(
          child: OutlinedButton(
            onPressed: _busy ? null : () => _beginDirection(direction),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            ),
            child: Text(
              switch (direction) {
                MallDirection.left => t('左轉', 'Turn left'),
                MallDirection.straight => t('直行', 'Straight'),
                MallDirection.right => t('右轉', 'Turn right'),
              },
              textAlign: TextAlign.center,
              semanticsLabel: mallDirection(settings, direction),
            ),
          ),
        ),
    ],
  );

  List<Widget> _captureArrivalActions() {
    final choices = [
      _shutter(
        '拍攝固定位置／分叉',
        'Capture fixed position or junction',
        () => _point(MallPointKind.waypoint),
      ),
      _shutter(
        '拍攝目的地店門',
        'Capture destination entrance',
        () => _point(MallPointKind.door),
      ),
    ];
    // Keep the two full-width shutters as separate actions so neither
    // is clipped in the limited primary viewport on a small screen.
    final lift = _shutter(
      '拍攝升降機候梯位置',
      'Capture lift waiting point',
      () => _arriveAtLift(automatic: false),
    );
    if (_compactActions) return [...choices, if (_guidedMode) lift];
    return [
      Row(
        spacing: 8,
        children: [for (final button in choices) Expanded(child: button)],
      ),
      if (_guidedMode) lift,
    ];
  }

  List<Widget> _photoControls() {
    final choose = _button(
      _collecting ? '停止取景，揀沿路相片' : '開始沿路自動取景',
      _collecting
          ? 'Stop capture and choose route photos'
          : 'Start automatic capture along route',
      _candidateReview
          ? null
          : _collecting
          ? _reviewCandidates
          : _startCandidates,
      filled: _collecting && !_guidedMode,
    );
    final manual = _shutter(
      '拍攝到達前嘅畫面',
      'Photograph the view before arrival',
      _captureApproach,
    );
    if (!_guidedMode || !_collecting || !_compactActions) {
      return [choose, manual];
    }
    return [
      Row(
        children: [
          Expanded(child: choose),
          const SizedBox(width: 8),
          Expanded(child: manual),
        ],
      ),
    ];
  }

  ({List<Widget> details, List<Widget> actions}) _recordingStep() {
    final incoming = draft.incomingId;
    final direction = draft.direction;
    if (incoming == null) {
      if (draft.approaches.isEmpty) {
        return (
          details: [
            _nextStep(
              _guidedMode ? '喺入口，就面向商場入面。' : '企喺實際出發位置，手機向前，對準易認嘅固定景物。',
              _guidedMode ? 'At an entrance, face into the mall.' : 'Stand at the actual starting point and aim the phone forward at a distinctive fixed feature.',
            ),
            if (_guidedMode) ...[
              Text(
                t(
                  '第 1 步：核對商場及現場樓層。起點可以係入口或室內固定位置。',
                  'Step 1: check the mall and actual floor. The start can be an entrance or fixed indoor location.',
                ),
              ),
              Text(
                t(
                  '第 2 步：企定；其他室內起點就面向去程。',
                  'Step 2: stand still. At indoor starts, face along the route.',
                ),
              ),
              Text(
                t(
                  '第 3 步：手機直立、鏡頭向前，畫面要包括通道同固定地標。',
                  'Step 3: hold the phone upright, camera forward, showing the passage and a fixed landmark.',
                ),
              ),
              Text(
                t(
                  '如果有人遮住通道或固定招牌、柱位，等佢行開再影。',
                  'If people block the passage, fixed sign or pillar, wait for them to move away before taking the photo.',
                ),
              ),
              Text(
                t(
                  '第 4 步：確認企位同面向，按記錄起點，再核對名稱。相機開啟唔代表已確認位置。',
                  'Step 4: check your position and facing, tap Record starting point, then confirm its name. Camera ready does not verify your position.',
                ),
              ),
            ],
          ],
          actions: [
            _shutter(
              '記錄起點',
              'Record starting point',
              () => _point(MallPointKind.start),
            ),
          ],
        );
      }
      return (
        details: [
          _nextStep(
            '返到已錄位置，手機朝返錄路時嘅方向。',
            'Return to a recorded position and face the way you did when recording it.',
          ),
        ],
        actions: [
          _button(
            '到達已錄位置後繼續',
            'Continue after reaching a recorded position',
            _continueFrom,
            filled: true,
          ),
        ],
      );
    }
    final door = _recordedDoor;
    if (direction == null && door != null) {
      final side = mallSide(settings, door.side);
      return (
        details: [
          _nextStep(
            '已記錄目的地：${door.name}',
            'Destination recorded: ${door.name}',
          ),
          Text(
            t(
              '已錄 ${draft.shopCount} 個目的地 · ${draft.segmentCount} 段路。',
              '${draft.shopCount} destination(s) · ${draft.segmentCount} passage(s) recorded.',
            ),
          ),
          Text(
            t('入口位於行走方向$side。', 'As you approached, the entrance was $side.'),
          ),
          if (_guidedMode) ...[
            Text(
              t('已記低店門。可檢查同儲存路線。', 'Door recorded. Check and save the route.'),
            ),
            Text(t('可以加另一間店。', 'Add another shop.')),
            Text(
              t(
                '可以由呢度繼續，或者返到已錄分叉再錄。',
                'Continue here or return to a recorded junction.',
              ),
            ),
            Text(
              t(
                '唔加店就揀「完成錄製，檢查路線」。',
                'If finished, choose Finish recording and review route.',
              ),
            ),
          ],
          if (_departureNode != null)
            _button(
              '由目的地另錄離開方向',
              'Record a separate departure from destination',
              _recordDeparture,
            ),
          if (draft.exitGateChoices.isNotEmpty)
            _button('記錄戶外出口', 'Record outdoor exit', _recordOutdoorExit),
          if (!_guidedMode)
            _button(
              '到達已錄位置後繼續',
              'Continue after reaching a recorded position',
              () => _continueFrom(excludeApproachId: incoming),
            ),
        ],
        actions: [
          if (_guidedMode && draft.approaches.keys.any((id) => id != incoming))
            _button(
              '到達已錄位置後繼續',
              'Continue after reaching a recorded position',
              () => _continueFrom(excludeApproachId: incoming),
            ),
          _button(
            '由目前位置繼續錄路',
            'Continue recording from here',
            _continueAtDoor,
            filled: true,
          ),
        ],
      );
    }
    final name = draft.node(incoming)!.name;
    return (
      details: [
        if (_offerEntranceLink) _entranceLinkCue(),
        if (!draft.hasApproach && !(_guidedMode && _collecting))
          Text(t('已記低 $name', 'Recorded $name')),
        if (direction == null) ...[
          if (_guidedMode && draft.atStart) ...[
            Text(
              t(
                '已錄起步面向：${draft.approaches[incoming]!.label}',
                'Recorded start facing: ${draft.approaches[incoming]!.label}',
              ),
            ),
            if (draft.currentOutdoorGate != null)
              Text(t('入口已核實連接戶外位置。', 'Outdoor entrance position verified.')),
          ],
          _nextStep(
            _guidedMode
                ? '保持啱啱拍攝時嘅面向。由 $name 出發，揀下一段要行嘅方向。'
                : '揀下一段要行嘅方向。以目前記錄嘅面向為準。',
            _guidedMode
                ? 'Keep facing the way you took the photo. Choose which way the next passage goes from $name.'
                : 'Choose the direction for the next passage relative to the recorded facing.',
          ),
          if (_departureNode != null)
            _button(
              '由目的地另錄離開方向',
              'Record a separate departure from destination',
              _recordDeparture,
            ),
          if (draft.exitGateChoices.isNotEmpty)
            _button('記錄戶外出口', 'Record outdoor exit', _recordOutdoorExit),
          if (draft.connectionsToVerify.isNotEmpty)
            _button('接駁已錄走廊', 'Connect to a recorded passage', _connect),
        ] else ...[
          if (!draft.hasApproach && (!_guidedMode || !_collecting))
            Text(
              t(
                '錄製方向 ${mallDirection(settings, direction)}',
                'Recording direction: ${mallDirection(settings, direction)}',
              ),
            ),
          if (draft.hasApproach) ...[
            if (draft.pendingIntermediateCount > 0)
              Text(
                t(
                  '已核對 ${draft.pendingIntermediateCount} 張較早沿途參照，尚未儲存。仍須親自記錄終點。',
                  '${draft.pendingIntermediateCount} earlier views reviewed but not saved. Manually record the endpoint.',
                ),
              ),
            _nextStep(
              '已拍到達前嘅畫面。依家行到地標、分叉或店門停低，手機保持行近時嘅方向。',
              'Before-arrival view captured. Walk to the landmark, junction or shop entrance, stop and keep facing the way you approached.',
            ),
            Text(_destinationPhotoHint),
          ] else ...[
            if (_guidedMode && _collecting) ...[
              if (_candidateIssue case final issue?)
                _candidateQualityCue(issue)
              else if (direction != MallDirection.straight)
                _turnRecordingCue(direction)
              else
                _nextStep(
                  '保持手機向前。',
                  'Keep the phone facing forward.',
                  narrowEnglish: 'Phone forward.',
                ),
              Text(
                t(
                  '已選擇${mallDirection(settings, direction)}。請先面向下一段通道；沿路相片只係候選，仍要核對終點。',
                  'Selected: ${mallDirection(settings, direction)}. Face the next passage before continuing. Route photos are candidates only; verify the endpoint separately.',
                ),
              ),
              Text(
                t(
                  '沿路自動取景。到分叉、地標或店門就停低，唔好轉身。',
                  'Photos are automatic. Stop at the junction, landmark or shop door. Do not turn.',
                ),
              ),
            ] else
              _nextStep(
                '到地標、分叉或店門前幾步停低，手機向前。先拍到達前嘅畫面，唔好企喺地標旁邊先拍。',
                'Stop a few steps before the landmark, junction or shop entrance. Aim forward and capture the approach view before reaching it.',
              ),
            if (_collecting && !_guidedMode)
              Text(
                t(
                  '自動取景：已暫存 ${_candidates?.frames.length ?? 0} 張。相片不會自動儲存或建立路網。',
                  'Automatic capture: ${_candidates?.frames.length ?? 0} held for review. No automatic saving or map changes.',
                ),
              ),
            Text(
              t(
                '長走廊可用固定地標分段。到地標時揀「拍攝固定位置／分叉」，如果唔使轉彎，下一段揀「直行」。',
                'Use fixed landmarks to divide a long corridor. At the landmark, choose Capture fixed position or junction. If there is no turn, choose Straight.',
              ),
            ),
          ],
        ],
      ],
      actions: [
        if (direction == null) ...[
          if (_offerEntranceLink) _entranceLinkActions(),
          if (_currentUnpairedWait != null)
            _button(
              '繼續未配對升降機',
              'Resume unpaired lift',
              _resumeUnpairedLift,
              filled: true,
            ),
          if (_guidedMode &&
              draft.atArrival &&
              !draft.lifts.any((l) => l.waitId == incoming))
            _button('記錄升降機候梯點', 'Record lift waiting point', () => _lift()),
          _chooseDirection(),
        ] else if (draft.hasApproach)
          ..._captureArrivalActions()
        else ...[
          // Reserve the two physical-arrival actions throughout automatic
          // capture. A new frame enables them, but never moves the shutter.
          // Their handlers still require reviewed approach and fresh endpoint
          // images; choosing a place does not create a route.
          if (_guidedMode && _collecting)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _button(
                    '已到分叉或固定地標',
                    'At the junction or landmark',
                    _candidates?.frames.isNotEmpty == true
                        ? () => _arrivedWithCandidates(MallPointKind.waypoint)
                        : null,
                    filled: true,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _button(
                    '已到店門',
                    'At the shop entrance',
                    _candidates?.frames.isNotEmpty == true
                        ? () => _arrivedWithCandidates(MallPointKind.door)
                        : null,
                    filled: true,
                  ),
                ),
              ],
            ),
          if (_guidedMode && _collecting)
            _button(
              '已到升降機',
              'At the lift waiting point',
              _candidates?.frames.isNotEmpty == true
                  ? () => _arriveAtLift(automatic: true)
                  : null,
              filled: true,
            ),
          ..._photoControls(),
        ],
      ],
    );
  }

  ({List<Widget> details, List<Widget> actions}) _recording() {
    if (_pendingLift case final lift?) return _liftRecordingStep(lift);
    final cameraBusy =
        _camera.status == RouteCaptureStatus.starting ||
        _camera.status == RouteCaptureStatus.stopping;
    final cameraStatus = mallCameraStatus(settings, _camera.status);
    final step = _camera.running ? _recordingStep() : null;
    return (
      details: [
        if (_guidedMode) ...?step?.details,
        Text(
          '${draft.name} · ${draft.floor.label}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        for (final entry in draft.unfinished.entries)
          if (draft.approaches.containsKey(entry.key) &&
              draft.direction == null)
            _button(
              '核實並補錄草稿：${draft.node(entry.key)!.name} · ${mallDirection(settings, entry.value)}',
              'Verify and resume draft: ${draft.node(entry.key)!.name} · ${mallDirection(settings, entry.value)}',
              !_camera.running
                  ? null
                  : () => _beginDirection(entry.value, from: entry.key),
            ),
        if (_guidedMode)
          Semantics(
            header: true,
            child: Text(t('商場錄製進度', 'Mall recording progress')),
          ),
        if (cameraStatus != null)
          Semantics(liveRegion: true, child: Text(cameraStatus)),
        if (_collecting && _candidateHint != null)
          if (_guidedMode && _candidateIssue != null)
            ExcludeSemantics(child: Text(_candidateHint!))
          else
            Text(_candidateHint!),
        if (!_guidedMode) ...?step?.details,
        if (_camera.running && draft.approaches.isNotEmpty)
          TextButton.icon(
            onPressed: _busy ? null : _moreRecordingActions,
            icon: const Icon(Icons.more_horiz),
            label: Text(t('更多操作', 'More actions')),
          ),
        if (_guidedMode && !cameraBusy)
          TextButton(
            onPressed: _busy ? null : _confirmGuidedExit,
            child: Text(t('暫存及離開', 'Save progress and leave')),
          ),
      ],
      actions: [
        if (_camera.running)
          ...?step?.actions
        else if (_camera.status == RouteCaptureStatus.stopUnconfirmed)
          _button('重試停止相機', 'Retry stopping camera', _camera.stop, filled: true)
        else if (!cameraBusy)
          _button(
            '開啟錄路相機',
            'Start recording camera',
            !_camera.supported
                ? null
                : () => _camera.start(
                    draft.id,
                    draft.baseRevision + 1,
                    monitorHealth: true,
                  ),
            filled: true,
          ),
        if (!cameraBusy && draft.hasStart && draft.direction == null)
          _button(
            '完成錄製，檢查路線',
            'Finish recording and review route',
            () => _finishRecording(reviewFinalDoor: _recordedDoor != null),
          ),
        if (draft.direction != null && !cameraBusy)
          _button(
            '保留起點及方向，檢查路線',
            'Keep start and direction, review route',
            _finishRecording,
          ),
      ],
    );
  }

  Future<void> _finishRecording({bool reviewFinalDoor = false}) =>
      _act(() async {
        await _cancelCandidates();
        if (!mounted) return;
        if (draft.direction != null) {
          draft.interruptCapture(discardUnanchoredSigns: _guidedMode);
        }
        if (!await _camera.stop() || !mounted) return;
        await _checkpoint();
        if (_checkpointBlocked || !mounted) return;
        // Keep the review page available for recovery if the write fails.
        setState(() => _reviewing = true);
        if (_needsTopologyReview ||
            (reviewFinalDoor && draft.pendingSigns.isEmpty)) {
          // Companion sees the exact complete uncommitted graph, with the
          // original camera stopped, before returning to explicit review/save.
          // Stopping the camera clears the transient door panel. Carry only
          // the explicit review intent into this page, never camera evidence.
          await _showTopology(finalDoorReviewed: reviewFinalDoor);
        }
      });

  Future<void> _showTopology({bool finalDoorReviewed = false}) async {
    if (!mounted ||
        _camera.running ||
        _camera.status == RouteCaptureStatus.stopUnconfirmed ||
        !_reviewing) {
      return;
    }
    final map = draft.previewMap();
    final direct =
        (_guidedMode || (finalDoorReviewed && draft.shopCount > 0)) &&
        draft.pendingSigns.isEmpty &&
        !_checkpointBlocked &&
        !_publicationUnconfirmed &&
        !_published;
    final requested = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MallTopologyPage(
          map: map,
          settings: settings,
          verifiedViewIds: {for (final view in draft.views) view.viewId},
          beforeMap: widget.repairBaseline,
          unsaved: true,
          canSave: direct,
        ),
      ),
    );
    if (requested == false &&
        mounted &&
        _reviewing &&
        !_camera.running &&
        !_published &&
        !_publicationUnconfirmed &&
        !_checkpointBlocked) {
      setState(() {
        _reviewing = false;
        _notice = t(
          '路線未儲存。返到已錄位置，開返相機再補錄。',
          'Route not saved. Return to a recorded position and reopen the camera to add recordings.',
        );
      });
      return;
    }
    if (requested == true &&
        mounted &&
        direct &&
        !_camera.running &&
        _camera.status != RouteCaptureStatus.stopUnconfirmed &&
        _reviewing &&
        !_checkpointBlocked &&
        !_publicationUnconfirmed &&
        !_published &&
        draft.pendingSigns.isEmpty) {
      await _saveRecording();
    }
  }

  // A lost acknowledgement is not permission to create another version.
  Future<MallSavedMap?> _publishCandidate() async {
    final session = _guided;
    if (session == null) return widget.store.saveRecording(draft);
    try {
      return await session.publish();
    } on RouteStoreFailure catch (failure) {
      bool verifiedCapacityRefusal = false;
      try {
        final same = await MallGuidedSession.reconcilePublished(
          session.entry,
          session.store,
          session.journal,
        );
        if (same != null) return same;
        verifiedCapacityRefusal =
            failure.problem == RouteProblem.capacity &&
            await _unchangedPublicationBase();
      } on RouteStoreFailure {
        /* Cannot verify the write. */
      }
      // Only a verified capacity refusal can use the existing explicit fallback.
      if (verifiedCapacityRefusal) rethrow;
      _publicationUnconfirmed = true;
      _notice = t(
        '正式儲存結果未能確認。請先核對，唔好重複發布。',
        'Publication could not be confirmed. Check the result before publishing again.',
      );
      return null;
    }
  }

  Future<bool> _unchangedPublicationBase() async {
    final item = (await widget.store.list())
        .where((row) => row.id == draft.id)
        .firstOrNull;
    return draft.baseRevision == 0 && draft.baseVersion == 0 && item == null ||
        item != null &&
            item.problem == null &&
            item.name == draft.name &&
            item.revision == draft.baseRevision &&
            item.activeVersion == draft.baseVersion;
  }

  Future<void> _checkPublication() async {
    final session = _guided!;
    try {
      final same = await MallGuidedSession.reconcilePublished(
        session.entry,
        session.store,
        session.journal,
      );
      if (same != null) {
        await _completePublication(same);
        return;
      }
      if (await _unchangedPublicationBase()) {
        await _checkpoint();
        _publicationUnconfirmed = false;
        if (!_checkpointBlocked) {
          _notice = t(
            '已核對：未有發布新路網。可重新確認儲存。',
            'Verified: no new map was published. You can explicitly save again.',
          );
        }
        return;
      }
    } catch (_) {
      /* Preserve the last confirmed journal, never assume. */
    }
    _notice = t(
      '仍未能核對正式儲存結果。保留草稿，請返回管理頁再核對。',
      'Still unable to verify publication. Keep the draft and check the management list.',
    );
  }

  Future<void> _saveRecording() async {
    for (final sign in draft.pendingSigns.toList()) {
      draft.reviewSign(sign.id, sign.confirmedName!);
    }
    MallSavedMap? saved;
    try {
      saved = await _publishCandidate();
    } on RouteStoreFailure catch (failure) {
      final extras = draft.newIntermediateCount;
      if (failure.problem != RouteProblem.capacity || extras == 0) rethrow;
      if (!mounted) return;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t('路網儲存上限', 'Mall map storage limit')),
          content: Text(
            t(
              '可選擇移除今次新增嘅 $extras 張額外沿途參照再試。原有路網、起點、到達前位置、終點及其他資料保留；若歷史版本已滿仍可能儲存失敗。',
              'You can remove only the $extras new optional earlier views and retry. Existing map, starts, approach, endpoints and other data are retained; a full version history may still prevent saving.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('保留相片，返回覆核', 'Keep views and review')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('移除新增沿途相並重試', 'Remove new extras and retry')),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) {
        if (mounted) {
          _notice = t(
            '尚未儲存，所有相片保留喺呢次覆核。',
            'Not saved. All views remain in this review.',
          );
        }
        return;
      }
      draft.discardNewIntermediateViews();
      saved = await _publishCandidate();
    }
    if (saved != null) await _completePublication(saved);
  }

  Future<void> _completePublication(MallSavedMap saved) async {
    _published = true;
    if (_guided case final session?) {
      try {
        await session.discardJournal();
      } on RouteStoreFailure {
        if (mounted) {
          await showDialog<void>(
            context: context,
            builder: (dialog) => AlertDialog(
              scrollable: true,
              title: _guidedDialogLabel('路線已儲存', 'Map published', 'Map saved'),
              content: Text(
                t(
                  '草稿清理未完成，可稍後喺錄路草稿頁核對。請勿重複儲存。',
                  'Draft cleanup is pending. Check the recording draft list later; do not publish again.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(t('知道', 'OK')),
                ),
              ],
            ),
          );
        }
      }
    }
    if (mounted) Navigator.pop(context, saved);
  }

  ({List<Widget> details, List<Widget> actions}) _review() {
    final signs = draft.pendingSigns;
    final reviewedMap = _guidedMode ? draft.previewMap() : null;
    final remaining = signs.where((sign) => sign.confirmedName == null).length;
    final readyToSave = remaining == 0;
    final reviewOrder = [
      ...signs.where((sign) => sign.confirmedName == null),
      ...signs.where((sign) => sign.confirmedName != null),
    ];
    return (
      details: [
        if (draft.newIntermediateCount > 0)
          Text(
            t(
              '今次新增 ${draft.newIntermediateCount} 張沿途參照；只用於本段進度確認，唔係終點。',
              '${draft.newIntermediateCount} new earlier views for this passage progress only, not arrival.',
            ),
          ),
        Text(
          t(
            '已核對 ${draft.segmentCount} 段，${draft.shopCount} 個目的地。可再拍 ${draft.remainingViews} 張。',
            '${draft.segmentCount} verified passages, ${draft.shopCount} destinations. Room for ${draft.remainingViews} more views.',
          ),
        ),
        _button(
          '檢查路線圖（未儲存）',
          'Review route map (not saved)',
          () => _act(_showTopology),
        ),
        for (final sign in reviewOrder)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (reviewedMap?.nodes[sign.nodeId]?.floorId
                      case final floorId?)
                    if (reviewedMap?.floors[floorId]?.label case final floor?)
                      Text(t('樓層：$floor', 'Floor: $floor')),
                  ExcludeSemantics(
                    child: Image.memory(sign.capture.frame.bytes, height: 110),
                  ),
                  Text(
                    sign.confirmedName != null
                        ? t(
                            '已核對店名 ${sign.suggestion}',
                            'Confirmed name ${sign.suggestion}',
                          )
                        : sign.suggestion.isEmpty
                        ? t('未讀到文字，可補店名。', 'Enter a name for the sign.')
                        : t(
                            '相機讀到 ${sign.suggestion}',
                            'Camera read ${sign.suggestion}',
                          ),
                  ),
                  _button(
                    sign.confirmedName == null ? '覆核店名' : '修改店名',
                    sign.confirmedName == null
                        ? 'Review sign name'
                        : 'Edit sign name',
                    () => _reviewSign(sign),
                  ),
                  _button(
                    '略過店招',
                    'Skip sign',
                    () => _act(() async {
                      draft.reviewSign(sign.id, null);
                      await _checkpoint();
                    }),
                  ),
                ],
              ),
            ),
          ),
        for (final lift in draft.lifts)
          Text(
            lift.exitId == null
                ? t(
                    _guidedMode
                        ? '${lift.group} 未配對，唔可用作跨樓層導航。'
                        : '${lift.group} 未配對，只存草稿。',
                    _guidedMode
                        ? '${lift.group} unpaired. Not available for cross-floor guidance.'
                        : '${lift.group} unpaired. Draft only.',
                  )
                : t(
                    '${lift.group} 由 ${draft.floorLabel(lift.waitId)} 到 ${draft.floorLabel(lift.exitId!)}',
                    '${lift.group} from ${draft.floorLabel(lift.waitId)} to ${draft.floorLabel(lift.exitId!)}',
                  ),
          ),
        for (final exit in draft.exits)
          if (draft.node(exit.gateStartId) case final gate?)
            Text(
              t('已核實戶外出口：${gate.name}', 'Verified outdoor exit: ${gate.name}'),
            ),
        for (final key in draft.unfinished.keys)
          Text(
            t(
              '${draft.node(key)!.name} 有未完成草稿，唔會用嚟帶路。',
              'Unfinished passage at ${draft.node(key)!.name}. Excluded from guidance.',
            ),
          ),
        if (readyToSave)
          Text(
            t(
              '路線未儲存。檢查位置同方向後，撳「儲存路線」。',
              'Route not saved. Check the places and directions, then select Save route.',
            ),
          ),
      ],
      actions: [
        if (remaining > 0)
          Semantics(
            liveRegion: true,
            child: Text(
              t(
                '尚有 $remaining 個店招未覆核；覆核或略過後先可以儲存。',
                '$remaining sign(s) still need review. Review or skip before saving.',
              ),
            ),
          ),
        _button(
          '儲存路線',
          'Save route',
          readyToSave ? () => _act(_saveRecording) : null,
          filled: true,
        ),
        _button(
          '返回錄路',
          'Back to recording',
          () => setState(() => _reviewing = false),
        ),
      ],
    );
  }

  _CompanionPhase get _phase {
    if (_published) return _CompanionPhase.saved;
    if (_publicationUnconfirmed || _checkpointBlocked) {
      return _CompanionPhase.saving;
    }
    if (_reviewing) return _CompanionPhase.reviewing;
    if (_camera.status == RouteCaptureStatus.starting) {
      return _CompanionPhase.startingCamera;
    }
    if (_camera.status == RouteCaptureStatus.stopping) {
      return _CompanionPhase.stoppingCamera;
    }
    if (_camera.status == RouteCaptureStatus.stopUnconfirmed) {
      return _CompanionPhase.stopUnconfirmed;
    }
    if (_pendingLift != null && !_targetFloorSelected) {
      return _CompanionPhase.transfer;
    }
    if (!_camera.running) return _CompanionPhase.paused;
    if (_pendingLift != null) return _CompanionPhase.exit;
    if (_returnActive) return _CompanionPhase.checkReturn;
    if (_candidateReview) return _CompanionPhase.reviewingCandidates;
    if (_collecting) return _CompanionPhase.walking;
    if (draft.hasApproach) return _CompanionPhase.endpoint;
    if (draft.direction != null) return _CompanionPhase.approaching;
    return draft.incomingId == null
        ? _CompanionPhase.checkStart
        : _CompanionPhase.ready;
  }

  Widget _guidedDockStatus() {
    final count = _candidates?.frames.length ?? 0;
    final short = switch (_phase) {
      _CompanionPhase.walking => t(
        '已暫存 $count 張（未儲存）',
        '$count photos held (not saved)',
      ),
      _CompanionPhase.startingCamera => t('開啟相機中', 'Starting camera'),
      _CompanionPhase.stoppingCamera => t('停止相機中', 'Stopping camera'),
      _CompanionPhase.stopUnconfirmed => t('停止相機未確認', 'Stop not confirmed'),
      _CompanionPhase.transfer => t('待確認到達樓層', 'Verify floor reached'),
      _CompanionPhase.paused => t('相機未開啟', 'Camera stopped'),
      _CompanionPhase.exit => t('待拍攝升降機出口', 'Capture lift exit'),
      _CompanionPhase.endpoint => t('待拍攝實際終點', 'Capture actual endpoint'),
      _CompanionPhase.approaching => t(
        '待拍攝到達前嘅畫面',
        'Photograph the view before arrival',
      ),
      _CompanionPhase.checkStart ||
      _CompanionPhase.checkReturn => t('待核對現場位置', 'Verify position'),
      _CompanionPhase.ready => t('位置已記錄', 'Place recorded'),
      _CompanionPhase.reviewingCandidates => t(
        '核對沿路相片',
        'Reviewing route photos',
      ),
      _CompanionPhase.reviewing => t('核對路線', 'Reviewing route'),
      _CompanionPhase.saving => t('待核對儲存結果', 'Check save result'),
      _CompanionPhase.saved => t('路線已儲存', 'Route saved'),
    };
    return Semantics(
      key: _collecting
          ? const ValueKey('guided-candidate-count')
          : const ValueKey('guided-live-status'),
      // The current count remains readable. Don't announce each new frame.
      liveRegion: !_collecting,
      child: Text(
        [
          short,
          draft.floor.label,
          if (draft.incomingId case final id?) draft.node(id)?.name,
        ].whereType<String>().join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: _collecting
            ? t(
                '錄製樓層 ${draft.floor.label}，自動取景：已暫存 $count 張。相片未儲存，需同行者覆核。',
                'Recording floor ${draft.floor.label}. Automatic capture: $count photos held, not saved. Companion review required.',
              )
            : t(
                '錄製樓層 ${draft.floor.label}，${draft.incomingId == null ? "" : draft.node(draft.incomingId!)?.name ?? ""}，$short',
                'Recording floor ${draft.floor.label}, ${draft.incomingId == null ? "" : draft.node(draft.incomingId!)?.name ?? ""}, $short',
              ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _boundedGuidedDock(
    BoxConstraints body,
    List<Widget> actions, {
    required bool showStatus,
  }) {
    // Reserve at least 64 px for the live preview and 72 px for the
    // independently scrollable details. Do not reserve extra space while
    // walking: the three arrival choices and two photo controls must fit
    // before less frequently used actions in the secondary scroll area.
    final reserve = showStatus && _camera.running && body.maxHeight >= 420
        ? 136.0
        : body.maxHeight >= 240
        ? 48.0
        : 0.0;
    final height = (body.maxHeight - 4 - reserve).clamp(0.0, body.maxHeight);
    final leading = <Widget>[
      if (showStatus) _guidedDockStatus(),
      if (actions.isNotEmpty) actions.first,
    ];
    final secondary = actions.skip(1).toList();
    Widget scroll(List<Widget> children, {Key? key}) => SingleChildScrollView(
      key: key,
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: children,
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: LayoutBuilder(
          builder: (context, dock) {
            // When the keyboard leaves almost no room, all controls still have
            // a scroll path instead of overflowing the underlying route.
            if (dock.maxHeight < 140 || secondary.isEmpty) {
              return scroll([
                ...leading,
                ...secondary,
              ], key: const ValueKey('guided-dock-all-scroll'));
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: dock.maxHeight * .65),
                  child: scroll(
                    leading,
                    key: const ValueKey('guided-dock-primary-scroll'),
                  ),
                ),
                Flexible(
                  child: scroll(
                    secondary,
                    key: const ValueKey('guided-dock-secondary-scroll'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _body() {
    final parts = _publicationUnconfirmed
        ? (
            details: <Widget>[
              Text(
                t(
                  '唔會重複發布。先核對正式儲存結果。',
                  'Do not publish twice. Check the publication result first.',
                ),
              ),
            ],
            actions: <Widget>[
              _button(
                '核對正式儲存結果',
                'Check publication result',
                () => _act(_checkPublication, allowBlocked: true),
                filled: true,
              ),
            ],
          )
        : _checkpointBlocked
        ? (
            details: <Widget>[
              Text(
                t(
                  '上一次已確認嘅進度仍保留。請重試儲存今次進度。',
                  'The last confirmed progress is retained. Retry saving this progress.',
                ),
              ),
            ],
            actions: <Widget>[
              _button(
                '重試保存錄路進度',
                'Retry saving recording progress',
                () => _act(_checkpoint, allowBlocked: true),
                filled: true,
              ),
            ],
          )
        : _reviewing
        ? _review()
        : _recording();
    return LayoutBuilder(
      builder: (context, body) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.repairDescription case final label?)
            TextButton(
              key: const ValueKey('mall-repair-target-details'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  scrollable: true,
                  title: Text(t('今次補錄嘅路段', 'Passage to record')),
                  content: Text(
                    t(
                      '今次只補錄：$label。繼續前，請核對現場位置同面向。',
                      'Record only: $label. Verify your actual location and facing before continuing.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(t('返回', 'Back')),
                    ),
                  ],
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t('今次補錄：$label', 'Recording to repair: $label'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      semanticsLabel: t(
                        '查看今次補錄嘅路段：$label。仍須核對現場位置及面向。',
                        'View the passage to record: $label. Verify the actual position and facing.',
                      ),
                    ),
                  ),
                  const Icon(Icons.info_outline),
                ],
              ),
            ),
          SizedBox(
            height: 4,
            child: _busy ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final preview =
                    !_publicationUnconfirmed &&
                    !_checkpointBlocked &&
                    !_reviewing &&
                    _camera.running;
                final compact =
                    MediaQuery.textScalerOf(context).scale(16) > 22 ||
                    body.maxWidth < 360;
                // Keep the familiar camera-first layout when room permits;
                // reserve the fixed dock first, then shrink the preview so
                // the details can still scroll independently.
                final previewHeight =
                    (_guidedMode && compact
                            ? (constraints.maxHeight * .34).clamp(64.0, 160.0)
                            : body.maxHeight * (compact ? .43 : .65))
                        .clamp(
                          0.0,
                          (constraints.maxHeight - 72).clamp(
                            0.0,
                            constraints.maxHeight,
                          ),
                        );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (preview && previewHeight >= 48)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                        child: MallPreview(
                          key: const ValueKey('mall-record-preview'),
                          height: previewHeight,
                          builder: widget.previewBuilder,
                        ),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            if (_notice != null)
                              Semantics(
                                liveRegion: true,
                                child: Text(_notice!),
                              ),
                            ...parts.details,
                            if (_guidedMode)
                              Semantics(
                                liveRegion: _savingDraft || _checkpointBlocked,
                                child: Text(
                                  _saveStatus(),
                                  key: const ValueKey('mall-draft-save-status'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Material(
            key: const ValueKey('mall-record-action-dock'),
            color: Theme.of(context).colorScheme.surface,
            child: _guidedMode
                ? _boundedGuidedDock(
                    body,
                    parts.actions,
                    showStatus:
                        !_reviewing &&
                        !_checkpointBlocked &&
                        !_publicationUnconfirmed,
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 4,
                      children: parts.actions,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmGuidedExit() async {
    final choice = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: _guidedDialogLabel(
          '離開智能錄路？',
          'Leave guided recording?',
          'Leave recording?',
        ),
        content: Text(
          t(
            '今次錄製：${draft.segmentCount} 條路段、${draft.shopCount} 間店舖。${draft.direction != null ? "目前路段尚未完成。" : ""}已確認嘅草稿可以稍後繼續。放棄本次錄製只會移除呢份草稿，唔會刪除正式路網或舊版本。未確認相片唔會成為正式路網。',
            'This recording: ${draft.segmentCount} passages, ${draft.shopCount} shops. ${draft.direction != null ? "The current passage is unfinished. " : ""}Keep confirmed draft progress to resume later. Discard removes only this draft, never published maps or past versions. Unconfirmed photos do not become a published map.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: _guidedDialogLabel('返回錄路', 'Keep recording', 'Continue'),
          ),
          if (!_publicationUnconfirmed)
            TextButton(
              onPressed: () => Navigator.pop(dialog, 2),
              child: _guidedDialogLabel(
                '放棄本次錄製',
                'Discard this recording',
                'Discard draft',
              ),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, 1),
            child: (_checkpointBlocked || _publicationUnconfirmed)
                ? _guidedDialogLabel(
                    '保留上次確認進度並離開',
                    'Keep last confirmed progress and leave',
                    'Keep prior & leave',
                  )
                : _guidedDialogLabel(
                    '保留錄路進度並離開',
                    'Keep progress and leave',
                    'Keep & leave',
                  ),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    await _act(() async {
      await _cancelCandidates();
      if (!await _camera.stop() || !mounted) return;
      if (choice == 2) {
        await _guided!.discardJournal();
      } else if (!_checkpointBlocked && !_publicationUnconfirmed) {
        await _checkpoint();
        if (_checkpointBlocked) return;
      }
      if (mounted) Navigator.pop(context);
    }, allowBlocked: true);
  }

  Future<void> _confirmDiscard() async {
    if (_guidedMode) {
      await _confirmGuidedExit();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('放棄未儲存嘅錄路改動？', 'Discard unsaved recording changes?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('返回錄路', 'Keep recording')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('放棄改動', 'Discard changes')),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope<MallSavedMap>(
    canPop: !_guidedMode && !_busy && !draft.hasStart,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) {
        unawaited(_camera.stop());
      } else if (!_busy) {
        unawaited(_confirmDiscard());
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          t(
            _reviewing
                ? (_guidedMode ? '檢查路線（未儲存）' : '檢查店招（路線未儲存）')
                : _guidedMode
                ? '智能錄路'
                : '錄商場路網',
            _reviewing
                ? (_guidedMode
                      ? 'Review route (not saved)'
                      : 'Review signs (route not saved)')
                : _guidedMode
                ? 'Guided recording'
                : 'Record mall map',
          ),
        ),
        actions: [
          if (!_checkpointBlocked && !_reviewing && _camera.running)
            IconButton(
              tooltip: t('暫停相機', 'Pause camera'),
              onPressed: _busy
                  ? null
                  : () => _camera.stop(reason: RouteCaptureStatus.paused),
              icon: const Icon(Icons.pause_circle_outline),
            ),
        ],
      ),
      body: SafeArea(child: canRecord ? _body() : storageCheckBody()),
    ),
  );
}

/// Only the companion's explicit selection can authorize a candidate as an
/// approach. The original arrival/turn/door capture remains a separate action.
class _MallCandidateReviewDialog extends StatefulWidget {
  const _MallCandidateReviewDialog({
    required this.settings,
    required this.buffer,
    required this.valid,
    this.recommend = false,
    this.arrivedAt,
    this.extraLimit = 2,
  });
  final AppSettings settings;
  final MallCandidateBuffer buffer;
  final ValueNotifier<bool> valid;
  final bool recommend;
  final MallPointKind? arrivedAt;
  final int extraLimit;
  @override
  State<_MallCandidateReviewDialog> createState() =>
      _MallCandidateReviewDialogState();
}

class _MallCandidateReviewDialogState
    extends State<_MallCandidateReviewDialog> {
  int? _approach;
  final _earlier = <int>{};
  final _recommended = <int>{};
  bool _showAll = false;

  @override
  void initState() {
    super.initState();
    if (widget.recommend &&
        widget.valid.value &&
        widget.buffer.frames.isNotEmpty) {
      final suggested = recommendedMallCandidateIndices(
        widget.buffer.frames.length,
        widget.extraLimit,
      )!;
      _approach = suggested.approach;
      _earlier.addAll(suggested.earlier);
      _recommended.addAll([suggested.approach, ...suggested.earlier]);
    }
  }

  String t(String zh, String en) => mallText(widget.settings, zh, en);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.valid,
    builder: (context, valid, _) {
      final frames = valid
          ? widget.buffer.frames
          : const <MallCandidateFrame>[];
      final selected = _approach;
      final compact =
          MediaQuery.textScalerOf(context).scale(16) > 22 ||
          MediaQuery.sizeOf(context).width < 360;
      final title = t('揀沿路相片', 'Choose route photos');
      final cancel = t('取消，手動補拍', 'Cancel and capture manually');
      final accept = t('使用所選相片', 'Use selected photos');
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              compact ? t('揀沿路相片', 'Choose photos') : title,
              semanticsLabel: title,
            ),
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('smart-candidate-review-scroll'),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        if (frames.isEmpty)
                          Text(
                            t(
                              '候選已撤回。返回手動錄路。',
                              'Candidates withdrawn. Return to manual recording.',
                            ),
                          )
                        else ...[
                          if (widget.arrivedAt != null)
                            Semantics(
                              header: true,
                              child: Text(
                                t('企定，暫時唔好轉身。', 'Stop. Do not turn yet.'),
                              ),
                            ),
                          Text(switch (widget.arrivedAt) {
                            MallPointKind.door => t(
                              '只揀行近呢個店門之前嘅相。',
                              'Choose a photo taken before you reached this shop door.',
                            ),
                            MallPointKind.waypoint => t(
                              '揀一張由上一個位置行近呢個分叉或地標時嘅相。',
                              'Choose a photo showing how you approached this junction or landmark from the last point.',
                            ),
                            _ => t(
                              '揀一張仍然行緊去下一個地標嘅相，唔好揀已到地標嗰張。需要時可加最多兩張較早嘅沿路相片。',
                              'Choose a view taken before you reached the next landmark, not at the landmark. You can also choose up to two earlier photos.',
                            ),
                          }),
                          if (widget.arrivedAt != null)
                            Text(
                              t(
                                '確認前唔好轉身。App 會喺你而家企嘅位置另影一張。',
                                'Keep facing the way you approached. On confirmation, the app takes a separate photo where you stand.',
                              ),
                            ),
                          Text(
                            t(
                              '已暫存 ${frames.length} 張沿途相片，尚未儲存。',
                              '${frames.length} route photos held, not yet saved.',
                            ),
                          ),
                          if (widget.recommend && valid) ...[
                            Text(
                              t(
                                '沿路參照只用嚟核對行程進度；到達前相片記錄點樣接近。分叉、店門、候梯點要另拍實際到達位置。升降機出口另需當地樓層牌及面向。',
                                'Earlier photos check passage progress only. The before-arrival photo records the approach. Junctions, shop doors and lift waits need separate endpoint photos. A lift exit also needs its actual floor sign and facing.',
                              ),
                            ),
                            Text(
                              t(
                                '請親自揀清楚見到同一行進方向通道同固定地標嘅相。唔好揀轉身前或反方向嘅相；如果有人遮擋，等佢行開再拍。',
                                'Choose clear photos of the passage and fixed landmarks in the same travel direction. Do not choose photos from before turning or the opposite direction. If people block the view, wait and retake.',
                              ),
                            ),
                            Text(
                              t(
                                '已建議到達前相片及較早沿途參照。請覆核，可改選或手動補拍。',
                                'Suggested before-arrival photo and earlier route photos. Review, change or capture manually.',
                              ),
                            ),
                          ],
                          if (widget.recommend &&
                              frames.length > _recommended.length)
                            TextButton(
                              onPressed: () =>
                                  setState(() => _showAll = !_showAll),
                              child: Text(
                                _showAll
                                    ? t(
                                        '只睇推薦相片',
                                        'Show recommended photos only',
                                      )
                                    : t('查看其他相片', 'View other photos'),
                              ),
                            ),
                          for (var i = 0; i < frames.length; i++)
                            if (!widget.recommend ||
                                _showAll ||
                                _recommended.contains(i) ||
                                i == selected ||
                                _earlier.contains(i)) ...[
                              ExcludeSemantics(
                                child: Image.memory(
                                  frames[i].capture.frame.bytes,
                                  height: 100,
                                  fit: BoxFit.contain,
                                ),
                              ),
                              Semantics(
                                selected: selected == i,
                                child: OutlinedButton(
                                  onPressed: () => setState(() {
                                    _approach = i;
                                    _earlier.removeWhere((j) => j >= i);
                                  }),
                                  child: Text(
                                    compact
                                        ? t(
                                            '候選 ${i + 1}：選作到達前相片',
                                            'Before-arrival photo ${i + 1}',
                                          )
                                        : t(
                                            '候選 ${i + 1}：選作到達前相片',
                                            'Photo ${i + 1}: use as the before-arrival photo',
                                          ),
                                    semanticsLabel: t(
                                      '候選 ${i + 1}：選作到達前相片',
                                      'Photo ${i + 1}: use as the before-arrival photo',
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                              if (selected == i)
                                Text(
                                  t('已選到達前相片', 'Before-arrival photo selected'),
                                ),
                              if (selected != null && i < selected)
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    t(
                                      '加入途中參考相片 ${i + 1}',
                                      'Add reference photo ${i + 1} along route',
                                    ),
                                  ),
                                  value: _earlier.contains(i),
                                  onChanged:
                                      _earlier.contains(i) ||
                                          _earlier.length < widget.extraLimit
                                      ? (checked) => setState(() {
                                          if (checked == true) {
                                            _earlier.add(i);
                                          } else {
                                            _earlier.remove(i);
                                          }
                                        })
                                      : null,
                                ),
                            ],
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (valid && selected != null && selected < frames.length)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            t(
                              '到達前相片：${selected + 1}；途中參考：${_earlier.length}張',
                              'Before arrival ${selected + 1} · References ${_earlier.length}',
                            ),
                            semanticsLabel: t(
                              '已選相片 ${selected + 1} 作到達前相片，另有 ${_earlier.length} 張途中參考相片',
                              'Photo ${selected + 1} selected as the before-arrival photo, ${_earlier.length} route reference photos selected',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      FilledButton(
                        onPressed:
                            valid &&
                                selected != null &&
                                selected < frames.length
                            ? () => Navigator.pop(
                                context,
                                MallCandidateSelection(
                                  approach: frames[selected].capture,
                                  intermediate: [
                                    for (final i in _earlier.toList()..sort())
                                      frames[i].capture,
                                  ],
                                ),
                              )
                            : null,
                        child: Text(
                          compact ? t('使用所選相片', 'Use photos') : accept,
                          semanticsLabel: accept,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(
                          compact ? t('取消，手動拍', 'Cancel') : cancel,
                          semanticsLabel: cancel,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
