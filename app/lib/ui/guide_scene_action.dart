import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../route_memory/route_observation_source.dart';
import '../scene/live_scene_controller.dart';
import '../scene/live_scene_signal.dart';
import '../scene/scene_backend.dart';
import '../settings/app_settings.dart';
import '../tts/speech_coordinator.dart';
import '../tts/announcer.dart' show Speaker;
import '../vision/platform_vision.dart';
import 'guide_design.dart';
import 'guide_scene_copy.dart';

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
    this.cameraPermissionDenied = false,
    required this.input,
    required this.settings,
    required this.voice,
    required this.taskCurrent,
    required this.allowObjects,
    this.backend,
    this.clock,
    this.onStationaryChanged,
  });

  final bool onCameraStage;
  final bool cameraPermissionDenied;
  final GuideSceneInput? input;
  final AppSettings settings;
  final SpeechCoordinator voice;
  final bool Function() taskCurrent;
  final ValueChanged<bool> allowObjects;
  final SceneBackend? backend;
  final DateTime Function()? clock;

  /// Hold walking before enabling scene capture. Release does not authorize a direction.
  final ValueChanged<bool>? onStationaryChanged;

  @override
  State<GuideSceneAction> createState() => _GuideSceneActionState();
}

class _GuideSceneActionState extends State<GuideSceneAction>
    with WidgetsBindingObserver {
  late final LiveSceneController _scene = LiveSceneController(
    backend: widget.backend ?? FirebaseSceneBackend(),
    speaker: _FreshGuideSceneSpeaker(
      widget.voice,
      (text) =>
          _source != null && _valid(_source!) && _scene.canDeliverText(text),
      (event) => _scene.speechEvent(event),
    ),
    capture: () async {
      final source = _source;
      if (source == null || !_valid(source)) return null;
      final bytes = await source.capture();
      return _valid(source) ? bytes : null;
    },
    clock: widget.clock,
    detail: () => widget.settings.sceneDetail,
  );
  GuideSceneInput? _source;
  StreamSubscription<LiveSceneUpdate>? _updates;
  bool _consenting = false, _starting = false;
  bool _disposing = false, _fallbackAnnounced = false;
  bool? _lastAllowed;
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
        (oldWidget.input?.identity != widget.input?.identity ||
            !widget.taskCurrent())) {
      _disconnect();
    }
  }

  void _changed() {
    if (!mounted || _disposing) return;
    final allow = _scene.allowsObjectSpeech;
    // New frames must not repeatedly cancel navigation or the current scene.
    if (_lastAllowed != allow) {
      _lastAllowed = allow;
      widget.allowObjects(allow);
    }
    if (_source != null && _scene.objectFallback && !_fallbackAnnounced) {
      _fallbackAnnounced = true;
      final voice = widget.voice;
      final text = t(
        '描述暫未更新。物件播報按原有設定。請停留原地。',
        'No new description yet. Local object announcements follow your settings. Stay stopped.',
      );
      unawaited(
        voice.speakStatus(
          text,
          isCurrent: () =>
              mounted &&
              !_disposing &&
              _source != null &&
              _valid(_source!) &&
              _scene.objectFallback,
        ),
      );
    } else if (!_scene.objectFallback) {
      _fallbackAnnounced = false;
    }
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
    if (old != null) {
      // A child can detach during a parent rebuild. Release the parent only
      // after that rebuild, and never release a newer active session.
      final release = widget.onStationaryChanged;
      scheduleMicrotask(() {
        if (_source == null) release?.call(false);
      });
    }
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
            guideSceneConsent(
              english: widget.settings.language == AppLanguage.english,
              navigation: true,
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
    widget.onStationaryChanged?.call(true);
    setState(() {
      _starting = true;
      _failure = null;
    });
    try {
      final enabled = await input.configure(true);
      if (!enabled) return;
      if (!_valid(input)) {
        // Cancellation may have raced a delayed native enable ACK. A changed
        // route lease rejects this cleanup; never close a newer source.
        if (_source?.identity != input.identity) {
          try {
            await input.configure(false);
          } catch (_) {}
        }
        return;
      }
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
    final copy = guideSceneCopy(
      english: widget.settings.language == AppLanguage.english,
      configured: _enabled,
      running: running,
      ready: ready,
      scene: _scene,
      permissionDenied: widget.cameraPermissionDenied,
      startFailed: _failure != null,
    );
    return GuideRoundAction(
      icon: running ? Icons.stop : Icons.center_focus_strong,
      size: GuideActionSize.camera,
      labelPill: widget.onCameraStage,
      boldLabel: widget.onCameraStage,
      tone: running ? GuideTone.yellow : GuideTone.green,
      label: copy.label,
      semanticHint: copy.hint,
      onPressed: running || ready && !_starting && guideSceneMayStart(_scene)
          ? _toggle
          : null,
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

/// The native stop/submit queue can outlive a camera frame. Use the same
/// fresh-text check as standalone and familiar-route speech before submission.
class _FreshGuideSceneSpeaker implements Speaker {
  _FreshGuideSceneSpeaker(this.voice, this.isCurrent, this.onEvent);
  final SpeechCoordinator voice;
  final bool Function(String) isCurrent;
  final void Function(SceneSpeechEvent) onEvent;
  @override
  Future<void> speak(String text) => voice.speakScene(
    text,
    isCurrent: () => isCurrent(text),
    onEvent: onEvent,
  );
  @override
  Future<void> stop() => voice.stop(SpeechChannel.scene);
  @override
  Future<List<String>> languages() => voice.output.languages();
}
