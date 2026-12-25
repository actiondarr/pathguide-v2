import 'dart:async';

import 'package:flutter/material.dart';

import '../navigation/navigation_models.dart';
import '../route_memory/route_audio_note_dialog.dart';
import '../route_memory/route_package.dart';
import '../ui/app_theme.dart';
import 'outdoor_recorder.dart';
import 'outdoor_recording_map.dart';
import '../ui/screen_reader.dart';
import 'outdoor_route_page_state.dart';
import 'outdoor_route_overview.dart';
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
    this.resumeDraft,
    this.resumeName,
  });

  final Future<OutdoorRouteStore> Function()? openStore;
  final OutdoorTrack? resumeDraft;
  final String? resumeName;

  @override
  State<OutdoorRecordingPage> createState() => _OutdoorRecordingPageState();
}

class _OutdoorRecordingPageState
    extends OutdoorRoutePageState<OutdoorRecordingPage> {
  late final _recorder = widget.resumeDraft == null
      ? OutdoorRecorder()
      : OutdoorRecorder.fromDraft(widget.resumeDraft!);
  final _id = OutdoorRouteStore.newId();
  final _name = TextEditingController();
  final _nameFieldKey = GlobalKey();
  final _nameFocus = FocusNode();
  String? _nameError;
  String? _markMessage;
  OutdoorTrack? _track;
  String? _saveError;
  bool _noteOpen = false,
      _saving = false,
      _confirmingExit = false,
      _exiting = false;

  @override
  void initState() {
    super.initState();
    if (widget.resumeName case final name?) {
      final suffix = tr('（續錄）', ' (continued)');
      var prefix = '';
      for (final character in name.characters) {
        if (prefix.length + character.length + suffix.length > 120) break;
        prefix += character;
      }
      _name.text = prefix + suffix;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && foreground && widget.resumeDraft == null) _start();
    });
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
              'GPS 定位已確認，錄製中。可按「文字」或「錄音」記低起點地標同面向。',
              'GPS fix confirmed. Recording. Use Text or Audio to note a starting landmark and which way to face.',
            )
          : tr(
              'GPS 定位已確認，錄製中。可按「文字」記低起點地標同面向。',
              'GPS fix confirmed. Recording. Use Text to note a starting landmark and which way to face.',
            ),
    OutdoorRecordingState.recording => tr(
      'GPS 定位已確認，錄製中。',
      'GPS fix confirmed. Recording.',
    ),
    OutdoorRecordingState.weak => tr(
      'GPS 定位不足。已保留可信位置，等緊定位恢復。',
      'GPS is too weak. The last reliable position was kept. Waiting for a new fix.',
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
    if ((announce ||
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
  void onPulse() => _change(() => _recorder.tick(now));

  @override
  void onForegroundChanged(bool enabled) {
    if (_track != null || _exiting) return;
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
    setState(() => _track = track);
    unawaited(setLocating(false));
    unawaited(say(outdoorTrackLabel(track, english)));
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
      final saved = await store.save(_id, name, _track!);
      if (!mounted) return;
      final message = saved.document.outdoor?.partiallyReplayable == true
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
              '暫時未能保存。錄製仍然保留，可以再試。',
              'Could not save. The recording is retained for retry.',
            );
      setState(() {
        _saving = false;
        _saveError = message;
      });
      unawaited(say(message));
    }
  }

  Future<void> _back() async {
    if (_saving || _exiting || _confirmingExit) return;
    if (_recorder.pointCount != 0 || _track != null) {
      _confirmingExit = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('離開並放棄今次錄製？', 'Leave and discard this recording?')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('返回錄製', 'Keep recording')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('放棄錄製', 'Discard recording')),
            ),
          ],
        ),
      );
      if (!mounted) return;
      _confirmingExit = false;
      if (discard != true) return;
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
                    '$points   ·   $marks',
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

  ({Widget details, Widget dock}) _controls() {
    final resume =
        _recorder.manuallyPaused ||
        _recorder.state == OutdoorRecordingState.permission;
    final checking = _recorder.checkingResume;
    final pauseLabel = checking
        ? tr('取消核對', 'Cancel check')
        : _recorder.canCheckPause
        ? tr('原地繼續', 'Resume in place')
        : _recorder.resumeAsDraft
        ? tr('繼續錄製（有缺口）', 'Continue with a gap')
        : resume
        ? tr('繼續', 'Resume')
        : tr('暫停', 'Pause');
    final actions = [
      (
        pauseLabel,
        pauseLabel,
        checking
            ? Icons.close
            : resume
            ? Icons.play_arrow
            : Icons.pause,
        _recorder.atCapacity ? null : _pauseResume,
      ),
      (
        tr('結束錄製並覆核', 'Finish and review recording'),
        tr('結束錄製並覆核', 'Finish and review recording'),
        Icons.check,
        _finish,
      ),
    ];
    final kinds = OutdoorMarkKind.values.where(
      (kind) => kind != OutdoorMarkKind.audio || RouteNoteAudio.supported,
    );
    return (
      details: Material(
        color: AppColors.surface,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: LayoutBuilder(
            builder: (context, size) {
              final large = MediaQuery.textScalerOf(context).scale(14) >= 20;
              final columns = large || size.maxWidth < 300 ? 2 : 4;
              final width = (size.maxWidth - (columns - 1) * 6) / columns;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _tile(
                    tr('撤銷', 'Undo'),
                    Icons.undo,
                    _recorder.markCount == 0 ? null : _undoMark,
                    semanticsLabel: tr('撤銷上個路標', 'Undo last landmark'),
                    color: AppColors.surfaceRaised,
                    horizontal: true,
                  ),
                  const SizedBox(height: 8),
                  if (checking || resume)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(say(_status)),
                      icon: const Icon(Icons.volume_up),
                      label: Text(tr('重聽錄製狀態', 'Repeat recording status')),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final kind in kinds)
                          SizedBox(
                            width: width,
                            child: _tile(
                              _title(kind),
                              _icons[kind]!,
                              () {
                                if (kind == OutdoorMarkKind.audio ||
                                    kind == OutdoorMarkKind.text) {
                                  unawaited(_editNote(kind));
                                } else {
                                  _applyMark(kind);
                                }
                              },
                              color: switch (kind) {
                                OutdoorMarkKind.steps ||
                                OutdoorMarkKind.junction ||
                                OutdoorMarkKind.door ||
                                OutdoorMarkKind.toilet => const Color(
                                  0xFF643D86,
                                ),
                                OutdoorMarkKind.subway ||
                                OutdoorMarkKind.footbridge ||
                                OutdoorMarkKind.busStop ||
                                OutdoorMarkKind.parking => const Color(
                                  0xFF11655F,
                                ),
                                OutdoorMarkKind.bypassLeft ||
                                OutdoorMarkKind.bypassRight => const Color(
                                  0xFF845022,
                                ),
                                OutdoorMarkKind.audio => const Color(
                                  0xFF983C4B,
                                ),
                                _ => const Color(0xFF325789),
                              },
                            ),
                          ),
                      ],
                    ),
                  if (_markMessage case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        message,
                        style: const TextStyle(color: Colors.white),
                      ).withLiveStatus(context.needsLiveRegion),
                    ),
                ],
              );
            },
          ),
        ),
      ),
      dock: Material(
        color: AppColors.surface,
        child: Padding(
          key: const ValueKey('outdoor-record-action-dock'),
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          child: Row(
            spacing: 6,
            children: [
              for (final (label, spoken, icon, action) in actions)
                Expanded(
                  child: _tile(
                    label,
                    icon,
                    action,
                    semanticsLabel: spoken,
                    color: icon == Icons.check
                        ? const Color(0xFF19624E)
                        : AppColors.surfaceRaised,
                    horizontal: true,
                  ),
                ),
            ],
          ),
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
  }) {
    final contents = [
      Icon(icon, size: 20),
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

  Widget _recordingBody() => LayoutBuilder(
    builder: (context, size) {
      final controls = _controls();
      final wide = size.maxWidth > size.maxHeight && size.maxWidth >= 640;
      return Column(
        children: [
          Expanded(
            child: wide
                ? Row(
                    children: [
                      Expanded(child: _mapPane()),
                      Expanded(child: controls.details),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(flex: 60, child: _mapPane()),
                      Expanded(flex: 40, child: controls.details),
                    ],
                  ),
          ),
          controls.dock,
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
              : tr('保存戶外路線', 'Save outdoor route'),
        ),
      ),
      body: SafeArea(
        child: _track == null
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
                              MediaQuery.textScalerOf(context).scale(16) > 22
                                  ? tr('覆核錄路', 'Review route')
                                  : tr('覆核戶外錄路', 'Review outdoor recording'),
                              semanticsLabel: tr(
                                '覆核戶外錄路',
                                'Review outdoor recording',
                              ),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            key: _nameFieldKey,
                            controller: _name,
                            focusNode: _nameFocus,
                            enabled: !_saving,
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
                            tr(
                              '輸入名稱，核對下方路線，再保存。',
                              'Enter a name and review the route below before saving.',
                            ),
                          ),
                          if (widget.resumeDraft != null)
                            Text(
                              tr(
                                '另存續錄副本，原草稿不變。',
                                'Saves a continued copy; the original draft stays unchanged.',
                              ),
                            ),
                          const SizedBox(height: 12),
                          Text(outdoorTrackLabel(_track!, english)),
                          if (_track!.partiallyReplayable)
                            Text(
                              tr(
                                '可先保存同使用已錄路段；補錄缺段屬自選，未核對缺口唔會提供錄路方向。',
                                'Save and use recorded segments now if desired. Repairing missing sections is optional; unverified gaps do not provide recorded directions.',
                              ),
                            ),
                          const SizedBox(height: 12),
                          OutdoorRouteOverview(
                            track: _track!,
                            english: english,
                            onManualConnectionChanged:
                                _saving || _saveError != null
                                ? null
                                : (updated) => setState(() => _track = updated),
                          ),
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
                        if (_track!.partiallyReplayable)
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
                          onPressed: _saving ? null : _save,
                          child: Text(
                            _saving
                                ? tr('保存中', 'Saving')
                                : _saveError == null
                                ? tr('保存路線', 'Save route')
                                : tr('再試保存', 'Retry save'),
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
  };
}
