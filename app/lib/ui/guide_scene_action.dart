import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../route_memory/route_observation_source.dart';
import '../scene/live_scene_controller.dart';
import '../scene/live_scene_signal.dart';
import '../scene/scene_backend.dart';
import '../settings/app_settings.dart';
import '../tts/speech_coordinator.dart';
import '../vision/platform_vision.dart';
import 'guide_design.dart';

typedef GuideSceneInput = ({
  Object identity,
  Stream<LiveSceneUpdate> updates,
  Future<bool> Function(bool) configure,
  Future<Uint8List?> Function() capture,
});

GuideSceneInput guidePlatformScene(PlatformVision vision) => (
  identity: vision,
  updates: vision.sceneUpdates,
  configure: (enabled) async {
    await vision.setSceneObservation(enabled);
    return true;
  },
  capture: vision.captureSceneFrame,
);

GuideSceneInput guideRouteScene(RouteSceneFeed feed) => (
  identity: feed.identity,
  updates: feed.updates,
  configure: feed.configure,
  capture: feed.capture,
);

/// A real change-triggered description using an existing camera lease.
/// The button is explicit consent for this run only; never restarts itself.
class GuideSceneAction extends StatefulWidget {
  const GuideSceneAction({
    super.key,
    this.onCameraStage = false,
    required this.input,
    required this.settings,
    required this.voice,
    required this.taskCurrent,
    required this.allowObjects,
    this.backend,
  });

  final bool onCameraStage;
  final GuideSceneInput? input;
  final AppSettings settings;
  final SpeechCoordinator voice;
  final bool Function() taskCurrent;
  final ValueChanged<bool> allowObjects;
  final SceneBackend? backend;

  @override
  State<GuideSceneAction> createState() => _GuideSceneActionState();
}

class _GuideSceneActionState extends State<GuideSceneAction>
    with WidgetsBindingObserver {
  late final _scene = LiveSceneController(
    backend: widget.backend ?? FirebaseSceneBackend(),
    speaker: widget.voice.channel(SpeechChannel.scene),
    capture: () async {
      final source = _source;
      if (source == null || !_valid(source)) return null;
      final bytes = await source.capture();
      return _valid(source) ? bytes : null;
    },
    detail: () => widget.settings.sceneDetail,
  );
  GuideSceneInput? _source;
  StreamSubscription<LiveSceneUpdate>? _updates;
  bool _consenting = false, _starting = false;
  bool _disposing = false;
  String? _failure;
  int _epoch = 0;

  bool get _enabled =>
      widget.backend != null ||
      (!kIsWeb &&
          Theme.of(context).platform == TargetPlatform.iOS &&
          const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'));

  String t(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  bool _valid(GuideSceneInput source) =>
      mounted &&
      !_disposing &&
      widget.taskCurrent() &&
      _source?.identity == source.identity &&
      widget.input?.identity == source.identity;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scene.addListener(_changed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _disconnect();
    }
  }

  @override
  void didUpdateWidget(covariant GuideSceneAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_source != null &&
        oldWidget.input?.identity != widget.input?.identity) {
      _disconnect();
    }
  }

  void _changed() {
    if (!mounted || _disposing) return;
    widget.allowObjects(_scene.allowsObjectSpeech);
    setState(() {});
  }

  void _disconnect() {
    final old = _source;
    _source = null;
    _epoch++;
    final events = _updates;
    _updates = null;
    unawaited(events?.cancel());
    if (old != null) {
      unawaited(
        old.configure(false).then<void>((_) {}, onError: (Object _) {}),
      );
    }
    _scene.setAvailable(false);
  }

  Future<void> _toggle() async {
    if (_source != null) {
      _disconnect();
      return;
    }
    final input = widget.input;
    if (!_enabled ||
        input == null ||
        _consenting ||
        _starting ||
        !widget.taskCurrent()) {
      return;
    }
    final epoch = _epoch;
    _consenting = true;
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text(t('開啟場景描述？', 'Enable scene descriptions?')),
          content: Text(
            t(
              '環境穩定而有明顯變化時，會用而家嘅相機取相，上傳畀 Qwen 分析。受試驗許可及費用限制；唔會用嚟決定方向或通行。你可以隨時停止。',
              'When the view is stable and changes, the active camera sends a photo to Qwen. Trial and cost limits apply. Descriptions never decide directions or whether a route is safe. Stop at any time.',
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(t('同意並開始', 'Agree and start')),
            ),
          ],
        ),
      );
    } finally {
      _consenting = false;
    }
    if (!mounted ||
        confirmed != true ||
        epoch != _epoch ||
        widget.input?.identity != input.identity ||
        !widget.taskCurrent()) {
      return;
    }
    _source = input;
    setState(() {
      _starting = true;
      _failure = null;
    });
    try {
      if (!await input.configure(true) || !_valid(input)) return;
      _updates = input.updates.listen((update) {
        if (_valid(input)) {
          _scene.observe(update.signal, sourceIssue: update.issue);
        } else {
          _disconnect();
        }
      }, onError: (Object _) => _disconnect());
      _scene.setAvailable(true);
      _scene.setAutomatic(true);
      if (!_scene.automatic) _disconnect();
    } catch (_) {
      // Local recognition remains available when the cloud source fails.
    } finally {
      if (mounted && !_disposing) {
        if (epoch == _epoch && !_scene.automatic) {
          _disconnect();
          _failure = t('暫未能開啟場景描述', 'Scene descriptions unavailable');
        }
        setState(() => _starting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = _source != null;
    final ready = _enabled && widget.input != null && widget.taskCurrent();
    final issue = !_enabled
        ? t('此版本未啟用場景描述。', 'Scene descriptions are not enabled in this build.')
        : !ready && !running
        ? t('相機或導航尚未就緒。', 'Camera or guidance not ready.')
        : _failure;
    return GuideRoundAction(
      icon: running ? Icons.stop : Icons.center_focus_strong,
      size: GuideActionSize.camera,
      labelPill: widget.onCameraStage,
      boldLabel: widget.onCameraStage,
      tone: running ? GuideTone.yellow : GuideTone.green,
      label: running
          ? t('停止描述', 'Stop descriptions')
          : t('場景描述', 'Scene descriptions'),
      semanticHint: issue,
      visibleLabel: issue == null
          ? null
          : !_enabled
          ? t('場景關閉', 'Scene off')
          : _failure != null
          ? t('場景未能開啟', 'Scene failed')
          : t('場景未就緒', 'Scene waiting'),
      onPressed: running || ready && !_starting ? _toggle : null,
    );
  }

  @override
  void dispose() {
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _scene.removeListener(_changed);
    _disconnect();
    widget.allowObjects(true);
    _scene.dispose();
    super.dispose();
  }
}
