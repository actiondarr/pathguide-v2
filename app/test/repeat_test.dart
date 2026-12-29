// Independent reviewer journeys. Original probes and pre-fix output preserved.
// ignore_for_file: avoid_print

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
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show analyzeReply, photoReply, waitFor;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

typedef _Frame = ({
  int ref,
  int steps,
  bool stationary,
  int? ambiguousRef,
  List<String> words,
  bool wrongLayout,
});

class _ActualIndoorHost {
  _ActualIndoorHost(this.t, {this.english = false, this.compact = false});

  final WidgetTester t;
  final bool english, compact;
  final f = MallFork();
  late final MallStore store;
  late final MallSavedMap saved;
  late final AppSettings settings;
  late final RouteNativeFixture native;
  late final MallShop chosenShop;
  _Frame? next;
  late _Frame current;
  int sequence = 0, compared = 0, captured = 0;
  bool failComparison = false, omitCounter = false;
  Completer<void>? delayedComparison;
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final alt = File('test/fixtures/route_camera/synthetic-detail-grid-alt.jpg')
      .readAsBytesSync();
  final comparedRefs = <String>{};

  String label(String zh, String en) => english ? en : zh;
  int get leases => native.calls.where((c) => c == 'start').length;
  GuideStatus get status => t.widget<GuideStatus>(
    find.byWidgetPredicate((w) => w is GuideStatus && w.navigationCard),
  );
  String get fullStatus => status.semanticMessage ?? status.message;
  String get goal =>
      t.widget<GuideRouteHeading>(find.byType(GuideRouteHeading)).destination!;
  bool get directional => [
    Icons.turn_left_rounded,
    Icons.turn_right_rounded,
    Icons.arrow_upward_rounded,
  ].contains(status.icon);

  Future<void> setup({bool layers = false, bool linked = false}) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    settings = AppSettings.memory(
      language: english ? AppLanguage.english : AppLanguage.chinese,
    );
    await settings.setNavigationRecognition(false);
    addTearDown(settings.dispose);
    final root = (await t.runAsync(
      () => Directory.systemTemp.createTemp('g111-m4-actual-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final stores = (await t.runAsync(() async {
      final store = await MallStore.open(root: root, vault: TestVault());
      if (!layers) {
        if (linked) {
          f.recording.continueFrom(f.start.id);
          f.recording.connectGate(
            MallGate(
              f.start.id,
              const Coordinate(22.3, 114.1),
              accuracy: 3,
              stepFree: true,
            ),
          );
        }
        return (store, await store.saveRecording(f.recording));
      }
      final first = await recordLift(store, f);
      final mid = MallRecording(
        id: first.map.id,
        name: first.map.name,
        floor: const MallFloor('upper', 'L7'),
        existing: first,
      );
      final exit = first.map.lifts.values.single.exitId!;
      mid.continueFrom(exit);
      mid.beginSegment(MallDirection.left);
      mid.recordApproach(mallCapture(mid.id, 17));
      final wait = mid.finishSegment(
        name: 'East lobby',
        capture: mallCapture(mid.id, 18),
      );
      mid.recordLiftWait('East');
      final intermediate = await store.saveRecording(mid);
      final top = MallRecording(
        id: intermediate.map.id,
        name: intermediate.map.name,
        floor: const MallFloor('top', 'L9'),
        existing: intermediate,
      );
      top.recordStart(
        name: 'East exit',
        facing: 'atrium',
        capture: mallCapture(top.id, 19),
      );
      top.pairLift(wait.id, 'L9');
      top.beginSegment(MallDirection.straight);
      top.recordApproach(mallCapture(top.id, 20));
      top.finishSegment(
        name: 'Top shop door',
        capture: mallCapture(top.id, 21),
        door: const MallDoorDetails(name: 'Top Shop', side: MallSide.right),
      );
      return (store, await store.saveRecording(top));
    }))!;
    store = stores.$1;
    saved = stores.$2;
    chosenShop = layers ? saved.map.search('Top Shop').single : f.bookShop;
    await settings.rememberIndoorDestination(
      jsonEncode([saved.map.id, chosenShop.id]),
      favorite: true,
    );

    native = RouteNativeFixture()
      ..changeCapture = (result) {
        final frame = next;
        if (frame == null) return {'status': 'no_frame'};
        next = null;
        current = frame;
        captured++;
        final reply = photoReply(
          result,
          frame.wrongLayout ? alt : grid,
          ++sequence,
          steps: frame.steps,
        );
        final header = reply['header'] as Map;
        if (omitCounter) header.remove('walkingSteps');
        if (frame.stationary) {
          header['stationaryHostSeconds'] = 100.0 + sequence - .05;
        } else {
          header.remove('stationaryHostSeconds');
        }
        return reply;
      };
    native.attach();
    addTearDown(native.detach);
    const channel = MethodChannel('hk.pathguide/route_landmark');
    native.messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      if (call.method == 'analyze') {
        print(current.words);
        print(args.keys);
        return analyzeReply(
          args,
          Uint8List.fromList(utf8.encode('feature ${current.ref}')),
          text: current.words,
        );
      }
      compared++;
      if (failComparison) {
        final gate = delayedComparison;
        if (gate != null) await gate.future;
        return {...args, 'status': 'invalid'};
      }
      final refs = (args['references'] as List).cast<Uint8List>();
      comparedRefs.addAll(refs.map(utf8.decode));
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final ref in refs)
            if (listEquals(ref, args['query'] as Uint8List))
              2.0
            else if (current.ambiguousRef != null &&
                utf8.decode(ref) == 'feature ${current.ambiguousRef}')
              3.0
            else
              20.0,
        ],
      };
    });
    addTearDown(() => native.messenger.setMockMethodCallHandler(channel, null));
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  Future<void> open({bool realLayout = false}) async {
    final theme = await g15CaptureTheme(t, measureRealLayout: realLayout);
    t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
    t.view.devicePixelRatio = 1;
    if (compact) t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (_, child) =>
            AppLanguageScope(language: settings.language, child: child!),
        debugShowCheckedModeBanner: false,
        home: MallPage(
          settings: settings,
          openStore: () async => store,
          management: false,
          previewBuilder: (_) => Image.memory(grid, fit: BoxFit.cover),
        ),
      ),
    );
    final favorite =
        '${chosenShop.name} · ${saved.map.name} · ${saved.map.floors[chosenShop.floorId]!.label}';
    await waitFor(t, find.text(favorite));
    await tap(favorite);
    await waitFor(t, find.text(label('開始導航', 'Start guidance')));
    expect(leases, 0);
    expect(
      find.textContaining(
        label('請選擇實際出發位置', 'Choose your actual starting point'),
      ),
      findsNothing,
    );
    await captureG15(t, 'g111-m4-auto-ready-${english ? 'en-compact' : 'zh'}');
    await tap(label('開始導航', 'Start guidance'));
    await waitFor(t, find.byType(MallGuidancePage));
    await waitFor(t, find.byType(GuideRouteHeading));
    expect(leases, 1);
    expect(goal, contains(chosenShop.name));
    expect(directional, isFalse);
  }

  Future<void> openLinked(
    VoidCallback onVerified, {
    bool realLayout = false,
    MallCamera? camera,
  }) async {
    final theme = await g15CaptureTheme(t, measureRealLayout: realLayout);
    t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
    t.view.devicePixelRatio = 1;
    if (compact) t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (_, child) =>
            AppLanguageScope(language: settings.language, child: child!),
        debugShowCheckedModeBanner: false,
        home: MallGuidancePage(
          settings: settings,
          store: store,
          saved: saved,
          startId: f.start.id,
          shopId: chosenShop.id,
          onEntranceVerified: onVerified,
          sharedCamera: camera,
          previewBuilder: (_) => Image.memory(grid, fit: BoxFit.cover),
        ),
      ),
    );
    await waitFor(t, find.byType(GuideRouteHeading));
  }

  /// Tap actual enabled visible widget; scroll a mounted dialog/list if needed
  /// rather than tapping a clipped target or bypassing the real UI callback.
  Future<void> tap(String text, {Finder? within}) async {
    final target = within == null
        ? find.text(text)
        : find.descendant(of: within, matching: find.text(text));
    if (target.evaluate().isEmpty) {
      final viewport = within == null
          ? find.byType(Scrollable)
          : find.descendant(of: within, matching: find.byType(Scrollable));
      await t.scrollUntilVisible(
        target,
        100,
        scrollable: viewport.first,
        maxScrolls: 14,
      );
    }
    final rows = find.ancestor(of: target, matching: find.byType(ListTile));
    final control = rows.evaluate().isNotEmpty ? rows.first : target.first;
    await t.ensureVisible(control);
    await t.pumpAndSettle();
    expect(
      control.hitTestable(),
      findsOneWidget,
      reason: 'Control must remain reachable: $text',
    );
    await t.tap(control.hitTestable());
    await t.pump(const Duration(milliseconds: 350));
  }

  Future<void> tapRound(String text) async {
    final target = find.byTooltip(text);
    expect(target.hitTestable(), findsOneWidget);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> more() async {
    await tapRound(label('更多操作', 'More actions'));
    await waitFor(t, find.byType(BottomSheet));
  }

  Future<void> frame(
    int ref, {
    bool stationary = true,
    int steps = 0,
    int? ambiguousRef,
    List<String> words = const [],
    bool wrongLayout = false,
  }) async {
    final expected = compared + 1;
    next = (
      ref: ref,
      steps: steps,
      stationary: stationary,
      ambiguousRef: ambiguousRef,
      words: words,
      wrongLayout: wrongLayout,
    );
    await t.pump(const Duration(milliseconds: 801));
    for (var i = 0; i < 160 && compared < expected; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(
      compared,
      expected,
      reason: 'Actual frame must reach landmark comparison',
    );
    for (var i = 0; i < 35; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  // The main card must fit the actual visible scroll viewport, not merely
  // exist in the widget tree. Full evidence can remain in scrollable details.
  Future<void> requirePrimaryVisible(String requiredAction) async {
    // Use the same language wrapper as the real app. The shared Help control
    // must not silently switch back to Chinese in the English test host.
    expect(find.text(label('求助', 'Help')), findsOneWidget);
    final primary = status.message;
    expect(primary.toLowerCase(), contains(requiredAction.toLowerCase()));
    final message = find.descendant(
      of: find.byType(GuideStatus),
      matching: find.text(primary),
    );
    expect(message, findsOneWidget);
    final renderedText = find.descendant(
      of: message,
      matching: find.byType(RichText),
    );
    expect(renderedText, findsOneWidget);
    final paragraph = t.renderObject<RenderParagraph>(renderedText);
    final semantics = t.ensureSemantics();
    try {
      await t.pump();
      // The shorter visual line cannot silently remove task/floor/entrance
      // context from the screen reader. The scroll detail is not a second
      // semantic announcement.
      final data = t.getSemantics(message).getSemanticsData();
      expect(data.label, contains(fullStatus));
    } finally {
      semantics.dispose();
    }
    final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
    final bounds = t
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
        bounds.contains(rect.topLeft) && bounds.contains(rect.bottomRight),
        isTrue,
        reason:
            'Main action must fit first viewport: $primary; $rect outside $bounds',
      );
    }
  }

  Future<void> captureGuide(String name) async {
    final decoded = find.byWidgetPredicate(
      (w) => w is RawImage && w.image != null,
    );
    for (var i = 0; i < 60 && decoded.evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(
      decoded,
      findsWidgets,
      reason: 'Synthetic fixture preview must actually decode',
    );
    await captureG15(t, name);
  }

  Future<void> mutateRevision() async {
    bool done = false;
    Object? error;
    unawaited(() async {
      try {
        await store.setPassageStatus(saved, f.glasses.id, blocked: true);
      } catch (e) {
        error = e;
      } finally {
        done = true;
      }
    }());
    for (var i = 0; i < 1000 && !done; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done, isTrue);
    expect(error, isNull);
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(t.takeException(), isNull);
  }
}

class _ShiftClockCamera extends MallCamera {
  Duration advance = Duration.zero;
  @override
  Duration get now => super.now + advance;
}

void main() {
  testWidgets(
    'AI shortcut pauses indoor guidance and returns without an old turn',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup();
      try {
        await h.open();
        await h.frame(3);
        await h.frame(3);
        expect(h.directional, isTrue);
        final stops = h.native.calls.where((v) => v == 'stop').length;
        await h.tapRound('AI 助手');
        await h.tap('暫停並開啟 AI 助手');
        await waitFor(t, find.byKey(const ValueKey('chat-camera')));
        await t.pumpAndSettle();
        expect(
          h.native.calls.where((v) => v == 'stop').length,
          greaterThan(stops),
        );
        expect(find.text('離線讀相片文字'), findsNothing);
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-camera')), findsNothing);
        expect(find.text('重新定位並繼續'), findsOneWidget);
        for (final icon in [
          Icons.turn_left_rounded,
          Icons.turn_right_rounded,
          Icons.arrow_upward_rounded,
        ]) {
          expect(find.byIcon(icon), findsNothing);
        }
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'G76 a fresh wrong-floor sign must stop walking even if comparison subsequently fails',
    (t) async {
      final h = _ActualIndoorHost(t, english: false, compact: false);
      await h.setup();
      try {
        await h.open();
        await h.frame(3);
        await h.frame(3);
        await h.frame(5, steps: 3, stationary: false);
        expect(h.fullStatus, contains('繼續行'));
        h.failComparison = true;
        await h.frame(5, steps: 3, words: ['L9']);
        expect(h.fullStatus, contains('樓層'));
        expect(h.fullStatus, isNot(contains('繼續行')));
        expect(h.directional, isFalse);
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'G76 missing walking count stops the real guidance page until a fresh pair',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup();
      try {
        await h.open();
        await h.frame(3);
        await h.frame(3);
        await h.frame(5, steps: 3, stationary: false);
        expect(h.fullStatus, contains('繼續行'));
        h.omitCounter = true;
        await h.frame(5, steps: 3);
        expect(h.fullStatus, contains('方向提示已暫停'));
        expect(h.fullStatus, contains('請企定'));
        expect(h.fullStatus, isNot(contains('繼續行')));
        h.omitCounter = false;
        await h.frame(5, steps: 3);
        expect(h.fullStatus, isNot(contains('繼續行')));
        await h.frame(5, steps: 3);
        expect(h.fullStatus, contains('繼續行'));
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  for (final background in [true, false]) {
    testWidgets(
      'G76 late failed comparison with signed floor text cannot replace '
      'a newer session or route revocation background=$background',
      (t) async {
        final h = _ActualIndoorHost(t);
        await h.setup();
        final pending = Completer<void>();
        void resumeFromBackground() {
          if (t.binding.lifecycleState != AppLifecycleState.paused) return;
          for (final state in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            t.binding.handleAppLifecycleStateChanged(state);
          }
        }

        try {
          await h.open();
          await h.frame(3);
          await h.frame(3);
          await h.frame(5, steps: 3, stationary: false);
          expect(h.fullStatus, contains('繼續行'));
          h.failComparison = true;
          h.delayedComparison = pending;
          await h.frame(5, steps: 3, words: ['L9']);
          if (background) {
            for (final state in [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
            ]) {
              t.binding.handleAppLifecycleStateChanged(state);
            }
          } else {
            await h.mutateRevision();
          }
          await t.pump();
          final lateAnnouncements = <String>[];
          h.native.messenger.setMockDecodedMessageHandler(
            SystemChannels.accessibility,
            (event) async {
              if (event is Map && event['type'] == 'announce') {
                lateAnnouncements.add(event['data']['message'] as String);
              }
              return null;
            },
          );
          addTearDown(
            () => h.native.messenger.setMockDecodedMessageHandler(
              SystemChannels.accessibility,
              null,
            ),
          );
          pending.complete();
          for (var i = 0; i < 30; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 4)),
            );
            await t.pump(const Duration(milliseconds: 10));
          }
          expect(
            lateAnnouncements.any(
              (line) => line.contains('繼續行') || line.contains('樓層文字'),
            ),
            isFalse,
          );
          if (background) {
            // Flutter does not present a new frame while fully backgrounded.
            // Check the first visible frame after returning to this trip.
            resumeFromBackground();
            await t.pump();
            expect(t.binding.lifecycleState, AppLifecycleState.resumed);
            expect(find.text('相機已暫停。'), findsOneWidget);
            expect(find.text('重新定位並繼續'), findsOneWidget);
            expect(find.byType(GuideRouteHeading), findsNothing);
            expect(find.textContaining('沿已錄通道繼續行'), findsNothing);
            expect(find.textContaining('樓層文字'), findsNothing);
            expect(h.native.calls, contains('stop'));
            // No new start before the user actively requests a recheck.
            expect(h.leases, 1);
          } else {
            await waitFor(t, find.textContaining('路網已改變或無法讀取'));
            expect(find.byType(GuideRouteHeading), findsNothing);
            expect(find.textContaining('沿已錄通道繼續行'), findsNothing);
            expect(find.textContaining('樓層文字'), findsNothing);
            expect(h.native.calls, contains('stop'));
          }
        } finally {
          if (!pending.isCompleted) pending.complete();
          if (background) resumeFromBackground();
          await h.close();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  for (final enCompact in [false, true]) {
    testWidgets(
      'G76 real linked page: a stationary listener gets bounded help, repeat and a working retry enCompact=$enCompact',
      (t) async {
        final h = _ActualIndoorHost(t, english: enCompact, compact: enCompact);
        await h.setup(linked: true);
        final cam = _ShiftClockCamera();
        var entered = 0;
        try {
          await h.openLinked(() => entered++, camera: cam, realLayout: true);
          await h.frame(1);
          await h.frame(1);
          expect(entered, 1);
          await h.frame(2, stationary: false, steps: 3);
          await h.frame(3, steps: 6);
          await h.frame(5, stationary: false, steps: 9);
          await h.frame(5, steps: 9, words: ['L9']);
          expect(h.fullStatus, contains(h.label('請停低', 'Stop')));
          final cameraStarts = h.leases;
          final readings = <String>[];
          h.native.messenger.setMockDecodedMessageHandler(
            SystemChannels.accessibility,
            (event) async {
              if (event is Map && event['type'] == 'announce') {
                readings.add(event['data']['message'] as String);
              }
              return null;
            },
          );
          addTearDown(
            () => h.native.messenger.setMockDecodedMessageHandler(
              SystemChannels.accessibility,
              null,
            ),
          );
          for (final point in [
            (8, h.label('鏡頭冇遮擋', 'uncover the lens')),
            (16, h.label('重新確認位置', 'Recheck my location')),
            (31, h.label('請同行者協助', 'Ask a companion')),
          ]) {
            cam.advance = Duration(seconds: point.$1);
            await t.pump(const Duration(milliseconds: 841));
            await t.pump();
            expect(h.fullStatus, contains(point.$2));
            expect(h.directional, isFalse);
            await h.requirePrimaryVisible(h.label('停低', 'Stop'));
            await h.captureGuide('g76-recovery-still-${point.$1}-$enCompact');
            readings.clear();
            await h.tapRound(h.label('重聽目前狀態', 'Repeat current status'));
            for (var n = 0; n < 100 && readings.isEmpty; n++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 4)),
              );
              await t.pump(const Duration(milliseconds: 15));
            }
            expect(readings.last, contains(point.$2));
            expect(readings.last, isNot(contains('繼續行')));
          }
          expect(
            h.leases,
            cameraStarts,
            reason: 'Waiting never restarts the camera.',
          );
          await h.tapRound(h.label('重新確認位置', 'Recheck my location'));
          await t.pump(const Duration(milliseconds: 801));
          expect(h.directional, isFalse);
          expect(h.fullStatus, isNot(contains('喺呢度右轉')));
        } finally {
          await h.close();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
  for (final ref in [5, 3]) {
    testWidgets('probe $ref', (t) async {
      final h = _ActualIndoorHost(t, english: false, compact: false);
      await h.setup();
      try {
        await h.open();
        await h.frame(3);
        await h.frame(3);
        print('START $ref ${h.fullStatus}');
        await h.frame(5, stationary: false, steps: 3);
        print('NEXT $ref ${h.fullStatus}');
        for (int i = 0; i < 6; i++) {
          await h.frame(
            ref,
            steps: ref == 3 ? 6 : 3,
            words: ref == 5 ? ['L9'] : [],
          );
          print('CHECK $ref $i ${h.fullStatus}');
        }
        final readings = <String>[];
        h.native.messenger.setMockDecodedMessageHandler(
          SystemChannels.accessibility,
          (event) async {
            if (event is Map && event['type'] == 'announce') {
              readings.add(event['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => h.native.messenger.setMockDecodedMessageHandler(
            SystemChannels.accessibility,
            null,
          ),
        );
        print(
          'BUTTONS ${t.widgetList<Tooltip>(find.byType(Tooltip)).map((v) => v.message).toList()}',
        );
        await h.tapRound('重聽目前狀態');
        for (int i = 0; i < 60 && readings.isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 10));
        }
        print('HEARD $ref $readings');
        expect(h.fullStatus, isNot(contains('繼續行')));
        expect(h.directional, isFalse);
        expect(readings, isNotEmpty);
        expect(readings.last, contains('請停低'));
        expect(readings.last, isNot(contains('繼續行')));
        expect(readings.last, isNot(contains('右轉')));
        await h.captureGuide('g76-independent-stop-$ref');
        // Exercise the actual fallback speech channel, not just the screen
        // reader mock. Only the stop can be published after the handover.
        final spoken = <String>[];
        const channel = MethodChannel('flutter_tts');
        h.native.messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getLanguages') return ['zh-HK', 'en-US'];
          if (call.method == 'speak') {
            spoken.add(call.arguments as String);
            scheduleMicrotask(
              () => h.native.messenger.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              ),
            );
          }
          return 1;
        });
        addTearDown(
          () => h.native.messenger.setMockMethodCallHandler(channel, null),
        );
        t.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(accessibleNavigation: false);
        await t.pump();
        await h.tapRound('重聽目前狀態');
        for (var i = 0; i < 100 && spoken.isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 10));
        }
        expect(spoken, isNotEmpty);
        expect(spoken.last, contains('請停低'));
        expect(
          spoken.any((s) => s.contains('右轉') || s.contains('繼續行')),
          isFalse,
        );
      } finally {
        await h.close();
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}
