import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mall/mall_camera.dart';
import '../mall/mall_widgets.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/route_token.dart';
import '../settings/app_settings.dart';
import 'outdoor_covered_passage.dart';
import 'outdoor_covered_form.dart';
import 'outdoor_track.dart';

class OutdoorCoveredRecordingResult {
  const OutdoorCoveredRecordingResult(
    this.passage,
    this.views,
    this.media, [
    this.form,
  ]);
  final OutdoorCoveredPassage? passage;
  final OutdoorCoveredForm? form;
  final List<CapturedRouteView> views;
  final Map<String, Uint8List> media;
}

typedef CoveredHeading = ({double degrees, DateTime sampledAt});

/// Companion-only actual camera acquisition. No independent camera source,
/// generated GPS, cloud call or synthesized visual reference is used.
class OutdoorCoveredRecordPage extends StatefulWidget {
  const OutdoorCoveredRecordPage({
    super.key,
    required this.settings,
    required this.routeId,
    required this.routeVersion,
    required this.leftSegment,
    required this.entryWitnesses,
    required this.maximumAnchors,
    this.reverse = false,
    this.unverifiedForm,
    this.previewBuilder,
    this.heading,
    this.wallClock,
    this.existingImages = const {},
    this.existingFeatures = const {},
  });
  final AppSettings settings;
  final String routeId;
  final int routeVersion, leftSegment, maximumAnchors;
  final bool reverse;
  final OutdoorCoveredForm? unverifiedForm;
  final List<OutdoorPoint> Function(DateTime) entryWitnesses;
  final WidgetBuilder? previewBuilder;
  final Future<CoveredHeading?> Function()? heading;
  final DateTime Function()? wallClock;
  final Set<String> existingImages, existingFeatures;

  @override
  State<OutdoorCoveredRecordPage> createState() =>
      _OutdoorCoveredRecordPageState();
}

class _OutdoorCoveredRecordPageState extends State<OutdoorCoveredRecordPage>
    with WidgetsBindingObserver {
  static const _navigation = MethodChannel('hk.pathguide/navigation');
  late final _camera = MallCamera(wallClock: widget.wallClock);
  final _name = TextEditingController(),
      _level = TextEditingController(),
      _facing = TextEditingController();
  final _levelFocus = FocusNode();
  final _anchors = <OutdoorCoveredAnchor>[];
  final _views = <CapturedRouteView>[];
  final _media = <String, Uint8List>{};
  List<OutdoorPoint> _entry = const [];
  bool _busy = false,
      _interrupted = false,
      _confirmed = false,
      _leaving = false;
  int _epoch = 0;
  bool _wasRunning = false;
  String? _error;
  OutdoorCoveredAction _action = OutdoorCoveredAction.straight;
  String t(String zh, String en) => mallText(widget.settings, zh, en);
  bool get _exitCaptured =>
      _anchors.lastOrNull?.action == OutdoorCoveredAction.exit;

  @override
  void initState() {
    super.initState();
    final old = widget.unverifiedForm;
    if (old != null) {
      _name.text = old.name;
      _level.text = old.level;
      _facing.text = old.facing;
      _action = old.action;
    }
    WidgetsBinding.instance.addObserver(this);
    _camera.addListener(_cameraChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted || _interrupted || _leaving) return;
    await _camera.start(
      widget.routeId,
      widget.routeVersion,
      monitorHealth: true,
      walking: true,
    );
  }

  void _cameraChanged() {
    if (!mounted || _leaving) return;
    if (_wasRunning != _camera.running) {
      _wasRunning = _camera.running;
      _confirmed = false;
    }
    if (_anchors.isNotEmpty &&
        !_camera.running &&
        ![
          RouteCaptureStatus.stopping,
          RouteCaptureStatus.stopped,
        ].contains(_camera.status)) {
      _interrupted = true;
      ++_epoch;
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      ++_epoch;
      _interrupted = true;
      _confirmed = false;
      unawaited(
        _navigation
            .invokeMethod<void>('cancelStartHeading')
            .catchError((Object _) {}),
      );
      if (mounted) setState(() {});
    }
  }

  Future<CoveredHeading?> _heading() async {
    if (widget.heading case final heading?) return heading();
    try {
      final started = DateTime.now().toUtc();
      final result = await _navigation
          .invokeMapMethod<String, dynamic>('checkStartHeading')
          .timeout(const Duration(seconds: 7));
      final degrees = result?['degrees'], ms = result?['sampledAtMillis'];
      if (degrees is! num ||
          !degrees.isFinite ||
          degrees < 0 ||
          degrees >= 360 ||
          ms is! int) {
        return null;
      }
      final sample = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      final age = DateTime.now().toUtc().difference(sample);
      if (sample.isBefore(started) ||
          age.isNegative ||
          age > const Duration(seconds: 1)) {
        return null;
      }
      return (degrees: degrees.toDouble(), sampledAt: sample);
    } catch (_) {
      return null;
    }
  }

  bool get _validFields => [
    _name,
    _level,
    _facing,
  ].every((c) => OutdoorCoveredAnchor.validLabel(c.text.trim()));

  Future<void> _capture({bool exit = false}) async {
    if (_busy ||
        !_camera.running ||
        !_confirmed ||
        !_validFields ||
        _interrupted ||
        _exitCaptured ||
        _anchors.length >= widget.maximumAnchors ||
        (exit && _anchors.isEmpty) ||
        (!exit &&
            _anchors.length >= widget.maximumAnchors - 1 &&
            _anchors.isNotEmpty)) {
      return;
    }
    final ticket = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Keep the confirmed upright pose still during heading and picture.
      // Missing calibration retains a real picture but never grants guidance.
      final heading = await _heading();
      if (!mounted || ticket != _epoch || !_camera.running) return;
      final candidate = await _camera.captureCandidate();
      if (!mounted ||
          ticket != _epoch ||
          !_camera.running ||
          candidate == null ||
          !await _camera.candidateViewCurrent(candidate)) {
        if (mounted && ticket == _epoch) {
          setState(
            () => _error = t(
              '影格不清晰或已過期，請原地企定重拍。',
              'Frame unclear or expired. Stay still and retake.',
            ),
          );
        }
        return;
      }
      if (!mounted || ticket != _epoch || !_camera.running) return;
      final capture = candidate.capture;
      final id = newRouteToken(), viewId = newRouteToken();
      final reference = capture.reference(id, viewId);
      if (widget.existingImages.contains(reference.imageSha) ||
          widget.existingFeatures.contains(reference.featureSha) ||
          _views.any(
            (v) =>
                v.imageSha == reference.imageSha ||
                v.featureSha == reference.featureSha,
          )) {
        setState(
          () => _error = t(
            '相片與已錄地標重複，請核對實際位置。',
            'Repeated reference. Check the actual location.',
          ),
        );
        return;
      }
      final capturedAt = DateTime.fromMillisecondsSinceEpoch(
        capture.capturedAt.millisecondsSinceEpoch,
        isUtc: true,
      );
      final fields = capture.frame.observation;
      final stationary = fields['stationaryHostSeconds'];
      final host = fields['capturedHostSeconds'];
      final stable =
          stationary is num &&
          stationary.isFinite &&
          host is num &&
          host.isFinite &&
          host >= stationary &&
          host - stationary <= 0.30;
      final entryAtCapture = _anchors.isEmpty
          ? widget.entryWitnesses(capturedAt)
          : const <OutdoorPoint>[];
      final after = stable && heading != null ? await _heading() : null;
      if (!mounted || ticket != _epoch || !_camera.running) return;
      final unchanged = await _camera.candidateViewCurrent(candidate);
      if (!mounted || ticket != _epoch || !_camera.running) return;
      final usableHeading =
          stable &&
              unchanged &&
              heading != null &&
              after != null &&
              !heading.sampledAt.isAfter(capturedAt) &&
              !after.sampledAt.isBefore(capturedAt) &&
              capturedAt.difference(heading.sampledAt) <=
                  const Duration(seconds: 10) &&
              after.sampledAt.difference(capturedAt) <=
                  const Duration(seconds: 10) &&
              OutdoorCoveredAnchor.headingDifference(
                    heading.degrees,
                    after.degrees,
                  ) <=
                  8
          ? after
          : null;
      final anchor = OutdoorCoveredAnchor(
        id: id,
        viewId: viewId,
        name: _name.text.trim(),
        level: _level.text.trim(),
        facing: _facing.text.trim(),
        action: exit ? OutdoorCoveredAction.exit : _action,
        capturedAt: capturedAt,
        headingDegrees: usableHeading?.degrees,
        headingSampledAt: usableHeading?.sampledAt,
        headingBeforeDegrees: usableHeading == null ? null : heading!.degrees,
        headingBeforeSampledAt: usableHeading == null
            ? null
            : heading!.sampledAt,
      );
      if (!anchor.valid) return;
      if (_anchors.isEmpty) _entry = entryAtCapture;
      setState(() {
        _anchors.add(anchor);
        _views.add(reference);
        _media[reference.imageSha] = capture.frame.bytes;
        _media[reference.featureSha!] = capture.analysis.feature;
        _name.clear();
        _facing.clear();
        _confirmed = false;
        _action = OutdoorCoveredAction.straight;
        if (usableHeading == null) {
          _error = t(
            '已保留實際相片；未核對校準面向，呢段暫不能提供方向。',
            'Photo retained. Calibrated heading unavailable; this passage cannot guide yet.',
          );
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    if (_busy || _leaving) return;
    _leaving = true;
    final stopped = await _camera.stop();
    if (!mounted) return;
    if (!stopped) {
      setState(() {
        _leaving = false;
        _error = t('未能確認相機已停止，請重試。', 'Camera stop unconfirmed. Retry.');
      });
      return;
    }
    final passage = _anchors.isEmpty
        ? null
        : OutdoorCoveredPassage(
            id: newRouteToken(),
            leftSegment: widget.leftSegment,
            anchors: _anchors,
            entryWitnesses: _entry,
            exitWitnesses: const [],
            reverse: widget.reverse,
            interrupted: _interrupted || !_exitCaptured,
          );
    final form = OutdoorCoveredForm(
      _name.text.trim(),
      _level.text.trim(),
      _facing.text.trim(),
      _action,
    );
    Navigator.pop(
      context,
      OutdoorCoveredRecordingResult(
        passage,
        List.unmodifiable(_views),
        Map.unmodifiable(_media),
        !_exitCaptured &&
                !form.empty &&
                form.valid &&
                (_name.text.trim().isNotEmpty ||
                    _facing.text.trim().isNotEmpty ||
                    _action != OutdoorCoveredAction.straight ||
                    _level.text.trim() != _anchors.lastOrNull?.level ||
                    _anchors.isEmpty)
            ? form
            : null,
      ),
    );
  }

  String _label(OutdoorCoveredAction action) => switch (action) {
    OutdoorCoveredAction.straight => t('直行', 'Straight'),
    OutdoorCoveredAction.left => t('左轉', 'Left'),
    OutdoorCoveredAction.right => t('右轉', 'Right'),
    OutdoorCoveredAction.exit => t('出口', 'Exit'),
  };

  Widget _steps() {
    final (title, hint) = _interrupted
        ? (
            t('錄製已中斷', 'Recording interrupted'),
            t(
              '保留已拍相片。未核對嘅路段唔會提供方向。',
              'Keep the photos already taken. Unverified passages will not give directions.',
            ),
          )
        : _exitCaptured
        ? (
            t('第 3 步：出口', 'Step 3: exit'),
            t(
              '出口相片已記低。返回戶外錄路，喺出口等 GPS 回復。未核對前唔會接返戶外路線。',
              'Exit photo recorded. Return to outdoor recording and wait at the exit for GPS. The outdoor route does not resume until GPS is verified.',
            ),
          )
        : _anchors.isEmpty
        ? (
            t('第 1 步：入口', 'Step 1: entrance'),
            t(
              '喺實際入口企定，等兩次精確 GPS 定位。面向一個唔會移動嘅地標拍入口；相片唔可以代替定位。',
              'Stand still at the entrance for two precise GPS fixes. Face a fixed landmark and take the entrance photo. A photo cannot replace GPS.',
            ),
          )
        : (
            t('第 2 步：沿路地標', 'Step 2: landmarks along the way'),
            t(
              '到固定地標或轉彎位先拍。到出口就揀「拍攝並確認出口」。',
              'Capture a fixed landmark or turn when you reach it. At the exit, choose Capture and confirm exit.',
            ),
          );
    return Semantics(
      header: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          Text(hint),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canCapture =
        !_busy &&
        !_leaving &&
        !_interrupted &&
        _camera.running &&
        _confirmed &&
        _validFields &&
        !_exitCaptured;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_leaving && !_busy) unawaited(_finish());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(t('有蓋路段錄製', 'Covered passage recording')),
          automaticallyImplyLeading: false,
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  _steps(),
                  if (widget.unverifiedForm != null && _anchors.isEmpty)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        t(
                          '已帶回上次未核對的輸入，未有建立地標。請在現場重新核對，再拍攝。',
                          'Previous entries restored as text only. No landmark was created. Check the actual location before capturing.',
                        ),
                      ),
                    ),
                  Text(
                    t(
                      '同行者請核對實際層級、固定地標及朝向；唔好依賴 GPS 推斷橋上橋下。',
                      'Companion: confirm actual level, fixed landmark and facing. GPS cannot distinguish levels.',
                    ),
                  ),
                  if (_anchors.isNotEmpty)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _entry.length == 2
                            ? t(
                                '入口相片及兩次 GPS 定位已記錄。出口仍要另外核對。',
                                'Entrance photo and two GPS fixes recorded. The exit needs its own check.',
                              )
                            : t(
                                '已保留入口相片，但入口未有兩次有效 GPS 定位。呢張相唔會授權接駁。',
                                'Entrance photo kept, but two valid entrance GPS fixes are missing. The photo does not verify the connection.',
                              ),
                      ),
                    ),
                  if (_camera.running)
                    MallPreview(builder: widget.previewBuilder),
                  if (mallCameraStatus(widget.settings, _camera.status)
                      case final status?)
                    Text(status),
                  if (_error != null)
                    Semantics(liveRegion: true, child: Text(_error!)),
                  if (_interrupted)
                    Text(
                      t(
                        '錄製已中斷，保留已有實錄相片，不能提供方向。',
                        'Capture interrupted. Keep actual photos without directions.',
                      ),
                    ),
                  for (final a in _anchors)
                    ListTile(
                      title: Text(a.name),
                      subtitle: Text(
                        '${a.level} · ${a.facing} · ${_label(a.action)}',
                      ),
                    ),
                  if (!_camera.running && !_interrupted && !_leaving)
                    OutlinedButton(
                      onPressed: _start,
                      child: Text(t('重試相機', 'Retry camera')),
                    ),
                  if (!_interrupted && !_exitCaptured && !_leaving) ...[
                    TextField(
                      controller: _name,
                      maxLength: 120,
                      enabled: !_busy,
                      onChanged: (_) => setState(() => _confirmed = false),
                      decoration: InputDecoration(
                        labelText: _anchors.isEmpty
                            ? t('入口固定地標', 'Entrance landmark')
                            : t('固定地標／出口', 'Fixed landmark / exit'),
                      ),
                    ),
                    TextField(
                      controller: _level,
                      focusNode: _levelFocus,
                      maxLength: 120,
                      enabled: !_busy,
                      onChanged: (_) => setState(() => _confirmed = false),
                      decoration: InputDecoration(
                        labelText: t(
                          '實際層級（橋上／地面等）',
                          'Actual level (bridge / ground etc.)',
                        ),
                        suffixIcon: _busy
                            ? null
                            : MallLabelSuggestions(
                                label: t(
                                  '揀現場位置類型，或自訂',
                                  'Choose the level you are on, or type another',
                                ),
                                options: [
                                  t('地面', 'Ground level'),
                                  t('天橋上', 'On a footbridge'),
                                  t('其他，自行輸入', 'Other, type a level'),
                                ],
                                onPick: (v) {
                                  final other =
                                      v == t('其他，自行輸入', 'Other, type a level');
                                  setState(() {
                                    _confirmed = false;
                                    _level.text = other ? '' : v;
                                  });
                                  if (other) _levelFocus.requestFocus();
                                },
                              ),
                      ),
                    ),
                    TextField(
                      controller: _facing,
                      maxLength: 120,
                      enabled: !_busy,
                      onChanged: (_) => setState(() => _confirmed = false),
                      decoration: InputDecoration(
                        labelText: t('鏡頭面向', 'Camera facing'),
                        hintText: t(
                          '例如：鏡頭向住出口牌',
                          'For example, facing the exit sign',
                        ),
                      ),
                    ),
                    DropdownButtonFormField<OutdoorCoveredAction>(
                      key: ValueKey(_anchors.length),
                      initialValue: _action,
                      decoration: InputDecoration(
                        labelText: t('由此行進方向', 'Walking direction from here'),
                        helperText: t(
                          '由呢個地標起步點行，唔係鏡頭望邊。',
                          'Where to walk from this landmark, not where the camera points.',
                        ),
                        helperMaxLines: 4,
                      ),
                      items: [
                        for (final action in OutdoorCoveredAction.values.where(
                          (a) => a != OutdoorCoveredAction.exit,
                        ))
                          DropdownMenuItem(
                            value: action,
                            child: Text(_label(action)),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              _action = value!;
                              _confirmed = false;
                            }),
                    ),
                    CheckboxListTile(
                      value: _confirmed,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _confirmed = value!),
                      title: Text(
                        t(
                          '我已親身到達及核對地標、層級、面向與可行方向',
                          'I am physically here and checked landmark, level, facing and walking direction',
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed:
                          canCapture &&
                              (_anchors.isEmpty ||
                                  _anchors.length < widget.maximumAnchors - 1)
                          ? () => _capture()
                          : null,
                      child: Text(
                        _anchors.isEmpty
                            ? t('拍攝並確認入口', 'Capture and confirm entrance')
                            : t('拍攝並確認地標／轉向', 'Capture and confirm landmark'),
                      ),
                    ),
                    if (_anchors.isNotEmpty)
                      FilledButton(
                        onPressed:
                            canCapture &&
                                _anchors.length < widget.maximumAnchors
                            ? () => _capture(exit: true)
                            : null,
                        child: Text(t('拍攝並確認出口', 'Capture and confirm exit')),
                      ),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: FilledButton(
                  onPressed: _busy || _leaving ? null : _finish,
                  child: Text(
                    _exitCaptured && !_interrupted
                        ? t('保留出口，核對 GPS', 'Keep exit and check GPS')
                        : t('保留已有資料並返回', 'Keep captured evidence and return'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    ++_epoch;
    WidgetsBinding.instance.removeObserver(this);
    _camera.removeListener(_cameraChanged);
    _camera.dispose();
    _name.dispose();
    _levelFocus.dispose();
    _level.dispose();
    _facing.dispose();
    super.dispose();
  }
}
