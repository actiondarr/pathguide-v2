import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:cloud_functions/cloud_functions.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/overlay/box_painter.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/demo_page.dart';
import 'package:pathguide/vision/vision_preview.dart';
import 'package:pathguide/vision/question_intent.dart';

import 'support/yolo26_fixture.dart';

import 'package:pathguide/vision/platform_vision.dart'
    show dualModelTrialEnabled;

import 'package:pathguide/scene/scene_backend.dart';

import 'live_scene_test.dart' show Backend;
import 'support/h5_runtime_controls.dart';

class _B67StatusOnly extends Backend implements SceneStatusBackend {
  int reads = 0;
  @override
  Future<SceneAccountStatus> readStatus() async {
    reads++;
    return SceneAccountStatus.fromMap({});
  }
}

void main() {
  late Directory models;
  final modelFixtureAssets = <String, ByteData>{};
  setUpAll(() {
    models = Directory.systemTemp.createTempSync('pg-vision-');
    // Widgets exercise native replies rather than asset-channel scheduling.
    // Use the exact bundled bytes, loaded outside the fake widget clock;
    // production SHA-256, size, extraction and manifest checks still run.
    modelFixtureAssets.addAll(y26FixtureAssets(dual: dualModelTrialEnabled));
  });
  tearDownAll(() => models.deleteSync(recursive: true));
  final testerBinding = TestWidgetsFlutterBinding.ensureInitialized();
  final visionCalls = <String>[];
  bool failRelease = false;
  final loadedModels = <Map<Object?, Object?>>[];
  bool simulatePrimaryOnly = false;
  bool simulatePaused = false;
  bool simulateRestricted = false;
  String getModeNotice() => simulatePaused
      ? y26PausedNotice
      : !simulatePrimaryOnly && dualModelTrialEnabled
      ? y26DualNotice
      : y26PrimaryNotice;
  Map<String, Object> modelMetadata({
    bool loaded = false,
    List<int>? observed,
  }) => {
    ...y26Metadata(
      dual: !simulatePrimaryOnly && y26HasAux(loadedModels.lastOrNull),
      loaded: loaded,
      observed: observed,
      paused: simulatePaused,
      restricted: simulateRestricted,
    ),
    if (!loaded) 'observedAtMs': DateTime.now().millisecondsSinceEpoch,
  };

  final speechCalls = <MethodCall>[];
  var failSpeechSetup = false;
  var denyCamera = false;
  var delayedRetryManifest = false;
  var visionListeners = 0;
  var cameraAuthorization = 'authorized';
  var settingsOpened = true;
  final diagnostics = <String, Object>{};
  var scenePreparationFailures = 0;
  var sceneObservationEnabled = false;
  Completer<Object?>? pendingCamera;
  var speechLanguages = <String>['zh-HK', 'yue-HK'];
  Completer<Object?>? speechSetup;
  Completer<Object?>? speechStop;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    visionCalls.clear();
    failRelease = false;
    diagnostics.clear();
    loadedModels.clear();
    simulatePrimaryOnly = false;
    simulatePaused = false;
    simulateRestricted = false;
    speechCalls.clear();
    failSpeechSetup = false;
    denyCamera = false;
    delayedRetryManifest = false;
    visionListeners = 0;
    cameraAuthorization = 'authorized';
    settingsOpened = true;
    scenePreparationFailures = 0;
    sceneObservationEnabled = false;
    pendingCamera = null;
    for (final key in modelFixtureAssets.keys) {
      rootBundle.evict(key);
    }
    speechLanguages = <String>['zh-HK', 'yue-HK'];
    speechSetup = null;
    speechStop = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) {
      final key = const StringCodec().decodeMessage(message);
      if (delayedRetryManifest &&
          key == 'assets/models/yolo26s-pathguide.json') {
        // Deterministic delayed fixture, not a delay in the real app or model.
        return Future<ByteData?>.delayed(
          const Duration(milliseconds: 250),
          () => ByteData.sublistView(
            File('assets/models/yolo26s-pathguide.json').readAsBytesSync(),
          ),
        );
      }
      final fixture = modelFixtureAssets[key];
      return fixture == null
          ? messenger.delegate.send('flutter/assets', message)
          : SynchronousFuture<ByteData?>(fixture);
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
      call,
    ) async {
      speechCalls.add(call);
      if (call.method == 'stop' && speechStop != null) {
        return speechStop!.future;
      }
      if (call.method == 'setSpeechRate') {
        if (failSpeechSetup) throw PlatformException(code: 'voice_unavailable');
        if (speechSetup != null) return speechSetup!.future;
      }
      if (call.method == 'speak') {
        scheduleMicrotask(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'flutter_tts',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onStart'),
                ),
                (_) {},
              );
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'flutter_tts',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              );
        });
      }
      if (call.method == 'getLanguages') return speechLanguages;
      return 1;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision'),
      (call) async {
        visionCalls.add(call.method);
        if (failRelease && call.method == 'release') {
          throw PlatformException(code: 'camera_stop_unconfirmed');
        }
        if (call.method == 'loadModel') {
          loadedModels.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        if (call.method == 'setSceneObservation') {
          if (scenePreparationFailures > 0) {
            scenePreparationFailures--;
            throw PlatformException(code: 'not_running');
          }
          sceneObservationEnabled = (call.arguments as Map)['enabled'] == true;
          return {
            'enabled': sceneObservationEnabled,
            'epoch': 1,
            'motionAvailable': true,
          };
        }
        if (call.method == 'startPreview') {
          if (denyCamera) throw PlatformException(code: 'camera_denied');
          if (pendingCamera != null) return pendingCamera!.future;
        }
        return switch (call.method) {
          'startPreview' => <String, Object>{'started': true},
          'cameraAuthorizationStatus' => cameraAuthorization,
          'openCameraSettings' => settingsOpened,
          'modelDir' => models.path,
          'loadModel' => <String, Object>{
            ...modelMetadata(loaded: true),
            'loaded': true,
            'classes': 18,
            'inputSize': 640,
          },
          'status' => <String, Object>{
            ...diagnostics,
            'ready': true,
            'sceneObservationEnabled': sceneObservationEnabled,
          },
          'captureSceneFrame' => Uint8List.fromList([1]),
          _ => null,
        };
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision/frame'),
      (call) async {
        if (call.method == 'listen') visionListeners++;
        if (call.method == 'cancel') visionListeners--;
        return null;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision/scene'),
      (_) async => null,
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    testerBinding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', null);
    for (final name in [
      'flutter_tts',
      'hk.pathguide/vision',
      'hk.pathguide/vision/frame',
      'hk.pathguide/vision/scene',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  Future<void> openViewQuestion(WidgetTester tester) async {
    final question = find.byKey(const ValueKey('ask-recognition'));
    if (question.evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('vision-settings-button')));
      await tester.pumpAndSettle();
    }
    await tester.tap(question);
  }

  Future<void> flushAsync(WidgetTester tester) async {
    // PlatformVision materializes the bundled model through multiple real async
    // hops. A plain fake-clock pump can observe the UI before that chain finishes.
    bool verifyingModel() =>
        visionCalls.lastIndexOf('modelDir') >
            visionCalls.lastIndexOf('loadModel') &&
        visionCalls.lastIndexOf('modelDir') >
            visionCalls.lastIndexOf('release');
    for (var i = 0; i < 4 || (i < 150 && verifyingModel()); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(
        i < 4 ? const Duration(milliseconds: 20) : Duration.zero,
      );
    }
  }

  Future<void> waitForCameraRetryReady(WidgetTester tester) async {
    final waiting = find.text('等候最新辨識畫面');
    // Permission retry first reads the model manifest, then verifies model bytes
    // and subscribes to the EventChannel. Waiting only for startPreview or
    // modelDir cannot prove that a frame/error would reach the screen.
    for (var i = 0; i < 150; i++) {
      if (visionListeners == 1 && waiting.evaluate().length == 1) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    fail('Camera recognition did not become ready with one frame listener');
  }

  Future<void> start(
    WidgetTester tester, {
    SourceMode initialMode = SourceMode.camera,
    AppSection initialSection = AppSection.visionDiagnostics,
    AppSettings? settings,
    bool automatic = true,
    QuestionInterpreter? questionInterpreter,
    SceneBackend? sceneBackend,
  }) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const screenshotDirectory = String.fromEnvironment('PATHGUIDE_SCREENSHOTS');
    if (screenshotDirectory.isNotEmpty && Platform.isMacOS) {
      await tester.runAsync(() async {
        final loader = FontLoader('PathGuidePreview')
          ..addFont(
            File('/System/Library/Fonts/STHeiti Light.ttc')
                .readAsBytes()
                .then((bytes) => ByteData.sublistView(bytes)),
          );
        await loader.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('test-preview'),
        child: questionInterpreter != null || sceneBackend != null
            ? MaterialApp(
                home: DemoPage(
                  initialMode: initialMode,
                  settings: settings ?? AppSettings.memory(),
                  questionInterpreter: questionInterpreter,
                  sceneBackend: sceneBackend,
                ),
              )
            : PathGuideApp(
                initialMode: initialMode,
                initialSection: initialSection,
                settings: settings,
                theme: screenshotDirectory.isEmpty
                    ? null
                    : buildAppTheme().copyWith(
                        textTheme: buildAppTheme().textTheme.apply(
                          fontFamily: 'PathGuidePreview',
                        ),
                        primaryTextTheme: buildAppTheme().primaryTextTheme
                            .apply(fontFamily: 'PathGuidePreview'),
                        segmentedButtonTheme: SegmentedButtonThemeData(
                          style: buildAppTheme().segmentedButtonTheme.style
                              ?.copyWith(
                                textStyle: const WidgetStatePropertyAll(
                                  TextStyle(
                                    fontFamily: 'PathGuidePreview',
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                        ),
                      ),
              ),
      ),
    );
    await tester.pump();
    await flushAsync(tester);
    await tester.pump(const Duration(milliseconds: 240));
    if (!automatic &&
        (initialSection == AppSection.explore ||
            initialSection == AppSection.visionDiagnostics)) {
      await tester.tap(find.byKey(const ValueKey('vision-settings-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.byTooltip('關閉播報'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('關閉播報'));
      await tester.tap(find.byTooltip('關閉更多操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      speechCalls.clear();
    }
  }

  Future<void> openControls(WidgetTester tester) async {
    if (find.byTooltip('辨識設定').evaluate().isNotEmpty) {
      await h5OpenAndClose(tester);
    }
    await tester.tap(find.byKey(const ValueKey('vision-settings-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('重聽目前辨識結果'), findsOneWidget);
  }

  Future<void> closeControls(WidgetTester tester) async {
    await tester.tap(find.byTooltip('關閉更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('重聽目前辨識結果'), findsNothing);
  }

  DetectionBoxPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w) => w.painter)
      .whereType<DetectionBoxPainter>()
      .single;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // 廣播流取消的完成通知可能在測試假時鐘以外的 zone。
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    const dir = String.fromEnvironment('PATHGUIDE_SCREENSHOTS');
    if (dir.isEmpty) return;
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('test-preview')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(dir).create(recursive: true);
      await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'navigation entry exposes search without starting camera or location',
    (tester) async {
      await start(tester, initialSection: AppSection.outdoor);
      expect(find.text('搜尋目的地'), findsOneWidget);
      expect(find.text('輸入地點或已錄店舖'), findsOneWidget);
      expect(find.text('改用熟悉路線'), findsOneWidget);
      expect(find.text('錄製戶外路線'), findsNothing);
      expect(visionCalls, isNot(contains('startPreview')));
      await close(tester);
    },
  );

  testWidgets(
    '67-3 standalone camera does not contact scene service before consent',
    (tester) async {
      final backend = _B67StatusOnly();
      await start(
        tester,
        initialSection: AppSection.explore,
        sceneBackend: backend,
      );
      expect(backend.calls, 0);
      expect(backend.reads, 0);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      expect(find.textContaining('停低'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(backend.reads, 0);
      expect(backend.calls, 0);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意並開始'));
      await tester.pumpAndSettle();
      expect(backend.reads, 1);
      expect(backend.calls, 0);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      expect(backend.calls, 0);
      await close(tester);
    },
  );

  testWidgets(
    'scene fallback announces once via VoiceOver and respects object mute',
    (tester) async {
      final settings = AppSettings.memory();
      await settings.setObjectSpeech(false);
      final messages = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
        event,
      ) async {
        if (event is Map && event['type'] == 'announce') {
          messages.add((event['data'] as Map)['message'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockDecodedMessageHandler(
          SystemChannels.accessibility,
          null,
        ),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            accessibleNavigation: true,
            supportsAnnounce: true,
          );
      await start(
        tester,
        initialSection: AppSection.explore,
        settings: settings,
      );
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意並開始'));
      await tester.pumpAndSettle();
      messages.clear();
      speechCalls.clear();
      Future<void> send(String stream, Map data) async {
        await messenger.handlePlatformMessage(
          'hk.pathguide/vision/$stream',
          const StandardMethodCodec().encodeSuccessEnvelope(data),
          (_) {},
        );
        await tester.pump();
        await flushAsync(tester);
      }

      Map<String, Object> bin() => {
        ...modelMetadata(),
        'detections': [
          {'id': 7, 'score': .95, 'cx': .5, 'cy': .5, 'w': .2, 'h': .2},
        ],
        'frameWidth': 1280,
        'frameHeight': 720,
      };
      for (var i = 0; i < 2; i++) {
        await send('scene', {'epoch': 1, 'issue': 'motion-unavailable'});
        await send('frame', bin());
      }
      expect(messages, ['場景描述暫時未能更新。物件播報已關閉。']);
      expect(find.text(messages.single), findsOneWidget);
      await settings.setObjectSpeech(true);
      await tester.pump();
      await send('frame', bin());
      expect(messages.last, '畫面中央，垃圾桶');
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      expect(visionCalls.where((c) => c == 'captureSceneFrame'), isEmpty);
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets(
    'scene mode suppresses routine object names while detector rendering continues',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意並開始'));
      await tester.pumpAndSettle();
      speechCalls.clear();
      Future<void> frame() async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'hk.pathguide/vision/frame',
              const StandardMethodCodec().encodeSuccessEnvelope({
                ...modelMetadata(),
                'detections': [
                  {'id': 7, 'score': .95, 'cx': .5, 'cy': .5, 'w': .2, 'h': .2},
                ],
                'frameWidth': 1280,
                'frameHeight': 720,
              }),
              (_) {},
            );
        await tester.pump();
        await flushAsync(tester);
      }

      await frame();
      expect(painter(tester).mapped, hasLength(1));
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      expect(visionCalls.where((c) => c == 'captureSceneFrame'), isEmpty);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      await frame();
      expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );
  testWidgets(
    'scene preparation retries are bounded and borrow the same camera without paid work',
    (tester) async {
      scenePreparationFailures = 10;
      await start(tester, initialSection: AppSection.explore);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 2));
        await flushAsync(tester);
      }
      expect(
        visionCalls.where((c) => c == 'setSceneObservation'),
        hasLength(3),
      );
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      expect(visionCalls.where((c) => c == 'captureSceneFrame'), isEmpty);
      scenePreparationFailures = 0;
      final retry = find.byKey(const ValueKey('live-scene-prepare'));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await flushAsync(tester);
      expect(
        visionCalls.where((c) => c == 'setSceneObservation'),
        hasLength(4),
      );
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );
  testWidgets(
    'local scene voice test reaches native TTS and copies playback events without capture or cloud work',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await start(tester, initialSection: AppSection.visionDiagnostics);
      speechCalls.clear();
      final panel = find.byKey(const ValueKey('live-scene-diagnostics'));
      await tester.ensureVisible(panel);
      await tester.tap(panel);
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('live-scene-test-speech'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        speechCalls.where((c) => c.method == 'speak').single.arguments,
        '呢段係本機廣東話語音測試，唔係環境描述。',
      );
      expect(visionCalls.where((c) => c == 'captureSceneFrame'), isEmpty);
      expect(find.textContaining('原生 TTS 已開始'), findsOneWidget);
      expect(find.textContaining('原生 TTS 已完成'), findsOneWidget);
      expect(find.textContaining('請求 ID：未送出'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-scene-describe')), findsNothing);
      expect(find.byKey(const ValueKey('live-scene-cancel')), findsNothing);
      await capture(tester, 'scene-local-voice');
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets(
    'scene diagnostics can be opened and copied without capturing or changing test controls',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await start(tester, initialSection: AppSection.visionDiagnostics);
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final panel = find.byKey(const ValueKey('live-scene-diagnostics'));
      await tester.ensureVisible(panel);
      await tester.tap(panel);
      await tester.pumpAndSettle();
      final copy = find.byKey(const ValueKey('live-scene-copy-diagnostics'));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();
      expect(copied, contains('請求 ID：未送出'));
      expect(copied, contains('模型：未知'));
      expect(copied, contains('自動關閉'));
      await capture(tester, 'scene-diagnostics');
      expect(visionCalls.where((v) => v == 'captureSceneFrame'), isEmpty);
      expect(find.byKey(const ValueKey('live-scene-describe')), findsNothing);
      expect(find.byKey(const ValueKey('live-scene-cancel')), findsNothing);
      expect(find.byKey(const ValueKey('live-scene-auto')), findsOneWidget);
      expect(find.text('場景模式'), findsOneWidget);
      expect(find.text('暫停辨識'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets(
    'scene preparation failure is actionable; retry connects existing camera without photo or paid request',
    (tester) async {
      scenePreparationFailures = 1;
      await start(tester, initialSection: AppSection.explore);
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('live-scene-prepare')),
      );
      await tester.tap(find.byKey(const ValueKey('live-scene-prepare')));
      await flushAsync(tester);
      await tester.pumpAndSettle();
      expect(
        visionCalls.where((v) => v == 'setSceneObservation'),
        hasLength(2),
      );
      expect(visionCalls.where((v) => v == 'startPreview'), hasLength(1));
      expect(visionCalls.where((v) => v == 'captureSceneFrame'), isEmpty);
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .onPressed,
        isNotNull,
      );
      expect(find.byKey(const ValueKey('live-scene-prepare')), findsNothing);
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets(
    'independent scene stream survives stale detector and triggers without any model frame',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意並開始'));
      await tester.pumpAndSettle();
      var sequence = 0;
      Future<void> scene(double rate) async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'hk.pathguide/vision/scene',
              const StandardMethodCodec().encodeSuccessEnvelope({
                'epoch': 1,
                'sequence': ++sequence,
                'luma': List.filled(64, 40),
                'attitude': [0.0, 0.0, 0.0, 1.0],
                'rotationRate': rate,
                'motionFresh': true,
                'issue': 'none',
              }),
              (_) {},
            );
        await tester.pump();
      }

      for (var i = 0; i < 18; i++) {
        await scene(1.0);
      }
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .selected,
        isTrue,
      );
      expect(visionCalls.where((v) => v == 'captureSceneFrame'), isEmpty);
      for (var i = 0; i < 6; i++) {
        await scene(0.0);
      }
      expect(visionCalls.where((v) => v == 'captureSceneFrame'), hasLength(1));
      expect(visionCalls.where((v) => v == 'startPreview'), hasLength(1));
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets(
    'live scene consent borrows camera; failure stops automatic analysis without stopping recognition',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      expect(visionCalls, contains('setSceneObservation'));
      var sequence = 0;
      Future<void> frame({bool withObject = false}) async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'hk.pathguide/vision/frame',
              const StandardMethodCodec().encodeSuccessEnvelope({
                ...modelMetadata(),
                'detections': [
                  if (withObject)
                    {
                      'id': 7,
                      'score': .95,
                      'cx': .5,
                      'cy': .5,
                      'w': .2,
                      'h': .2,
                    },
                ],
                'inferenceMs': 10.0,
                'frameWidth': 1280,
                'frameHeight': 720,
                'sceneSignal': {
                  'sequence': ++sequence,
                  'luma': List.filled(64, 40),
                  'attitude': [0.0, 0.0, 0.0, 1.0],
                  'rotationRate': 0.0,
                  'motionFresh': true,
                },
              }),
              (_) {},
            );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'hk.pathguide/vision/scene',
              const StandardMethodCodec().encodeSuccessEnvelope({
                'epoch': 1,
                'sequence': sequence,
                'luma': List.filled(64, 40),
                'attitude': [0.0, 0.0, 0.0, 1.0],
                'rotationRate': 0.0,
                'motionFresh': true,
                'issue': 'none',
              }),
              (_) {},
            );
        await tester.pump();
      }

      for (var i = 0; i < 9; i++) {
        await frame();
      }
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .onPressed,
        isNotNull,
      );
      expect(visionCalls.where((x) => x == 'captureSceneFrame'), isEmpty);
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      expect(find.text('開啟場景模式？'), findsOneWidget);
      expect(visionCalls.where((x) => x == 'captureSceneFrame'), isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .selected,
        isFalse,
      );
      for (var i = 0; i < 9; i++) {
        await frame();
      }
      await tester.tap(find.byKey(const ValueKey('live-scene-auto')));
      await tester.pumpAndSettle();
      expect(find.text('開啟場景模式？'), findsOneWidget);
      await tester.tap(find.text('同意並開始'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 9; i++) {
        await frame();
      }
      expect(visionCalls.where((x) => x == 'captureSceneFrame'), hasLength(1));
      expect(visionCalls.where((x) => x == 'startPreview'), hasLength(1));
      await frame(withObject: true);
      await flushAsync(tester);
      expect(
        speechCalls.where(
          (c) =>
              c.method == 'speak' && c.arguments.toString().contains('已恢復物件播報'),
        ),
        hasLength(1),
      );
      expect(
        speechCalls.where(
          (c) => c.method == 'speak' && c.arguments.toString().contains('垃圾桶'),
        ),
        hasLength(1),
      );
      expect(find.text('暫停辨識'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('recognition-start-pause')));
      await tester.pump();
      expect(
        tester
            .widget<GuideRoundAction>(
              find.byKey(const ValueKey('live-scene-auto')),
            )
            .selected,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await close(tester);
    },
    skip: !const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED'),
  );

  testWidgets('returning home disposes camera before choosing another task', (
    tester,
  ) async {
    await start(tester, initialSection: AppSection.explore);
    expect(visionCalls, contains('startPreview'));
    await tester.tap(find.byTooltip('結束'));
    await tester.pumpAndSettle();
    expect(find.byType(VisionPreview), findsNothing);
    await tester.tap(find.text('路線導航'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('略過說明'));
    await tester.pumpAndSettle();
    expect(find.text('搜尋目的地'), findsOneWidget);
    expect(find.byTooltip('商場導航'), findsOneWidget);
    await tester.tap(find.byTooltip('返回首頁'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('設定與使用教學'));
    await tester.pumpAndSettle();
    expect(find.text('播報速度'), findsOneWidget);
    await close(tester);
  });

  testWidgets('settings exposes a persistent-style speech speed picker', (
    tester,
  ) async {
    final settings = AppSettings.memory();
    await start(
      tester,
      initialSection: AppSection.settings,
      settings: settings,
    );

    expect(find.text('播報速度'), findsOneWidget);
    expect(find.text('1 倍速'), findsOneWidget);
    expect(visionCalls, isNot(contains('startPreview')));

    await tester.tap(find.byKey(const ValueKey<String>('speech-speed-row')));
    await tester.pumpAndSettle();
    expect(find.text('0.8 倍速'), findsOneWidget);
    expect(find.text('1.2 倍速'), findsOneWidget);

    await tester.tap(find.text('0.8 倍速'));
    await tester.pumpAndSettle();
    expect(settings.speechSpeed, SpeechSpeed.slow);
    expect(find.text('0.8 倍速'), findsOneWidget);

    await tester.tap(find.byTooltip('返回首頁'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('即時物件辨識'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('開相機開始辨識'));
    await tester.pump();
    await flushAsync(tester);
    expect(
      speechCalls
          .where((call) => call.method == 'setSpeechRate')
          .last
          .arguments,
      0.35,
    );
    await close(tester);
  });

  testWidgets('developer model details load without opening camera', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(tester, initialSection: AppSection.developer);
    await capture(tester, 'developer-testing');
    await tester.scrollUntilVisible(find.text('模型資料'), 180);
    await tester.tap(find.text('模型資料'));
    await tester.pumpAndSettle();
    expect(find.textContaining('18 類 · 38.21 MB'), findsOneWidget);
    expect(visionCalls, isNot(contains('startPreview')));
    await tester.scrollUntilVisible(find.text('返回設定'), -180);
    await tester.tap(find.text('返回設定'));
    await tester.pumpAndSettle();
    await capture(tester, 'settings');
    await close(tester);
  });

  testWidgets('Build66 more controls expose one name, state and tap', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    await start(tester, initialSection: AppSection.explore);
    await openControls(tester);
    for (final (tooltip, name) in [('關閉播報', '今次自動播報'), ('隱藏標籤', '今次物件標籤')]) {
      final control = find.byTooltip(tooltip);
      await tester.ensureVisible(control);
      await tester.pump();
      final data = tester.getSemantics(control).getSemanticsData();
      expect(data.label, name);
      expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      expect(data.flagsCollection.isToggled, ui.Tristate.isTrue);
    }
    await capture(tester, 'build66-more-controls');
    semantics.dispose();
    await close(tester);
  });

  testWidgets(
    'Build66 compact English more controls retain one focusable action',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        initialSection: AppSection.explore,
        settings: AppSettings.memory(language: AppLanguage.english),
      );
      await tester.tap(find.byKey(const ValueKey('vision-settings-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final status = find.byKey(const ValueKey('recognition-more-status'));
      await tester.ensureVisible(status);
      await tester.pump();
      expect(tester.getSize(status).width, lessThanOrEqualTo(292));
      for (final (tooltip, name) in [
        ('Turn speech off', 'Automatic speech this session'),
        ('Hide labels', 'Object labels this session'),
      ]) {
        final control = find.byTooltip(tooltip);
        await tester.ensureVisible(control);
        await tester.pump();
        final data = tester.getSemantics(control).getSemanticsData();
        expect(data.label, name);
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
        expect(data.flagsCollection.isToggled, ui.Tristate.isTrue);
        expect(tester.getSize(control).height, greaterThanOrEqualTo(44));
      }
      expect(tester.takeException(), isNull);
      await capture(tester, 'build66-more-controls-compact-en');
      semantics.dispose();
      await close(tester);
    },
  );

  testWidgets(
    'Build66 primary recognition settings retain safety limits without duplicate menu',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      await tester.tap(find.byTooltip('辨識設定'));
      await tester.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final label in ['本畫面未有可靠嘅碰撞量測。', '本畫面未能可靠判斷路面通行。']) {
        final text = find.text(label);
        if (text.evaluate().isEmpty) {
          await tester.scrollUntilVisible(text, 100, scrollable: scroll);
        }
        await tester.ensureVisible(text);
        await tester.pumpAndSettle();
        expect(text.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('runtime-recognition-done')));
      await tester.pumpAndSettle();
      await openControls(tester);
      expect(find.byTooltip('提示設定'), findsNothing);
      expect(find.text('重聽目前辨識結果'), findsOneWidget);
      await close(tester);
    },
  );

  testWidgets('daily recognition hides model and diagnostic controls', (
    tester,
  ) async {
    await start(tester, initialSection: AppSection.explore);
    await openControls(tester);
    expect(find.text('辨識模型'), findsNothing);
    expect(find.text('模擬資料'), findsNothing);
    expect(find.text('技術資料'), findsNothing);
    expect(find.byKey(const ValueKey('speech-threshold')), findsNothing);
    expect(find.byKey(const ValueKey('detection-threshold')), findsNothing);
    expect(find.text('今次自動播報'), findsOneWidget);
    await close(tester);
  });

  testWidgets('cancelling first-use help does not start camera', (
    tester,
  ) async {
    await start(tester, initialSection: AppSection.home);
    await tester.tap(find.text('即時物件辨識'));
    await tester.pumpAndSettle();
    expect(find.text('開始前'), findsOneWidget);
    expect(find.text('略過說明'), findsNothing);
    expect(find.text('開相機開始辨識'), findsOneWidget);
    expect(visionCalls, isEmpty);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(visionCalls, isEmpty);
    await tester.tap(find.text('即時物件辨識'));
    await tester.pumpAndSettle();
    expect(find.text('開始前'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'current model details match the actual 26s mapping and cannot activate a retired model',
    (tester) async {
      await start(tester);
      final request = loadedModels.single;
      expect(request['model'], endsWith('yolo26s-pathguide.tflite'));
      expect(request['classIds'], orderedEquals(y26PrimaryIds));
      expect((request['tensorContract'] as Map)['inputLayout'], 'NCHW');
      expect(y26HasAux(request), dualModelTrialEnabled);
      await openControls(tester);
      final info = find.byKey(const ValueKey('recognition-model'));
      await tester.ensureVisible(info);
      expect(info, findsOneWidget);
      expect(find.text('原版九類'), findsNothing);
      expect(find.text('新版十類'), findsNothing);
      expect(loadedModels, hasLength(1));
      await close(tester);
    },
  );

  testWidgets(
    'developer details show camera counters without restarting preview',
    (tester) async {
      diagnostics.addAll({
        'analyzedFrames': 27,
        'analyzeErrors': 2,
        'invalidDetections': 3,
        'invalidByReason': {'score': 2, 'box': 1},
        'invalidSample': 'example',
      });
      await start(tester);
      await tester.pump(const Duration(milliseconds: 550));
      await openControls(tester);
      expect(find.textContaining('分析幀'), findsNothing);
      await tester.ensureVisible(find.text('技術資料'));
      await tester.tap(find.text('技術資料'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('分析幀   27'), findsOneWidget);
      expect(find.text('分析錯誤 2'), findsOneWidget);
      expect(find.textContaining('score=2 box=1'), findsOneWidget);
      expect(
        visionCalls.where((method) => method == 'startPreview'),
        hasLength(1),
      );
      await close(tester);
    },
  );

  testWidgets('technical diagnostics stay collapsed until requested', (
    tester,
  ) async {
    await start(tester, initialMode: SourceMode.mock);
    expect(find.textContaining('播報門檻 ≥'), findsNothing);
    expect(find.text('技術資料'), findsNothing);
    await openControls(tester);
    await tester.ensureVisible(find.text('技術資料'));
    await tester.tap(find.text('技術資料'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('播報門檻 ≥'), findsOneWidget);
    await close(tester);
  });

  testWidgets('slow speech stop does not block mock startup', (tester) async {
    speechStop = Completer<Object?>();
    await start(tester, initialMode: SourceMode.mock);
    try {
      expect(painter(tester).mapped, hasLength(3));
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    } finally {
      speechStop!.complete(1);
      await tester.pump();
      await close(tester);
    }
  });

  testWidgets(
    'iPhone boots into the native camera and keeps mock mode available',
    (tester) async {
      await start(tester);
      expect(find.text('介面演示・模擬資料'), findsNothing);
      expect(find.byType(VisionPreview), findsOneWidget);
      expect(visionCalls, contains('startPreview'));
      expect(find.text('更新 FPS'), findsNothing);
      expect(find.textContaining('推理耗時'), findsNothing);
      expect(find.text('技術資料'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('vision-status-pill')),
        findsOneWidget,
      );
      final settingsSize = tester.getSize(
        find.byKey(const ValueKey<String>('vision-settings-button')),
      );
      expect(settingsSize.width, greaterThanOrEqualTo(56));
      expect(settingsSize.height, greaterThanOrEqualTo(56));
      expect(find.text('暫停辨識'), findsOneWidget);
      expect(find.byKey(const ValueKey('read-current-result')), findsNothing);
      expect(find.text('更多操作'), findsOneWidget);

      await openControls(tester);
      expect(find.text('更新 FPS'), findsOneWidget);
      expect(find.textContaining('推理耗時'), findsOneWidget);
      expect(find.text('技術資料'), findsOneWidget);
      final selector = tester.widget<SegmentedButton<SourceMode>>(
        find.byType(SegmentedButton<SourceMode>),
      );
      expect(selector.segments.first.enabled, isTrue);
      expect(find.text('相機辨識尚未支援'), findsNothing);
      expect(
        Localizations.localeOf(tester.element(find.byType(Scaffold).first))
            .toLanguageTag(),
        'zh-Hant-HK',
      );
      expect(find.text('模擬資料'), findsOneWidget);
      final startsBeforeClose = visionCalls
          .where((method) => method == 'startPreview')
          .length;
      await closeControls(tester);
      expect(find.byType(VisionPreview), findsOneWidget);
      expect(
        visionCalls.where((method) => method == 'startPreview').length,
        startsBeforeClose,
      );
      await close(tester);
    },
  );

  testWidgets('threshold and label controls affect the real overlay', (
    tester,
  ) async {
    await start(tester, initialMode: SourceMode.mock);
    expect(painter(tester).mapped, hasLength(3));
    await openControls(tester);
    await tester.ensureVisible(find.byTooltip('隱藏標籤'));
    await tester.tap(find.byTooltip('隱藏標籤'));
    await tester.pump();
    expect(painter(tester).showLabels, isFalse);
    tester
        .widget<Slider>(
          find.byKey(const ValueKey<String>('detection-threshold')),
        )
        .onChanged!(0.95);
    await tester.pump(const Duration(milliseconds: 240));
    expect(painter(tester).mapped, isEmpty);
    await closeControls(tester);
    expect(painter(tester).showLabels, isFalse);
    await close(tester);
  });

  testWidgets('speech threshold changes announcements without hiding boxes', (
    tester,
  ) async {
    final settings = AppSettings.memory();
    await settings.setSpeakThreshold(0.95);
    await start(tester, initialMode: SourceMode.mock, settings: settings);
    await openControls(tester);
    final slider = find.byKey(const ValueKey<String>('speech-threshold'));
    await tester.ensureVisible(slider);
    tester.widget<Slider>(slider).onChanged!(0.95);
    await tester.pump();
    speechCalls.clear();
    await tester.pump(const Duration(seconds: 6));
    expect(settings.speakThreshold, 0.95);
    expect(painter(tester).mapped, hasLength(3));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    tester.widget<Slider>(slider).onChanged!(0.30);
    await closeControls(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
    await close(tester);
  });

  testWidgets('speech switch stops speech and disables future announcements', (
    tester,
  ) async {
    await start(tester, initialMode: SourceMode.mock);
    expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
    speechCalls.clear();
    await openControls(tester);
    await tester.ensureVisible(find.byTooltip('關閉播報'));
    await tester.tap(find.byTooltip('關閉播報'));
    await tester.pump();
    expect(speechCalls.where((c) => c.method == 'stop'), isNotEmpty);
    speechCalls.clear();
    await tester.pump(const Duration(seconds: 6));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await close(tester);
  });

  testWidgets(
    'background stops recognition and foreground automatically resumes',
    (tester) async {
      await start(tester, initialMode: SourceMode.mock);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      tester.binding.scheduleForcedFrame();
      await tester.pump();
      expect(find.textContaining('已暫停'), findsWidgets);
      expect(speechCalls.where((c) => c.method == 'stop'), isNotEmpty);
      speechCalls.clear();
      await tester.pump(const Duration(seconds: 6));
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      expect(painter(tester).mapped, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await flushAsync(tester);
      await tester.pump(const Duration(milliseconds: 240));
      expect(painter(tester).mapped, hasLength(3));
      await close(tester);
    },
  );

  testWidgets(
    'speech failure cannot prevent the simulated scene from starting',
    (tester) async {
      failSpeechSetup = true;
      await start(tester, initialMode: SourceMode.mock);
      expect(painter(tester).mapped, hasLength(3));
      await openControls(tester);
      expect(find.textContaining('語音初始化失敗'), findsWidgets);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets(
    'non-Cantonese fallback remains visible after source initialization',
    (tester) async {
      speechLanguages = <String>['zh-TW'];
      await start(tester, initialMode: SourceMode.mock);
      await openControls(tester);
      expect(find.textContaining('目前使用 zh-TW，並非粵語'), findsWidgets);
      expect(painter(tester).mapped, hasLength(3));
      await close(tester);
    },
  );

  testWidgets(
    'slow speech initialization does not block demo or restart it in background',
    (tester) async {
      speechSetup = Completer<Object?>();
      await start(tester, initialMode: SourceMode.mock);
      expect(painter(tester).mapped, hasLength(3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      speechSetup!.complete(1);
      await tester.pump();
      // 背景不排程新畫面；強制繪製一次以檢查初始化完成後的狀態。
      tester.binding.scheduleForcedFrame();
      await tester.pump(const Duration(milliseconds: 240));
      expect(painter(tester).mapped, isEmpty);
      expect(find.textContaining('已暫停'), findsWidgets);
      await close(tester);
    },
  );

  testWidgets('Android still initializes the native camera path', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await start(tester);
    expect(visionCalls, contains('startPreview'));
    expect(find.text('介面演示・模擬資料'), findsNothing);
    await close(tester);
  });

  testWidgets(
    'small iPhone with larger text keeps controls usable without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await start(tester, initialMode: SourceMode.mock);
      expect(find.text('介面演示・模擬資料'), findsNothing);
      expect(tester.takeException(), isNull);
      await openControls(tester);
      await tester.ensureVisible(find.byTooltip('關閉播報'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('關閉播報'));
      await tester.pump();
      expect(find.byTooltip('開啟播報'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets(
    'small iPhone with larger text keeps native settings scrollable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      await start(tester, initialSection: AppSection.settings);
      expect(find.text('播報速度'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('開發測試'), 180);
      expect(find.text('未來功能'), findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets('task home is accessible and never starts camera', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final semantics = tester.ensureSemantics();

    await start(tester, initialSection: AppSection.home);
    expect(find.text('即時物件辨識'), findsOneWidget);
    expect(find.text('路線導航'), findsOneWidget);
    expect(find.text('AI智能助手'), findsOneWidget);
    expect(visionCalls, isEmpty);
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
    await capture(tester, 'task-home');
    await tester.tap(find.text('AI智能助手'));
    await tester.pumpAndSettle();
    expect(find.text('AI智能助手'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(visionCalls, isEmpty);
    await close(tester);
  });

  void questionFrame(
    double x, {
    int? observedAtMs,
    bool empty = false,
    bool bothObserved = false,
  }) {
    ServicesBinding.instance.channelBuffers.push(
      'hk.pathguide/vision/frame',
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...modelMetadata(
          observed: bothObserved && y26HasAux(loadedModels.lastOrNull)
              ? y26DualIds
              : null,
        ),
        'detections': [
          if (!empty)
            {'id': 7, 'score': .95, 'cx': x, 'cy': .5, 'w': .1, 'h': .2},
        ],
        'frameWidth': 1280,
        'frameHeight': 720,
        // Native model frames must carry fresh evidence time (R7).
        'observedAtMs': observedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      }),
      (_) {},
    );
  }

  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      testWidgets(
        'Build63 V1 actual live camera controls, labels and question (en=$english compact=$compact)',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = compact
                ? const Size(320, 568)
                : const Size(430, 932);
            tester.platformDispatcher.textScaleFactorTestValue = compact
                ? 2
                : 1;
            addTearDown(tester.view.reset);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final settings = AppSettings.memory(
              language: english ? AppLanguage.english : AppLanguage.chinese,
            );
            await start(
              tester,
              initialSection: AppSection.explore,
              settings: settings,
            );
            questionFrame(.15);
            await flushAsync(tester);
            final label = english ? 'AI Assistant' : 'AI 助手';
            expect(find.bySemanticsLabel(label), findsOneWidget);
            final ask = find.byTooltip(label).hitTestable();
            expect(ask, findsOneWidget);
            if (!const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED')) {
              final sceneLabel = english
                  ? 'Scene descriptions unavailable'
                  : '場景描述未啟用';
              final disabled = tester.getSemantics(
                find.bySemanticsLabel(sceneLabel),
              );
              expect(
                disabled.getSemanticsData().hint,
                contains(english ? 'not enabled' : '未啟用'),
              );
              expect(
                tester
                    .widget<GuideRoundAction>(
                      find.byKey(const ValueKey('live-scene-auto')),
                    )
                    .onPressed,
                isNull,
              );
            }
            expect(tester.takeException(), isNull);
            await capture(
              tester,
              'g63-v1-live-${english ? "en" : "zh"}-${compact ? "compact" : "normal"}',
            );
            await tester.tap(ask);
            await flushAsync(tester);
            await tester.pumpAndSettle();
            expect(find.byKey(const ValueKey('chat-camera')), findsOneWidget);
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
            await flushAsync(tester);
            questionFrame(.15);
            await flushAsync(tester);
            await tester.tap(
              find.byKey(const ValueKey('vision-settings-button')),
            );
            await tester.pumpAndSettle();
            final question = english ? 'Ask about the view' : '問目前畫面';
            expect(find.bySemanticsLabel(question), findsOneWidget);
            await tester.tap(find.byKey(const ValueKey('ask-recognition')));
            await tester.pumpAndSettle();
            expect(find.widgetWithText(AlertDialog, question), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byTooltip(label).hitTestable(), findsOneWidget);
            await close(tester);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }

  testWidgets(
    'AI shortcut refuses an unconfirmed camera release even on retry',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      failRelease = true;
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('AI 助手'));
        await flushAsync(tester);
        await tester.pumpAndSettle();
        expect(visionCalls, contains('release'));
        expect(find.byKey(const ValueKey('chat-camera')), findsNothing);
        expect(find.text('未能暫停辨識，請返回首頁再試。'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      await close(tester);
    },
  );

  testWidgets('AI shortcut keeps manually paused recognition paused', (
    tester,
  ) async {
    await start(tester, initialSection: AppSection.explore);
    await tester.tap(find.byTooltip('暫停辨識'));
    await flushAsync(tester);
    await tester.pumpAndSettle();
    final before = visionCalls.where((c) => c == 'loadModel').length;
    await tester.tap(find.byTooltip('AI 助手'));
    await flushAsync(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-camera')), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await flushAsync(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('繼續辨識'), findsOneWidget);
    expect(visionCalls.where((c) => c == 'loadModel').length, before);
    await close(tester);
  });

  testWidgets(
    'current runtime mode and only its fresh result appear on the shared Flutter recognition screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 932);
      addTearDown(tester.view.reset);
      await start(tester, initialSection: AppSection.explore);
      // Drive the actual EventChannel, more-controls button, label painter
      // and semantics. These are native test inputs, not camera predictions.
      List<int> visibleIds() =>
          painter(tester).mapped.map((m) => m.detection.id).toList();
      Future<void> checkAsk(bool allowed) async {
        await tester.tap(find.byKey(const ValueKey('vision-settings-button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final ask = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('ask-recognition')),
        );
        expect(ask.onPressed != null, allowed);
        await closeControls(tester);
      }

      Future<void> publish(
        List<int> ids,
        List<int> observed, {
        bool statusOnly = false,
      }) async {
        ServicesBinding.instance.channelBuffers.push(
          'hk.pathguide/vision/frame',
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...modelMetadata(observed: observed),
            if (statusOnly) 'modelStatusOnly': true,
            'frameWidth': 1280,
            'frameHeight': 720,
            'detections': [
              for (final id in ids)
                {
                  'id': id,
                  'score': .95,
                  'cx': .85,
                  'cy': .5,
                  'w': .15,
                  'h': .2,
                },
            ],
          }),
          (_) {},
        );
        await flushAsync(tester);
      }

      questionFrame(.15);
      await flushAsync(tester);
      expect(find.text('${getModeNotice()} 辨識到：畫面左邊，垃圾桶'), findsOneWidget);
      if (dualModelTrialEnabled) {
        expect(y26HasAux(loadedModels.single), isTrue);
        await capture(tester, 'dual-recognition-active');
        await publish([57], y26AuxiliaryIds);
        expect(visibleIds(), [57]); // Normal 26n can identify cars.
        simulateRestricted = true;
        await publish([], const [], statusOnly: true);
        expect(
          visibleIds(),
          isEmpty,
        ); // Revoke last car, even before a new capture.
        await checkAsk(false);
        await publish([6, 11, 57], y26RestrictedAuxiliaryIds);
        expect(visibleIds(), [6, 11]);
        await checkAsk(true);
        questionFrame(.5);
        await flushAsync(tester);
        expect(find.text('$y26RestrictedNotice 辨識到：畫面中央，垃圾桶'), findsOneWidget);
        await capture(tester, 'dual-recognition-restricted');
        simulateRestricted = false;
      }
      simulatePrimaryOnly = true;
      await publish([7, 6], y26PrimaryIds);
      expect(find.text('$y26PrimaryNotice 辨識到：畫面右邊，垃圾桶'), findsOneWidget);
      expect(visibleIds(), [7]);
      await capture(tester, 'recognition-primary-only');
      simulatePaused = true;
      await publish([], const [], statusOnly: true);
      expect(find.textContaining(y26PausedNotice), findsWidgets);
      expect(find.textContaining('辨識到：畫面右邊，垃圾桶'), findsNothing);
      expect(visibleIds(), isEmpty);
      await checkAsk(false);

      simulatePaused = false;
      simulatePrimaryOnly = false;
      await publish([], const [], statusOnly: true);
      expect(visibleIds(), isEmpty);
      await checkAsk(false);
      if (dualModelTrialEnabled) {
        await publish([57], y26AuxiliaryIds);
        expect(visibleIds(), [57]);
      } else {
        await publish([8], y26PrimaryIds);
        expect(visibleIds(), [8]);
      }
      await checkAsk(true);
      await close(tester);
    },
  );

  testWidgets(
    'offline question uses latest frame, cancel ignores late transcript',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('hk.pathguide/menu');
      var result = Completer<Object?>();
      var cancelled = 0;
      final requests = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancelMenu') cancelled++;
        if (call.method == 'listenMenuQuery') {
          requests.add((call.arguments as Map)['allowNetwork']);
          return result.future;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await start(tester);
      questionFrame(.15);
      await flushAsync(tester);
      Future<void> ask() async {
        await openViewQuestion(tester);
        await tester.pumpAndSettle();
        speechCalls.clear();
        await tester.tap(find.text('粵語提問（離線）'));
        await tester.pump();
      }

      await ask();
      expect(requests, [false]);
      questionFrame(.85);
      await tester.pump();
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      result.complete({'outcome': 'finalText', 'text': '垃圾桶喺邊？'});
      await tester.pumpAndSettle();
      expect(
        speechCalls.lastWhere((c) => c.method == 'speak').arguments,
        '畫面右邊，垃圾桶',
      );
      expect(find.text('畫面右邊，垃圾桶'), findsOneWidget);
      questionFrame(.15);
      await flushAsync(tester);
      expect(find.text('畫面右邊，垃圾桶'), findsNothing);
      expect(find.text('${getModeNotice()} 辨識到：畫面左邊，垃圾桶'), findsOneWidget);
      result = Completer<Object?>();
      await ask();
      await tester.tap(find.text('停止收音'));
      await tester.pump();
      result.complete({'outcome': 'finalText', 'text': '垃圾桶喺邊？'});
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.text('右邊有咩？'));
      await tester.pumpAndSettle();
      expect(
        speechCalls.lastWhere((c) => c.method == 'speak').arguments,
        contains('辨識結果已過期'),
      );
      await close(tester);
    },
  );

  testWidgets(
    'voice denied leaves typed questions available and rejects unsupported requests',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('hk.pathguide/menu');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'speech_denied'),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await start(tester);
      questionFrame(.5);
      await flushAsync(tester);
      await openViewQuestion(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('粵語提問（離線）'));
      await tester.pumpAndSettle();
      expect(find.textContaining('請檢查權限'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '可以過馬路嗎？');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.textContaining('未能理解'), findsOneWidget);
      questionFrame(.5);
      await tester.pump();
      await tester.enterText(find.byType(TextField), '垃圾桶喺邊？');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(
        speechCalls.lastWhere((c) => c.method == 'speak').arguments,
        '畫面中央，垃圾桶',
      );
      await close(tester);
    },
  );

  const naturalQuestion = '唔該幫我睇吓左手邊有啲乜嘢';
  final unobservedInFrame = {
    'intent': 'objects',
    'labelId': dualModelTrialEnabled ? 6 : 8,
    'region': 'left',
  };
  const binInFrame = {'intent': 'objects', 'labelId': 7, 'region': 'left'};

  Future<void> enterNaturalQuestion(WidgetTester tester, String text) async {
    await flushAsync(tester);
    await openViewQuestion(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
  }

  Future<void> consentToQuestion(WidgetTester tester) async {
    final button = find.text('同意傳送問題文字');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Ask routes a natural text variant to a local YOLO answer after explicit consent',
    (tester) async {
      final questions = <String>[];
      await start(
        tester,
        questionInterpreter: (text, current) async {
          questions.add(text);
          expect(current(), isTrue);
          return binInFrame;
        },
      );
      questionFrame(.15, observedAtMs: DateTime.now().millisecondsSinceEpoch);
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      expect(questions, isEmpty);
      expect(find.text(naturalQuestion), findsOneWidget);
      final decline = find.text('取消傳送');
      await tester.ensureVisible(decline);
      await tester.tap(decline);
      await tester.pumpAndSettle();
      expect(questions, isEmpty);
      await tester.enterText(find.byType(TextField), '左手邊嗰度有冇垃圾桶呀');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      speechCalls.clear();
      await consentToQuestion(tester);
      expect(questions, ['左手邊嗰度有冇垃圾桶呀']);
      expect(
        speechCalls.where((c) => c.method == 'speak').map((c) => c.arguments),
        ['畫面左邊，垃圾桶'],
      );
      await close(tester);
    },
  );

  for (final (name, outcome, notice) in [
    ('ambiguity', const {'intent': 'clarify'}, '請講清楚'),
    ('unsupported', const {'intent': 'unsupported'}, '超出畫面物件'),
    (
      'illegal action',
      const {'intent': 'objects', 'labelId': 7, 'region': 'forward'},
      '暫時未能分析',
    ),
    ('denied', 'permission-denied', '暫時未能分析'),
    ('offline', 'unavailable', '暫時未能分析'),
    ('quota', 'resource-exhausted', '額度暫不可用'),
    ('deadline', 'deadline-exceeded', '暫時未能分析'),
  ]) {
    testWidgets('Ask handles $name and still allows the offline buttons', (
      tester,
    ) async {
      await start(
        tester,
        questionInterpreter: (text, current) async {
          if (outcome is String) {
            throw FirebaseFunctionsException(code: outcome, message: 'private');
          }
          return outcome;
        },
      );
      // This test isolates AI fallback. Supply both fresh observed groups
      // for an unrestricted "what's on my left?" question. A partial group
      // is checked separately below and cannot imply full coverage.
      questionFrame(
        .15,
        observedAtMs: DateTime.now().millisecondsSinceEpoch,
        bothObserved: true,
      );
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      speechCalls.clear();
      await consentToQuestion(tester);
      expect(find.textContaining(notice), findsOneWidget);
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      final offline = find.text('左邊有咩？');
      await tester.ensureVisible(offline);
      await tester.tap(offline);
      await tester.pumpAndSettle();
      expect(
        speechCalls.lastWhere((c) => c.method == 'speak').arguments,
        '畫面左邊，垃圾桶',
      );
      await close(tester);
    });
  }

  testWidgets(
    'offline general question requires full mode coverage from a fresh capture',
    (tester) async {
      await start(tester, initialSection: AppSection.explore);
      Future<void> askLeft(String expected) async {
        await openViewQuestion(tester);
        await tester.pumpAndSettle();
        speechCalls.clear();
        final offline = find.text('左邊有咩？');
        await tester.ensureVisible(offline);
        await tester.tap(offline);
        await tester.pumpAndSettle();
        expect(
          speechCalls.lastWhere((c) => c.method == 'speak').arguments,
          expected,
        );
      }

      const waiting = '兩個模型未有齊最新畫面結果，請保持手機穩定再試。';
      const bin = '畫面左邊，垃圾桶';
      questionFrame(.15);
      await flushAsync(tester);
      await askLeft(dualModelTrialEnabled ? waiting : bin);

      if (dualModelTrialEnabled) {
        // Newer than the already accepted capture, but itself past the
        // 850ms new-publication limit: it cannot upgrade observed coverage.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 950)),
        );
        questionFrame(
          .15,
          observedAtMs: DateTime.now().millisecondsSinceEpoch - 851,
          bothObserved: true,
        );
        await flushAsync(tester);
        await askLeft(waiting);
        questionFrame(.15, bothObserved: true);
        await flushAsync(tester);
        await askLeft(bin);
      }
      await close(tester);
    },
  );

  for (final action in ['cancel', 'turn and return', 'expire']) {
    testWidgets('Ask discards a reply arriving after $action', (tester) async {
      final pending = Completer<Object?>();
      bool Function()? isCurrent;
      await start(
        tester,
        questionInterpreter: (_, current) {
          isCurrent = current;
          return pending.future;
        },
      );
      final captured = DateTime.now().millisecondsSinceEpoch - 30;
      questionFrame(.15, observedAtMs: captured);
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      await consentToQuestion(tester);
      expect(isCurrent?.call(), isTrue);

      switch (action) {
        case 'cancel':
          await tester.tap(find.text('取消文字分析'));
          await tester.pump();
        case 'turn and return':
          questionFrame(.85, observedAtMs: captured + 1);
          await tester.pump();
          questionFrame(.15, observedAtMs: captured + 2);
          await tester.pump();
        case 'expire':
          await tester.pump(const Duration(seconds: 4));
      }
      expect(isCurrent?.call(), isFalse);
      speechCalls.clear();
      pending.complete(binInFrame);
      await tester.pumpAndSettle();
      expect(find.text('同意傳送問題文字'), findsNothing);
      final notice = action == 'cancel' ? '已取消分析' : '畫面已改變';
      expect(find.textContaining(notice), findsOneWidget);
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      await close(tester);
    });
  }

  testWidgets(
    'Ask requires fresh evidence and cannot turn an intent into an observed object',
    (tester) async {
      var calls = 0;
      await start(
        tester,
        questionInterpreter: (_, _) async {
          calls++;
          return unobservedInFrame;
        },
      );
      await openViewQuestion(tester);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      questionFrame(.15, empty: true);
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      await consentToQuestion(tester);
      expect(calls, 0);
      expect(find.textContaining('未有可核對嘅物件'), findsOneWidget);

      questionFrame(
        .15,
        observedAtMs: DateTime.now().millisecondsSinceEpoch,
        bothObserved: true,
      );
      await tester.pump();
      final ask = find.text('查詢');
      await tester.ensureVisible(ask);
      await tester.tap(ask);
      await tester.pumpAndSettle();
      speechCalls.clear();
      await consentToQuestion(tester);
      expect(calls, 1);
      expect(
        speechCalls.lastWhere((c) => c.method == 'speak').arguments,
        '暫未辨識到符合嘅物件，唔代表前面暢通。',
      );
      await close(tester);
    },
  );

  testWidgets(
    'Ask reports a changed view while waiting for native speech to stop',
    (tester) async {
      final pending = Completer<Object?>();
      await start(tester, questionInterpreter: (_, _) => pending.future);
      final captured = DateTime.now().millisecondsSinceEpoch - 30;
      questionFrame(.15, observedAtMs: captured);
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      await consentToQuestion(tester);
      speechCalls.clear();
      speechStop = Completer<Object?>();
      pending.complete(binInFrame);
      await tester.pumpAndSettle();
      expect(find.text('取消文字分析'), findsNothing);
      questionFrame(.85, observedAtMs: captured + 1);
      await tester.pump();
      final stopped = speechStop!;
      speechStop = null;
      stopped.complete(1);
      await tester.pumpAndSettle();
      final utterances = speechCalls
          .where((c) => c.method == 'speak')
          .map((c) => c.arguments);
      expect(utterances, contains(contains('畫面已改變')));
      expect(utterances, isNot(contains('畫面左邊，垃圾桶')));
      await close(tester);
    },
  );

  testWidgets(
    'Ask sends the verified AI-assisted answer once through VoiceOver',
    (tester) async {
      final messages = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
        message,
      ) async {
        messages.add(message);
        return null;
      });
      addTearDown(
        () => messenger.setMockDecodedMessageHandler(
          SystemChannels.accessibility,
          null,
        ),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            accessibleNavigation: true,
            supportsAnnounce: true,
          );
      await start(tester, questionInterpreter: (_, _) async => binInFrame);
      questionFrame(.15, observedAtMs: DateTime.now().millisecondsSinceEpoch);
      await tester.pump();
      await enterNaturalQuestion(tester, naturalQuestion);
      messages.clear();
      speechCalls.clear();
      await consentToQuestion(tester);
      final reports = messages.whereType<Map>().where(
        (message) =>
            message['type'] == 'announce' &&
            (message['data'] as Map)['message'] == '畫面左邊，垃圾桶',
      );
      expect(reports, hasLength(1));
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      await close(tester);
    },
  );

  testWidgets(
    'camera replay uses the current threshold and clears on restart',
    (tester) async {
      final settings = AppSettings.memory();
      await settings.setSpeakThreshold(.6);
      await settings.setFeedbackEnabled(true);
      await start(tester, settings: settings);
      ServicesBinding.instance.channelBuffers.push(
        'hk.pathguide/vision/frame',
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...modelMetadata(),
          'detections': [
            {'id': 7, 'score': .85, 'cx': .5, 'cy': .5, 'w': .2, 'h': .2},
          ],
          'frameWidth': 1280,
          'frameHeight': 720,
        }),
        (_) {},
      );
      await flushAsync(tester);
      expect(find.textContaining('垃圾桶'), findsWidgets);
      Future<void> replay(String expected) async {
        await openControls(tester);
        speechCalls.clear();
        await tester.tap(find.text('重聽目前辨識結果'));
        await flushAsync(tester);
        expect(
          speechCalls.lastWhere((c) => c.method == 'speak').arguments,
          expected,
        );
        await tester.pumpAndSettle();
      }

      await settings.setSpeakThreshold(.95);
      await replay('${getModeNotice()} 暫未辨識到支援的物件');
      expect(painter(tester).mapped, hasLength(1));
      await tester.tap(find.text('暫停辨識'));
      await flushAsync(tester);
      await settings.setSpeakThreshold(.6);
      await tester.tap(find.text('繼續辨識'));
      await flushAsync(tester);
      expect(painter(tester).mapped, isEmpty);
      await replay('暫時未有最新結果，請保持手機穩定再試。');
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(2));
      await close(tester);
    },
  );

  testWidgets(
    'native health issue clears old boxes; settled new images recover only while active',
    (tester) async {
      await start(tester);
      // Retain the original inter-capture intervals and stale/out-of-order cases.
      // Build76 used to deliver these captures 2.2 seconds late; new output
      // must be fresh on delivery, independently of the healthy-settling timer.
      final base = DateTime.now().millisecondsSinceEpoch + 2200;
      Future<void> frame(String health, int offset) async {
        final waitMs = base + offset - DateTime.now().millisecondsSinceEpoch;
        if (waitMs > 0) {
          await tester.runAsync(
            () => Future<void>.delayed(Duration(milliseconds: waitMs)),
          );
        }
        ServicesBinding.instance.channelBuffers.push(
          'hk.pathguide/vision/frame',
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...modelMetadata(),
            'observedAtMs': base + offset,
            'cameraHealth': health,
            'detections': [
              {'id': 7, 'score': .95, 'cx': .5, 'cy': .5, 'w': .2, 'h': .2},
            ],
            'frameWidth': 1280,
            'frameHeight': 720,
          }),
          (_) {},
        );
        await tester.pump();
        await flushAsync(tester);
      }

      await frame('clear', -2200);
      expect(painter(tester).mapped, hasLength(1));
      await frame('viewChanged', -2150);
      expect(painter(tester).mapped, isEmpty);
      expect(find.textContaining('鏡頭晃動'), findsNothing);
      await frame('clear', -2100);
      expect(
        painter(tester).mapped,
        hasLength(1),
      ); // no settling delay for healthy new view
      await frame('lowDetail', -2000);
      expect(painter(tester).mapped, isEmpty);
      expect(find.textContaining('畫面細節不足'), findsWidgets);
      await frame('lowDetail', -1300);
      await frame('clear', -1500); // stale callback
      expect(painter(tester).mapped, isEmpty);
      await frame('clear', -1100);
      expect(painter(tester).mapped, isEmpty);
      await frame('clear', -650);
      expect(painter(tester).mapped, hasLength(1));
      await frame('shake', -500);
      expect(painter(tester).mapped, isEmpty);
      await tester.tap(find.text('暫停辨識'));
      await flushAsync(tester);
      expect(find.text('繼續辨識'), findsOneWidget);
      // Camera start is not driven by the quality gate.
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      await close(tester);
    },
  );

  testWidgets(
    'silent camera withdraws old boxes and replay never reads the old object',
    (tester) async {
      await start(tester);
      Future<void> frame({int ageMs = 0}) async {
        ServicesBinding.instance.channelBuffers.push(
          'hk.pathguide/vision/frame',
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...modelMetadata(),
            'observedAtMs': DateTime.now().millisecondsSinceEpoch - ageMs,
            'detections': [
              {'id': 7, 'score': .95, 'cx': .5, 'cy': .5, 'w': .2, 'h': .2},
            ],
            'frameWidth': 1280,
            'frameHeight': 720,
          }),
          (_) {},
        );
        await tester.pump();
        await flushAsync(tester);
      }

      // A newly delivered result already older than 850ms is never published.
      await frame(ageMs: 2000);
      expect(painter(tester).mapped, isEmpty);
      await frame(ageMs: 400);
      expect(painter(tester).mapped, hasLength(1));
      // A displayed fresh frame still expires from capture, not delivery.
      await tester.pump(const Duration(seconds: 1));
      expect(painter(tester).mapped, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1650));
      expect(painter(tester).mapped, isEmpty);
      await frame(ageMs: 3500);
      expect(painter(tester).mapped, isEmpty);
      expect(find.textContaining('結果已過期'), findsOneWidget);
      await flushAsync(tester);
      expect(
        speechCalls.where(
          (c) =>
              c.method == 'speak' && c.arguments.toString().contains('結果已過期'),
        ),
        hasLength(1),
      );
      speechCalls.clear();
      await openControls(tester);
      await tester.tap(find.text('重聽目前辨識結果'));
      await flushAsync(tester);
      expect(
        speechCalls.where(
          (c) => c.method == 'speak' && c.arguments.toString().contains('垃圾桶'),
        ),
        isEmpty,
      );
      await frame();
      expect(painter(tester).mapped, hasLength(1));
      await close(tester);
    },
  );

  testWidgets('automatic entry stays compact and replay is optional', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await start(tester, initialMode: SourceMode.mock);
    expect(painter(tester).mapped, hasLength(3));
    expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
    expect(find.byKey(const ValueKey('read-current-result')), findsNothing);
    expect(
      speechCalls.where(
        (c) => c.method == 'speak' && c.arguments.toString().contains('行人'),
      ),
      isNotEmpty,
    );
    expect(find.text('辨識信心門檻'), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('recognition-preview'))).height,
      greaterThan(400),
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('current-result')),
              matching: find.byType(Text),
            ),
          )
          .data,
      startsWith('模擬結果：辨識到：'),
    );
    await capture(tester, 'recognition');
    await openControls(tester);
    await capture(tester, 'recognition-more');
    speechCalls.clear();
    await tester.tap(find.text('重聽目前辨識結果'));
    await flushAsync(tester);
    expect(
      speechCalls.lastWhere((c) => c.method == 'speak').arguments,
      startsWith('模擬結果：辨識到：'),
    );
    await tester.pumpAndSettle();
    expect(find.text('重聽目前辨識結果'), findsNothing);
    await tester.tap(find.text('暫停辨識'));
    await flushAsync(tester);
    expect(painter(tester).mapped, isEmpty);
    await openControls(tester);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('read-current-result')),
          )
          .onPressed,
      isNull,
    );
    await closeControls(tester);
    speechCalls.clear();
    await tester.pump(const Duration(seconds: 6));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await close(tester);
  });

  testWidgets('screen reader reads requested results without duplicate TTS', (
    tester,
  ) async {
    final messages = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
      message,
    ) async {
      messages.add(message);
      return null;
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    await start(tester, initialMode: SourceMode.mock, automatic: false);
    await tester.pump(const Duration(seconds: 6));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    messages.clear();
    await openControls(tester);
    await tester.tap(find.text('重聽目前辨識結果'));
    await flushAsync(tester);
    final announcements = messages.whereType<Map>().where(
      (m) => m['type'] == 'announce',
    );
    expect(announcements, hasLength(1));
    expect(
      (announcements.single['data'] as Map)['message'],
      startsWith('模擬結果：'),
    );
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    messages.clear();
    await tester.tap(find.text('問目前畫面'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('左邊有咩？'));
    await flushAsync(tester);
    expect(announcements, hasLength(1));
    expect(
      (announcements.single['data'] as Map)['message'],
      startsWith('模擬結果：'),
    );
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await close(tester);
  });

  testWidgets('screen reader automatically announces objects without TTS', (
    tester,
  ) async {
    final messages = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
      message,
    ) async {
      messages.add(message);
      return null;
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    await start(tester, initialMode: SourceMode.mock);
    expect(
      messages.whereType<Map>().where(
        (m) =>
            m['type'] == 'announce' &&
            (m['data'] as Map)['message'].toString().contains('行人'),
      ),
      isNotEmpty,
    );
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await close(tester);
  });

  testWidgets('enabling screen reader keeps automatic announcements enabled', (
    tester,
  ) async {
    await start(tester, initialMode: SourceMode.mock);
    expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
    speechCalls.clear();
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await openControls(tester);
    expect(find.byTooltip('關閉播報'), findsOneWidget);
    await close(tester);
  });

  testWidgets('settings modal suspends automatic environment speech', (
    tester,
  ) async {
    await start(tester, initialMode: SourceMode.mock);
    await openControls(tester);
    speechCalls.clear();
    await tester.pump(const Duration(seconds: 6));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await closeControls(tester);
    await tester.pump(const Duration(milliseconds: 240));
    expect(speechCalls.where((c) => c.method == 'speak'), isNotEmpty);
    await close(tester);
  });

  testWidgets(
    'S5 first permission cancellation resolves denied on foreground',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 932);
      addTearDown(tester.view.reset);
      pendingCamera = Completer<Object?>();
      cameraAuthorization = 'notDetermined';
      await start(tester, initialSection: AppSection.explore);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      pendingCamera!.complete(<String, Object>{
        'started': false,
        'error': '辨識已取消，請重新開始',
      });
      await flushAsync(tester);
      cameraAuthorization = 'denied';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushAsync(tester);
      expect(find.text('未有相機權限，請檢查設定'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recognition-camera-settings')).hitTestable(),
        findsOneWidget,
      );
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      expect(visionCalls.where((c) => c == 'loadModel'), isEmpty);
      expect(find.byType(VisionPreview), findsNothing);
      await capture(tester, 's5-first-denial');
      await close(tester);
    },
  );

  testWidgets(
    'S5 settings return rechecks denied then resumes only authorized',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      denyCamera = true;
      cameraAuthorization = 'denied';
      await start(tester, initialSection: AppSection.explore);
      final settings = find.byKey(
        const ValueKey('recognition-camera-settings'),
      );
      expect(settings.hitTestable(), findsOneWidget);
      await tester.tap(settings);
      await flushAsync(tester);
      expect(visionCalls.where((c) => c == 'openCameraSettings'), hasLength(1));
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushAsync(tester);
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      expect(find.text('未有相機權限，請檢查設定'), findsOneWidget);
      await capture(tester, 's5-compact-still-denied');
      await tester.tap(settings);
      await flushAsync(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      denyCamera = false;
      cameraAuthorization = 'authorized';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushAsync(tester);
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(2));
      expect(find.text('等候最新辨識畫面'), findsOneWidget);
      expect(settings, findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets('S5 camera startup failure without OS denial remains generic', (
    tester,
  ) async {
    pendingCamera = Completer<Object?>();
    await start(tester, initialSection: AppSection.explore);
    pendingCamera!.complete(<String, Object>{
      'started': false,
      'error': '等待相機權限或啟動逾時',
    });
    await flushAsync(tester);
    expect(find.text('物件辨識暫時不可用'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('recognition-camera-settings')),
      findsNothing,
    );
    expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
    await close(tester);
  });

  testWidgets(
    'S5 startup waits for permission even if frame stream fails first',
    (tester) async {
      pendingCamera = Completer<Object?>();
      cameraAuthorization = 'notDetermined';
      await start(tester, initialSection: AppSection.explore);
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      final releaseBefore = visionCalls.where((c) => c == 'release').length;
      ServicesBinding.instance.channelBuffers.push(
        'hk.pathguide/vision/frame',
        const StandardMethodCodec().encodeErrorEnvelope(
          code: 'camera_interrupted',
        ),
        (_) {},
      );
      await flushAsync(tester);
      expect(find.text('物件辨識暫時不可用'), findsNothing);
      expect(visionCalls.where((c) => c == 'release').length, releaseBefore);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      cameraAuthorization = 'denied';
      pendingCamera!.complete(<String, Object>{
        'started': false,
        'errorCode': 'camera_denied',
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushAsync(tester);
      expect(find.text('未有相機權限，請檢查設定'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recognition-camera-settings')).hitTestable(),
        findsOneWidget,
      );
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      expect(find.byType(VisionPreview), findsNothing);
      // Drain the deliberately injected pre-subscription test buffer.
      final buffers = ServicesBinding.instance.channelBuffers;
      final drained = Completer<void>();
      buffers.setListener('hk.pathguide/vision/frame', (_, callback) {
        callback(null);
        if (!drained.isCompleted) drained.complete();
      });
      await drained.future;
      buffers.clearListener('hk.pathguide/vision/frame');
      await close(tester);
    },
  );

  testWidgets(
    'S5 generic failure before system response corrects on foreground denial',
    (tester) async {
      pendingCamera = Completer<Object?>();
      cameraAuthorization = 'notDetermined';
      await start(tester, initialSection: AppSection.explore);
      pendingCamera!.complete(<String, Object>{
        'started': false,
        'error': '辨識已取消，請重新開始',
      });
      await flushAsync(tester);
      expect(find.text('物件辨識暫時不可用'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      cameraAuthorization = 'denied';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await flushAsync(tester);
      expect(find.text('未有相機權限，請檢查設定'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recognition-camera-settings')).hitTestable(),
        findsOneWidget,
      );
      expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
      expect(find.byType(VisionPreview), findsNothing);
      await close(tester);
    },
  );

  testWidgets('camera permission failure exposes explicit retry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(tester.view.reset);
    denyCamera = true;
    await start(tester, initialSection: AppSection.explore);
    expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
    expect(find.text('重新嘗試'), findsOneWidget);
    expect(find.text('未有相機權限，請檢查設定'), findsOneWidget);
    await capture(tester, 'u2-standalone-permission');
    expect(find.byType(VisionPreview), findsNothing);
    expect(
      speechCalls.where(
        (c) => c.method == 'speak' && c.arguments.toString().contains('檢查相機權限'),
      ),
      hasLength(1),
    );
    denyCamera = false;
    delayedRetryManifest = true;
    expect(visionListeners, 0);
    await tester.tap(find.text('重新嘗試'));
    await waitForCameraRetryReady(tester);
    expect(visionCalls.where((c) => c == 'startPreview'), hasLength(2));
    expect(find.text('等候最新辨識畫面'), findsOneWidget);
    await capture(tester, 'u2-standalone-waiting');
    expect(find.text('暫停辨識'), findsOneWidget);
    await close(tester);
  });

  testWidgets(
    'VoiceOver hears permission denial and stream loss once without duplicate TTS',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            accessibleNavigation: true,
            supportsAnnounce: true,
          );
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      denyCamera = true;
      await start(tester, initialSection: AppSection.explore);
      expect(
        tester.takeAnnouncements().where((a) => a.message.contains('檢查相機權限')),
        hasLength(1),
      );
      denyCamera = false;
      delayedRetryManifest = true;
      expect(visionListeners, 0);
      await tester.tap(find.text('重新嘗試'));
      await waitForCameraRetryReady(tester);
      expect(
        tester.takeAnnouncements().where((a) => a.message.contains('檢查相機權限')),
        isEmpty,
      );
      // The simulated stream failure must be sent to the subscribed screen.
      expect(visionListeners, 1);
      ServicesBinding.instance.channelBuffers.push(
        'hk.pathguide/vision/frame',
        const StandardMethodCodec().encodeErrorEnvelope(
          code: 'stream_lost',
          message: 'internal detail',
        ),
        (_) {},
      );
      await flushAsync(tester);
      expect(tester.takeAnnouncements().single.message, '辨識已中斷，請按「重新嘗試」。');
      expect(find.textContaining('檢查相機權限'), findsNothing);
      expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
      await close(tester);
    },
  );

  testWidgets('pausing during native startup discards the delayed result', (
    tester,
  ) async {
    pendingCamera = Completer<Object?>();
    await start(tester);
    await tester.tap(find.text('暫停辨識'));
    pendingCamera!.complete(<String, Object>{'started': true});
    await flushAsync(tester);
    await flushAsync(tester);
    expect(find.text('繼續辨識'), findsOneWidget);
    expect(find.byType(VisionPreview), findsNothing);
    expect(visionCalls, contains('release'));
    expect(speechCalls.where((c) => c.method == 'speak'), isEmpty);
    await close(tester);
  });

  testWidgets('manual pause remains paused after interruption', (tester) async {
    await start(tester, initialMode: SourceMode.mock);
    await tester.tap(find.text('暫停辨識'));
    await flushAsync(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await flushAsync(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(painter(tester).mapped, isEmpty);
    expect(find.text('繼續辨識'), findsOneWidget);
    await tester.tap(find.text('繼續辨識'));
    await flushAsync(tester);
    await tester.pump(const Duration(milliseconds: 240));
    expect(painter(tester).mapped, hasLength(3));
    await close(tester);
  });

  testWidgets('permission dialog returns to the same pending startup', (
    tester,
  ) async {
    pendingCamera = Completer<Object?>();
    await start(tester);
    expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    pendingCamera!.complete(<String, Object>{'started': true});
    await flushAsync(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await flushAsync(tester);
    expect(visionCalls.where((c) => c == 'startPreview'), hasLength(1));
    expect(find.text('暫停辨識'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('recognition controls have labels and minimum touch targets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final semantics = tester.ensureSemantics();
    await start(tester, initialMode: SourceMode.mock);
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await openControls(tester);
    expect(find.byTooltip('關閉更多操作'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('read-current-result'))).height,
      greaterThanOrEqualTo(56),
    );
    semantics.dispose();
    await close(tester);
  });

  testWidgets(
    'two times text retains fixed task controls and scrollable teaching',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await start(
        tester,
        initialMode: SourceMode.mock,
        initialSection: AppSection.explore,
      );
      for (final key in ['recognition-start-pause', 'vision-settings-button']) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.width, greaterThanOrEqualTo(56));
        expect(size.height, greaterThanOrEqualTo(56));
      }
      await capture(tester, 'recognition-large-text');
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('返回首頁'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('設定與使用教學'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('使用教學'));
      await tester.tap(find.text('使用教學'));
      await tester.pumpAndSettle();
      expect(find.text('關閉教學'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'usage-guide-large-text');
      await tester.tap(find.text('關閉教學'));
      await tester.pumpAndSettle();
      await close(tester);
    },
  );
  // Production camera surface with a successful native-frame fixture.
  // Keep both reader lanes distinct and verify the real pause/resume controls.
  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      for (final large in [false, true]) {
        for (final reader in [false, true]) {
          final tag =
              '${english ? 'en' : 'zh'}-${compact ? 320 : 430}-${large ? 2 : 1}-ax$reader';
          testWidgets('G75 successful camera recognition controls $tag', (
            tester,
          ) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = compact
                ? const Size(320, 568)
                : const Size(430, 932);
            tester.platformDispatcher.textScaleFactorTestValue = large ? 2 : 1;
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                FakeAccessibilityFeatures(
                  accessibleNavigation: reader,
                  supportsAnnounce: reader,
                );
            addTearDown(tester.view.reset);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
            final sem = tester.ensureSemantics();
            final settings = AppSettings.memory(
              language: english ? AppLanguage.english : AppLanguage.chinese,
            );
            addTearDown(settings.dispose);
            speechLanguages.add('en-US');
            try {
              await start(
                tester,
                initialSection: AppSection.explore,
                settings: settings,
              );
              for (var i = 0; i < 150 && visionListeners != 1; i++) {
                await flushAsync(tester);
              }
              expect(visionCalls, contains('startPreview'));
              expect(visionListeners, 1);
              expect(find.byType(VisionPreview), findsOneWidget);
              questionFrame(.5);
              await tester.pump();
              await flushAsync(tester);
              expect(painter(tester).mapped, hasLength(1));
              final pause = find.byKey(
                const ValueKey('recognition-start-pause'),
              );
              final ask = find.byKey(const ValueKey('guide-ai-assistant'));
              final more = find.byKey(const ValueKey('vision-settings-button'));
              for (final f in [pause, ask, more]) {
                expect(f.hitTestable(), findsOneWidget);
                expect(
                  tester.getSize(f).shortestSide,
                  greaterThanOrEqualTo(48),
                );
                expect(
                  tester
                      .getSemantics(f)
                      .getSemanticsData()
                      .hasAction(ui.SemanticsAction.tap),
                  isTrue,
                );
              }
              expect(
                tester.getSemantics(pause).getSemanticsData().label,
                contains(english ? 'Pause recognition' : '暫停辨識'),
              );
              // A detection label can be painted underneath the status text.
              // Its safety and readability must not depend on the camera scene.
              final panel = find.byKey(
                const ValueKey('recognition-guidance-panel'),
              );
              expect(panel, findsOneWidget);
              final decoration =
                  tester.widget<DecoratedBox>(panel).decoration
                      as BoxDecoration;
              expect(decoration.color, AppColors.background);
              expect(
                find.descendant(
                  of: panel,
                  matching: find.byKey(const ValueKey('current-result')),
                ),
                findsOneWidget,
              );
              await capture(tester, 'g75-recognition-active-$tag');
              await tester.tap(pause);
              await tester.pump(const Duration(milliseconds: 400));
              await flushAsync(tester);
              expect(visionListeners, 0);
              expect(
                tester.getSemantics(pause).getSemanticsData().label,
                contains(english ? 'Resume recognition' : '繼續辨識'),
              );
              await capture(tester, 'g75-recognition-paused-$tag');
              await tester.tap(pause);
              await tester.pump();
              for (var i = 0; i < 150 && visionListeners != 1; i++) {
                await flushAsync(tester);
              }
              expect(visionListeners, 1);
              expect(tester.takeException(), isNull);
            } finally {
              await close(tester);
              sem.dispose();
            }
          });
        }
      }
    }
  }

  for (final (compact, english) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'H5 actual primary recognition settings accessible ($compact,$english)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        tester.platformDispatcher.textScaleFactorTestValue = compact ? 2 : 1;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        String tr(String zh, String en) => english ? en : zh;
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        final variant =
            "${english ? 'en' : 'zh'}-${compact ? 'compact-320x568-2x' : 'normal-430x932-1x'}";
        await start(
          tester,
          initialSection: AppSection.explore,
          settings: settings,
        );
        final ax = tester.ensureSemantics();
        try {
          questionFrame(.25);
          await flushAsync(tester);
          final action = find.byTooltip(tr('辨識設定', 'Recognition settings'));
          expect(action.hitTestable(), findsOneWidget);
          await capture(tester, 'h5-standalone-$variant');
          final before = List<String>.of(visionCalls);
          await tester.tap(action);
          await tester.pumpAndSettle();
          final done = find.byKey(const ValueKey('runtime-recognition-done'));
          expect(done.hitTestable(), findsOneWidget);
          Future<void> change(String key, String label) async {
            await h5RevealSwitch(tester, key);
            tester.semantics.tap(
              find.semantics.byPredicate(
                (node) =>
                    node.label.startsWith(label) &&
                    node.getSemanticsData().hasAction(ui.SemanticsAction.tap),
              ),
            );
            await tester.pumpAndSettle();
          }

          Future<void> reopen() async {
            await tester.tap(done);
            await tester.pumpAndSettle();
            await tester.tap(action);
            await tester.pumpAndSettle();
          }

          final blocked = find.byKey(const ValueKey('runtime-speech-blocked'));
          Future<void> checkReason(String text) async {
            if (blocked.evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                blocked,
                140,
                scrollable: find
                    .descendant(
                      of: find.byType(BottomSheet),
                      matching: find.byType(Scrollable),
                    )
                    .first,
                maxScrolls: 100,
              );
            }
            await tester.ensureVisible(blocked);
            await tester.pumpAndSettle();
            expect(tester.getSemantics(blocked).label, text);
          }

          expect(
            find.text(tr('今次自動播報', 'Automatic speech this session')),
            findsOneWidget,
          );
          expect(blocked, findsNothing);
          await capture(tester, 'b63-standalone-settings-$variant');
          await change(
            'runtime-session-speech',
            tr('今次自動播報', 'Automatic speech this session'),
          );
          expect(settings.objectSpeech, isTrue);
          await checkReason(
            tr(
              '今次自動播報已關閉。要喺今次聽物件名稱，請開返今次自動播報。',
              'Automatic speech is off for this session. Turn it on to hear object names now.',
            ),
          );
          await reopen();
          await change(
            'runtime-object-speech',
            tr('所有行程：播報物件名稱', 'Speak object names across sessions'),
          );
          expect(settings.objectSpeech, isFalse);
          await checkReason(
            tr(
              '今次自動播報同所有行程嘅物件播報都已關閉。想聽物件名稱，要開返兩項。',
              'Both speech switches are off. Turn on both to hear object names.',
            ),
          );
          await capture(tester, 'b63-standalone-both-off-$variant');
          await reopen();
          await change(
            'runtime-session-speech',
            tr('今次自動播報', 'Automatic speech this session'),
          );
          expect(settings.objectSpeech, isFalse);
          await checkReason(
            tr(
              '所有行程嘅物件播報已關閉。要聽物件名稱，請開返物件播報。',
              'Object speech is off across sessions. Turn on object speech to hear object names.',
            ),
          );
          await reopen();
          await change(
            'runtime-object-speech',
            tr('所有行程：播報物件名稱', 'Speak object names across sessions'),
          );
          expect(blocked, findsNothing);
          final labels = find.text(tr('顯示物件標籤', 'Show object labels'));
          if (labels.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              labels,
              140,
              scrollable: find
                  .descendant(
                    of: find.byType(BottomSheet),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          }
          await tester.ensureVisible(labels);
          expect(labels, findsOneWidget);
          expect(done.hitTestable(), findsOneWidget);
          await tester.tap(done);
          await tester.pumpAndSettle();
          expect(visionCalls.take(before.length), orderedEquals(before));
          expect(visionCalls.skip(before.length), everyElement('status'));
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          await close(tester);
        } finally {
          ax.dispose();
        }
      },
    );
  }
}
