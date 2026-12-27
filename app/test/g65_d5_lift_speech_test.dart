import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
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
  _ActualIndoorHost(this.t);

  final WidgetTester t;
  final bool english = false;
  final f = MallFork();
  late final MallStore store;
  late final MallSavedMap saved;
  late final AppSettings settings;
  late final RouteNativeFixture native;
  late final MallShop chosenShop;
  _Frame? next;
  VoidCallback? afterCompare;
  late _Frame current;
  int sequence = 0, compared = 0, captured = 0;
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final alt = File('test/fixtures/route_camera/synthetic-detail-grid-alt.jpg')
      .readAsBytesSync();
  final comparedRefs = <String>{};

  int get leases => native.calls.where((c) => c == 'start').length;
  GuideStatus get status => t.widget<GuideStatus>(
    find.byWidgetPredicate((w) => w is GuideStatus && w.navigationCard),
  );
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
        return analyzeReply(
          args,
          Uint8List.fromList(utf8.encode('feature ${current.ref}')),
          text: current.words,
        );
      }
      compared++;
      afterCompare?.call();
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

  Future<void> openWithClock(_ControlledMallCamera clock) async {
    t.view.physicalSize = const Size(430, 932);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: await g15CaptureTheme(t),
        home: MallGuidancePage(
          settings: settings,
          store: store,
          saved: saved,
          startId: f.start.id,
          shopId: chosenShop.id,
          automaticStart: true,
          sharedCamera: clock,
          previewBuilder: (_) => Image.memory(grid, fit: BoxFit.cover),
        ),
      ),
    );
    await waitFor(t, find.byType(GuideRouteHeading));
    expect(leases, 1);
    expect(goal, contains(chosenShop.name));
    expect(directional, isFalse);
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

  /// Tap the actual current primary repeat action before advancing the fake
  /// wall clock. This is deliberately a real UI tap, even if the current
  /// published action is about to be invalidated by an expired frame or map.
  Future<void> repeatDirect({required bool direction}) async {
    final label = direction ? '重聽下一步' : '重聽目前狀態';
    final tooltip = find.byTooltip(label);
    final control = tooltip.evaluate().isNotEmpty ? tooltip : find.text(label);
    expect(
      control.hitTestable(),
      findsOneWidget,
      reason: 'Current repeat action: $label',
    );
    await t.tap(control.hitTestable());
    await t.pump(const Duration(milliseconds: 350));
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

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(t.takeException(), isNull);
  }
}

/// Only the monotonic clock is controlled. Actual camera channels, image
/// quality, complete comparison, MallNavigation and MallGuidancePage run.
class _ControlledMallCamera extends MallCamera {
  int valueMs = 500;
  @override
  Duration get now => Duration(milliseconds: valueMs);
}

void main() {
  for (final age in [2000, 2001]) {
    testWidgets(
      'D5 real mall page output at first witness age ${age}ms; no stale replay',
      (t) async {
        final h = _ActualIndoorHost(t);
        await h.setup(layers: true);
        final clock = _ControlledMallCamera();
        final announcements = <String>[];
        h.native.messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          (Object? value) async {
            if (value is Map && value['type'] == 'announce') {
              announcements.add((value['data'] as Map)['message'] as String);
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
        Future<void> frameAt(
          int reference,
          int at, {
          int steps = 0,
          bool stationary = true,
          List<String> words = const [],
          int? decisionAt,
        }) async {
          // photoReply native age is exactly 1ms. MallCamera uses
          // requestedAt - age; the test advances only its monotonic clock.
          clock.valueMs = at + 1;
          h.afterCompare = decisionAt == null
              ? null
              : () => clock.valueMs = decisionAt;
          await h.frame(
            reference,
            steps: steps,
            stationary: stationary,
            words: words,
          );
          h.afterCompare = null;
        }

        try {
          await h.openWithClock(clock);
          await frameAt(3, 500);
          await frameAt(3, 1000);
          expect(h.status.icon, Icons.turn_left_rounded);
          await frameAt(11, 1500, steps: 3, stationary: false);
          await frameAt(12, 2000, steps: 6, stationary: false);
          await waitFor(t, find.textContaining('升降機去 L7'));
          expect(h.directional, isFalse);
          final atLift = announcements.length;
          await frameAt(13, 2500, steps: 6, words: ['L7']);
          expect(h.directional, isFalse);
          await frameAt(13, 4000, steps: 6, decisionAt: 2500 + age);
          if (age == 2000) {
            expect(h.status.icon, Icons.turn_left_rounded);
            expect(
              announcements.skip(atLift).any((s) => s.contains('左轉')),
              isTrue,
            );
            await captureG15(t, 'd5-lift-valid-2000-normal');
          } else {
            expect(h.directional, isFalse);
            expect(h.status.message, contains('方向提示已停'));
            expect(
              announcements.skip(atLift).any((s) => s.contains('左轉')),
              isFalse,
            );
            expect(h.goal, contains('Top Shop'));
            await captureG15(t, 'd5-lift-expired-2001-stopped-normal');
            final beforeRepeat = announcements.length;
            await h.repeatDirect(direction: false);
            await t.pumpAndSettle();
            expect(announcements.length, greaterThan(beforeRepeat));
            expect(announcements.last, contains('方向提示已停'));
            expect(announcements.last, isNot(contains('左轉')));
            await captureG15(t, 'd5-lift-repeat-safe-stop-normal');
            await frameAt(13, 4800, steps: 6);
            expect(h.directional, isFalse);
            await frameAt(13, 5200, steps: 6, words: ['L7'], decisionAt: 5300);
            expect(h.status.icon, Icons.turn_left_rounded);
            expect(announcements.last, contains('左轉'));
            await captureG15(t, 'd5-lift-recovered-new-pair-normal');
          }
          expect(h.leases, 1);
        } finally {
          await h.close();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}
