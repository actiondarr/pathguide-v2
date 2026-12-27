import 'dart:async';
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
import 'support/g71_test_events.dart';
import 'support/mall_fixture.dart';

typedef _Frame = ({
  int ref,
  int steps,
  bool stationary,
  int? ambiguousRef,
  List<String> words,
  bool wrongLayout,
});

// Fault injection only: keep the real catalog and all real writes. We may
// delay the delivery of ONE completed authenticated read or make the real
// device key unavailable. Neither fault creates a route, clue or direction.
class _ReadBarrier implements MallStore {
  _ReadBarrier(this.real);
  final MallStore real;
  Completer<void>? hold;
  bool held = false;
  @override
  Stream<void> invalidations(MallSavedMap saved) => real.invalidations(saved);
  @override
  Future<bool> isCurrent(MallSavedMap saved) async {
    final answer = await real.isCurrent(saved);
    final gate = hold;
    if (gate != null && !gate.isCompleted) {
      held = true;
      await gate.future;
    }
    return answer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticVault extends TestVault {
  bool readable = true;
  @override
  Future<List<int>?> read() async {
    if (!readable) throw StateError('fixture key temporarily unavailable');
    return super.read();
  }
}

class _ActualIndoorHost {
  _ActualIndoorHost(this.t);

  final WidgetTester t;
  final bool english = false;
  final f = MallFork();
  final invalidExitShops = <String>[];
  late final MallStore store;
  late final Directory fixtureRoot;
  final fixtureVault = _SyntheticVault();
  late final checks = _ReadBarrier(store);
  late final MallSavedMap saved;
  late final AppSettings settings;
  late final RouteNativeFixture native;
  int cameraListens = 0, cameraCancels = 0;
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
    fixtureRoot = root;
    addTearDown(() => root.delete(recursive: true));
    final stores = (await t.runAsync(() async {
      final store = await MallStore.open(root: root, vault: fixtureVault);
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
    native.messenger.setMockMethodCallHandler(RouteNativeFixture.events, (
      call,
    ) async {
      if (call.method == 'listen') cameraListens++;
      if (call.method == 'cancel') cameraCancels++;
      return null;
    });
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

  Future<void> openWithClock(
    _ControlledMallCamera clock, {
    required bool auto,
  }) async {
    t.view.physicalSize = const Size(430, 932);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: await g15CaptureTheme(t),
        home: MallGuidancePage(
          settings: settings,
          store: checks,
          onMapInvalidatedExit: invalidExitShops.add,
          saved: saved,
          startId: f.corridor.id,
          shopId: chosenShop.id,
          automaticStart: auto,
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

  // This test runs real encrypted disk operations and a fake UI clock.
  // The writer may be behind a pending UI reader on the store's serial
  // queue: let both zones progress instead of waiting on one inside the
  // other. The wait is bounded, and failures retain their original stack.
  Future<T> whilePumping<T>(
    Future<T> Function() operation, {
    Future<void> Function()? whenPending,
  }) async {
    late T value;
    Object? error;
    StackTrace? stack;
    final completed = Completer<void>();
    // Start the real disk operation from the widget zone just like the app.
    // Its continuations and the visible page then share a scheduler.
    unawaited(
      Future.sync(operation)
          .then<void>(
            (v) {
              value = v;
            },
            onError: (Object e, StackTrace s) {
              error = e;
              stack = s;
            },
          )
          .whenComplete(completed.complete),
    );
    if (whenPending != null) await whenPending();
    await pumpToEvent(
      t,
      () => completed.isCompleted,
      'authenticated disk operation returned',
    );
    if (error != null) Error.throwWithStackTrace(error!, stack!);
    return value;
  }

  Future<void> until(
    bool Function() condition,
    String event, {
    bool runWidgetTimers = false,
  }) => pumpToEvent(t, condition, event, runWidgetTimers: runWidgetTimers);

  Future<void> close() async {
    // A failure midway through a paused trip must not leave the next test
    // with suspended frames or with a late EventChannel.cancel after detach.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    if (checks.hold case final gate? when !gate.isCompleted) gate.complete();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await pumpToEvent(
      t,
      () => cameraCancels == cameraListens,
      'all native camera listeners cancelled',
    );
    if (leases > 0) {
      expect(cameraListens, greaterThan(0));
      expect(native.calls, contains('stop'));
    }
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
  for (final scenario in [
    'manual-2000',
    'manual-2001',
    'resume-2001',
    'stale-map',
    'closed-map',
    'automatic-2001',
    'replay-after-5s',
  ]) {
    testWidgets('Independent $scenario', (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup(layers: true);
      final clock = _ControlledMallCamera();
      final log = <String>[];
      h.native.messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        (dynamic event) async {
          if (event is Map && event['type'] == 'announce') {
            log.add(event['data']['message'] as String);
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
      Future<void> see(int at, int decision) async {
        clock.valueMs = at + 1;
        h.afterCompare = () => clock.valueMs = decision;
        await h.frame(3);
        h.afterCompare = null;
      }

      try {
        final auto =
            scenario.startsWith('automatic') || scenario.startsWith('resume');
        await h.openWithClock(clock, auto: auto);
        if (scenario == 'stale-map') {
          final active = await t.runAsync(() => h.store.rollback(h.saved, 1));
          debugPrint(
            'AUDIT running=${h.saved.version} disk=${active!.version} activeHasDestination=${active.map.shops.containsKey(h.chosenShop.id)}',
          );
          expect(active.map.shops.containsKey(h.chosenShop.id), false);
        }
        if (scenario == 'closed-map') {
          final step = h.saved.map
              .route(h.f.corridor.id, h.chosenShop.id)!
              .first
              .id;
          final active = await t.runAsync(
            () => h.store.setPassageStatus(h.saved, step, blocked: true),
          );
          debugPrint(
            'AUDIT running revision=${h.saved.revision} disk revision=${active!.revision} firstLegClosed=${active.map.segments[step]!.blocked}',
          );
          expect(active.map.route(h.f.corridor.id, h.chosenShop.id), isNull);
        }
        if (scenario == 'resume-2001') {
          await see(700, 720);
          await see(1150, 1180);
          expect(h.directional, true);
          clock.valueMs = 6300;
          await t.pump(const Duration(seconds: 1));
          expect(h.directional, false);
          debugPrint('AUDIT after loss ${h.status.message}');
        }
        final mapChanged = scenario == 'stale-map' || scenario == 'closed-map';
        if (mapChanged) {
          // A stopped trip need not keep feeding an invalid camera or expose
          // the old control sheet. The safety oracle is the actual visible
          // status and the actual utterance after pressing Repeat.
          await t.pump(const Duration(milliseconds: 801));
          for (var k = 0; k < 20; k++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 3)),
            );
            await t.pump(const Duration(milliseconds: 10));
          }
          if (find.textContaining('路網已改變').evaluate().isNotEmpty) {
            expect(find.textContaining('左轉'), findsNothing);
            expect(find.textContaining(h.chosenShop.name), findsWidgets);
            await captureG15(t, 'g66-$scenario-stopped');
            final n = log.length;
            await h.repeatDirect(direction: false);
            await t.pumpAndSettle();
            expect(log.skip(n).any((m) => m.contains('左轉')), isFalse);
            expect(log.skip(n).any((m) => m.contains('路網')), isTrue);
            return;
          }
        }
        final start = scenario == 'resume-2001' ? 7000 : 2500;
        await see(start, start + 10);
        expect(h.directional, false);
        final age = scenario.endsWith('2001') ? 2001 : 2000;
        await see(start + 1500, start + age);
        debugPrint(
          'AUDIT $scenario decision=${h.status.message} direction=${h.directional} goal=${h.goal}',
        );
        await captureG15(t, 'audit-$scenario-decision');
        if (scenario == 'replay-after-5s') {
          clock.valueMs = start + 1500 + 5001;
        }
        final n = log.length;
        await h.repeatDirect(direction: h.directional);
        await t.pumpAndSettle();
        for (var i = 0; i < 100 && log.length == n; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 10));
        }
        debugPrint('AUDIT $scenario replay=${log.skip(n).toList()}');
        await captureG15(t, 'audit-$scenario-repeat');
        expect(log.length, greaterThan(n));
        expect(
          h.directional,
          scenario == 'manual-2000',
          reason: 'No obsolete direction may remain on screen.',
        );
        expect(log.last.contains('左轉'), scenario == 'manual-2000');
        if (mapChanged) fail('Navigation must invalidate this published map.');
      } finally {
        await h.close();
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
  testWidgets(
    'early failure in a paused trip drains camera before fixture detach',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup(layers: true);
      final sentinel = StateError('deliberate test-body interruption');
      Object? observed;
      try {
        try {
          await h.openWithClock(_ControlledMallCamera(), auto: false);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await t.pump();
          throw sentinel;
        } finally {
          await h.close();
        }
      } catch (failure) {
        observed = failure;
      }
      // Cleanup failures (including missing plugin cancel) must not be swallowed.
      expect(observed, same(sentinel));
      expect(t.binding.lifecycleState, AppLifecycleState.resumed);
      expect(h.cameraListens, greaterThan(0));
      expect(h.cameraCancels, h.cameraListens);
      expect(t.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  for (final mode in [
    'delayed-repeat-closed',
    'unreadable-repeat',
    'unreadable-idle',
    'background-rollback',
    'delayed-background-rollback',
    'failed-cas-current',
  ]) {
    testWidgets('66-1 active direction $mode', (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup(layers: true);
      final clock = _ControlledMallCamera();
      final spoken = <String>[];
      h.native.messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        (dynamic e) async {
          if (e is Map && e['type'] == 'announce') {
            spoken.add(e['data']['message'] as String);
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
      try {
        await h.openWithClock(clock, auto: false);
        clock.valueMs = 701;
        await h.frame(3);
        clock.valueMs = 1201;
        await h.frame(3);
        expect(h.directional, isTrue);
        expect(spoken.last, contains('左轉'));
        final mark = spoken.length;
        final passage = h.saved.map
            .route(h.f.corridor.id, h.chosenShop.id)!
            .first
            .id;
        final other = await h.whilePumping(
          () => MallStore.open(root: h.fixtureRoot, vault: h.fixtureVault),
        );
        debugPrint('G66 $mode: initial direction + writer ready');
        if (mode == 'failed-cas-current') {
          final stale = MallSavedMap(
            h.saved.map,
            h.saved.version - 1,
            h.saved.revision,
            h.saved.views,
            h.saved.media,
          );
          var rejected = false;
          await h.whilePumping(() async {
            try {
              await other.setPassageStatus(stale, passage, blocked: true);
            } catch (_) {
              rejected = true;
            }
          });
          expect(rejected, isTrue);
          await h.repeatDirect(direction: true);
          await h.until(
            () => spoken.length > mark,
            'replay of still-current direction',
          );
          expect(spoken.last, contains('左轉'));
          expect(h.directional, isTrue);
          return;
        }
        if (mode == 'delayed-repeat-closed') {
          final held = Completer<void>();
          h.checks.hold = held;
          await h.repeatDirect(direction: true);
          await h.until(() => h.checks.held, 'obsolete read held before close');
          debugPrint('G66 $mode: old read held before closing');
          final changed = await h.whilePumping(
            () => other.setPassageStatus(h.saved, passage, blocked: true),
          );
          expect(changed.revision, h.saved.revision + 1);
          expect(changed.map.segments[passage]!.blocked, isTrue);
          held.complete(); // Deliberately return the obsolete authenticated true last.
        } else if (mode.endsWith('background-rollback')) {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await t.pump();
          final entered = Completer<void>(), release = Completer<void>();
          final delay = mode == 'delayed-background-rollback';
          final changed = await h.whilePumping(
            () async {
              entered.complete();
              if (delay) await release.future;
              return other.rollback(h.saved, 1);
            },
            whenPending: !delay
                ? null
                : () async {
                    try {
                      await pumpToEvent(
                        t,
                        () => entered.isCompleted,
                        'delayed rollback entered',
                      );
                      // Even 161 pumps are not evidence that a disk write has finished.
                      for (var n = 0; n < 161; n++) {
                        await t.pump();
                      }
                      expect(
                        spoken.skip(mark).any((m) => m.contains('左轉')),
                        isFalse,
                      );
                    } finally {
                      release.complete();
                    }
                  },
          );
          expect(changed.map.shops.containsKey(h.chosenShop.id), isFalse);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        } else {
          h.fixtureVault.readable = false;
          if (mode == 'unreadable-repeat') {
            await h.repeatDirect(direction: h.directional);
          } else {
            await t.pump(
              const Duration(milliseconds: 801),
            ); // No more frames or taps.
          }
        }
        await h.until(
          () => find.textContaining('路網已改變或無法讀取').evaluate().isNotEmpty,
          'stopped map message visible',
          runWidgetTimers: mode == 'unreadable-idle',
        );
        expect(find.textContaining('左轉'), findsNothing);
        expect(find.textContaining(h.chosenShop.name), findsWidgets);
        expect(spoken.skip(mark).any((m) => m.contains('左轉')), isFalse);
        final stopped = spoken.length;
        await h.repeatDirect(direction: false);
        await h.until(
          () => spoken.length > stopped,
          'stopped map replay delivered',
        );
        expect(spoken.last, contains('路網'));
        await captureG15(t, 'g66-$mode-normal');
        // One visible Back returns the original destination identity after
        // camera stop. A removed or closed map is never returned as current.
        final back = find.byTooltip('結束導航並返回');
        expect(back.hitTestable(), findsOneWidget);
        await t.tap(back);
        await t.pumpAndSettle();
        await h.until(
          () => h.invalidExitShops.isNotEmpty,
          'invalid route returned original shop',
        );
        expect(h.invalidExitShops, [h.chosenShop.id]);
      } finally {
        h.fixtureVault.readable = true;
        await h.close();
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}
