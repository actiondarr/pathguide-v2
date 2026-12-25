import 'dart:async';

import 'package:flutter/material.dart';

import '../navigation/platform_navigation.dart';
import '../navigation/navigation_models.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import '../ui/guide_design.dart';
import 'mall_camera.dart';
import 'mall_candidate_recording.dart';
import 'mall_entrance_alignment.dart';
import 'mall_map.dart';
import 'mall_record_dialogs.dart';
import 'mall_recording.dart';
import 'mall_store.dart';
import 'mall_topology_page.dart';
import 'mall_widgets.dart';

class MallRecordPage extends StatefulWidget {
  const MallRecordPage({
    super.key,
    required this.settings,
    required this.recording,
    required this.store,
    this.previewBuilder,
  });

  final AppSettings settings;
  final MallRecording recording;
  final MallStore store;
  final WidgetBuilder? previewBuilder;

  @override
  State<MallRecordPage> createState() => _MallRecordPageState();
}

class _MallRecordPageState extends State<MallRecordPage> {
  late final _camera = MallCamera()..addListener(_changed);
  bool _busy = false, _reviewing = false, _wasRunning = false;
  String? _notice;
  MallDoorDetails? _recordedDoor;
  bool _smartSelectionPending = false, _smartCompleted = false;
  bool get _needsTopologyReview =>
      _smartCompleted || draft.newIntermediateCount > 0;
  String get _destinationPhotoHint => t(
    '企喺目的地外嘅實際停靠點，保持行近時嘅方向，影入左右兩邊有分別嘅固定景物。',
    'Stand at the actual stopping point outside the destination. Keep facing the way you approached and include distinctive fixed features on both sides.',
  );
  MallRecording get draft => widget.recording;
  AppSettings get settings => widget.settings;
  String t(String zh, String en) => mallText(settings, zh, en);

  MallCandidateBuffer? _candidates;
  Timer? _candidateTimer;
  Future<void>? _candidatePoll;
  int _candidateRun = 0;
  bool _collecting = false, _candidateReview = false;
  final _reviewValid = ValueNotifier(false);

  bool _bound(MallCandidateBuffer buffer) =>
      mounted &&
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
      buffer.add(sample);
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

  Future<void> _reviewCandidates() async {
    final buffer = _candidates;
    if (_busy || !_collecting || buffer == null || !_bound(buffer)) return;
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
          '未有可覆核嘅清晰候選。請手動拍攝接近相片。',
          'No clear candidates to review. Record the approach manually.',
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
          '候選已過期。請手動拍攝接近相片。',
          'Candidates expired. Record the approach manually.',
        );
        return;
      }
      try {
        _applyCandidateSelection(selection);
      } finally {
        _invalidateCandidates();
      }
    });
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
      draft.interruptCapture();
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
  void dispose() {
    _invalidateCandidates();
    _reviewValid.dispose();
    _camera.removeListener(_changed);
    _camera.dispose();
    super.dispose();
  }

  Future<void> _act(FutureOr<void> Function() action) async {
    if (_busy) return;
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
          '沿途候選超出本樓層或商場相片上限。請手動拍攝接近相片，保留基本路段。',
          'Extra candidates exceed the floor or mall limit. Record the approach manually to keep the basic passage.',
        ),
        'Invalid ordered candidates' || 'Interrupted segment' => t(
          '候選及終點未能核對為同一次連續錄路。請重拍接近相片及終點。',
          'Candidates and endpoint could not be verified as one continuous recording. Recapture the approach and endpoint.',
        ),
        'Retake ordered passage together' => t(
          '有序路段唔可以單獨重拍一張。請重新錄製整段，原相保留。',
          'An ordered passage cannot be retaken one view at a time. Record the entire passage again; original views are retained.',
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

  Future<void> _point(MallPointKind kind) async {
    if (_busy || !_camera.running) return;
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
    if (!mounted || image == null) return;
    final values = await showDialog<MallPointEntry>(
      context: context,
      builder: (context) => MallPointDialog(
        settings: settings,
        kind: kind,
        nodes: draft.floorNodes.toList(),
        shops: draft.floorShops.toList(),
        photoLabels: image.recognizedLabels,
        nearbySignLabels: kind == MallPointKind.door
            ? draft.currentPassageSignLabels.toSet().toList()
            : const [],
      ),
    );
    if (!mounted || values == null) return;
    await _act(() async {
      if (kind == MallPointKind.start) {
        draft.recordStart(
          name: values.name,
          facing: mallStartFacing(settings, values.facing),
          capture: image,
          existingNodeId: values.existingNodeId,
        );
        _recordedDoor = null;
        if (!_camera.running) {
          draft.interruptCapture();
          _notice = t(
            '起點已記低。開返相機後，可以由已錄位置繼續。',
            'The start is recorded. Reopen the camera to continue from the recorded position.',
          );
        }
      } else {
        if (!_camera.running || !draft.hasApproach) {
          _notice = t(
            '相機已中斷。請由已錄位置繼續，再拍呢段。',
            'Camera interrupted. Continue from a recorded position and capture this passage again.',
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
      }
    });
  }

  Future<MallCapture?> _takePhoto({bool text = false}) async {
    final result = await _camera.photograph(includeText: text);
    if (result == null && mounted && _notice == null) {
      _notice = _camera.running
          ? t(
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

  Future<void> _continueFrom({String? excludeApproachId}) async {
    final value = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t('揀你而家所在嘅已錄位置', 'Choose your current recorded position')),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              t(
                '請先返回所選位置，面向當初錄製嘅方向。選擇位置唔會自動定位。',
                'Return to the selected position and face the way you did when it was recorded. Selecting a position does not locate you automatically.',
              ),
            ),
          ),
          for (final entry in draft.approaches.entries)
            if (entry.key != excludeApproachId)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, entry.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    entry.value.isStart
                        ? '${draft.node(entry.key)!.name}，${entry.value.label}'
                        : t(
                            '${draft.node(entry.key)!.name}，由${entry.value.label}行過嚟嘅方向',
                            '${draft.node(entry.key)!.name}, facing as you approach from ${entry.value.label}',
                          ),
                  ),
                ),
              ),
        ],
      ),
    );
    if (!mounted || !_camera.running || value == null) return;
    await _act(() {
      draft.continueFrom(value);
      _smartSelectionPending = false;
      _recordedDoor = null;
    });
  }

  Future<void> _photographSign() async {
    MallSignDraft? recorded;
    await _act(() async {
      final image = await _takePhoto(text: true);
      if (image != null && mounted) recorded = draft.recordSign(image);
    });
    final sign = recorded;
    if (!mounted || sign == null) return;
    final name = await _askSignName(sign, duringRecording: true);
    if (!mounted) return;
    setState(() {
      if (name != null) draft.confirmSignName(sign.id, name);
      if (_camera.running) {
        _notice = name == null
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
    final name = await _askSignName(sign);
    if (mounted && name != null) {
      await _act(() => draft.reviewSign(sign.id, name));
    }
  }

  Future<void> _connect() async {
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
    await _act(() => draft.verifyConnection(choice.$1, choice.$2));
  }

  Widget _button(
    String zh,
    String en,
    VoidCallback? action, {
    bool filled = false,
  }) {
    final label = t(zh, en);
    final compact = _compactActions;
    final visible = compact && settings.language == AppLanguage.english
        ? switch (en) {
            'Capture fixed position or junction' => 'Fixed point / junction',
            'Capture destination entrance' => 'Destination entrance',
            'Capture approach photo' => 'Approach photo',
            'Start automatic capture along route' => 'Auto capture',
            'Stop capture and choose route photos' => 'Choose photos',
            'Keep start and direction, finish and review' =>
              'Keep draft & review',
            'Continue recording from here' => 'Continue here',
            'Finish this recording and save map' => 'Finish & save',
            'Finish this recording and review unsaved map' =>
              'Review unsaved map',
            'Start recording camera' => 'Start camera',
            'Continue after reaching a recorded position' =>
              'Continue at saved point',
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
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
    await _cancelCandidates();
    if (!mounted || !_camera.running) return;
    final image = await _takePhoto();
    if (image != null &&
        mounted &&
        _camera.running &&
        draft.direction != null) {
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

  Future<void> _recordDeparture() async {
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
      if (image == null || !current()) return;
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
    });
  }

  Future<void> _recordOutdoorExit() async {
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
    await _act(() {
      // Core validates same node, actual arrival and verified gate.
      draft.recordExit(gateId);
      _recordedDoor = null;
      _notice = t(
        '已記錄戶外出口：$name。請儲存路網。',
        'Outdoor exit recorded: $name. Save the map.',
      );
    });
  }

  Future<void> _connectGate() => _act(() async {
    final id = draft.incomingId;
    if (id == null || !draft.atStart) return;
    LocationFix? fix;
    try {
      fix = await NativeNavigationServices(MapProvider.apple).current();
    } catch (_) {
      // A failed location request must leave an existing link untouched.
    }
    if (!mounted || id != draft.incomingId || !_camera.running) return;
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
    var accessible = false;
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
    draft.connectGate(
      MallGate(id, point, accuracy: fix.accuracy, stepFree: accessible),
    );
    _notice = t('已連接戶外入口，請儲存路網。', 'Entrance linked. Save the map.');
  });

  Future<void> _lift([MallLift? waiting]) async {
    final arrival = draft.incomingId;
    String value = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          waiting == null
              ? t('確認目前位置係候梯點', 'Confirm lift waiting point')
              : t(
                  '確認同一組升降機 ${waiting.group} 嘅出口及面向',
                  'Confirm exit and facing for lift ${waiting.group}',
                ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (waiting != null)
                Text(
                  t(
                    '出口參照必須拍到目的層獨有嘅固定樓層標示，唔可以用按鈕。',
                    'Include a unique fixed floor sign in the exit view. Never use a button.',
                  ),
                ),
              TextField(
                onChanged: (s) => value = s.trim(),
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: waiting == null
                      ? t('升降機組別', 'Lift group')
                      : t('現場樓層牌文字', 'Text on the floor sign at this location'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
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
        arrival != draft.incomingId) {
      return;
    }
    await _act(() {
      if (waiting == null) {
        draft.recordLiftWait(value);
      } else {
        draft.pairLift(waiting.waitId, value);
      }
      _notice = waiting == null
          ? t(
              '已記低候梯點。儲存後補錄目的層出口起點。',
              'Waiting point recorded. Save and add the exit start on the target floor.',
            )
          : t('已配對，請錄往店舖嘅路段。', 'Paired. Record the walk to the shop.');
    });
  }

  Future<void> _retake() async {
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
                  'approach' => t('接近', 'Approach'),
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
      draft.replaceReference(id, image);
      _recordedDoor = null;
      _notice = t('已替換，請覆核後儲存。', 'View replaced. Review before saving.');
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
    await _act(() {
      draft.cancelSegment();
      _smartSelectionPending = false;
    });
  }

  Future<void> _moreRecordingActions() async {
    if (_collecting || _candidateReview) await _cancelCandidates();
    if (!mounted || !_camera.running) return;
    final incoming = draft.incomingId;
    final direction = draft.direction;
    final actions = <(String, String, FutureOr<void> Function())>[
      if (incoming != null) ('拍沿路店招', 'Photograph a sign', _photographSign),
      if (draft.hasApproach)
        ('重拍接近相片', 'Retake approach photo', _captureApproach),
      if (direction != null) ('取消呢段', 'Discard this passage', _cancelPassage),
      if (direction == null) ...[
        if (incoming != null)
          (
            '到達已錄位置後繼續',
            'Continue after reaching a recorded position',
            _continueFrom,
          ),
        if (draft.atStart) ('連接戶外入口', 'Link outdoor entrance', _connectGate),
        if (draft.atArrival && !draft.lifts.any((l) => l.waitId == incoming))
          ('記錄升降機候梯點', 'Record lift waiting point', () => _lift()),
        if (draft.atStart)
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

  Widget _nextStep(String zh, String en) => Semantics(
    liveRegion: true,
    child: Text(t(zh, en), style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _chooseDirection() => Row(
    spacing: 8,
    children: [
      for (final (direction, _, _) in mallDirectionButtons)
        Expanded(
          child: OutlinedButton(
            onPressed: _busy
                ? null
                : () => _act(() => draft.beginSegment(direction)),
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

  Widget _captureArrivalActions() {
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
    // Full-width alternate actions avoid pathological wrapping at 2x.
    return _compactActions
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: choices,
          )
        : Row(
            spacing: 8,
            children: [for (final button in choices) Expanded(child: button)],
          );
  }

  ({List<Widget> details, List<Widget> actions}) _recordingStep() {
    final incoming = draft.incomingId;
    final direction = draft.direction;
    if (incoming == null) {
      if (draft.approaches.isEmpty) {
        return (
          details: [
            _nextStep(
              '企喺實際出發位置，手機向前，對準易認嘅固定景物。',
              'Stand at the actual starting point and aim the phone forward at a distinctive fixed feature.',
            ),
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
            t('入口位於行走方向$side。', 'As you approached, the entrance was $side.'),
          ),
          if (_departureNode != null)
            _button(
              '由目的地另錄離開方向',
              'Record a separate departure from destination',
              _recordDeparture,
            ),
          if (draft.exitGateChoices.isNotEmpty)
            _button('記錄戶外出口', 'Record outdoor exit', _recordOutdoorExit),
          _button(
            '到達已錄位置後繼續',
            'Continue after reaching a recorded position',
            () => _continueFrom(excludeApproachId: incoming),
          ),
        ],
        actions: [
          _button(
            '由目前位置繼續錄路',
            'Continue recording from here',
            () => setState(() => _recordedDoor = null),
            filled: true,
          ),
        ],
      );
    }
    final name = draft.node(incoming)!.name;
    return (
      details: [
        if (!draft.hasApproach) Text(t('已記低 $name', 'Recorded $name')),
        if (direction == null) ...[
          _nextStep(
            '揀下一段要行嘅方向。以目前記錄嘅面向為準。',
            'Choose the direction for the next passage relative to the recorded facing.',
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
          if (!draft.hasApproach)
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
              'Approach view captured. Walk to the landmark, junction or shop entrance, stop and keep facing the way you approached.',
            ),
            Text(_destinationPhotoHint),
          ] else ...[
            _nextStep(
              '到地標、分叉或店門前幾步停低，手機向前。先拍到達前嘅畫面，未到點住。',
              'Stop a few steps before the landmark, junction or shop entrance. Aim forward and capture the approach view before reaching it.',
            ),
            if (_collecting)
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
        if (direction == null)
          _chooseDirection()
        else if (draft.hasApproach)
          _captureArrivalActions()
        else ...[
          _button(
            _collecting ? '停止取景，揀沿路相片' : '開始沿路自動取景',
            _collecting
                ? 'Stop capture and choose route photos'
                : 'Start automatic capture along route',
            _candidateReview
                ? null
                : _collecting
                ? _reviewCandidates
                : _startCandidates,
            filled: _collecting,
          ),
          _shutter('拍攝接近相片', 'Capture approach photo', _captureApproach),
        ],
      ],
    );
  }

  ({List<Widget> details, List<Widget> actions}) _recording() {
    final cameraBusy =
        _camera.status == RouteCaptureStatus.starting ||
        _camera.status == RouteCaptureStatus.stopping;
    final cameraStatus = mallCameraStatus(settings, _camera.status);
    final step = _camera.running ? _recordingStep() : null;
    return (
      details: [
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
                  : () => _act(() {
                      draft.continueFrom(entry.key);
                      _smartSelectionPending = false;
                      draft.beginSegment(entry.value);
                    }),
            ),
        if (cameraStatus != null)
          Semantics(liveRegion: true, child: Text(cameraStatus)),
        ...?step?.details,
        if (_camera.running && draft.approaches.isNotEmpty)
          TextButton.icon(
            onPressed: _busy ? null : _moreRecordingActions,
            icon: const Icon(Icons.more_horiz),
            label: Text(t('更多操作', 'More actions')),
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
        if (!cameraBusy && draft.direction == null && _recordedDoor != null)
          _button(
            _needsTopologyReview ? '完成本次錄製，覆核未儲存路網' : '完成本次錄製並儲存路網',
            _needsTopologyReview
                ? 'Finish this recording and review unsaved map'
                : 'Finish this recording and save map',
            () => _finishRecording(saveIfReady: true),
          ),
        if (!cameraBusy &&
            draft.hasStart &&
            draft.direction == null &&
            _recordedDoor == null)
          _button('完成本次錄製', 'Finish this recording', _finishRecording),
        if (draft.direction != null && !cameraBusy)
          _button(
            '保留起點及方向，結束並覆核',
            'Keep start and direction, finish and review',
            _finishRecording,
          ),
      ],
    );
  }

  Future<void> _finishRecording({bool saveIfReady = false}) => _act(() async {
    await _cancelCandidates();
    if (!mounted) return;
    if (draft.direction != null) draft.interruptCapture();
    if (!await _camera.stop() || !mounted) return;
    // Keep the review page available for recovery if the write fails.
    setState(() => _reviewing = true);
    if (_needsTopologyReview) {
      // Companion sees the exact complete uncommitted graph, with the
      // original camera stopped, before returning to explicit review/save.
      await _showTopology();
    } else if (saveIfReady &&
        draft.pendingSigns.every((sign) => sign.confirmedName != null)) {
      await _saveRecording();
    }
  });

  Future<void> _showTopology() async {
    if (!mounted || _camera.running || !_reviewing) return;
    final map = draft.previewMap();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            MallTopologyPage(map: map, settings: settings, unsaved: true),
      ),
    );
  }

  Future<void> _saveRecording() async {
    for (final sign in draft.pendingSigns.toList()) {
      draft.reviewSign(sign.id, sign.confirmedName!);
    }
    MallSavedMap saved;
    try {
      saved = await widget.store.saveRecording(draft);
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
              '可選擇移除今次新增嘅 $extras 張額外沿途參照再試。原有路網、起點、接近位置、終點及其他資料保留；若歷史版本已滿仍可能儲存失敗。',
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
      saved = await widget.store.saveRecording(draft);
    }
    if (mounted) Navigator.pop(context, saved);
  }

  ({List<Widget> details, List<Widget> actions}) _review() {
    final signs = draft.pendingSigns;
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
          '覆核完整路網（未儲存）',
          'Review complete unsaved map',
          () => _act(_showTopology),
        ),
        for (final sign in reviewOrder)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                    () => _act(() => draft.reviewSign(sign.id, null)),
                  ),
                ],
              ),
            ),
          ),
        for (final lift in draft.lifts)
          Text(
            lift.exitId == null
                ? t(
                    '${lift.group} 未配對，只存草稿。',
                    '${lift.group} unpaired. Draft only.',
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
          Text(t('店招已覆核，可以儲存路網。', 'Signs are ready. You can save the map.')),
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
          '儲存路網',
          'Save map',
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

  Widget _body() {
    final parts = _reviewing ? _review() : _recording();
    return LayoutBuilder(
      builder: (context, body) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 4,
            child: _busy ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final preview = !_reviewing && _camera.running;
                final compact =
                    MediaQuery.textScalerOf(context).scale(16) > 22 ||
                    body.maxWidth < 360;
                // Keep the familiar camera-first layout when room permits;
                // reserve the fixed dock first, then shrink the preview so
                // the details can still scroll independently.
                final previewHeight = (body.maxHeight * (compact ? .43 : .65))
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
            child: Padding(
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

  Future<void> _confirmDiscard() async {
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
    canPop: !_busy && !draft.hasStart,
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
            _reviewing ? '覆核店招' : '錄商場路網',
            _reviewing ? 'Review shop signs' : 'Record mall map',
          ),
        ),
        actions: [
          if (!_reviewing && _camera.running)
            IconButton(
              tooltip: t('暫停相機', 'Pause camera'),
              onPressed: _busy
                  ? null
                  : () => _camera.stop(reason: RouteCaptureStatus.paused),
              icon: const Icon(Icons.pause_circle_outline),
            ),
        ],
      ),
      body: SafeArea(child: _body()),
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
  });
  final AppSettings settings;
  final MallCandidateBuffer buffer;
  final ValueNotifier<bool> valid;
  @override
  State<_MallCandidateReviewDialog> createState() =>
      _MallCandidateReviewDialogState();
}

class _MallCandidateReviewDialogState
    extends State<_MallCandidateReviewDialog> {
  int? _approach;
  final _earlier = <int>{};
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
                          Text(
                            t(
                              '確認相片係沿已揀方向行走時拍攝。揀真正接近下一個地標但未到達嘅畫面；另可揀最多兩張較早嘅沿途畫面。',
                              'Confirm these were captured along the chosen direction. Choose a view approaching, but not at, the next landmark; optionally select up to two earlier views.',
                            ),
                          ),
                          for (var i = 0; i < frames.length; i++) ...[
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
                                          '候選 ${i + 1}：選作接近相片',
                                          'Approach photo ${i + 1}',
                                        )
                                      : t(
                                          '候選 ${i + 1}：選作接近相片',
                                          'Photo ${i + 1}: use as approach photo',
                                        ),
                                  semanticsLabel: t(
                                    '候選 ${i + 1}：選作接近相片',
                                    'Photo ${i + 1}: use as approach photo',
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                            if (selected == i)
                              Text(t('已選接近相片', 'Approach photo selected')),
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
                                    _earlier.contains(i) || _earlier.length < 2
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
                              '接近相片：${selected + 1}；途中參考：${_earlier.length}張',
                              'Approach ${selected + 1} · References ${_earlier.length}',
                            ),
                            semanticsLabel: t(
                              '已選相片 ${selected + 1} 作接近相片，另有 ${_earlier.length} 張途中參考相片',
                              'Photo ${selected + 1} selected as approach photo, ${_earlier.length} route reference photos selected',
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
