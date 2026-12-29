import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show analyzeReply, photoReply, waitFor;
import 'route_camera_fixture.dart';
import 'recognition_session_test.dart' as vision;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

typedef _Photo = ({
  int feature,
  int steps,
  bool still,
  bool wrongLayout,
  int? rival,
  List<String> signs,
});

/// The same real guidance page, encrypted map, camera lease and native
/// comparison protocol as a live trip. Only the platform evidence is synthetic.
class IndoorSafetyUi {
  IndoorSafetyUi(
    this.t, {
    required this.english,
    required this.compact,
    bool? large,
  }) : large = large ?? compact;
  final WidgetTester t;
  final bool english, compact, large;
  String get layout =>
      '${english ? "en" : "zh"}-${compact ? 320 : 430}-${large ? "2x" : "1x"}';
  late final AppSettings settings;
  late final MallStore store;
  late final MallSavedMap saved;
  late final MallFork fork;
  late final RouteNativeFixture native;
  late MallShop shop;
  _Photo? _next;
  late _Photo _current;
  int sequence = 0, compared = 0, completed = 0;
  bool delayReplay = false;
  Future<void> Function()? beforeVoiceStop;
  Completer<void>? audioGate;
  final ax = <String>[], tts = <String>[];
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final alt = File('test/fixtures/route_camera/synthetic-detail-grid-alt.jpg')
      .readAsBytesSync();

  String l(String zh, String en) => english ? en : zh;
  GuideStatus get card => t.widget<GuideStatus>(
    find.byWidgetPredicate((w) => w is GuideStatus && w.navigationCard),
  );
  String get full => card.semanticMessage ?? card.message;
  bool get turn => [
    Icons.turn_left_rounded,
    Icons.turn_right_rounded,
    Icons.arrow_upward_rounded,
  ].contains(card.icon);

  void useReader(bool enabled) {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(
          accessibleNavigation: enabled,
          supportsAnnounce: true,
        );
  }

  Future<void> ready({
    bool lifts = false,
    bool reader = true,
    vision.Camera? detector,
    MallCamera Function()? createCamera,
    TestVault? vault,
    NavigatorObserver? observer,
  }) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    settings = AppSettings.memory(
      language: english ? AppLanguage.english : AppLanguage.chinese,
    );
    await settings.setNavigationRecognition(detector != null);
    if (detector != null) {
      await settings.setObjectSpeech(true);
    }
    addTearDown(settings.dispose);
    final temp = (await t.runAsync(
      () => Directory.systemTemp.createTemp('g75-mall-evidence-'),
    ))!;
    addTearDown(() => temp.delete(recursive: true));
    final fixture = lifts ? null : ReturnFixture();
    fork = fixture?.fork ?? MallFork();
    final data = (await t.runAsync(() async {
      final s = await MallStore.open(root: temp, vault: vault ?? TestVault());
      if (!lifts) return (s, await s.saveRecording(fork.recording));
      final upper = await recordLift(s, fork);
      final mid = MallRecording(
        id: upper.map.id,
        name: upper.map.name,
        floor: const MallFloor('upper', 'L7'),
        existing: upper,
      );
      mid.continueFrom(upper.map.lifts.values.single.exitId!);
      mid.beginSegment(MallDirection.left);
      mid.recordApproach(mallCapture(mid.id, 17));
      final wait = mid.finishSegment(
        name: 'East lobby',
        capture: mallCapture(mid.id, 18),
      );
      mid.recordLiftWait('East');
      final first = await s.saveRecording(mid);
      final top = MallRecording(
        id: first.map.id,
        name: first.map.name,
        floor: const MallFloor('top', 'L9'),
        existing: first,
      );
      top.recordStart(
        name: 'East exit',
        facing: 'atrium',
        capture: mallCapture(top.id, 19),
      );
      top.pairLift(wait.id, 'L9');
      top.beginSegment(MallDirection.straight);
      top.recordApproach(mallCapture(top.id, 25));
      top.finishSegment(
        name: 'Top shop door',
        capture: mallCapture(top.id, 26),
        door: const MallDoorDetails(name: 'Top Shop', side: MallSide.right),
      );
      return (s, await s.saveRecording(top));
    }))!;
    store = data.$1;
    saved = data.$2;
    shop = saved.map.search(lifts ? 'Top Shop' : '書店').single;
    if (!lifts) expect(mallHasReturnFrom(saved.map, shop.id), isTrue);
    native = RouteNativeFixture()
      ..changeCapture = (initial) {
        if (_next == null) return {'status': 'no_frame'};
        _current = _next!;
        _next = null;
        final frame = photoReply(
          initial,
          _current.wrongLayout ? alt : grid,
          ++sequence,
          steps: _current.steps,
        );
        final header = frame['header'] as Map;
        if (_current.still) {
          header['stationaryHostSeconds'] = 100.0 + sequence - .05;
        } else {
          header.remove('stationaryHostSeconds');
        }
        return frame;
      };
    native.attach();
    addTearDown(native.detach);
    final messenger = native.messenger;
    const landmarks = MethodChannel('hk.pathguide/route_landmark');
    messenger.setMockMethodCallHandler(landmarks, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      if (call.method == 'analyze') {
        return analyzeReply(
          args,
          Uint8List.fromList(utf8.encode('feature ${_current.feature}')),
          text: _current.signs,
        );
      }
      expect(call.method, 'compare');
      compared++;
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final r in (args['references'] as List).cast<Uint8List>())
            if (listEquals(r, args['query'] as Uint8List))
              2.0
            else if (_current.rival != null &&
                utf8.decode(r) == 'feature ${_current.rival}')
              3.0
            else
              20.0,
        ],
      };
    });
    const voice = MethodChannel('flutter_tts');
    messenger.setMockMethodCallHandler(voice, (call) async {
      if (call.method == 'stop' && beforeVoiceStop != null) {
        await beforeVoiceStop!();
      }
      if (delayReplay && call.method == 'setSharedInstance') {
        delayReplay = false;
        await (audioGate = Completer<void>()).future;
      }
      if (call.method == 'getLanguages') return ['zh-HK', 'en-US'];
      if (call.method == 'speak') {
        tts.add(call.arguments as String);
        scheduleMicrotask(
          () => messenger.handlePlatformMessage(
            voice.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('speak.onComplete'),
            ),
            (_) {},
          ),
        );
      }
      return 1;
    });
    messenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        if (message is Map && message['type'] == 'announce') {
          ax.add(message['data']['message'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      if (audioGate?.isCompleted == false) audioGate!.complete();
      messenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      );
      messenger.setMockMethodCallHandler(voice, null);
      messenger.setMockMethodCallHandler(landmarks, null);
      t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });
    useReader(reader);
    final theme = await g15CaptureTheme(t, measureRealLayout: true);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
    if (large) t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final camera = createCamera?.call();
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        navigatorObservers: [?observer],
        debugShowCheckedModeBanner: false,
        builder: (_, child) =>
            AppLanguageScope(language: settings.language, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => MallGuidancePage(
                      settings: settings,
                      sharedCamera: camera,
                      store: store,
                      saved: saved,
                      startId: fork.start.id,
                      shopId: shop.id,
                      previewBuilder: (_) =>
                          Image.memory(grid, fit: BoxFit.cover),
                      visionFactory: detector == null ? null : (_) => detector,
                      onFinished: () => completed++,
                    ),
                  ),
                ),
                child: const Text('fixture start'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('fixture start'));
    await waitFor(t, find.byType(GuideRouteHeading));
    await until(() => native.calls.contains('start'));
  }

  Future<void> until(bool Function() test) async {
    for (var i = 0; i < 300 && !test(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 3)),
      );
      await t.pump(const Duration(milliseconds: 15));
    }
    expect(test(), isTrue, reason: 'A real native/UI receipt must arrive');
  }

  Future<void> frame(
    int feature, {
    int steps = 0,
    bool still = true,
    bool wrongLayout = false,
    int? rival,
    List<String> signs = const [],
  }) async {
    final expected = compared + 1;
    _next = (
      feature: feature,
      steps: steps,
      still: still,
      wrongLayout: wrongLayout,
      rival: rival,
      signs: signs,
    );
    await t.pump(const Duration(milliseconds: 801));
    await until(() => compared == expected);
    for (var i = 0; i < 38; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> tapText(String text) async {
    final f = find.text(text);
    if (f.evaluate().isEmpty) {
      final sheet = find.byType(BottomSheet);
      final viewport = sheet.evaluate().isEmpty
          ? find.byType(Scrollable)
          : find.descendant(of: sheet, matching: find.byType(Scrollable));
      await t.scrollUntilVisible(
        f,
        100,
        scrollable: viewport.first,
        maxScrolls: 14,
      );
    }
    expect(f, findsOneWidget);
    await t.ensureVisible(f);
    await t.pump();
    expect(f.hitTestable(), findsOneWidget);
    await t.tap(f);
    await t.pump();
  }

  Future<void> tapTool(String tooltip) async {
    final f = find.byTooltip(tooltip);
    expect(f.hitTestable(), findsOneWidget);
    await t.tap(f);
    await t.pump();
  }

  Future<void> primaryVisible(String action, {required String evidence}) async {
    final primary = card.message;
    final fullMessage = full;
    expect(primary.toLowerCase(), contains(action.toLowerCase()));
    final cardText = find.descendant(
      of: find.byType(GuideStatus),
      matching: find.text(primary),
    );
    expect(cardText, findsOneWidget);
    final rich = find.descendant(of: cardText, matching: find.byType(RichText));
    final paragraph = t.renderObject<RenderParagraph>(rich);
    final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
    final viewport = t
        .getRect(find.byKey(const ValueKey('guide-camera-scroll')))
        .intersect(screen)
        .inflate(.5);
    expect(paragraph.didExceedMaxLines, isFalse);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: primary.length),
    );
    expect(boxes, isNotEmpty);
    for (final box in boxes) {
      final rect = Rect.fromPoints(
        paragraph.localToGlobal(box.toRect().topLeft),
        paragraph.localToGlobal(box.toRect().bottomRight),
      );
      expect(
        viewport.contains(rect.topLeft) && viewport.contains(rect.bottomRight),
        isTrue,
        reason:
            'Primary instruction outside viewport $layout: $primary, $rect, $viewport',
      );
    }
    final semantics = t.ensureSemantics();
    try {
      await t.pump();
      expect(
        t.getSemantics(cardText).getSemanticsData().label,
        contains(fullMessage),
      );
    } finally {
      semantics.dispose();
    }
    await captureG15(t, 'g75-indoor-$layout-$evidence');
  }

  Future<void> helpAndResume({required int steps}) async {
    final starts = native.calls.where((c) => c == 'start').length;
    await tapTool(l('暫停導航並求助', 'Pause guidance and get help'));
    await waitFor(t, find.byType(AlertDialog));
    expect(
      find.text(l('求助，導航已暫停', 'Get help. Guidance paused.')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('navigation-call-contact')), findsNothing);
    await captureG15(t, 'g75-indoor-$layout-help');
    await tapText(l('關閉求助', 'Close help'));
    await t.pumpAndSettle();
    noArrival();
    expect(native.calls.where((c) => c == 'start').length, starts);
    await tapText(l('重新定位並繼續', 'Recheck position and resume'));
    await until(
      () => native.calls.where((c) => c == 'start').length == starts + 1,
    );
    await waitFor(t, find.byType(GuideRouteHeading));
    await frame(6, steps: steps, signs: ['L9']);
    noArrival();
    await frame(6, steps: steps);
    noArrival();
    await frame(6, steps: steps);
    noArrival();
    await frame(6, steps: steps, signs: ['G/F']);
    noArrival();
    await frame(6, steps: steps);
    await arrival();
  }

  Future<void> toFork() async {
    await frame(1);
    await frame(1);
    await frame(2, steps: 3, still: false);
    await frame(3, steps: 6, still: false);
    expect(turn, isTrue);
  }

  Future<void> atDoor() async {
    await toFork();
    await primaryVisible(l('右轉', 'Turn right'), evidence: 'door-turn');
    await frame(5, steps: 9, still: false);
    expect(
      full,
      contains(l('沿已錄通道繼續行', 'Continue along the recorded passage')),
    );
    await frame(5, steps: 9);
    await frame(5, steps: 9);
    await primaryVisible(
      l('繼續行', 'Continue along the recorded passage'),
      evidence: 'door-following',
    );
    expect(
      full,
      contains(l('沿已錄通道繼續行', 'Continue along the recorded passage')),
    );
    await frame(6, steps: 12);
    noArrival();
    await frame(6, steps: 12);
    await arrival();
  }

  String get arrivalWords => l('門喺右邊', 'recorded entrance for 書店');
  String get finish => l('完成導航', 'Finish guidance');
  String get returnTrip => l('開始回程', 'Start return trip');
  String get repeatArrival => l('重聽位置', 'Repeat current location');
  Future<void> arrival() async {
    expect(find.textContaining(arrivalWords), findsOneWidget);
    expect(find.text(finish), findsOneWidget);
    expect(find.text(returnTrip), findsOneWidget);
    expect(find.text(finish).hitTestable(), findsOneWidget);
    expect(find.text(returnTrip).hitTestable(), findsOneWidget);
    await captureG15(t, 'g75-indoor-$layout-arrival');
    final replay = find.text(repeatArrival);
    if (replay.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        replay,
        90,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 10,
      );
    }
    await t.ensureVisible(replay);
    await t.pump();
    expect(replay.hitTestable(), findsOneWidget);
  }

  void noArrival() {
    expect(find.textContaining(arrivalWords), findsNothing);
    expect(find.text(finish), findsNothing);
    expect(find.text(returnTrip), findsNothing);
    expect(find.text(repeatArrival), findsNothing);
    expect(find.text(l('再確認入口', 'Check entrance again')), findsNothing);
    expect(completed, 0);
    expect(find.byType(MallReturnPage), findsNothing);
  }

  Future<void> close() async {
    if (audioGate?.isCompleted == false) audioGate!.complete();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    expect(t.takeException(), isNull);
  }
}

// Reuse the same encrypted-store, camera and submission fixtures across builds.
final mallSafetyUiFixture = IndoorSafetyUi.new;

void main() {
  for (final expired in [false, true]) {
    for (final switchReader in [false, true]) {
      testWidgets(
        'G75 actual indoor object publication after delayed native preparation expired=$expired reader=$switchReader',
        (t) async {
          final detector = vision.Camera()
            ..ready.complete(
              const VisionSourceStatus(ok: true, message: 'ready'),
            );
          addTearDown(detector.events.close);
          final h = IndoorSafetyUi(t, english: false, compact: false);
          await h.ready(reader: false, detector: detector);
          try {
            await h.toFork();
            await h.until(() => h.tts.any((s) => s.contains('喺呢度右轉')));
            // Freeze the old object producer during real native audio
            // preparation. Its age advances on the wall clock independently
            // of the widget timer. The current route itself remains live.
            await t.pump();
            h.tts.clear();
            h.ax.clear();
            h.delayReplay = true;
            detector.events.add(
              VisionFrame(
                detections: const [
                  Detection(id: 7, score: .97, cx: .5, cy: .5, w: .1, h: .1),
                ],
                inferenceMs: 1,
                frameWidth: 640,
                frameHeight: 480,
                cameraHealth: CameraViewIssue.clear,
                observedAtMs: DateTime.now().millisecondsSinceEpoch - 2000,
              ),
            );
            await h.until(() => h.audioGate != null);
            expect(h.turn, isTrue);
            if (switchReader) {
              h.useReader(true);
              await t.pump();
            }
            if (expired) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 1200)),
              );
            }
            h.audioGate!.complete();
            // Drain only immediate native work. Do not advance the widget
            // timer to the freshness callback: the producer receipt alone
            // must refuse a wall-clock-expired submission.
            for (var n = 0; n < 35; n++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 2)),
              );
              await t.pump();
            }
            expect(
              h.turn,
              isTrue,
              reason: 'route pose is unchanged in this probe',
            );
            final native = h.tts.where((s) => s.contains('垃圾桶')).toList();
            final reader = h.ax.where((s) => s.contains('垃圾桶')).toList();
            expect(native, hasLength(!expired && !switchReader ? 1 : 0));
            expect(reader, hasLength(!expired && switchReader ? 1 : 0));
          } finally {
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final english in [false, true]) {
    for (final config in [
      (false, false),
      (false, true),
      (true, false),
      (true, true),
    ]) {
      final (compact, large) = config;
      testWidgets(
        'G75 door contradiction and complete/return en=$english narrow=$compact large=$large',
        (t) async {
          final h = IndoorSafetyUi(
            t,
            english: english,
            compact: compact,
            large: large,
          );
          await h.ready();
          try {
            await h.atDoor();
            h.ax.clear();
            await h.frame(999, steps: 12, signs: ['L9']);
            h.noArrival();
            expect(h.turn, isFalse);
            await h.primaryVisible(h.l('停低', 'Stop'), evidence: 'door-stop');
            expect(
              h.full,
              contains(h.l('樓層牌同記錄唔一致', 'floor sign does not match')),
            );
            await h.tapTool(h.l('重聽目前狀態', 'Repeat current status'));
            await h.until(
              () => h.ax.any((s) => s.contains(h.l('請停低', 'Stop'))),
            );
            expect(h.ax.any((s) => s.contains(h.arrivalWords)), isFalse);
            // Actual user-facing More -> Recheck control must retain the target
            // and wait rather than assume the previous arrival remains valid.
            await h.tapTool(h.l('更多操作', 'More actions'));
            await waitFor(t, find.byType(BottomSheet));
            await h.tapText(h.l('重新確認位置', 'Recheck my location'));
            await t.pumpAndSettle();
            h.noArrival();
            await h.frame(6, steps: 12, signs: ['L9']);
            h.noArrival();
            await h.frame(6, steps: 12);
            h.noArrival();
            await h.frame(6, steps: 12);
            h.noArrival();
            await h.frame(6, steps: 12, signs: ['G/F']);
            h.noArrival();
            await h.frame(6, steps: 12);
            await h.arrival();
            // Recheck with VoiceOver off too. A different genuine position
            // or walking away invalidates the newly proven arrival.
            h.useReader(false);
            await t.pump();
            h.tts.clear();
            if (english) {
              await h.frame(8, steps: 15, still: false);
            } else {
              await h.frame(999, steps: 15, still: false);
            }
            h.noArrival();
            await h.until(
              () => h.tts.any(
                (s) => s.contains(h.l('方向提示已暫停', 'Directions paused')),
              ),
            );
            expect(h.tts.any((s) => s.contains(h.arrivalWords)), isFalse);
            await h.primaryVisible(
              h.l(
                compact && large ? '停低' : '企定',
                compact && large ? 'Stop' : 'Stand still',
              ),
              evidence: 'door-lost-tts',
            );
            // Actual Help pauses the same camera and cannot restore arrival.
            // Closing it is not resume permission; independently recheck.
            await h.helpAndResume(steps: 15);
            if (english) {
              await h.tapText(h.returnTrip);
              await waitFor(t, find.byType(MallReturnPage));
              expect(h.completed, 0);
            } else {
              await h.tapText(h.finish);
              await h.until(() => h.completed == 1);
            }
          } finally {
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final switchToReader in [false, true]) {
    testWidgets(
      'G75 actual queued door replay is revoked before TTS/AX submission readerSwitch=$switchToReader',
      (t) async {
        final h = IndoorSafetyUi(t, english: false, compact: false);
        await h.ready(reader: false);
        try {
          await h.atDoor();
          await h.until(() => h.tts.any((s) => s.contains(h.arrivalWords)));
          h.tts.clear();
          h.ax.clear();
          h.delayReplay = true;
          await h.tapText(h.repeatArrival);
          await h.until(() => h.audioGate != null);
          if (switchToReader) {
            h.useReader(true);
            await t.pump();
          }
          await h.frame(999, steps: 12, signs: ['L9']);
          h.noArrival();
          h.audioGate!.complete();
          await h.until(
            () => [...h.tts, ...h.ax].any((s) => s.contains('請停低')),
          );
          expect(
            [...h.tts, ...h.ax].any((s) => s.contains(h.arrivalWords)),
            isFalse,
          );
          // The new, truly confirmed arrival can still speak from current proof.
          await h.frame(6, steps: 12);
          h.noArrival();
          await h.frame(6, steps: 12);
          h.noArrival();
          await h.frame(6, steps: 12, signs: ['G/F']);
          h.noArrival();
          await h.frame(6, steps: 12);
          await h.arrival();
          await h.until(
            () => [...h.tts, ...h.ax].any((s) => s.contains(h.arrivalWords)),
          );
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final english in [false, true]) {
    for (final config in [
      (false, false),
      (false, true),
      (true, false),
      (true, true),
    ]) {
      final (compact, large) = config;
      testWidgets(
        'G75 original real multi-lift exit expiry proof en=$english narrow=$compact large=$large',
        (t) async {
          final h = IndoorSafetyUi(
            t,
            english: english,
            compact: compact,
            large: large,
          );
          await h.ready(lifts: true);
          try {
            await h.toFork();
            await h.primaryVisible(
              h.l('左轉', 'Turn left'),
              evidence: 'lift-turn',
            );
            await h.frame(11, steps: 9, still: false);
            expect(
              h.full,
              contains(h.l('沿已錄通道繼續行', 'Continue along the recorded passage')),
            );
            await h.primaryVisible(
              h.l('繼續行', 'Continue along the recorded passage'),
              evidence: 'lift-following',
            );
            await h.frame(12, steps: 12, still: false);
            expect(h.turn, isFalse);
            expect(h.full, contains(h.l('升降機去 L7', 'to L7')));
            await h.primaryVisible(
              h.l('步行提示已停', 'Walking directions paused'),
              evidence: 'lift-wait',
            );
            // Actual stationary at the recorded wait point may release lift
            // transfer but never walking direction.
            await h.frame(12, steps: 12);
            await h.primaryVisible(
              h.l('請搭', 'Take lift'),
              evidence: 'lift-transfer',
            );
            expect(h.turn, isFalse);
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.turn, isFalse);
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.card.icon, Icons.turn_left_rounded);
            await h.primaryVisible(
              h.l('左轉', 'Turn left'),
              evidence: 'lift-landed',
            );
            h.ax.clear();
            // Each poll's real encrypted-map receipt can finish before
            // advancing fake timers. Keep the full six-second real expiry;
            // do not manufacture a storage timeout by jumping every timer.
            for (var i = 0; i < 30; i++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 200)),
              );
              await t.pump(const Duration(milliseconds: 200));
            }
            expect(h.turn, isFalse);
            await h.primaryVisible(
              h.l(
                compact && large ? '停低' : '企定',
                compact && large ? 'Stop' : 'Stand still',
              ),
              evidence: 'lift-expired',
            );
            await h.frame(
              13,
              steps: 12,
              still: false,
              wrongLayout: true,
              signs: ['L9'],
            );
            expect(h.turn, isFalse);
            await h.frame(
              13,
              steps: 12,
              still: false,
              wrongLayout: true,
              signs: ['L9'],
            );
            expect(h.turn, isFalse);
            expect(
              h.ax.any((s) => s.contains(h.l('喺呢度左轉', 'Turn left here'))),
              isFalse,
            );
            await h.primaryVisible(
              h.l('樓層', 'floor sign'),
              evidence: 'lift-invalid',
            );
            // Repeat a valid hold in the other actual speech mode, never as
            // an old turn or a second native/A11y publication.
            h.useReader(false);
            await t.pump();
            h.tts.clear();
            await h.tapTool(h.l('重聽目前狀態', 'Repeat current status'));
            await h.until(() => h.tts.isNotEmpty);
            expect(
              h.tts.any((s) => s.contains(h.l('喺呢度左轉', 'Turn left here'))),
              isFalse,
            );
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.turn, isFalse);
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.card.icon, Icons.turn_left_rounded);
            expect(h.full, contains(h.l('已確認 L7 出口', 'L7 exit confirmed')));
            // User pause cannot retain that turn. Actual resume must verify
            // this already-recorded lift exit in full again.
            await h.tapTool(h.l('暫停室內導航', 'Pause indoor navigation'));
            await waitFor(
              t,
              find.text(h.l('重新定位並繼續', 'Recheck position and resume')),
            );
            await h.tapText(h.l('重新定位並繼續', 'Recheck position and resume'));
            await waitFor(t, find.byType(GuideRouteHeading));
            await h.frame(13, steps: 12, signs: ['L9']);
            expect(h.turn, isFalse);
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.turn, isFalse);
            await h.frame(13, steps: 12, signs: ['L7']);
            expect(h.card.icon, Icons.turn_left_rounded);
            await h.frame(17, steps: 15, still: false);
            expect(
              h.full,
              contains(h.l('沿已錄通道繼續行', 'Continue along the recorded passage')),
            );
            await h.frame(18, steps: 18, still: false);
            expect(h.full, contains(h.l('升降機去 L9', 'to L9')));
          } finally {
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets(
    'G75 expired or backgrounded arrival does not retain completion, then recovery requires fresh door pair',
    (t) async {
      final h = IndoorSafetyUi(t, english: false, compact: false);
      await h.ready();
      try {
        await h.atDoor();
        h.ax.clear();
        // As in the multi-lift expiry probe above: age the monotonic real
        // camera clock AND the widget clock by six seconds in lockstep.
        // One fake 6 s jump also expires an outstanding 5 s storage timer
        // before a normal, real encrypted catalogue read can finish.
        for (var i = 0; i < 30; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await t.pump(const Duration(milliseconds: 200));
        }
        h.noArrival();
        await h.frame(6, steps: 12);
        h.noArrival();
        await h.frame(6, steps: 12);
        await h.arrival();
        // A backgrounded app does not draw a new screen. Evaluate the
        // actual newly rendered foreground UI, and check no background
        // completion or announcement receipt was issued in between.
        h.ax.clear();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pump();
        expect(h.completed, 0);
        expect(h.ax.where((s) => s.contains(h.arrivalWords)), isEmpty);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        h.noArrival();
        await h.tapTool('暫停導航並求助');
        await waitFor(t, find.byType(AlertDialog));
        expect(find.text('求助，導航已暫停'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('navigation-call-contact')),
          findsNothing,
        );
        await h.tapText('關閉求助');
        await t.pumpAndSettle();
        h.noArrival();
        expect(h.ax.where((s) => s.contains(h.arrivalWords)), isEmpty);
        await h.tapText('重新定位並繼續');
        await waitFor(t, find.byType(GuideRouteHeading));
        await h.frame(6, steps: 12, signs: ['L9']);
        h.noArrival();
        await h.frame(6, steps: 12);
        h.noArrival();
        await h.frame(6, steps: 12);
        h.noArrival();
        await h.frame(6, steps: 12, signs: ['G/F']);
        h.noArrival();
        await h.frame(6, steps: 12);
        await h.arrival();
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
