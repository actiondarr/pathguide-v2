import 'guide_reading.dart';
import 'screen_reader.dart';
import 'recognition_question_dialog.dart';
import 'guide_live_question.dart';
import '../vision/recognition_question.dart';
import '../vision/question_intent.dart';
import '../l10n/app_language.dart';

import 'dart:async';
import 'dart:typed_data';

import '../scene/live_scene_controller.dart';
import '../feedback/feedback_page.dart';
import '../feedback/feedback_trace.dart';
import '../settings/prompt_settings.dart';
import '../scene/live_scene_signal.dart';
import '../scene/scene_backend.dart';
import '../tts/speech_coordinator.dart';

import 'package:flutter/foundation.dart'
    show kDebugMode, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        rootBundle,
        MethodChannel,
        PlatformException,
        MissingPluginException;

import '../overlay/box_painter.dart';
import '../settings/app_settings.dart';
import '../tts/announcer.dart';
import '../tts/flutter_tts_speaker.dart';
import '../tts/environment_speaker.dart';
import '../vision/detection.dart';
import '../vision/camera_health.dart';
import '../vision/mock_vision_source.dart';
import '../vision/platform_vision.dart';
import '../vision/pilot_frame_capabilities.dart';
import '../vision/vision_preview.dart';
import '../vision/vision_source.dart';
import '../vision/result_summary.dart';
import 'app_theme.dart';
import 'guide_design.dart';
import 'guide_recognition_settings.dart';
import 'guide_recognition_status.dart';
import 'guide_scene_copy.dart';
import '../account/account_ui.dart';
import '../photos/photo_ui.dart';
import '../photos/photo_controller.dart';
import '../photos/firebase_photos.dart';
import '../vision/model_manifest.dart';

part 'recognition_diagnostics.dart';

/// 界面可切换的检测来源种类。
///
/// 这个枚举只用来渲染「相机 / 假数据」两个按钮，**不参与运行期分派**——
/// 分派由 [_DemoPageState._makeSource] 完成，之后 UI 只持有一个
/// [VisionSource]。曾经 UI 里通篇是 `_platform.xxx` 与 `_mock?.xxx` 两套
/// 并行分支，换平台要把每个分支抄一遍，且两个实现的行为无一致性保证。
enum SourceMode {
  /// 真实相机，Android 走原生 CameraX。
  camera,

  /// 按已知规律运动的假框，用来校验坐标映射与演示防抖，不需要模型。
  mock,
}

/// Camera-first recognition page. Entry starts recognition and announcements;
/// secondary controls live in a modal, with Pause always available.
class DemoPage extends StatefulWidget {
  const DemoPage({
    super.key,
    this.initialMode = SourceMode.camera,
    required this.settings,
    this.onBack,
    this.onAccount,
    this.developerControls = false,
    this.questionInterpreter,
    this.sceneBackend,
  });

  /// Tests and demo tooling can start in mock mode without racing native setup.
  /// The shipped app keeps the camera default.
  final bool developerControls;
  final QuestionInterpreter? questionInterpreter;
  final SceneBackend? sceneBackend;
  final SourceMode initialMode;
  final AppSettings settings;
  final VoidCallback? onBack;
  final VoidCallback? onAccount;

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> with WidgetsBindingObserver {
  late final FlutterTtsSpeaker _speaker;
  late final EnvironmentSpeaker _environmentSpeaker;
  late final _feedback = FeedbackTrace(widget.settings, 'recognition');
  DateTime? _lastFeedbackFrame;
  late final Announcer _announcer;
  late final SpeechCoordinator _voice;
  late final LiveSceneController _scene;
  bool get _sceneFeature =>
      _isIOS &&
      (widget.sceneBackend != null ||
          const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'));

  bool get _recognizing => _active && _requestedRunning && _sourceReady;
  bool get _canObserve =>
      _recognizing && !_controlsOpen && !_cameraHealth.blocked;

  int _questionViewEpoch = 0;
  bool get _freshQuestionView =>
      _recognizing &&
      !_cameraHealth.blocked &&
      (_timestampedResult || _mode == SourceMode.mock) &&
      freshQuestionTimestamp(
        _lastResultAt?.millisecondsSinceEpoch,
        DateTime.now().millisecondsSinceEpoch,
      );
  bool get _canAsk => _canObserve && _freshQuestionView;

  Future<Uint8List?> _captureScene() async {
    final source = _source;
    if (!_canObserve || source is! PlatformVision) return null;
    final bytes = await source.captureSceneFrame();
    return identical(source, _source) &&
            _active &&
            _requestedRunning &&
            !_controlsOpen &&
            !_cameraHealth.blocked
        ? bytes
        : null;
  }

  int _scenePreparationRetries = 0;
  bool _fallbackAnnounced = false;
  Timer? _scenePreparationRetry;
  void _retryScenePreparation(int generation, PlatformVision source) {
    if (_scenePreparationRetries >= 2) return;
    _scenePreparationRetry?.cancel();
    _scenePreparationRetries++;
    _scenePreparationRetry = Timer(
      Duration(milliseconds: 500 * _scenePreparationRetries),
      () {
        if (_isCurrent(generation) &&
            identical(source, _source) &&
            !_controlsOpen) {
          unawaited(_prepareScene(retry: true));
        }
      },
    );
  }

  String get _fallbackMessage {
    if (!_speakEnabled || !widget.settings.objectSpeech) {
      return '場景描述暫時未能更新。物件播報已關閉。';
    }
    return _scene.restricted ? '場景分析受限，已恢復物件播報。' : '場景描述暫時未能更新，已恢復物件播報。';
  }

  void _sceneChanged() {
    // One announcement per interruption, even if the reason changes during
    // retries. Let a valid last sentence finish before announcing a limit.
    if (!_scene.objectFallback) {
      if (_fallbackAnnounced) {
        _fallbackAnnounced = false;
        unawaited(_voice.stopOwned(SpeechChannel.sceneStatus));
      }
    } else if (!_fallbackAnnounced &&
        !_scene.speaking &&
        _canSpeak &&
        _speakEnabled &&
        mounted &&
        _active &&
        _requestedRunning &&
        !_controlsOpen) {
      _fallbackAnnounced = true;
      final message = _fallbackMessage;
      unawaited(
        _voice
            .speakStatus(
              message,
              isCurrent: () =>
                  mounted &&
                  _active &&
                  _requestedRunning &&
                  !_controlsOpen &&
                  _speakEnabled &&
                  _scene.objectFallback &&
                  _fallbackMessage == message,
            )
            .catchError((Object _) {}),
      );
    }
    if (mounted) setState(() {});
  }

  bool _preparingScene = false;
  Future<void> _prepareScene({bool retry = false}) async {
    if (_preparingScene || !_sceneFeature || !_canObserve) return;
    final source = _source, generation = _sourceGeneration;
    if (source is! PlatformVision) return;
    _scenePreparationRetry?.cancel();
    if (!retry) _scenePreparationRetries = 0;
    _preparingScene = true;
    try {
      await _sceneSub?.cancel();
      _sceneSub = source.sceneUpdates.listen(
        (event) {
          if (_isCurrent(generation) &&
              identical(source, _source) &&
              !_controlsOpen &&
              !_cameraHealth.blocked) {
            _scene.observe(event.signal, sourceIssue: event.issue);
            if (event.signal != null && _scene.available) {
              _scenePreparationRetries = 0;
            }
          }
        },
        onError: (Object _) {
          if (_isCurrent(generation)) {
            _scene.preparationFailed('scene_stream');
            _retryScenePreparation(generation, source);
          }
        },
      );
      await source.setSceneObservation(true);
      if (_isCurrent(generation) && identical(source, _source)) {
        _scene.setAvailable(
          true,
        ); // Local readiness only; no server read before consent.
      }
    } catch (error) {
      if (!_isCurrent(generation) || !identical(source, _source)) return;
      final code = error is PlatformException
          ? error.code
          : error is MissingPluginException
          ? 'missing_plugin'
          : error is TimeoutException
          ? 'timeout'
          : error is TypeError
          ? 'type_error'
          : error is StateError
          ? 'state_error'
          : 'unexpected';
      _scene.preparationFailed(code);
      _retryScenePreparation(generation, source);
    } finally {
      _preparingScene = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _startScene() async {
    if (!_sceneFeature ||
        !_sourceReady ||
        !_requestedRunning ||
        _mode != SourceMode.camera) {
      return;
    }
    final generation = _sourceGeneration;
    final source = _source;
    _stopSpeech();
    _scene.interrupt();
    _controlsOpen = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const AppText('開啟場景模式？'),
        content: Text(
          guideSceneConsent(
            english: widget.settings.language == AppLanguage.english,
            navigation: false,
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const AppText('同意並開始'),
          ),
        ],
      ),
    );
    _controlsOpen = false;
    if (!mounted ||
        !_recognizing ||
        accepted != true ||
        !_canObserve ||
        generation != _sourceGeneration ||
        !identical(source, _source)) {
      return;
    }
    _scene.setAutomatic(true);
    if (_scene.automatic) unawaited(_scene.refreshStatus());
  }

  StreamSubscription<VisionFrame>? _sub;
  StreamSubscription<LiveSceneUpdate>? _sceneSub;
  bool _diagnosticsBusy = false;

  SourceMode _mode = SourceMode.camera;

  /// **界面唯一持有的检测来源。**
  ///
  /// 相机与假数据都是 [VisionSource]，UI 不再需要知道用的是哪一个
  /// （只有渲染预览时按 [_mode] 决定显示相机视图还是网格背景）。
  VisionSource? _source;
  bool _cameraReleased = true;
  PhotoController? _photos;
  Timer? _photoTimer;
  int _photoTick = 0;
  void _setupPhotos() {
    _photos = PhotoScope.maybeOf(context);
    _photoTimer ??= Timer.periodic(const Duration(seconds: 30), (_) async {
      final photos = _photos;
      if (photos == null || !_canObserve || _mode != SourceMode.camera) {
        return;
      }
      _photoTick++;
      if (photos.autoCapture) {
        await _capturePhoto(
          _photoTick.isEven ? 'scene_sample' : 'low_confidence',
        );
      }
      await photos.uploadPending();
    });
  }

  Future<void> _capturePhoto(String trigger) async {
    // Manual capture is available from the open controls sheet.
    if (!_recognizing || _mode != SourceMode.camera) return;
    final source = _source;
    final key = source is PlatformVision ? defaultModelManifestKey : null;
    if (key == null) return;
    final parsed = parseModelManifest(await rootBundle.loadString(key));
    if (!parsed.ok || !identical(source, _source)) return;
    final manifest = parsed.manifest!;
    await _photos?.capture((requested) async {
      final captured = await captureNativePhoto(
        requested,
        modelVersion: manifest.version,
        classMapVersion:
            '${manifest.version}:${manifest.modelClassIds.join(",")}',
      );
      return identical(source, _source) && _active && _requestedRunning
          ? captured
          : null;
    }, trigger: trigger);
  }

  double _threshold = 0.30;
  bool _speakEnabled = true;
  bool _showLabels = true;

  List<Detection> _detections = const <Detection>[];

  double _inferenceMs = 0;
  double _fps = 0;
  var _freshness = FrameFreshness();
  var _cameraHealth = CameraHealthGate();
  String? _cameraHealthAnnounced;
  DateTime _lastFrameAt = DateTime.now();

  String _status = '尚未開始辨識';
  String? _statusError;

  /// 本次初始化是否成功。用于状态栏配色与错误面板显示。
  bool _sourceReady = false;
  String? _ttsLanguage;
  String? _ttsError;
  bool _speechReady = false;
  bool _active = true;
  int _sourceGeneration = 0;
  Future<void> _transition = Future<void>.value();
  Future<void>? _speechStop;
  bool _controlsOpen = false;
  bool _requestedRunning = false;
  bool _hasStarted = false;
  bool _screenReader = false;
  DateTime? _lastResultAt;
  bool _resultExpired = false;
  Timer? _resultExpiry;
  String _readback = '正在準備辨識…';
  bool _resumeAfterInterruption = false;
  bool _initializing = false;
  bool _settingsRecoveryPending = false;
  bool _settingsWasInactive = false;

  Future<void> _openCameraSettings() async {
    if (!_isIOS ||
        !_active ||
        _requestedRunning ||
        _recognitionPhase != GuideRecognitionPhase.permission ||
        _settingsRecoveryPending) {
      return;
    }
    final generation = _sourceGeneration;
    _settingsRecoveryPending = true;
    _settingsWasInactive = false;
    final opened = await PlatformVision.openCameraSettings();
    if (!mounted || generation != _sourceGeneration) return;
    if (!opened) {
      _settingsRecoveryPending = false;
      _settingsWasInactive = false;
      _notifyFailure('未能開始辨識，請檢查相機權限後重試。');
    }
  }

  Future<void> _resumeFromCameraSettings() async {
    if (!_settingsRecoveryPending || !_settingsWasInactive) return;
    _settingsRecoveryPending = false;
    _settingsWasInactive = false;
    final generation = _sourceGeneration;
    final authorization = await PlatformVision.cameraAuthorizationStatus();
    if (!mounted ||
        !_active ||
        generation != _sourceGeneration ||
        _requestedRunning ||
        _recognitionPhase != GuideRecognitionPhase.permission) {
      return;
    }
    if (authorization == 'authorized') {
      await _startRecognition(resuming: true);
    } else {
      _notifyFailure('未能開始辨識，請檢查相機權限後重試。');
    }
  }

  Completer<void>? _foreground;
  String? _pendingStatusAnnouncement;
  final FocusNode _settingsFocus = FocusNode();
  bool _reading = false;

  bool get _canSpeak => _screenReader || _speechReady;

  bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  /// 原生侧诊断快照，定时轮询后显示在 HUD 上。
  /// 假数据源的 [VisionSource.diagnostics] 返回 null，此时面板自动隐藏。
  VisionDiagnostics? _diagnostics;
  Timer? _diagTimer;

  /// 帧尺寸与旋转角都来自 [VisionSource]，不在 UI 里写常量。
  ///
  /// `frameSize` 已经是**旋转之后**的尺寸，可直接用于 `DisplayFit`。
  Size get _frameSize => _source?.frameSize ?? const Size(1280, 720);

  int get _rotationDegrees => _source?.rotationDegrees ?? 0;

  /// 最近一次布局算出的 fit 与屏幕矩形，**只给 [_logHud] 用**。
  ///
  /// 为什么要在 build 里顺手记下来：判断「屏幕上到底画没画框」需要的是
  /// **映射之后的屏幕矩形**，而它只在 build 里算得出来。这里只做赋值、
  /// 不触发重建，因此不改变 build 的语义。
  DisplayFit? _lastFit;
  List<({Detection detection, Rect rect})> _lastMapped =
      const <({Detection detection, Rect rect})>[];

  @override
  void initState() {
    super.initState();
    _speaker = FlutterTtsSpeaker(
      speechRate: widget.settings.speechSpeed.rate,
      language: widget.settings.language,
      onPlaybackEvent: (event) {
        _feedback.playback(event);
        if (_voice.owner == SpeechChannel.scene &&
            _scene.speechOutputSubmitted) {
          _scene.playbackEvent(event.name);
        }
      },
    );
    _environmentSpeaker = EnvironmentSpeaker(
      tts: FeedbackTts(_feedback, _speaker),
      screenReaderActive: () => _screenReader,
      announce: (text) async {
        await _announceWithScreenReader(text, () => true);
      },
      announceChecked: _announceWithScreenReader,
      translate: (text) => appText(text, widget.settings.language),
    );
    _voice = SpeechCoordinator(_environmentSpeaker);
    _scene = LiveSceneController(
      capture: _captureScene,
      backend: widget.sceneBackend ?? FirebaseSceneBackend(),
      detail: () => widget.settings.sceneDetail,
      speaker: _CantoneseSceneSpeaker(
        _voice,
        () => _speakEnabled && (_screenReader || _speaker.isCantonese),
        (value) => _scene.canDeliverText(value),
        (event) => _scene.speechEvent(event),
      ),
      speechEnvironment: () =>
          '播報${_speakEnabled ? '開' : '關'}；路由${_screenReader ? 'VoiceOver' : 'TTS'}；語言${_speaker.resolvedLanguage ?? '未準備'}',
    );
    _scene.addListener(_sceneChanged);
    _announcer = Announcer(
      speaker: _voice.channel(SpeechChannel.environment),
      minSpeakScore: widget.settings.speakThreshold,
    );
    widget.settings.addListener(_applySettings);
    _mode = widget.initialMode;
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _bootstrap();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setupPhotos();
    final reader = MediaQuery.accessibleNavigationOf(context);
    if (reader != _screenReader) {
      _screenReader = reader;
      _stopSpeech();
    }
  }

  Future<bool> _announceWithScreenReader(
    String text,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent() || !mounted || !_active || _controlsOpen) return false;
    if (!_requestedRunning &&
        (_statusError == null ||
            text != appText(_readback, widget.settings.language))) {
      return false;
    }
    if (!isCurrent()) return false;
    if (_voice.owner == SpeechChannel.scene) _scene.playbackEvent('voiceover');
    if (MediaQuery.supportsAnnounceOf(context)) {
      if (!isCurrent()) return false;
      _feedback.submitted(text, voiceOver: true);
      await context.announceToScreenReader(text);
    } else {
      // Accessible result remains available even when a platform cannot send
      // explicit announcements. Never fall back to simultaneous TTS.
      if (!isCurrent()) return false;
      setState(() => _readback = text);
      _feedback.submitted(text, voiceOver: true);
    }
    return true;
  }

  void _applySettings() {
    if (!widget.settings.objectSpeech) {
      unawaited(_voice.stopOwned(SpeechChannel.environment));
    }
    _announcer.minSpeakScore = widget.settings.speakThreshold;
    if (mounted) setState(() {});
    if (_speaker.speechRate != widget.settings.speechSpeed.rate) {
      unawaited(_speaker.setSpeechRate(widget.settings.speechSpeed.rate));
    }
  }

  Future<void> _bootstrap() async {
    // 語音初始化獨立進行，語音服務不可用時仍可操作介面。
    unawaited(_initSpeaker());
    await _startRecognition();
  }

  Future<void> _startRecognition({bool resuming = false}) async {
    if (!_active || _requestedRunning) return;
    setState(() {
      _requestedRunning = true;
      _settingsRecoveryPending = false;
      _settingsWasInactive = false;
      _statusError = null;
      _hasStarted = true;
      _resumeAfterInterruption = false;
      _pendingStatusAnnouncement = resuming ? '辨識已恢復' : '辨識已開始';
      _readback = '正在準備辨識…';
      _lastResultAt = null;
    });
    await _switchSource(_mode);
  }

  void _resetSourceResults() {
    ++_questionViewEpoch;
    _questionEvidence = null;
    _lastModelMode = null;
    _lastModelReason = null;
    _awaitingModelEvidence = false;
    _observedModelClasses = null;
    _timestampedResult = false;
    if (_controlsOpen) _menuFrameReady.value = false;
    _sourceReady = false;
    _resultExpired = false;
    _detections = const [];
    _lastResultAt = null;
    _diagnostics = null;
  }

  void _pauseRecognition({bool interrupted = false}) {
    if (_mode == SourceMode.camera) _feedback.cameraState('stopped');
    _resultExpiry?.cancel();
    _resumeAfterInterruption = interrupted;
    _initializing = false;
    _pendingStatusAnnouncement = null;
    _releaseForegroundWait();
    ++_sourceGeneration;
    _requestedRunning = false;
    _stopSpeech();
    _diagTimer?.cancel();
    setState(() {
      _resetSourceResults();
      _status = '辨識已暫停';
      _statusError = null;
      _readback = '已暫停辨識及播報';
    });
    final stopping = _stopVision();
    _transition = _transition.then((_) => stopping);
  }

  String _summarize(List<Detection> detections, String? modelMode) => resultSummary(
    detections,
    minScore: widget.settings.speakThreshold,
    simulated: _mode == SourceMode.mock,
    queryOnlyRamp: modelMode != null,
  );

  RecognitionQuestion? _answeredQuestion;
  String? _answer;
  Timer? _answerExpiry;

  List<Detection>? _questionEvidence;
  String? _lastModelMode, _lastModelReason;
  bool _awaitingModelEvidence = false;
  Set<int>? _observedModelClasses;
  bool _timestampedResult = false;

  bool Function()? _watchQuestionView() {
    final received = _lastResultAt;
    if (!_recognizing ||
        !_timestampedResult ||
        received == null ||
        DateTime.now().difference(received) >= FrameFreshness.lifetime) {
      return null;
    }
    final evidence = recognitionEvidence(
      _detections,
      widget.settings.speakThreshold,
    );
    if (evidence.isEmpty) return null;
    _questionEvidence = evidence;
    final generation = _sourceGeneration;
    final threshold = widget.settings.speakThreshold;
    return () {
      final received = _lastResultAt;
      return _isCurrent(generation) &&
          _active &&
          _sourceReady &&
          identical(_questionEvidence, evidence) &&
          threshold == widget.settings.speakThreshold &&
          received != null &&
          DateTime.now().difference(received) < FrameFreshness.lifetime;
    };
  }

  Future<void> _ask() async {
    if (!_canAsk) return;
    final questionEpoch = _questionViewEpoch, generation = _sourceGeneration;
    setState(() => _controlsOpen = true);
    _stopSpeech();
    final english = widget.settings.language == AppLanguage.english;
    RecognitionSelection? selection;
    try {
      await _speechStop;
      if (!mounted ||
          !_freshQuestionView ||
          !_isCurrent(generation) ||
          questionEpoch != _questionViewEpoch) {
        return;
      }
      final interpret = _mode == SourceMode.camera
          ? widget.questionInterpreter ??
                (questionAiAvailable ? interpretRecognitionQuestion : null)
          : null;
      selection = await showDialog<RecognitionSelection>(
        context: context,
        builder: (_) => RecognitionQuestionDialog(
          english: english,
          voiceAvailable: _isIOS,
          interpret: interpret,
          beginEvidence: _watchQuestionView,
        ),
      );
    } finally {
      if (mounted) setState(() => _controlsOpen = false);
    }
    try {
      if (!mounted || !_recognizing) return;
      if (selection == null) {
        await _announcePendingStatus();
        return;
      }
      await _readCurrentResult(
        selection.question,
        () =>
            _isCurrent(generation) &&
            questionEpoch == _questionViewEpoch &&
            _freshQuestionView &&
            (selection?.evidenceCurrent?.call() ?? true),
      );
    } finally {
      _questionEvidence = null;
    }
  }

  String _answerFor(RecognitionQuestion question, List<Detection> detections) {
    final english = widget.settings.language == AppLanguage.english;
    final source = _source;
    if (source is PlatformVision &&
        question.label != null &&
        !(PilotFrameCapabilities.forMode(_lastModelMode) ?? source.classIds.toSet()).contains(question.label!.id)) {
      return english
          ? 'This model does not support that object.'
          : '目前模型未支援呢類物件。';
    }
    if (question.label != null &&
        _observedModelClasses != null &&
        !_observedModelClasses!.contains(question.label!.id)) {
      return english
          ? 'No fresh result for that object yet.'
          : '暫時未有呢類物件嘅最新辨識結果。';
    }
    if (question.label == null &&
        _lastModelMode != null &&
        source is PlatformVision &&
        _observedModelClasses?.length != (PilotFrameCapabilities.forMode(_lastModelMode)?.length ?? source.classIds.length)) {
      return english
          ? 'The two models have not both checked a fresh view yet. Hold the phone steady and try again.'
          : '兩個模型未有齊最新畫面結果，請保持手機穩定再試。';
    }
    final prefix = _mode == SourceMode.mock
        ? (english ? 'Simulated result. ' : '模擬結果：')
        : '';
    return prefix +
        question.answer(
          detections,
          threshold: widget.settings.speakThreshold,
          english: english,
        );
  }

  Future<void> _readCurrentResult([
    RecognitionQuestion? question,
    bool Function()? evidenceCurrent,
  ]) async {
    if (!_sourceReady ||
        !_active ||
        _controlsOpen ||
        (_reading && question == null)) {
      return;
    }
    final generation = _sourceGeneration;
    _reading = true;
    try {
      _stopSpeech();
      await _speechStop;
      bool stillObserving() =>
          _isCurrent(generation) && _active && !_controlsOpen;
      if (!stillObserving()) return;
      final output = _voice.channel(SpeechChannel.environment);
      Future<void> explainExpiredView() async {
        if (!stillObserving()) return;
        final status = questionViewExpired(
          widget.settings.language == AppLanguage.english,
        );
        _showQuestionAnswer(null, status);
        await output.trySpeak(status, isCurrent: stillObserving);
      }

      if (!(evidenceCurrent?.call() ?? true)) {
        await explainExpiredView();
        return;
      }
      final time = _lastResultAt;
      final text =
          time == null ||
              DateTime.now().difference(time) > FrameFreshness.lifetime
          ? (_awaitingModelEvidence ? modelWaitingSummary(_lastModelMode) : '暫時未有最新結果，請保持手機穩定再試。')
          : question == null
          ? modelModeSummary(_summarize(_detections, _lastModelMode), _lastModelMode)
          : _answerFor(question, _detections);
      if (question != null) {
        _showQuestionAnswer(question, text);
      } else {
        setState(() => _readback = text);
      }
      final initialMode = _lastModelMode;
      final initialEvidence = recognitionEvidence(
        _detections,
        widget.settings.speakThreshold,
      );
      final initialThreshold = widget.settings.speakThreshold;
      // Fixed-button answers also need an absolute evidence deadline; a
      // later matching image must not extend the earlier answer's lifetime.
      bool currentAnswer() {
        if (!stillObserving() || (evidenceCurrent?.call() == false)) {
          return false;
        }
        if (time == null ||
            DateTime.now().difference(time) >= FrameFreshness.lifetime) {
          return false;
        }
        return _lastResultAt != null &&
            _lastModelMode == initialMode &&
            widget.settings.speakThreshold == initialThreshold &&
            sameRecognitionView(
              initialEvidence,
              recognitionEvidence(_detections, initialThreshold),
            );
      }

      if (time == null ||
          DateTime.now().difference(time) >= FrameFreshness.lifetime) {
        // No evidence at the start of a fixed-button question is distinct
        // from evidence changing while an answer waits to speak.
        await output.trySpeak(_awaitingModelEvidence ? modelWaitingSummary(_lastModelMode) : '暫時未有最新結果，請保持手機穩定再試。', isCurrent: stillObserving);
      } else {
        final completed = await output.trySpeak(text, isCurrent: currentAnswer);
        if (!completed && question != null && !currentAnswer()) {
          await explainExpiredView();
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _ttsError = '未能讀出結果，請閱讀下方結果或稍後重試。');
      }
    } finally {
      _reading = false;
    }
  }

  void _showQuestionAnswer(RecognitionQuestion? question, String text) {
    _answerExpiry?.cancel();
    _answeredQuestion = question;
    setState(() => _answer = text);
    _answerExpiry = Timer(FrameFreshness.lifetime, () {
      if (mounted) setState(_clearAnswer);
    });
  }

  Future<void> _initSpeaker() async {
    try {
      final lang = await _speaker.initialize();
      if (!mounted) return;
      setState(() {
        _ttsLanguage = lang;
        _speechReady = lang != null;
        _ttsError = lang == null ? '未找到可用語音，請檢查系統語音設定' : null;
      });
      await _announcePendingStatus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _speechReady = false;
        _ttsError = '語音初始化失敗：$e';
      });
    }
  }

  /// 按种类构造一个检测来源。
  ///
  /// 这是**唯一**出现具体实现类名的地方。新增平台（iOS）或新增来源种类时，
  /// 只改这一处，UI 其余部分不动。
  VisionSource _makeSource(SourceMode mode) {
    switch (mode) {
      case SourceMode.camera:
        return PlatformVision();
      case SourceMode.mock:
        // 假源的原始帧尺寸与旋转角与相机实现保持一致，
        // 这样「假数据下框画对了」才能推出「相机下也会画对」。
        return MockVisionSource(
          frameSize: const Size(1280, 720),
          rotationDegrees: 90,
          threshold: _threshold,
          classIds: _isIOS ? const <int>[6, 11, 7] : null,
        );
    }
  }

  /// 切换检测来源：停旧的、起新的、重接流与诊断轮询。
  Future<void> _switchSource(SourceMode mode) async {
    if (!mounted || !_active) return;
    if (!_requestedRunning) {
      setState(() => _mode = mode);
      return;
    }
    final generation = ++_sourceGeneration;
    setState(() => _mode = mode);
    _stopSpeech();
    // 串行釋放及啟動來源，快速切換或前後台切換不會建立重複來源。
    _transition = _transition.then((_) => _replaceSource(mode, generation));
    await _transition;
  }

  bool _isRequested(int generation) =>
      mounted && _requestedRunning && generation == _sourceGeneration;

  bool _isCurrent(int generation) => _active && _isRequested(generation);

  Future<void> _stopVision() async {
    _scenePreparationRetry?.cancel();
    _scenePreparationRetries = 0;
    _scene.setAvailable(false);
    final sceneCancelled = _sceneSub?.cancel();
    _sceneSub = null;
    _resultExpiry?.cancel();
    _diagTimer?.cancel();
    _diagTimer = null;
    final sub = _sub;
    final source = _source;
    _sub = null;
    _source = null;
    // 同步要求兩者停止，模擬計時器毋須等待訂閱的非同步清理。
    final cancelled = sub?.cancel();
    final disposed = source?.dispose();
    await cancelled;
    await sceneCancelled;
    await disposed;
    if (source is PlatformVision) _cameraReleased = source.releaseConfirmed;
  }

  Future<void> _replaceSource(SourceMode mode, int generation) async {
    try {
      await _stopVision();
      // 視覺來源獨立啟動；未完成的語音停止只阻止新播報。
      if (!_isCurrent(generation)) return;
      _announcer.reset();
      _fps = 0;
      _freshness = FrameFreshness();
      _cameraHealth = CameraHealthGate();
      _cameraHealthAnnounced = null;
      _lastFrameAt = DateTime.now();
      if (mode == SourceMode.camera) _feedback.cameraState('starting');
      final source = _makeSource(mode);
      _source = source;
      if (source is PlatformVision) _cameraReleased = false;
      setState(() {
        _resetSourceResults();
        _status = '正在初始化（${source.displayName}）…';
        _statusError = null;
      });
      void streamFailed(Object error) {
        if (!_isCurrent(generation)) return;
        _pauseRecognition();
        setState(() {
          _status = '辨識資料流暫時不可用';
          _statusError = '$error';
        });
        unawaited(_notifyStreamFailure(_sourceGeneration));
      }

      // Permission and model startup must settle independently of the event
      // channel. A transient early stream error may otherwise cancel the
      // outstanding native permission reply before the user responds.
      _initializing = true;
      var status = await source.initialize();
      // Permission dialogs briefly make iOS inactive. Finish this same startup
      // when foreground returns instead of requesting a second camera session.
      if (!_active && _isRequested(generation)) {
        _foreground ??= Completer<void>();
        await _foreground!.future;
      }
      if (generation == _sourceGeneration) _initializing = false;
      if (!_isCurrent(generation)) {
        await _stopVision();
        return;
      }
      // The OS dialog may resolve after the first native cancellation result.
      // Recheck permission in the foreground, not the error's wording.
      if (!status.ok && _isIOS && mode == SourceMode.camera) {
        final authorization = await PlatformVision.cameraAuthorizationStatus();
        if (!_isCurrent(generation)) return;
        if (PlatformVision.permissionDenied(authorization)) {
          status = const VisionSourceStatus(
            ok: false,
            message: '未獲相機權限，請到設定允許後重試。',
            error: 'camera_denied',
          );
        }
      }
      // 原生相機啟動後才推送閾值；模擬來源同樣由來源負責過濾。
      source.threshold = _threshold;
      setState(() {
        _sourceReady = status.ok;
        if (status.ok && status.initialModelMode == 'recognition_paused') {
          _awaitingModelEvidence = true;
          _lastModelMode = status.initialModelMode;
          _observedModelClasses = const {};
          _readback = pausedRecognition;
          _pendingStatusAnnouncement = pausedRecognition;
          _freshness.withdraw(DateTime.now());
        }
        _status = status.message;
        _statusError = status.ok ? null : (status.error ?? status.message);
      });
      if (!status.ok) {
        _requestedRunning = false;
        _stopSpeech();
        final error = status.error ?? '';
        _notifyFailure(
          error.startsWith('camera_denied') || error.contains('相機權限已被拒絕')
              ? '未能開始辨識，請檢查相機權限後重試。'
              : status.message == '未能啟動主模型，物件辨識已暫停。' ? status.message : '未能開始辨識，請按「重新嘗試」。',
        );
        await _stopVision();
        return;
      }
      _sub = source.frames.listen(
        (frame) {
          if (_isCurrent(generation)) _onFrame(frame);
        },
        onError: streamFailed,
        onDone: () => streamFailed('stream_closed'),
      );
      if (_sceneFeature &&
          mode == SourceMode.camera &&
          source is PlatformVision) {
        await _prepareScene();
      }
      await _announcePendingStatus();
      if (!_isCurrent(generation)) return;
      if (!_awaitingModelEvidence) _armResultExpiry();
      if (mode == SourceMode.camera) {
        _diagTimer = Timer.periodic(const Duration(milliseconds: 500), (
          _,
        ) async {
          if (_diagnosticsBusy) return;
          _diagnosticsBusy = true;
          try {
            final d = await source.diagnostics();
            if (!_isCurrent(generation)) return;
            if (d != null) setState(() => _diagnostics = d);
            _logHud();
          } finally {
            _diagnosticsBusy = false;
          }
        });
      }
    } catch (e) {
      await _stopVision();
      if (_isCurrent(generation)) {
        setState(() {
          _initializing = false;
          _pendingStatusAnnouncement = null;
          _requestedRunning = false;
          _sourceReady = false;
          _readback = '未能開始辨識';
          _status = '來源初始化失敗';
          _statusError = '$e';
        });
        _notifyFailure('未能開始辨識，請按「重新嘗試」。');
      }
    }
  }

  void _clearAnswer() {
    _answeredQuestion = null;
    _answerExpiry?.cancel();
    _answer = null;
  }

  void _stopSpeech() {
    _clearAnswer();
    _scene.interrupt();
    _announcer.enabled = false;
    final stopping = _voice.stop();
    _speechStop = stopping;
    unawaited(
      stopping.then((_) {
        if (identical(_speechStop, stopping)) _speechStop = null;
      }),
    );
  }

  void _releaseForegroundWait() {
    final waiting = _foreground;
    _foreground = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  // A foreground callback can arrive after a native stream/lease failure
  // already ended startup while the permission sheet was still visible.
  // Only correct the displayed failure; never start a new camera here.
  Future<void> _recheckFailedCameraPermission() async {
    if (!_isIOS ||
        _mode != SourceMode.camera ||
        !_hasStarted ||
        _requestedRunning ||
        _statusError == null ||
        _recognitionPhase == GuideRecognitionPhase.permission) {
      return;
    }
    final generation = _sourceGeneration;
    final authorization = await PlatformVision.cameraAuthorizationStatus();
    if (!mounted ||
        !_active ||
        _requestedRunning ||
        generation != _sourceGeneration ||
        _statusError == null ||
        _recognitionPhase == GuideRecognitionPhase.permission ||
        !PlatformVision.permissionDenied(authorization)) {
      return;
    }
    setState(() {
      _status = '未獲相機權限，請到設定允許後重試。';
      _statusError = 'camera_denied';
    });
    _notifyFailure('未能開始辨識，請檢查相機權限後重試。');
  }

  Future<void> _notifyStreamFailure(int generation) async {
    final authorization = _isIOS && _mode == SourceMode.camera
        ? await PlatformVision.cameraAuthorizationStatus()
        : null;
    if (!mounted ||
        !_active ||
        _requestedRunning ||
        generation != _sourceGeneration) {
      return;
    }
    if (PlatformVision.permissionDenied(authorization)) {
      setState(() {
        _status = '未獲相機權限，請到設定允許後重試。';
        _statusError = 'camera_denied';
      });
      _notifyFailure('未能開始辨識，請檢查相機權限後重試。');
    } else {
      _notifyFailure('辨識已中斷，請按「重新嘗試」。');
    }
  }

  void _notifyFailure(String message) {
    setState(() => _readback = message);
    _pendingStatusAnnouncement = message;
    unawaited(_announcePendingStatus());
  }

  Future<void> _announcePendingStatus() async {
    // A failed source is already stopped. Only its current failure may speak.
    if (!_requestedRunning && _statusError != null) {
      final message = _pendingStatusAnnouncement,
          generation = _sourceGeneration;
      if (message == null || !_canSpeak || !_active || _controlsOpen) return;
      _pendingStatusAnnouncement = null;
      await _voice
          .speakStatus(
            message,
            isCurrent: () =>
                mounted &&
                _active &&
                !_requestedRunning &&
                !_controlsOpen &&
                _speakEnabled &&
                generation == _sourceGeneration &&
                _readback == message,
          )
          .catchError((Object _) {});
      return;
    }
    if (_pendingStatusAnnouncement == null ||
        !_canObserve ||
        !_canSpeak ||
        _reading) {
      return;
    }
    final generation = _sourceGeneration;
    _reading = true;
    try {
      await _speechStop;
      if (!_isCurrent(generation) || _controlsOpen) return;
      final text = _pendingStatusAnnouncement;
      _pendingStatusAnnouncement = null;
      if (text != null) {
        await _voice.channel(SpeechChannel.environment).speak(text);
      }
    } catch (_) {
      if (mounted) setState(() => _ttsError = '未能播放狀態提示，請檢查語音設定。');
    } finally {
      _reading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _feedback.clear();
    }
    _photos?.foreground(state == AppLifecycleState.resumed);
    if (state != AppLifecycleState.resumed) {
      unawaited(
        const MethodChannel('hk.pathguide/vision')
            .invokeMethod<void>('cancelCapture')
            .catchError((Object _) {}),
      );
    }
    if (state == AppLifecycleState.resumed) {
      _active = true;
      _releaseForegroundWait();
      if (_settingsRecoveryPending && _settingsWasInactive) {
        unawaited(_resumeFromCameraSettings());
      } else {
        unawaited(_recheckFailedCameraPermission());
      }
      if (_resumeAfterInterruption) {
        _resumeAfterInterruption = false;
        unawaited(_startRecognition(resuming: true));
      }
      return;
    }
    _active = false;
    if (_settingsRecoveryPending) _settingsWasInactive = true;
    if (!_requestedRunning && _statusError != null) {
      _pendingStatusAnnouncement = null;
      _stopSpeech();
    }
    if (state == AppLifecycleState.inactive && _initializing) {
      _stopSpeech();
      return;
    }
    if (_requestedRunning) {
      _pauseRecognition(interrupted: true);
    }
  }

  void _onFrame(VisionFrame frame) {
    if (!mounted || !_recognizing) return;
    final now = DateTime.now();
    final restricted = PilotFrameCapabilities.isDowngrade(_lastModelMode, frame.modelMode);
    final remaining = frame.noModelEvidence ? null : _freshness.accept(frame, now);
    if (frame.noModelEvidence || (restricted && remaining == null)) {
      final notice = modelWaitingSummary(frame.modelMode);
      final changed = !_awaitingModelEvidence || _lastModelMode != frame.modelMode;
      _awaitingModelEvidence = true;
      _freshness.withdraw(now);
      _resultExpiry?.cancel();
      _lastModelMode = frame.modelMode;
      _lastModelReason = frame.modelModeReason;
      _observedModelClasses = const {};
      _timestampedResult = false;
      _resultExpired = false;
      if (_controlsOpen) _menuFrameReady.value = false;
      if (changed) {
        ++_questionViewEpoch;
        _questionEvidence = null;
        _clearAnswer();
        unawaited(_announcer.cancel().catchError((Object _) {}));
        _pendingStatusAnnouncement = null;
        setState(() {
          _lastResultAt = null;
          _detections = const [];
          _readback = notice;
          _fps = 0;
        });
        if (_canSpeak && _speakEnabled && !_controlsOpen && !_reading) {
          unawaited(_voice.speakStatus(notice, isCurrent: () =>
            _recognizing && _readback == notice && !_controlsOpen && _speakEnabled
          ).catchError((Object _) {}));
        }
      }
      return;
    }
    if (remaining == null) return;
    _resultExpired = false;
    _awaitingModelEvidence = false;
    final modeChanged = _lastModelMode != frame.modelMode;
    _lastModelMode = frame.modelMode;
    _lastModelReason = frame.modelModeReason;
    _observedModelClasses = frame.observedClassIds;
    if (modeChanged) {
      ++_questionViewEpoch;
      _questionEvidence = null;
      _clearAnswer();
      unawaited(_announcer.cancel().catchError((Object _) {}));
    }
    if (_mode == SourceMode.camera) {
      _feedback.cameraState(frame.cameraHealth?.name ?? 'freshFrame');
    }
    final wasBlocked = _cameraHealth.blocked;
    if (!_cameraHealth.accept(frame.cameraHealth, frame.observedAtMs)) {
      ++_questionViewEpoch;
      _clearAnswer();
      _questionEvidence = null;
      _timestampedResult = false;
      if (_controlsOpen) _menuFrameReady.value = false;
      _announcer.enabled = false;
      unawaited(_voice.stopOwned(SpeechChannel.environment));
      final message = _cameraHealth.issue?.message ?? '正在重新取得新畫面。';
      if (!wasBlocked) _scene.interrupt();
      setState(() {
        _detections = const [];
        _lastResultAt = null;
        _readback = message;
      });
      _armResultExpiry(remaining);
      if (_cameraHealthAnnounced != message &&
          _cameraHealth.persistent &&
          _canSpeak &&
          _speakEnabled &&
          !_controlsOpen &&
          !_reading) {
        _cameraHealthAnnounced = message;
        unawaited(
          _voice.speakStatus(
            message,
            isCurrent: () =>
                _recognizing && _cameraHealth.blocked && _readback == message,
          ),
        );
      }
      return;
    }
    _cameraHealthAnnounced = null;
    final dt = now.difference(_lastFrameAt).inMicroseconds;
    _lastFrameAt = now;
    late final summary = _summarize(frame.detections, frame.modelMode);
    if (widget.settings.feedbackEnabled &&
        _mode == SourceMode.camera &&
        (_lastFeedbackFrame == null ||
            now.difference(_lastFeedbackFrame!) >=
                const Duration(seconds: 1))) {
      _lastFeedbackFrame = now;
      _feedback.event('detection', {
        'summary': summary,
        'camera': 'freshFrame',
      });
    }

    // **不再按阈值过滤**：阈值已在来源内部生效（原生侧丢弃低分框，
    // 假源同样按 threshold 过滤）。两处各过滤一次时，不一致的表现是
    // 「滑动条不生效」或「框数对不上」，且不报错。
    final evidence = _questionEvidence;
    final viewChanged =
        evidence != null &&
        (frame.observedAtMs == null ||
            !sameRecognitionView(
              evidence,
              recognitionEvidence(
                frame.detections,
                widget.settings.speakThreshold,
              ),
            ));
    if (viewChanged) _questionEvidence = null;
    _timestampedResult = frame.observedAtMs != null;
    _lastResultAt = now.subtract(FrameFreshness.lifetime - remaining);
    _armResultExpiry(remaining);
    if (_controlsOpen) _menuFrameReady.value = _freshQuestionView;
    final question = _answeredQuestion;
    if (question != null &&
        (viewChanged || _answerFor(question, frame.detections) != _answer)) {
      _clearAnswer();
      unawaited(_voice.stopOwned(SpeechChannel.environment));
    }
    // Also retry after a delayed TTS setup or a screen-reader route change.
    // The status helper serializes itself and reads only the active generation.
    if (_pendingStatusAnnouncement != null) {
      unawaited(_announcePendingStatus());
    }
    _announcer.observeFrame(
      frame.automaticDetections,
      observedAtMs: frame.observedAtMs,
      observedClassIds: frame.observedClassIds,
    );
    _announcer.enabled =
        _speakEnabled &&
        _scene.allowsObjectSpeech &&
        _voice.owner != SpeechChannel.sceneStatus &&
        _canSpeak &&
        _speechStop == null &&
        !_controlsOpen &&
        !_reading &&
        _answer == null &&
        _pendingStatusAnnouncement == null;
    if (_announcer.enabled &&
        !_announcer.isSpeaking &&
        widget.settings.objectSpeech &&
        _announcer.onFrame(frame.automaticDetections, validFor: remaining) !=
            null) {
      unawaited(
        _announcer.lastSpeech!.catchError((Object e) {
          if (!mounted) return;
          _stopSpeech();
          setState(() {
            _speechReady = false;
            _ttsError = '語音播報失敗：$e';
          });
        }),
      );
    }

    setState(() {
      _detections = frame.detections;
      _readback = modelModeSummary(summary, frame.modelMode);
      _inferenceMs = frame.inferenceMs;
      if (dt > 0) {
        // 指数平滑：瞬时值抖动太大，看不出真实帧率。
        final inst = 1e6 / dt;
        _fps = _fps == 0 ? inst : _fps * 0.8 + inst * 0.2;
      }
    });
  }

  void _armResultExpiry([Duration remaining = FrameFreshness.lifetime]) {
    _resultExpiry?.cancel();
    final generation = _sourceGeneration;
    _resultExpiry = Timer(remaining, () {
      if (!_isCurrent(generation)) return;
      ++_questionViewEpoch;
      _clearAnswer();
      _questionEvidence = null;
      _timestampedResult = false;
      if (_controlsOpen) _menuFrameReady.value = false;
      _announcer.enabled = false;
      unawaited(_voice.stopOwned(SpeechChannel.environment));
      setState(() {
        _detections = const [];
        _lastResultAt = null;
        _fps = 0;
        _resultExpired = true;
        _readback = '結果已過期，正在重新取得。可暫停後重試或返回首頁。';
      });
      if (_canSpeak && _speakEnabled && !_controlsOpen && !_reading) {
        unawaited(
          _voice
              .speakStatus(
                _readback,
                isCurrent: () =>
                    _isCurrent(generation) &&
                    _lastResultAt == null &&
                    !_controlsOpen &&
                    _speakEnabled,
              )
              .catchError((Object _) {
                if (_isCurrent(generation)) {
                  setState(() => _ttsError = '未能播放狀態提示，請檢查語音設定。');
                }
              }),
        );
      }
    });
  }

  @override
  void dispose() {
    _feedback.dispose();
    _scenePreparationRetry?.cancel();
    _scene.removeListener(_sceneChanged);
    _resultExpiry?.cancel();
    _photoTimer?.cancel();
    widget.settings.removeListener(_applySettings);
    WidgetsBinding.instance.removeObserver(this);
    _active = false;
    _releaseForegroundWait();
    ++_sourceGeneration;
    _diagTimer?.cancel();
    _stopSpeech();
    final stopping = _stopVision();
    _transition = _transition.then((_) => stopping);
    _scene.dispose();
    _menuFrameReady.dispose();
    _settingsFocus.dispose();
    super.dispose();
  }

  GuideRecognitionPhase get _recognitionPhase {
    if (_statusError != null) {
      final error = _statusError!;
      final permission = _isIOS
          ? error.startsWith('camera_denied') ||
                error.contains('相機權限已被拒絕') ||
                error.startsWith('permission_denied')
          : guidePermissionFailure(error);
      return permission
          ? GuideRecognitionPhase.permission
          : GuideRecognitionPhase.unavailable;
    }
    if (!_requestedRunning || !_active) return GuideRecognitionPhase.paused;
    if (_cameraHealth.blocked) return GuideRecognitionPhase.checking;
    if (_resultExpired) return GuideRecognitionPhase.expired;
    if (_sourceReady && _lastResultAt != null) {
      return GuideRecognitionPhase.active;
    }
    return _sourceReady
        ? GuideRecognitionPhase.waiting
        : GuideRecognitionPhase.starting;
  }

  String get _statusLabel {
    if (_recognitionPhase == GuideRecognitionPhase.active) {
      if (_lastModelMode != null) return modelModeSummary('', _lastModelMode);
      return _mode == SourceMode.mock ? '模擬辨識中' : '辨識中';
    }
    if (!_requestedRunning && !_hasStarted) return '尚未開始';
    return guideRecognitionLabel(_recognitionPhase, AppLanguage.chinese);
  }

  Widget _sharedGuideCamera(BuildContext context) {
    final english = widget.settings.language == AppLanguage.english;
    final sceneCopy = guideSceneCopy(
      english: english,
      configured: _sceneFeature,
      running: _scene.automatic,
      ready: _scene.available,
      scene: _scene,
      permissionDenied: _recognitionPhase == GuideRecognitionPhase.permission,
    );
    return Scaffold(
      body: GuideCameraStage(
        feedback: widget.settings.feedbackEnabled && _mode == SourceMode.camera
            ? CaptureFeedbackButton(trace: _feedback)
            : null,
        preview: ExcludeSemantics(
          child: _previewArea(showStatusOverlay: false),
        ),
        title: const AppText('即時物件辨識'),
        cameraStatusAction:
            _isIOS && _recognitionPhase == GuideRecognitionPhase.permission
            ? OutlinedButton(
                key: const ValueKey('recognition-camera-settings'),
                onPressed: _openCameraSettings,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(44, 44),
                ),
                child: Text(english ? 'Open Settings' : '開啟設定'),
              )
            : _recognitionPhase == GuideRecognitionPhase.expired &&
                  _requestedRunning
            ? guideCameraRetryButton(
                language: widget.settings.language,
                onPressed: () {
                  _pauseRecognition();
                  unawaited(_startRecognition(resuming: true));
                },
              )
            : null,

        guidance: Column(
          children: [
            GuideStatus(
              key: const ValueKey<String>('vision-status-pill'),
              message: _lastModelMode == 'recognition_paused' && _recognizing ? context.tr(pausedRecognition) : _recognitionPhase == GuideRecognitionPhase.active
                  ? context.tr(_statusLabel)
                  : guideRecognitionLabel(
                      _recognitionPhase,
                      widget.settings.language,
                    ),
              icon: Icons.visibility,
              announce: !_sourceReady && _statusError == null,
            ),
            // The detector can paint a box label anywhere in the preview.
            // Keep the current result legible against that moving image.
            DecoratedBox(
              key: const ValueKey('recognition-guidance-panel'),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Semantics(
                    liveRegion:
                        _screenReader &&
                        _speakEnabled &&
                        !_controlsOpen &&
                        !MediaQuery.supportsAnnounceOf(context),
                    child: AppText(
                      _answer ?? _readback,
                      key: const ValueKey('current-result'),
                    ),
                  ),
                ),
              ),
            ),
            if (_ttsError != null) AppText(_ttsError!),
            if (_sceneFeature && _scene.objectFallback)
              AppText(_fallbackMessage),
            if (_sceneFeature &&
                !_scene.available &&
                _sourceReady &&
                _requestedRunning)
              OutlinedButton(
                key: const ValueKey('live-scene-prepare'),
                onPressed: _preparingScene ? null : _prepareScene,
                child: const AppText('重試場景準備'),
              ),
            if (_sceneFeature && _scene.automatic)
              Text(
                _scene.text ?? _scene.status,
                key: const ValueKey('live-scene-status'),
              ),
          ],
        ),
        end: GuideRoundAction(
          icon: Icons.close,
          label: english ? 'End' : '結束',
          size: GuideActionSize.compact,
          tone: GuideTone.secondary,
          onPressed: widget.onBack,
        ),
        question: GuideRoundAction(
          key: const ValueKey('guide-ai-assistant'),
          icon: Icons.auto_awesome,
          label: english ? 'AI Assistant' : 'AI 助手',
          size: GuideActionSize.camera,
          onPressed: _openAssistant,
        ),
        scene: GuideRoundAction(
          key: const ValueKey('live-scene-auto'),
          selected: _scene.automatic,
          icon: _scene.automatic ? Icons.stop : Icons.center_focus_strong,
          label: sceneCopy.label,
          semanticHint: sceneCopy.hint,
          size: GuideActionSize.camera,
          tone: _scene.automatic ? GuideTone.yellow : GuideTone.green,
          onPressed:
              !_controlsOpen &&
                  _sceneFeature &&
                  (_scene.automatic ||
                      (_scene.available && guideSceneMayStart(_scene)))
              ? () {
                  if (_scene.automatic) {
                    _scene.setAutomatic(false);
                  } else {
                    unawaited(_startScene());
                  }
                }
              : null,
        ),
        repeat: GuideRecognitionSettingsAction(
          settings: widget.settings,
          sceneConfigured: _sceneFeature,
          onOpen: () {
            _controlsOpen = true;
            _stopSpeech();
          },
          onClose: () {
            _controlsOpen = false;
            _announcer.reset();
          },
          sessionSpeech: () => _speakEnabled,
          onSessionSpeechChanged: (value) {
            setState(() => _speakEnabled = value);
            if (!value) _stopSpeech();
          },
          sessionControls: (_) => StatefulBuilder(
            builder: (_, refresh) => SwitchListTile(
              title: Text(english ? 'Show object labels' : '顯示物件標籤'),
              value: _showLabels,
              onChanged: (value) {
                setState(() => _showLabels = value);
                refresh(() {});
              },
            ),
          ),
        ),
        pause: GuideRoundAction(
          key: const ValueKey('recognition-start-pause'),
          icon: _requestedRunning ? Icons.pause : Icons.play_arrow,
          label: context.tr(
            _requestedRunning
                ? '暫停辨識'
                : _statusError != null
                ? '重新嘗試'
                : '繼續辨識',
          ),
          onPressed: _requestedRunning ? _pauseRecognition : _startRecognition,
        ),
        more: GuideRoundAction(
          key: const ValueKey<String>('vision-settings-button'),
          focusNode: _settingsFocus,
          icon: Icons.more_horiz,
          label: context.tr('更多操作'),
          tone: GuideTone.secondary,
          onPressed: _showControls,
        ),
      ),
    );
  }

  // The mock/developer screen also needs a readable heading at large text.
  // Do not force the title and all action labels into a single narrow row.
  Widget _diagnosticHeader(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 22;
    final back = IconButton(
      tooltip: context.tr(widget.developerControls ? '返回測試列表' : '返回首頁'),
      constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
      onPressed: widget.onBack,
      icon: const Icon(Icons.arrow_back),
    );
    final title = Semantics(
      header: true,
      child: AppText('即時物件辨識', style: Theme.of(context).textTheme.titleLarge),
    );
    final ask = TextButton(
      key: const ValueKey('ask-recognition'),
      onPressed: _canAsk ? _ask : null,
      style: TextButton.styleFrom(
        textStyle: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      child: Text(
        widget.settings.language == AppLanguage.english
            ? 'Ask about the view'
            : '問目前畫面',
      ),
    );
    final settings = PromptSettingsButton(settings: widget.settings);
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    back,
                    Expanded(child: title),
                    settings,
                  ],
                ),
                Padding(padding: const EdgeInsets.only(left: 16), child: ask),
              ],
            )
          : Row(
              children: [
                back,
                Expanded(child: title),
                ask,
                settings,
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.developerControls && _mode == SourceMode.camera) {
      return _sharedGuideCamera(context);
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _diagnosticHeader(context),
            if (widget.settings.feedbackEnabled && _mode == SourceMode.camera)
              CaptureFeedbackButton(trace: _feedback),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Semantics(
                key: const ValueKey<String>('vision-status-pill'),
                liveRegion: !_sourceReady && _statusError == null,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AppText(
                    '$_statusLabel · ${_speakEnabled ? "自動播報已開啟" : "自動播報已關閉"}',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, available) => Column(
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          ExcludeSemantics(child: _previewArea()),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: double.infinity,
                              constraints: BoxConstraints(
                                maxHeight:
                                    MediaQuery.sizeOf(context).height * 0.28,
                              ),
                              padding: const EdgeInsets.all(16),
                              color: AppColors.background.withValues(
                                alpha: 0.94,
                              ),
                              child: SingleChildScrollView(
                                key: const ValueKey('vision-main-scroll'),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Semantics(
                                      liveRegion:
                                          _screenReader &&
                                          _speakEnabled &&
                                          !_controlsOpen &&
                                          !MediaQuery.supportsAnnounceOf(
                                            context,
                                          ),
                                      child: AppText(
                                        _answer ?? _readback,
                                        key: const ValueKey('current-result'),
                                      ),
                                    ),
                                    if (_ttsError != null)
                                      AppText(
                                        _ttsError!,
                                        style: const TextStyle(
                                          color: AppColors.warning,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_sceneFeature)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: (MediaQuery.sizeOf(context).height * .24)
                                .clamp(0.0, available.maxHeight * .45)
                                .toDouble(),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SwitchListTile(
                                  key: const ValueKey('live-scene-auto'),
                                  dense: true,
                                  title: const AppText('場景模式'),
                                  subtitle: _scene.objectFallback
                                      ? AppText(_fallbackMessage)
                                      : null,
                                  value: _scene.automatic,
                                  onChanged:
                                      !_controlsOpen &&
                                          (_scene.automatic ||
                                              _scene.available &&
                                                  !_scene.restricted &&
                                                  _scene.attempts <
                                                      _scene.maxSessionAttempts)
                                      ? (value) {
                                          if (value) {
                                            unawaited(_startScene());
                                          } else {
                                            _scene.setAutomatic(false);
                                          }
                                        }
                                      : null,
                                ),
                                if (!_scene.available &&
                                    _sourceReady &&
                                    _requestedRunning &&
                                    _mode == SourceMode.camera)
                                  OutlinedButton(
                                    key: const ValueKey('live-scene-prepare'),
                                    onPressed: _preparingScene
                                        ? null
                                        : _prepareScene,
                                    child: Text(
                                      _preparingScene ? '正在準備場景分析…' : '重試場景準備',
                                    ),
                                  ),
                                Text(
                                  _scene.status,
                                  key: const ValueKey('live-scene-status'),
                                ),
                                Text(
                                  '後端：${_scene.backendStatus}；拒絕原因：${_scene.rejectionDescription}',
                                  key: const ValueKey('live-scene-outcome'),
                                ),
                                if (_scene.text != null)
                                  Text(
                                    _scene.text!,
                                    key: const ValueKey('live-scene-result'),
                                  ),
                                Text('播音：${_scene.speechStatus}'),
                                if (_scene.serverLimits != null)
                                  Text(
                                    '伺服器累計 ${_scene.serverLimits!.count}／${_scene.serverLimits!.maxRequests} 次；當前許可餘下 ${_scene.serverLimits!.windowRemaining} 次；仍受費用上限限制。',
                                  ),
                                ExpansionTile(
                                  key: const ValueKey('live-scene-diagnostics'),
                                  title: const Text('場景測試資料'),
                                  children: [
                                    TextButton(
                                      key: const ValueKey(
                                        'live-scene-test-speech',
                                      ),
                                      onPressed: _scene.canTestSpeech
                                          ? _scene.testSpeech
                                          : null,
                                      child: const Text('本機語音測試（不取相／不上傳）'),
                                    ),
                                    TextButton.icon(
                                      key: const ValueKey(
                                        'live-scene-copy-diagnostics',
                                      ),
                                      onPressed: () => Clipboard.setData(
                                        ClipboardData(text: _scene.diagnostics),
                                      ),
                                      icon: const Icon(Icons.copy),
                                      label: const Text('複製測試資料'),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(_scene.diagnostics),
                                    ),
                                  ],
                                ),
                                if (_scene.preparationCode != null)
                                  ExpansionTile(
                                    title: const Text('場景準備資料'),
                                    children: [
                                      Text('初始化狀態：${_scene.preparationCode}'),
                                    ],
                                  ),
                                if (_scene.attempts > 0)
                                  Text(
                                    '本次使用已嘗試 ${_scene.attempts}／${_scene.maxSessionAttempts} 次；估算 US\$${_scene.estimatedUsd.toStringAsFixed(6)}${_scene.usageUnknown ? '（另有未知用量）' : ''}，不是帳單硬上限。',
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('recognition-start-pause'),
                      onPressed: _requestedRunning
                          ? _pauseRecognition
                          : _startRecognition,
                      child: AppText(
                        _requestedRunning
                            ? '暫停辨識'
                            : _statusError != null
                            ? '重新嘗試'
                            : '繼續辨識',
                      ),
                    ),
                  ),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey<String>('vision-settings-button'),
                      focusNode: _settingsFocus,
                      onPressed: _showControls,
                      icon: const Icon(Icons.tune_rounded),
                      label: const AppText('更多操作'),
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

  bool _assistantOpen = false;
  final _menuFrameReady = ValueNotifier(false);

  Future<void> _openAssistant() async {
    if (_assistantOpen || !_active || _controlsOpen) return;
    _assistantOpen = true;
    final resume = _requestedRunning;
    try {
      if (resume) _pauseRecognition();
      var stopped = false;
      try {
        await _transition;
        await _speechStop;
        stopped = _cameraReleased;
      } catch (_) {
        // A failed stop must not transfer control to another camera client.
      }
      if (!stopped) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(
                widget.settings.language == AppLanguage.english
                    ? 'Could not pause recognition. Return home and retry.'
                    : '未能暫停辨識，請返回首頁再試。',
              ),
            ),
          );
        }
        return;
      }
      if (!mounted ||
          !_active ||
          _requestedRunning ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await openAssistantChat(context, widget.settings);
      if (mounted &&
          _active &&
          resume &&
          ModalRoute.of(context)?.isCurrent == true) {
        await _startRecognition(resuming: true);
      }
    } finally {
      _assistantOpen = false;
    }
  }

  Future<void> _showControls() async {
    if (_controlsOpen || !mounted) return;
    _controlsOpen = true;
    _stopSpeech();
    bool replay = false;
    bool openAccount = false;
    bool ask = false;
    _menuFrameReady.value = _freshQuestionView;
    try {
      replay =
          await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            backgroundColor: AppColors.surface,
            barrierColor: Colors.black.withValues(alpha: 0.58),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            ),
            builder: (sheetContext) => _LiveControlsSheet(
              contentBuilder: (refresh) => Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          key: const ValueKey('read-current-result'),
                          onPressed: _sourceReady
                              ? () => Navigator.of(sheetContext).pop(true)
                              : null,
                          icon: const Icon(Icons.replay_rounded),
                          label: Text(
                            widget.settings.language == AppLanguage.english
                                ? 'Repeat current recognition result'
                                : '重聽目前辨識結果',
                          ),
                        ),
                        if (!widget.developerControls &&
                            _mode == SourceMode.camera)
                          ValueListenableBuilder<bool>(
                            valueListenable: _menuFrameReady,
                            builder: (_, ready, _) => OutlinedButton(
                              key: const ValueKey('ask-recognition'),
                              onPressed: ready
                                  ? () {
                                      ask = true;
                                      Navigator.pop(sheetContext);
                                    }
                                  : null,
                              child: Text(context.tr('問目前畫面')),
                            ),
                          ),
                        if (_photos != null) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed:
                                _photos!.canCapture &&
                                    _sourceReady &&
                                    _mode == SourceMode.camera
                                ? () async {
                                    await _capturePhoto('manual_report');
                                    refresh();
                                  }
                                : null,
                            icon: const Icon(Icons.add_a_photo_outlined),
                            label: const AppText('回報辨識問題並擷取照片'),
                          ),
                          if (_photos!.message != null)
                            Semantics(
                              liveRegion: true,
                              child: AppText(_photos!.message!),
                            ),
                          const PhotoEntry(),
                        ],
                        if (widget.onAccount != null) ...[
                          const SizedBox(height: 12),
                          AccountEntry(
                            onManage: () {
                              openAccount = true;
                              Navigator.of(sheetContext).pop(false);
                            },
                          ),
                        ],
                        const SizedBox(height: 12),
                        if (!widget.developerControls &&
                            _mode == SourceMode.camera) ...[
                          // All prompt preferences and safety limits stay in
                          // the main recognition settings, not a duplicate
                          // nested settings entry in More.
                          if (widget.settings.feedbackEnabled)
                            CaptureFeedbackButton(trace: _feedback),
                        ],
                        const AppText('後置相機朝向要辨識的環境，保持手機穩定。沒有結果不代表前方安全。'),
                      ],
                    ),
                  ),
                  _statusBar(),
                  if (widget.developerControls) _metricStrip(),
                  _controlPanel(refresh: refresh),
                ],
              ),
            ),
          ) ??
          false;
    } finally {
      _controlsOpen = false;
      _announcer.reset();
      if (mounted) _settingsFocus.requestFocus();
    }
    if (ask && mounted && _canAsk) {
      await _ask();
      return;
    }
    if (openAccount && mounted) {
      widget.onAccount?.call();
      return;
    }
    if (replay && mounted) {
      await _readCurrentResult();
    } else {
      await _announcePendingStatus();
    }
  }

  // ------------------------------------------------------------- 预览区域

  Widget _previewArea({bool showStatusOverlay = true}) {
    return LayoutBuilder(
      key: const ValueKey('recognition-preview'),
      builder: (context, constraints) {
        final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
        // [VisionSource.frameSize] 与检测框坐标同属一个**已转正**的坐标系
        // （旋转已由原生在采样时逐像素完成），所以这里直接用，
        // 映射时也不再施加旋转——见 [mapDetectionsToScreen] 的说明。
        final fit = DisplayFit.contain(frame: _frameSize, view: viewSize);
        final mapped = mapDetectionsToScreen(detections: _detections, fit: fit);
        // 供 _logHud 报告「映射后的屏幕矩形」——只赋值，不触发重建。
        _lastFit = fit;
        _lastMapped = mapped;

        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (_mode == SourceMode.camera && _requestedRunning)
              const VisionPreview()
            else if (_mode == SourceMode.camera && !showStatusOverlay)
              const ColoredBox(color: AppColors.background)
            else
              _mockScene(),
            // 叠加层不能拦截手势，否则下方的预览收不到事件。
            IgnorePointer(
              child: CustomPaint(
                painter: DetectionBoxPainter(
                  mapped: mapped,
                  showLabels: _showLabels,
                  englishLabels:
                      widget.settings.language == AppLanguage.english,
                  fontFamily: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.fontFamily,
                  textScaler: MediaQuery.textScalerOf(context),
                ),
              ),
            ),
            if (!_sourceReady && showStatusOverlay)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.background.withValues(alpha: 0.80),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (_requestedRunning && _statusError == null)
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        const Icon(
                          Icons.error_outline_rounded,
                          color: AppColors.danger,
                          size: 20,
                        ),
                      const SizedBox(width: 10),
                      Flexible(child: AppText(_statusLabel)),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// 假数据模式下的背景：网格 + 十字线，让框的位移更容易看出来。
  Widget _mockScene() {
    return CustomPaint(painter: _GridPainter());
  }

  // ------------------------------------------------------------- 状态条

  Widget _statusBar() {
    final hasError = !_sourceReady && _statusError != null;
    final (color, icon, label) = switch ((_sourceReady, hasError)) {
      (true, _) => (AppColors.success, Icons.check_circle_rounded, '辨識中'),
      (_, true) => (AppColors.danger, Icons.error_rounded, '需要處理'),
      _ => (AppColors.warning, Icons.hourglass_top_rounded, '準備中'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (context, limits) {
              final compact =
                  limits.maxWidth < 330 ||
                  MediaQuery.textScalerOf(context).scale(16) > 22;
              final identity = Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.visibility_rounded,
                      size: 24,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const AppText(
                          '即時環境辨識',
                          style: TextStyle(
                            color: AppColors.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        AppText(
                          _mode == SourceMode.camera
                              ? '後置相機・裝置端 AI'
                              : '模擬資料・介面測試',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final status = Container(
                key: const ValueKey('recognition-more-status'),
                constraints: const BoxConstraints(minHeight: 34),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  border: Border.all(color: color.withValues(alpha: 0.65)),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: 14, color: color),
                    const SizedBox(width: 5),
                    Flexible(
                      child: AppText(
                        label,
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                        softWrap: true,
                      ),
                    ),
                  ],
                ),
              );
              // A translated status badge must never consume the title's
              // entire row or extend beyond a large-text viewport.
              return compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [identity, const SizedBox(height: 8), status],
                    )
                  : Row(
                      children: [
                        Expanded(child: identity),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: limits.maxWidth * .44,
                          ),
                          child: status,
                        ),
                      ],
                    );
            },
          ),
          if (!_sourceReady)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AppText(
                _status,
                style: TextStyle(color: color, fontSize: 12),
                softWrap: true,
              ),
            ),
          // 失败原因单独一块，**完整**显示，且长按可复制。
          // 理由：这类错误只在真机上出现，用户没有 logcat 可用；
          // 把完整文本摆在屏幕上、允许复制，比让他去翻日志现实得多。
          if (hasError)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: GestureDetector(
                onLongPress: () async {
                  await Clipboard.setData(ClipboardData(text: _statusError!));
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: AppText('錯誤詳情已複製'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.4),
                    border: Border.all(color: color.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: AppText(
                              '${_source?.displayName ?? "來源"}初始化失敗（長按複製）',
                              style: TextStyle(
                                color: color,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(Icons.copy, size: 13, color: color),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        _statusError!,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- 控制面板

  void _setDetectionThreshold(double value) {
    setState(() => _threshold = value);
    _source?.threshold = value;
  }

  Widget _controlPanel({required VoidCallback refresh}) {
    final speechWarning =
        _ttsError ??
        (_ttsLanguage != null && !_speaker.isCantonese && !_screenReader
            ? '目前使用 $_ttsLanguage，並非粵語'
            : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.developerControls) ..._developerSettings(refresh),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, available) {
              final english = widget.settings.language == AppLanguage.english;
              final compact =
                  available.maxWidth < 350 ||
                  MediaQuery.textScalerOf(context).scale(16) > 22;
              final speech = _controlToggle(
                tooltip: english
                    ? (_speakEnabled ? 'Turn speech off' : 'Turn speech on')
                    : (_speakEnabled ? '關閉播報' : '開啟播報'),
                label: english ? 'Automatic speech this session' : '今次自動播報',
                hint: english
                    ? 'For this session only; saved speech preferences stay the same.'
                    : '只影響今次辨識，唔會改已儲存嘅播報偏好。',
                icon: _speakEnabled
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                enabled: _speakEnabled,
                onTap: () {
                  setState(() => _speakEnabled = !_speakEnabled);
                  if (!_speakEnabled) _stopSpeech();
                  refresh();
                },
              );
              final labels = _controlToggle(
                tooltip: english
                    ? (_showLabels ? 'Hide labels' : 'Show labels')
                    : (_showLabels ? '隱藏標籤' : '顯示標籤'),
                label: english ? 'Object labels this session' : '今次物件標籤',
                hint: english
                    ? 'Changes only the visible labels in the camera preview.'
                    : '只改鏡頭畫面嘅物件名稱標示。',
                icon: _showLabels
                    ? Icons.label_rounded
                    : Icons.label_off_rounded,
                enabled: _showLabels,
                onTap: () {
                  setState(() => _showLabels = !_showLabels);
                  refresh();
                },
              );
              return compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [speech, const SizedBox(height: 8), labels],
                    )
                  : Row(
                      children: [
                        Expanded(child: speech),
                        const SizedBox(width: 10),
                        Expanded(child: labels),
                      ],
                    );
            },
          ),
          if (speechWarning != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: AppText(
                speechWarning,
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),

          const SizedBox(height: 8),
          if (widget.developerControls) _technicalDetails(),
        ],
      ),
    );
  }

  Widget _controlToggle({
    required String tooltip,
    required String label,
    required String hint,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      toggled: enabled,
      label: label,
      hint: hint,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Material(
          color: enabled
              ? AppColors.primary.withValues(alpha: 0.14)
              : AppColors.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: enabled ? AppColors.primary : AppColors.border,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      icon,
                      size: 21,
                      color: enabled ? AppColors.primary : AppColors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: enabled
                              ? AppColors.primary
                              : AppColors.textMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps the modal controls in sync with camera diagnostics without rebuilding
/// or resizing the preview behind it.
class _LiveControlsSheet extends StatefulWidget {
  const _LiveControlsSheet({required this.contentBuilder});

  final Widget Function(VoidCallback refresh) contentBuilder;

  @override
  State<_LiveControlsSheet> createState() => _LiveControlsSheetState();
}

class _LiveControlsSheetState extends State<_LiveControlsSheet> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.tune_rounded,
                  color: AppColors.primary,
                  size: 24,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: AppText(
                    '更多操作',
                    style: TextStyle(
                      color: AppColors.text,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.tr('關閉更多操作'),
                  constraints: const BoxConstraints(
                    minWidth: 56,
                    minHeight: 56,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey<String>('vision-controls-scroll'),
              padding: const EdgeInsets.only(bottom: 12),
              child: widget.contentBuilder(_refresh),
            ),
          ),
        ],
      ),
    );
  }
}

/// 假数据模式的背景网格，让框的位移幅度可直接目视比较。
class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFF23303C)
      ..strokeWidth = 1;
    const step = 40.0;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    final c = Paint()
      ..color = const Color(0xFF2F4256)
      ..strokeWidth = 2;
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      c,
    );
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      c,
    );
    // 四角标记，用来核对框的边界夹紧是否正确
    final corner = Paint()
      ..color = const Color(0xFF3E566E)
      ..strokeWidth = 3;
    const l = 18.0;
    canvas.drawLine(Offset.zero, const Offset(l, 0), corner);
    canvas.drawLine(Offset.zero, const Offset(0, l), corner);
    canvas.drawLine(
      Offset(size.width, size.height),
      Offset(size.width - l, size.height),
      corner,
    );
    canvas.drawLine(
      Offset(size.width, size.height),
      Offset(size.width, size.height - l),
      corner,
    );
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      3,
      Paint()..color = const Color(0xFF4C6B87),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CantoneseSceneSpeaker implements Speaker {
  _CantoneseSceneSpeaker(
    this.coordinator,
    this.available,
    this.isCurrent,
    this.onEvent,
  );
  final SpeechCoordinator coordinator;
  final bool Function() available;
  final bool Function(String) isCurrent;
  final void Function(SceneSpeechEvent) onEvent;
  @override
  Future<void> speak(String text) async {
    if (!available()) throw const SceneFailure('speech-unavailable');
    if (coordinator.owner == SpeechChannel.scene) {
      await coordinator.channel(SpeechChannel.scene).stop();
    }
    await coordinator.speakScene(
      text,
      isCurrent: () => isCurrent(text),
      onEvent: (event) {
        if (isCurrent(text)) onEvent(event);
      },
    );
  }

  @override
  Future<void> stop() async {
    await coordinator.channel(SpeechChannel.scene).stop();
    await coordinator.stopOwned(SpeechChannel.sceneStatus);
  }

  @override
  Future<List<String>> languages() => coordinator.output.languages();
}
