import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../navigation/navigation_models.dart';
import '../route_memory/route_audio_note_dialog.dart';
import '../route_memory/recording_storage_check.dart';
import '../route_memory/route_package.dart';
import '../ui/app_theme.dart';
import 'outdoor_recorder.dart';
import 'outdoor_covered_record_page.dart';
import 'outdoor_covered_passage.dart';
import 'outdoor_covered_form.dart';
import 'outdoor_recording_map.dart';
import '../ui/screen_reader.dart';
import 'outdoor_route_page_state.dart';
import 'outdoor_route_overview.dart';
import 'outdoor_route_list.dart';
import 'outdoor_gap_repair.dart';
import 'outdoor_route_store.dart';
import 'outdoor_track.dart';

class OutdoorRecordingPage extends OutdoorRoutePage {
  const OutdoorRecordingPage({
    super.key,
    required super.settings,
    super.location,
    super.speaker,
    super.clock,
    super.wallClock,
    this.openStore,
    this.checkStorage,
    this.resumeDraft,
    this.resumeName,
    this.resumeEntry,
    this.resumeSnapshot,
    this.coveredPreviewBuilder,
    this.coveredHeading,
  });

  final Future<void> Function()? checkStorage;
  final Future<OutdoorRouteStore> Function()? openStore;
  final OutdoorTrack? resumeDraft;
  final String? resumeName;
  final RouteLibraryEntry? resumeEntry;
  final RouteSnapshot? resumeSnapshot;
  final WidgetBuilder? coveredPreviewBuilder;
  final Future<CoveredHeading?> Function()? coveredHeading;

  @override
  State<OutdoorRecordingPage> createState() => _OutdoorRecordingPageState();
}

class _OutdoorRecordingPageState
    extends OutdoorRoutePageState<OutdoorRecordingPage>
    with RecordingStorageCheck<OutdoorRecordingPage> {
  @override
  Future<void> Function()? get injectedStorageCheck =>
      widget.resumeEntry != null
      ? checkDeviceRecordingStorage
      : widget.checkStorage;
  @override
  String? recordingStorageReason(Object error) => error is OutdoorVersionLimit
      ? tr(
          '呢條路線已儲存 ${error.limit} 個版本，已達上限。未開始補錄；所有版本保留。',
          'This route already has ${error.limit} versions, its limit. Recording has not started. All versions are retained.',
        )
      : null;
  @override
  Future<void> checkDeviceRecordingStorage() async {
    final store = await (widget.openStore ?? OutdoorRouteStore.open)();
    await (widget.checkStorage ?? store.store.checkRecordingStorage)();
    final entry = widget.resumeEntry, snapshot = widget.resumeSnapshot;
    if (entry != null && snapshot != null) {
      await store.checkRevisionRoom(entry, snapshot);
    }
  }

  @override
  String storageText(String zh, String en) => tr(zh, en);
  @override
  void recordingStorageReady() {
    if (foreground && widget.resumeDraft == null) _start();
  }

  late final _recorder = widget.resumeDraft == null
      ? OutdoorRecorder()
      : OutdoorRecorder.fromDraft(widget.resumeDraft!);
  late final _id =
      widget.resumeSnapshot?.document.id ?? OutdoorRouteStore.newId();
  final _coveredViews = <CapturedRouteView>[];
  final _coveredMedia = <String, Uint8List>{};
  late OutdoorCoveredForm? _unverifiedCoveredForm =
      widget.resumeDraft?.coveredFormDraft;
  bool _openingCovered = false;
  bool get _canStartCovered =>
      !_openingCovered &&
      !_noteOpen &&
      _track == null &&
      !_recorder.atCapacity &&
      !_recorder.manuallyPaused &&
      !_recorder.checkingResume &&
      _recorder.coveredCount < OutdoorCoveredPassage.maxPassages &&
      _coveredViews.length <= RouteMediaBounds.viewsPerRoute - 2;

  Future<void> _startCovered() async {
    if (!_canStartCovered || !foreground) return;
    setState(() {
      _openingCovered = true;
      _recorder.beginCovered(now);
    });
    await stopSpeech();
    if (!mounted || !foreground) {
      _recorder.endCovered(null);
      if (mounted) setState(() => _openingCovered = false);
      return;
    }
    OutdoorCoveredRecordingResult? result;
    try {
      result = await Navigator.of(context).push<OutdoorCoveredRecordingResult>(
        MaterialPageRoute(
          builder: (_) => OutdoorCoveredRecordPage(
            settings: settings,
            routeId: _id,
            routeVersion: (widget.resumeSnapshot?.version ?? 0) + 1,
            leftSegment: _recorder.coveredLeftSegment,
            entryWitnesses: _recorder.entryWitnesses,
            unverifiedForm: _unverifiedCoveredForm,
            maximumAnchors:
                (RouteMediaBounds.viewsPerRoute - _coveredViews.length).clamp(
                  0,
                  OutdoorCoveredPassage.maxAnchors,
                ),
            previewBuilder: widget.coveredPreviewBuilder,
            heading: widget.coveredHeading,
            wallClock: widget.wallClock,
            existingImages: _coveredViews.map((v) => v.imageSha).toSet(),
            existingFeatures: _coveredViews.map((v) => v.featureSha!).toSet(),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _recorder.endCovered(result?.passage);
          if (result != null) {
            _unverifiedCoveredForm = result.form;
            _coveredViews.addAll(result.views);
            _coveredMedia.addAll(result.media);
          }
          _openingCovered = false;
        });
        if (foreground) unawaited(setLocating(true));
      }
    }
  }

  final _name = TextEditingController();
  final _nameFieldKey = GlobalKey();
  final _overviewKey = GlobalKey();
  OutdoorReviewSection? _afterSave;
  final _nameFocus = FocusNode();
  String? _nameError;
  String? _markMessage;
  OutdoorTrack? _track;
  String? _saveError;
  bool _outcomeUnconfirmed = false;
  String get _uncertainTitle => tr('儲存結果待核對', 'Save not confirmed');
  bool _noteOpen = false,
      _saving = false,
      _confirmingExit = false,
      _exiting = false;

  @override
  void initState() {
    super.initState();
    _coveredViews.addAll(widget.resumeSnapshot?.document.views ?? const []);
    if (widget.resumeName case final name?) {
      final suffix = tr('（續錄）', ' (continued)');
      var prefix = '';
      for (final character in name.characters) {
        if (prefix.length + character.length + suffix.length > 120) break;
        prefix += character;
      }
      _name.text = widget.resumeSnapshot == null ? prefix + suffix : name;
    }
    beginStorageCheck();
  }

  void _start() {
    _change(() => _recorder.resume(now), announce: true);
    unawaited(setLocating(true, restart: true));
  }

  String get _status {
    final message = _recordingStatus;
    if (!_recorder.hasGap || _recorder.atCapacity) return message;
    return message +
        tr(
          '軌跡有缺口，已錄路段保留；缺段唔會提供未核對方向。',
          ' The track has a gap. Recorded segments are retained; no unverified directions will be supplied.',
        );
  }

  String get _recordingStatus => switch (_recorder.state) {
    OutdoorRecordingState.waiting => tr(
      '等緊新鮮同精確嘅 GPS 定位。請喺開揚位置稍等。',
      'Waiting for a fresh, precise GPS fix. Wait in an open area.',
    ),
    OutdoorRecordingState.recording when _recorder.atStart =>
      RouteNoteAudio.supported
          ? tr(
              'GPS 定位已確認，錄製中。撳「其他路標」，再揀「文字」或「錄音」記低起點地標同面向。',
              'GPS fix confirmed. Recording. Open Other landmarks, then choose Text or Audio to note a starting landmark and which way to face.',
            )
          : tr(
              'GPS 定位已確認，錄製中。撳「其他路標」，再揀「文字」記低起點地標同面向。',
              'GPS fix confirmed. Recording. Open Other landmarks, then choose Text to note a starting landmark and which way to face.',
            ),
    OutdoorRecordingState.recording => tr(
      'GPS 定位已確認，錄製中。',
      'GPS fix confirmed. Recording.',
    ),
    OutdoorRecordingState.weak when _recorder.awaitingCoveredExit => tr(
      '已保留有蓋出口相片。請喺實際出口企定，等兩次精確定位；未核對前保留缺口。',
      'Exit photo retained. Stand still at the actual exit for two precise fixes; until verified the gap remains.',
    ),
    OutdoorRecordingState.weak => tr(
      _recorder.pointCount == 0
          ? 'GPS 定位不足，未錄到路段。請喺開揚位置稍等。'
          : 'GPS 定位不足。已保留之前錄低嘅路段。等定位恢復，呢段可能要補錄。',
      _recorder.pointCount == 0
          ? 'GPS is too weak. No section recorded yet. Wait in an open area.'
          : 'GPS is too weak. Recorded sections are kept. Wait for a new fix; this part may need recording again.',
    ),
    OutdoorRecordingState.permission when _recorder.canCheckPause => tr(
      '仍然暫停。請喺系統設定開啟精確定位，再按「原地繼續」。亦可結束並保存之前路段。',
      'Still paused. Enable Precise Location in Settings, then choose Resume in place, or finish and save the earlier section.',
    ),
    OutdoorRecordingState.permission => tr(
      '定位權限或精確定位未開啟。請檢查系統設定，再按繼續。',
      'Check location and Precise Location in Settings, then choose Resume.',
    ),
    OutdoorRecordingState.paused when _recorder.canCheckPause => tr(
      '錄製已暫停。請留喺原位，按「原地繼續」核對 GPS，或者結束並保存之前路段。',
      'Paused. Stay here and choose Resume in place to check GPS, or finish and save the earlier section.',
    ),
    OutdoorRecordingState.paused
        when _recorder.resumeAsDraft && !_recorder.hasGap =>
      tr(
        '已暫停。暫停前定位不足，繼續會留下缺口。仍可保存已錄路段。',
        'Paused. The last fix was unreliable; continuing leaves a gap. Recorded segments can still be saved.',
      ),
    OutdoorRecordingState.paused => tr('錄製已暫停。', 'Recording paused.'),
    OutdoorRecordingState.checkingResume => tr(
      '核對緊暫停位置，請企定。未恢復錄製。',
      'Checking the pause location. Stand still. Recording is still paused.',
    ),
    OutdoorRecordingState.awayFromPause => tr(
      'GPS 位置同暫停前唔吻合，仍然暫停。確認喺原位後再試，或者結束並保存之前路段。',
      'GPS does not match. Still paused. Retry at the pause location or finish and save the earlier section.',
    ),
    OutdoorRecordingState.resumeFailed => tr(
      '未能核對 GPS，仍然暫停。可喺原位再試，或者結束並保存之前路段。',
      'Could not verify GPS. Still paused. Retry in place or finish and save the earlier section.',
    ),
    OutdoorRecordingState.background => tr(
      '錄製曾因離開前景中斷。',
      'Recording was interrupted in the background.',
    ),
    OutdoorRecordingState.capacity => tr(
      '錄製已達容量上限。請結束並保存已有路段。',
      'Recording limit reached. Finish to save recorded segments.',
    ),
  };

  void _change(VoidCallback action, {bool announce = false}) {
    if (!mounted || _track != null || _exiting) return;
    final previous = _recorder.state;
    final hadGap = _recorder.hasGap;
    setState(() {
      action();
      if (_recorder.state != previous) _markMessage = null;
    });
    if (_recorder.atCapacity || _recorder.manuallyPaused) {
      unawaited(setLocating(false));
    }
    if (!_openingCovered &&
        (announce ||
            previous != _recorder.state ||
            hadGap != _recorder.hasGap) &&
        !_noteOpen) {
      final resumed =
          previous == OutdoorRecordingState.checkingResume &&
          _recorder.state == OutdoorRecordingState.recording;
      unawaited(
        say(
          resumed
              ? tr('GPS 位置吻合，已繼續錄製。', 'GPS matches. Recording resumed.')
              : _status,
        ),
      );
    }
  }

  @override
  void onFix(LocationFix fix) =>
      _change(() => _recorder.fix(fix, now, wallTime));
  @override
  void onLocationError(bool permission) =>
      _change(() => _recorder.unavailable(permission: permission));
  @override
  void onPulse() {
    if (canRecord) _change(() => _recorder.tick(now));
  }

  @override
  void onForegroundChanged(bool enabled) {
    if (!canRecord || _track != null || _exiting) return;
    if (_openingCovered) {
      if (!enabled) _recorder.background();
      return;
    }
    if (!enabled) {
      _change(_recorder.background);
    } else if (_recorder.manuallyPaused) {
      unawaited(say(_status));
    } else if (!_recorder.atCapacity) {
      _start();
    }
  }

  void _pauseResume() {
    if (_recorder.manuallyPaused ||
        _recorder.state == OutdoorRecordingState.permission) {
      _start();
      return;
    }
    _change(() => _recorder.pause(now));
  }

  String _title(OutdoorMarkKind kind) => tr(kind.zh, kind.en);

  void _markFeedback(String message) {
    setState(() => _markMessage = message);
    unawaited(say(message));
  }

  void _applyMark(
    OutdoorMarkKind kind, {
    OutdoorMark? position,
    String? text,
    RouteAudioNote? audio,
  }) {
    final mark = position ?? _recorder.makeMark(kind, now);
    final result = mark == null || !foreground
        ? OutdoorMarkResult.noPosition
        : _recorder.addMark(mark, now, text: text, audio: audio);
    _markFeedback(switch (result) {
      OutdoorMarkResult.added => tr(
        '已加路標，${_title(kind)}。',
        'Landmark added, ${_title(kind)}.',
      ),
      OutdoorMarkResult.noPosition => tr(
        '未能標記位置，請等候精確定位再試。',
        'Could not mark the position. Wait for a precise fix and try again.',
      ),
      OutdoorMarkResult.capacity => tr(
        '路標或錄音容量已滿。',
        'Landmark or audio limit reached.',
      ),
      OutdoorMarkResult.invalid => tr(
        '備註未能保存，請核對輸入。',
        'Could not save the note. Check the entry.',
      ),
    });
  }

  Future<void> _editNote(OutdoorMarkKind kind) async {
    if (_noteOpen) return;
    final position = _recorder.makeMark(kind, now);
    if (position == null) {
      _applyMark(kind);
      return;
    }
    _noteOpen = true;
    await stopSpeech();
    if (!mounted || !foreground) {
      _noteOpen = false;
      return;
    }
    if (kind == OutdoorMarkKind.audio) {
      RouteAudioNote? audio;
      await showDialog<void>(
        context: context,
        builder: (_) => RouteAudioNoteDialog(
          markName: tr('目前位置', 'Current position'),
          initial: null,
          translate: tr,
          apply: (clip) {
            if (clip == null) return false;
            audio = clip;
            return true;
          },
        ),
      );
      _noteOpen = false;
      if (mounted && audio != null) {
        _applyMark(kind, position: position, audio: audio);
      }
      return;
    }
    var text = '';
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('文字備註', 'Text note')),
        scrollable: true,
        content: TextField(
          autofocus: true,
          maxLength: RoutePoint.maxTextNoteLength,
          maxLines: 3,
          onChanged: (value) => text = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, text.trim()),
            child: Text(tr('加文字路標', 'Add text landmark')),
          ),
        ],
      ),
    );
    _noteOpen = false;
    if (mounted && note != null) {
      _applyMark(kind, position: position, text: note);
    }
  }

  void _undoMark() {
    final removed = _recorder.undo();
    if (removed != null) {
      _markFeedback(
        tr(
          '已撤銷上個路標，${_title(removed.kind)}。',
          'Last landmark removed, ${_title(removed.kind)}.',
        ),
      );
    }
  }

  void _finish() {
    if (_track != null) return;
    final track = _recorder.finish(now);
    // Only an explicitly saved, resumable draft can store unverified words.
    // A normal or partially replayable route must not carry this form.
    final form = _unverifiedCoveredForm;
    setState(
      () => _track =
          form != null &&
              !track.replayable &&
              OutdoorRecorder.canResumeDraft(track)
          ? track.withUnverifiedForm(form)
          : track,
    );
    unawaited(setLocating(false));
    unawaited(
      say(
        '${outdoorTrackLabel(track, english)} ${tr("路線未儲存。請檢查及命名，再撳儲存。", "Route not saved. Review and name the route, then select Save.")}',
      ),
    );
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (_saving || _track == null) return;
    if (name.isEmpty || name.length > 120) {
      final message = tr(
        '請輸入最多 120 字嘅路線名稱。',
        'Enter a route name of up to 120 characters.',
      );
      setState(() => _nameError = message);
      // The label and field remain mounted even if the companion has
      // scrolled the route overview. Return directly to the required input.
      _nameFocus.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final field = _nameFieldKey.currentContext;
        if (mounted && field != null) {
          unawaited(Scrollable.ensureVisible(field, alignment: 0));
        }
      });
      unawaited(say(message));
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
      _nameError = null;
    });
    _nameFocus.unfocus();
    try {
      final store = await (widget.openStore ?? OutdoorRouteStore.open)();
      final previous = widget.resumeSnapshot;
      final entry = widget.resumeEntry;
      final allMedia = <String, List<int>>{
        if (previous != null) ...await store.readMedia(previous),
        ..._coveredMedia,
      };
      final saved = previous != null && entry != null
          ? await store.saveRevision(
              entry,
              previous,
              _track!,
              views: _coveredViews,
              media: allMedia,
              name: name,
            )
          : await store.save(
              _id,
              name,
              _track!,
              views: _coveredViews,
              media: allMedia,
            );
      if (!mounted) return;
      final message = saved.document.outdoor!.coveredPassages.isNotEmpty
          ? tr(
              '已保存「${saved.displayName}」。有蓋段須重新核對實際視覺位置；未核對段不提供方向。',
              'Saved "${saved.displayName}". Covered passages require fresh visual verification; unverified sections give no directions.',
            )
          : saved.document.outdoor?.partiallyReplayable == true
          ? tr(
              '已保存「${saved.displayName}」；部分已錄路段可喺「已錄戶外路線」試行，未核對缺段會暫停提示。',
              'Saved "${saved.displayName}". Recorded segments are available in Recorded outdoor routes; cues stop at unverified gaps.',
            )
          : saved.published
          ? tr(
              '已保存「${saved.displayName}」，可喺「已錄戶外路線」試行。',
              'Saved "${saved.displayName}". Open it in Recorded outdoor routes.',
            )
          : tr(
              '已保存草稿「${saved.displayName}」。',
              'Saved draft "${saved.displayName}".',
            );
      final section = _afterSave;
      if (section != null) {
        // The save has a verified receipt. Review failures must never be
        // reported as save failures or cause this recording to be saved again.
        try {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: Text(tr('已儲存路線', 'Saved route'))),
                body: SafeArea(
                  child: OutdoorRouteList(
                    settings: settings,
                    openStore: () async => store,
                    savedReview: (
                      id: saved.document.id,
                      version: saved.version,
                      manifest: saved.manifestSha,
                      section: section,
                    ),
                  ),
                ),
              ),
            ),
          );
        } catch (_) {
          if (mounted) {
            Navigator.pop(
              context,
              tr(
                '路線已儲存，未能開啟覆核。請喺熟悉路線重開。',
                'Route saved. Review could not open. Reopen it in Familiar Routes.',
              ),
            );
          }
          return;
        }
        if (!mounted) return;
      }
      Navigator.pop(context, message);
    } catch (error) {
      if (!mounted) return;
      final message =
          error is RouteStoreFailure && error.problem == RouteProblem.capacity
          ? tr(
              '本機儲存空間不足。錄製仍然保留，可以再試。',
              'Local storage is full. The recording is retained for retry.',
            )
          : tr(
              '未能確認儲存結果。錄製仍喺本頁。可重試同一份記錄，或返回列表核對版本。',
              'Save result not confirmed. The recording remains here. Retry this recording or reopen the list to check the version.',
            );
      setState(() {
        _saving = false;
        _saveError = message;
        if (error is! RouteStoreFailure ||
            error.problem != RouteProblem.capacity) {
          _outcomeUnconfirmed = true;
        }
      });
      unawaited(say(message));
    }
  }

  Future<void> _back() async {
    if (_saving || _exiting || _confirmingExit) return;
    if (_recorder.pointCount != 0 ||
        _track != null ||
        _unverifiedCoveredForm != null ||
        _coveredViews.isNotEmpty) {
      _confirmingExit = true;
      final choice = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            _outcomeUnconfirmed
                ? tr('離開並核對路線列表？', 'Leave and check the route list?')
                : tr('離開並放棄今次錄製？', 'Leave and discard this recording?'),
          ),
          scrollable: true,
          content: Text(
            _outcomeUnconfirmed
                ? tr(
                    '未能確認今次儲存有冇完成。離開後請核對列表；已儲存嘅版本唔會被刪除。',
                    'The save result is unknown. Check the list after leaving. No saved version will be deleted.',
                  )
                : tr(
                    '今次錄製仍未儲存。先檢查路線，再撳儲存，先可以下次重開。',
                    'This recording is not saved. Review the route, then save it to reopen it later.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 0),
              child: Text(tr('返回錄製', 'Keep recording')),
            ),
            if (_track == null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 1),
                child: Text(tr('檢查並儲存', 'Review and save')),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 2),
              child: Text(
                _outcomeUnconfirmed
                    ? tr('離開並核對', 'Leave and check')
                    : tr('放棄錄製', 'Discard recording'),
              ),
            ),
          ],
        ),
      );
      if (!mounted) return;
      _confirmingExit = false;
      if (choice == 1) _finish();
      if (choice != 2) return;
    }
    _exiting = true;
    await setLocating(false);
    if (mounted) Navigator.pop(context);
  }

  Widget _summary() {
    final speed = _recorder.speed;
    final accuracy = _recorder.accuracy;
    final duration = _recorder.elapsedAt(now);
    final elapsed = [
      if (duration.inHours > 0) duration.inHours.toString(),
      duration.inMinutes.remainder(60).toString().padLeft(2, '0'),
      duration.inSeconds.remainder(60).toString().padLeft(2, '0'),
    ].join(':');
    final distance = outdoorDistanceLabel(_recorder.distance, english);
    final speedValue = speed == null ? null : (speed * 3.6).toStringAsFixed(1);
    final points = tr(
      '軌跡點 ${_recorder.pointCount}',
      'Track points ${_recorder.pointCount}',
    );
    final marks = tr(
      '路標 ${_recorder.markCount}',
      'Landmarks ${_recorder.markCount}',
    );
    final summary = [
      tr('累計距離 $distance', 'Distance $distance'),
      tr(
        '錄製時間 ${outdoorDurationLabel(duration, false)}',
        'Recording time ${outdoorDurationLabel(duration, true)}',
      ),
      speed == null
          ? tr('速度暫未能確定', 'Speed unavailable')
          : tr(
              '目前速度 $speedValue 公里／小時',
              'Speed $speedValue kilometres per hour',
            ),
      points,
      marks,
    ];
    final gap = _recorder.hasGap
        ? tr('有缺口', 'Gap recorded')
        : _recorder.pointCount == 0
        ? tr('未有軌跡', 'No track yet')
        : _recorder.state == OutdoorRecordingState.weak
        ? tr('接續待核對', 'Continuity pending')
        : tr('未記錄到缺口', 'No break recorded');
    summary.add(gap);
    final metrics = [
      (tr('距離', 'Distance'), distance),
      (tr('時間', 'Time'), elapsed),
      (
        tr('速度', 'Speed'),
        speedValue == null ? tr('未確定', 'Unknown') : '$speedValue km/h',
      ),
    ];
    final statusColor = accuracy == null
        ? AppColors.warning
        : AppColors.success;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xEF0D1B2A),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  accuracy == null
                      ? Icons.location_searching
                      : Icons.my_location,
                  size: 17,
                  color: statusColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _status,
                    style: const TextStyle(color: Colors.white),
                  ).withLiveStatus(context.needsLiveRegion),
                ),
                if (accuracy != null)
                  Text(
                    '±${accuracy.round()} m',
                    semanticsLabel: tr(
                      'GPS 定位精度 ${accuracy.round()} 米',
                      'GPS accuracy ${accuracy.round()} metres',
                    ),
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const Divider(height: 12, color: AppColors.border),
            Semantics(
              container: true,
              excludeSemantics: true,
              label: summary.join(english ? '. ' : '。'),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (label, value) in metrics)
                        Expanded(
                          child: Column(
                            children: [
                              Text(
                                label,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                value,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 17,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$points   ·   $marks   ·   $gap',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mapPane() => LayoutBuilder(
    builder: (context, size) => Stack(
      fit: StackFit.expand,
      children: [
        OutdoorRecordingMap(recorder: _recorder, english: english),
        if (_recorder.manuallyPaused ||
            _recorder.checkingResume ||
            _recorder.state == OutdoorRecordingState.permission)
          Positioned(
            bottom: 4,
            left: 12,
            right: 12,
            child: Material(
              color: AppColors.surface,
              child: TextButton(
                onPressed: () => unawaited(say(_status)),
                child: Text(
                  _compactMarks
                      ? tr('重聽狀態', 'Repeat status')
                      : tr('重聽錄製狀態', 'Repeat recording status'),
                  semanticsLabel: tr('重聽錄製狀態', 'Repeat recording status'),
                ),
              ),
            ),
          )
        else if (_markMessage case final message?)
          Positioned(
            bottom: 8,
            left: 12,
            right: 12,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.maxHeight * .4),
              child: SingleChildScrollView(
                primary: false,
                child: Material(
                  color: AppColors.surface,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text(message)
                        .withLiveStatus(context.needsLiveRegion),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          top: 8,
          left: 12,
          right: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.maxHeight * 0.42),
            child: SingleChildScrollView(primary: false, child: _summary()),
          ),
        ),
      ],
    ),
  );

  static const _primaryKinds = [
    OutdoorMarkKind.turnLeft,
    OutdoorMarkKind.turnRight,
    OutdoorMarkKind.junction,
    OutdoorMarkKind.pedestrianSignal,
    OutdoorMarkKind.zebraCrossing,
    OutdoorMarkKind.steps,
  ];

  void _chooseLandmark(OutdoorMarkKind kind) {
    if (kind == OutdoorMarkKind.audio || kind == OutdoorMarkKind.text) {
      unawaited(_editNote(kind));
    } else {
      _applyMark(kind);
    }
  }

  Future<void> _otherLandmarks() async {
    final kind = await showDialog<OutdoorMarkKind>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(tr('其他路標', 'Other landmarks')),
        children: [
          for (final kind in OutdoorMarkKind.values)
            if (!_primaryKinds.contains(kind) &&
                (kind != OutdoorMarkKind.audio || RouteNoteAudio.supported))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, kind),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_title(kind)),
                  ),
                ),
              ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('取消', 'Cancel')),
          ),
        ],
      ),
    );
    if (mounted && foreground && kind != null) _chooseLandmark(kind);
  }

  bool get _compactMarks =>
      MediaQuery.sizeOf(context).width <= 360 ||
      MediaQuery.textScalerOf(context).scale(14) >= 20;

  String _compactMarkLabel(OutdoorMarkKind kind) => switch (kind) {
    OutdoorMarkKind.turnLeft => tr('左轉', 'Left'),
    OutdoorMarkKind.turnRight => tr('右轉', 'Right'),
    OutdoorMarkKind.junction => tr('路口', 'Junction'),
    OutdoorMarkKind.pedestrianSignal => tr('過路燈', 'Signal'),
    OutdoorMarkKind.zebraCrossing => tr('斑馬線', 'Zebra'),
    OutdoorMarkKind.steps => tr('台階', 'Steps'),
    _ => _title(kind),
  };

  Widget _controls() {
    final resume =
        _recorder.manuallyPaused ||
        _recorder.state == OutdoorRecordingState.permission;
    final checking = _recorder.checkingResume;
    final disabled = checking || resume;
    final compact = _compactMarks;
    final pauseLabel = checking
        ? tr('取消核對', 'Cancel check')
        : _recorder.canCheckPause
        ? tr('原地繼續', 'Resume in place')
        : _recorder.resumeAsDraft
        ? tr('繼續錄製（有缺口）', 'Continue with a gap')
        : resume
        ? tr('繼續', 'Resume')
        : tr('暫停', 'Pause');
    return Material(
      color: AppColors.surface,
      child: Padding(
        key: const ValueKey('outdoor-record-action-dock'),
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        child: LayoutBuilder(
          builder: (context, size) {
            final width = (size.maxWidth - 12) / 3;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final kind in _primaryKinds)
                      SizedBox(
                        width: width,
                        child: _tile(
                          compact ? _compactMarkLabel(kind) : _title(kind),
                          _icons[kind]!,
                          disabled ? null : () => _chooseLandmark(kind),
                          semanticsLabel: _title(kind),
                          color: switch (kind) {
                            OutdoorMarkKind.steps ||
                            OutdoorMarkKind.junction => const Color(0xFF643D86),
                            OutdoorMarkKind.pedestrianSignal ||
                            OutdoorMarkKind.zebraCrossing => const Color(
                              0xFF11655F,
                            ),
                            _ => const Color(0xFF325789),
                          },
                          compact: compact,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  spacing: 6,
                  children: [
                    Expanded(
                      child: _tile(
                        compact
                            ? tr('其他路標', 'Other')
                            : tr('其他路標', 'Other landmarks'),
                        Icons.more_horiz,
                        disabled ? null : () => unawaited(_otherLandmarks()),
                        semanticsLabel: tr('其他路標', 'Other landmarks'),
                        color: AppColors.surfaceRaised,
                        compact: compact,
                        horizontal: true,
                      ),
                    ),
                    Expanded(
                      child: _tile(
                        tr('撤銷', 'Undo'),
                        Icons.undo,
                        _recorder.markCount == 0 ? null : _undoMark,
                        semanticsLabel: tr('撤銷上個路標', 'Undo last landmark'),
                        color: AppColors.surfaceRaised,
                        compact: compact,
                        horizontal: true,
                      ),
                    ),
                    Expanded(
                      child: _tile(
                        compact
                            ? tr('有蓋', 'Covered')
                            : tr('有蓋路段', 'Covered passage'),
                        Icons.roofing,
                        _canStartCovered
                            ? () => unawaited(_startCovered())
                            : null,
                        semanticsLabel: tr('錄製有蓋路段', 'Record covered passage'),
                        color: AppColors.surfaceRaised,
                        compact: compact,
                        horizontal: !compact,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  spacing: 6,
                  children: [
                    Expanded(
                      child: _tile(
                        compact
                            ? (checking
                                  ? tr('取消核對', 'Cancel check')
                                  : _recorder.canCheckPause
                                  ? tr('原地繼續', 'Resume here')
                                  : _recorder.resumeAsDraft
                                  ? tr('有缺口繼續', 'Resume with gap')
                                  : pauseLabel)
                            : pauseLabel,
                        checking
                            ? Icons.close
                            : resume
                            ? Icons.play_arrow
                            : Icons.pause,
                        _recorder.atCapacity ? null : _pauseResume,
                        semanticsLabel: pauseLabel,
                        color: AppColors.surfaceRaised,
                        compact: compact,
                        horizontal: true,
                      ),
                    ),
                    Expanded(
                      child: _tile(
                        compact
                            ? tr('完成', 'Finish')
                            : tr(
                                '完成錄製，檢查路線',
                                'Finish recording and review route',
                              ),
                        Icons.check,
                        _finish,
                        semanticsLabel: tr(
                          '完成錄製，檢查路線',
                          'Finish recording and review route',
                        ),
                        color: const Color(0xFF19624E),
                        compact: compact,
                        horizontal: true,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tile(
    String label,
    IconData icon,
    VoidCallback? action, {
    required Color color,
    String? semanticsLabel,
    bool horizontal = false,
    bool compact = false,
  }) {
    final contents = [
      if (!compact) Icon(icon, size: 20),
      if (!compact)
        SizedBox(width: horizontal ? 6 : 0, height: horizontal ? 0 : 3),
      Text(label, semanticsLabel: semanticsLabel, textAlign: TextAlign.center),
    ];
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.surfaceRaised,
        disabledForegroundColor: AppColors.textMuted,
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: action,
      child: horizontal
          ? Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: contents,
            )
          : Column(mainAxisSize: MainAxisSize.min, children: contents),
    );
  }

  Widget _finishActions(OutdoorTrack track) {
    final en = english;
    final section = _afterSave;
    final canChange = !_saving && _saveError == null;
    String endpoint(bool first) {
      if (track.originalSegmentCount == 0) {
        return tr('未錄到位置', 'No recorded point');
      }
      final index = first ? 0 : track.originalSegmentCount - 1;
      final segment = track.segments[index];
      if (segment.isEmpty) return tr('未錄到位置', 'No recorded point');
      final point = first ? 0 : segment.length - 1;
      final atPoint = track.marks.where(
        (m) =>
            m.segment == index &&
            m.pointIndex == point &&
            m.point.coordinate.distanceTo(segment[point].coordinate) <=
                outdoorStartNoteRadius,
      );
      final note = atPoint
          .where((m) => m.text?.trim().isNotEmpty == true)
          .firstOrNull;
      if (note != null) {
        return tr('已錄備註：${note.text}', 'Recorded note: ${note.text}');
      }
      final kind = atPoint
          .where(
            (m) =>
                m.kind != OutdoorMarkKind.audio &&
                m.kind != OutdoorMarkKind.text,
          )
          .firstOrNull
          ?.kind;
      return kind == null
          ? tr('未有地標名稱', 'No landmark name recorded')
          : tr('已錄路標：${kind.zh}', 'Recorded landmark: ${kind.en}');
    }

    final repairable = List.generate(
      track.originalSegmentCount > 1 ? track.originalSegmentCount - 1 : 0,
      (i) => i,
    ).any((i) => OutdoorGapRepairSession.canRepair(track, i));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('起點：${endpoint(true)}', 'Start: ${endpoint(true)}')),
        Text(
          tr(
            '最後已錄點：${endpoint(false)}',
            'Last recorded point: ${endpoint(false)}',
          ),
        ),
        Text(
          tr(
            '已錄距離：${outdoorDistanceLabel(track.distance, en)}；路標：${track.marks.length} 個。',
            'Recorded distance: ${outdoorDistanceLabel(track.distance, en)}; landmarks: ${track.marks.length}.',
          ),
        ),
        if (track.hasGap)
          Text(
            tr(
              '有未連續錄製嘅位置；最後已錄點唔代表已到目的地。',
              'Recording was interrupted. The last recorded point does not confirm arrival.',
            ),
          ),
        OutlinedButton(
          onPressed: _saving
              ? null
              : () {
                  final target = _overviewKey.currentContext;
                  if (target != null) {
                    unawaited(Scrollable.ensureVisible(target, alignment: 0));
                  }
                },
          child: Text(tr('查看路線圖', 'View recorded route')),
        ),
        if (repairable)
          OutlinedButton(
            key: const ValueKey('g73-review-repair'),
            onPressed: canChange
                ? () => setState(() => _afterSave = OutdoorReviewSection.repair)
                : null,
            child: Text(tr('補錄缺少路段', 'Record a missing section')),
          ),
        if (track.replayable)
          OutlinedButton(
            key: const ValueKey('g73-review-return'),
            onPressed: canChange
                ? () => setState(
                    () => _afterSave = OutdoorReviewSection.returnCheck,
                  )
                : null,
            child: Text(tr('檢查回程', 'Check return journey')),
          ),
        if (section != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              section == OutdoorReviewSection.repair
                  ? tr(
                      '未開始補錄。儲存後揀缺口，再到現場核對兩端。',
                      'Repair has not started. Save, choose the gap, then check both ends on site.',
                    )
                  : tr(
                      '未核對回程。儲存後可逐段檢查；唔會自動倒轉去程。',
                      'The return is not verified. Save to review each section. The outbound journey is not automatically reversed.',
                    ),
            ),
          ),
          TextButton(
            onPressed: canChange
                ? () => setState(() => _afterSave = null)
                : null,
            child: Text(tr('只儲存，唔做下一步', 'Save only instead')),
          ),
        ],
      ],
    );
  }

  Widget _recordingBody() => LayoutBuilder(
    builder: (context, size) {
      final wide = size.maxWidth > size.maxHeight && size.maxWidth >= 640;
      final dock = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size.maxHeight * .9),
        child: SingleChildScrollView(primary: false, child: _controls()),
      );
      return wide
          ? Row(
              children: [
                Expanded(child: _mapPane()),
                Expanded(child: dock),
              ],
            )
          : Column(
              children: [
                Expanded(child: _mapPane()),
                dock,
              ],
            );
    },
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_back());
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _saving ? () {} : _back),
        title: Text(
          _track == null
              ? tr('錄製戶外路線', 'Record outdoor route')
              : tr('檢查路線', 'Review route'),
        ),
      ),
      body: SafeArea(
        child: !canRecord
            ? storageCheckBody()
            : _track == null
            ? _recordingBody()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              _outcomeUnconfirmed
                                  ? _uncertainTitle
                                  : MediaQuery.textScalerOf(context).scale(16) >
                                        22
                                  ? tr('未儲存', 'Not saved')
                                  : tr('路線未儲存', 'Route not saved'),
                              semanticsLabel: _outcomeUnconfirmed
                                  ? _uncertainTitle
                                  : tr('路線未儲存', 'Route not saved'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (_unverifiedCoveredForm != null)
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                _track!.coveredFormDraft != null
                                    ? tr(
                                        '儲存草稿會保留未核對的有蓋地標輸入。下次必須現場核對及拍攝。',
                                        'Saving this draft keeps your unverified covered entries. Check them on site and capture next time.',
                                      )
                                    : tr(
                                        '未核對的有蓋輸入不會寫入此路線，也不會用作方向。',
                                        'Unverified covered entries are not saved in this route or used for directions.',
                                      ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          // On narrow/large-text screens preserve the immediate
                          // name field and save controls. The route details
                          // and optional follow-up actions remain scrollable.
                          if (!_compactMarks) _finishActions(_track!),
                          TextField(
                            key: _nameFieldKey,
                            controller: _name,
                            focusNode: _nameFocus,
                            enabled: !_saving && widget.resumeSnapshot == null,
                            maxLength: 120,
                            textInputAction: TextInputAction.done,
                            onChanged: (value) {
                              if (_nameError != null &&
                                  value.trim().isNotEmpty &&
                                  value.trim().length <= 120) {
                                setState(() => _nameError = null);
                              }
                            },
                            decoration: InputDecoration(
                              labelText: tr('路線名稱', 'Route name'),
                              errorText: _nameError,
                              errorMaxLines: 4,
                            ),
                          ),
                          Text(
                            widget.resumeSnapshot != null
                                ? tr(
                                    '覆核路線再保存新版本，原實錄版本保留。',
                                    'Review the route and save a new version. Original recording retained.',
                                  )
                                : tr(
                                    _compactMarks
                                        ? '輸入名稱，檢查下方路線。可直接儲存，或者喺路線資料下方揀補錄、回程核對。'
                                        : '輸入名稱，檢查下方路線，再撳「儲存路線」。',
                                    _compactMarks
                                        ? 'Enter a name and review the route below. Save directly, or choose a recording repair or return check below the route details.'
                                        : 'Enter a name and review the route below before saving.',
                                  ),
                          ),
                          if (widget.resumeDraft != null &&
                              widget.resumeSnapshot == null)
                            Text(
                              tr(
                                '另存續錄副本，原草稿不變。',
                                'Saves a continued copy; the original draft stays unchanged.',
                              ),
                            ),
                          const SizedBox(height: 12),
                          Text(outdoorTrackLabel(_track!, english)),
                          if (_track!.coveredPassages.isNotEmpty)
                            Text(
                              tr(
                                '缺口無GPS路線；有蓋段只可喺重新核對視覺地標後提示，未核對段不提供方向。',
                                'No GPS route in gaps. Covered cues require fresh visual landmark checks; unverified sections give no directions.',
                              ),
                            )
                          else if (_track!.partiallyReplayable)
                            Text(
                              tr(
                                '可先保存同使用已錄路段；補錄缺段屬自選，未核對缺口唔會提供錄路方向。',
                                'Save and use recorded segments now if desired. Repairing missing sections is optional; unverified gaps do not provide recorded directions.',
                              ),
                            ),
                          const SizedBox(height: 12),
                          OutdoorRouteOverview(
                            key: _overviewKey,
                            track: _track!,
                            english: english,
                            onManualConnectionChanged:
                                _saving || _saveError != null
                                ? null
                                : (updated) => setState(() => _track = updated),
                          ),
                          const SizedBox(height: 12),
                          if (_compactMarks) _finishActions(_track!),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    key: const ValueKey('outdoor-record-save-dock'),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_track!.coveredPassages.isNotEmpty)
                          Text(
                            tr(
                              '缺口無GPS路線；有蓋段須重新核對視覺位置。',
                              'No GPS route in gaps; covered cues require visual recheck.',
                            ),
                          )
                        else if (_track!.partiallyReplayable)
                          Text(
                            MediaQuery.textScalerOf(context).scale(16) > 22
                                ? tr('缺口內沒有錄路方向。', 'No recorded cues in gaps.')
                                : tr(
                                    '部分路線有缺口，缺口內沒有錄路方向。',
                                    'Partial route: no recorded guidance in gaps.',
                                  ),
                            semanticsLabel: tr(
                              '部分路線有缺口，缺口內沒有錄路方向。',
                              'Partial route: no recorded guidance in gaps.',
                            ),
                          ),
                        if (_saveError != null)
                          Text(_saveError!)
                              .withLiveStatus(context.needsLiveRegion),
                        FilledButton(
                          key: const ValueKey('g73-record-save'),
                          onPressed: _saving ? null : _save,
                          child: Text(
                            _saving
                                ? tr('儲存中', 'Saving')
                                : _saveError == null
                                ? switch (_afterSave) {
                                    OutdoorReviewSection.repair => tr(
                                      '儲存並選擇缺口',
                                      'Save and choose gap',
                                    ),
                                    OutdoorReviewSection.returnCheck => tr(
                                      '儲存並檢查回程',
                                      'Save and check return',
                                    ),
                                    null => tr('儲存路線', 'Save route'),
                                  }
                                : tr('重試儲存', 'Retry save'),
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

  @override
  void dispose() {
    _nameFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  static const _icons = {
    OutdoorMarkKind.steps: Icons.stairs,
    OutdoorMarkKind.junction: Icons.alt_route,
    OutdoorMarkKind.door: Icons.door_front_door_outlined,
    OutdoorMarkKind.toilet: Icons.wc,
    OutdoorMarkKind.subway: Icons.directions_walk,
    OutdoorMarkKind.footbridge: Icons.hiking,
    OutdoorMarkKind.busStop: Icons.directions_bus,
    OutdoorMarkKind.parking: Icons.local_parking,
    OutdoorMarkKind.turnLeft: Icons.turn_left,
    OutdoorMarkKind.aheadLeft: Icons.north_west,
    OutdoorMarkKind.aheadRight: Icons.north_east,
    OutdoorMarkKind.turnRight: Icons.turn_right,
    OutdoorMarkKind.bypassLeft: Icons.turn_slight_left,
    OutdoorMarkKind.bypassRight: Icons.turn_slight_right,
    OutdoorMarkKind.audio: Icons.mic_none,
    OutdoorMarkKind.text: Icons.notes,
    OutdoorMarkKind.pedestrianSignal: Icons.traffic,
    OutdoorMarkKind.zebraCrossing: Icons.directions_walk,
    OutdoorMarkKind.audibleCrossing: Icons.volume_up,
    OutdoorMarkKind.crossingRefuge: Icons.horizontal_rule,
    OutdoorMarkKind.ramp: Icons.accessible_forward,
    OutdoorMarkKind.lift: Icons.elevator,
    OutdoorMarkKind.escalator: Icons.escalator,
    OutdoorMarkKind.mtrExit: Icons.train,
  };
}
