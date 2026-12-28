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
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_widgets.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/route_memory/route_landmark_client.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'support/h5_runtime_controls.dart';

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
  bool sharedImported = false;
  final grant = _TripGrant();
  String featureFor(int ref) =>
      '${sharedImported ? 'receiver ' : ''}feature $ref';
  _Frame? next;
  late _Frame current;
  int sequence = 0, compared = 0, captured = 0;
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

  Future<void> setup({
    bool layers = false,
    bool linked = false,
    bool sharedImport = false,
    bool cloud = false,
  }) async {
    sharedImported = sharedImport;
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
      if (sharedImport) {
        // Separate simulated installations, roots and vaults. Recording A is
        // the unchanged upright fixture; B owns a different pre-existing map.
        final sender = await MallStore.open(
          root: Directory('${root.path}/sender'),
          vault: TestVault(),
        );
        final receiver = await MallStore.open(
          shareCloud: cloud ? grant : null,
          root: Directory('${root.path}/receiver'),
          vault: TestVault(),
        );
        final sent = await sender.saveRecording(f.recording);
        final oldReceiver = await receiver.saveRecording(MallFork().recording);
        final package = await sender.exportShared(sent.map.id);
        final preview = receiver.previewShared(package);
        expect(preview.sourceId, sent.map.id);
        expect(preview.version, sent.version);
        final captureNumbers = {
          for (final view in sent.views)
            view.imageSha: view.observation['sequence'] as int,
        };
        final rebuilt = <String>{};
        final received = await receiver.importShared(
          package,
          confirmedDigest: preview.digest,
          cloudOwnerUid: cloud ? 'sender' : null,
          cloudShareId: cloud ? 'b' * 32 : null,
          cloudVersion: cloud ? 1 : null,
          analyzeOnReceiver: (keyframe) async {
            final original = sent.views.firstWhere(
              (view) => listEquals(sent.media[view.imageSha], keyframe.bytes),
            );
            rebuilt.add(original.imageSha);
            return LandmarkAnalysis(
              original.imageSha,
              utf8.encode(featureFor(captureNumbers[original.imageSha]!)),
              const [],
            );
          },
        );
        expect(received.map.id, isNot(oldReceiver.map.id));
        expect(rebuilt, isNotEmpty);
        final receiverRetained = await receiver.readCurrent(oldReceiver.map.id);
        expect(receiverRetained.revision, oldReceiver.revision);
        expect(receiverRetained.map.toMap(), oldReceiver.map.toMap());
        expect((await sender.readCurrent(sent.map.id)).revision, sent.revision);
        final imported = await receiver.readCurrent(received.map.id);
        expect(imported.views.length, sent.views.length);
        for (final view in imported.views.where((v) => v.featureSha != null)) {
          expect(
            utf8.decode(imported.media[view.featureSha]!),
            startsWith('receiver feature'),
          );
        }
        return (receiver, imported);
      }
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
    chosenShop = layers
        ? saved.map.search('Top Shop').single
        : saved.map.search('書局').single;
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
          Uint8List.fromList(utf8.encode(featureFor(current.ref))),
          text: current.words,
        );
      }
      compared++;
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
                utf8.decode(ref) == featureFor(current.ambiguousRef!))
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

void main() {
  for (final (signal, reader) in [
    (null, true),
    (MallSnapshotAccess.noAccess, true),
    (MallSnapshotAccess.noAccess, false),
    (MallSnapshotAccess.newerVersion, true),
    (MallSnapshotAccess.unverified, true),
    (MallSnapshotAccess.allowed, true),
  ]) {
    final cloud = signal != null;
    testWidgets(
      'shared upright map imports into a separate vault and actual indoor UI '
      'guides with a verified copy (cloud=$cloud, signal=$signal, reader=$reader)',
      (t) async {
        final h = _ActualIndoorHost(t);
        await h.setup(sharedImport: true, cloud: cloud);
        final spoken = <String>[];
        if (!reader) {
          t.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures();
          const channel = MethodChannel('flutter_tts');
          h.native.messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getLanguages') return ['zh-HK'];
            if (call.method == 'speak') {
              spoken.add(call.arguments as String);
              scheduleMicrotask(
                () => h.native.messenger.handlePlatformMessage(
                  'flutter_tts',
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
        }
        h.native.messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          (dynamic event) async {
            if (event is Map && event['type'] == 'announce') {
              expect(
                reader,
                isTrue,
                reason: 'Do not duplicate TTS via announcements',
              );
              spoken.add(event['data']['message'] as String);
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
        addTearDown(h.grant.changes.close);
        try {
          await h.open();
          // A wrong/ambiguous alignment cannot give a directional instruction.
          await h.frame(1, wrongLayout: true);
          expect(h.directional, isFalse);
          await h.frame(1);
          expect(h.directional, isFalse);
          await h.frame(1);
          await waitFor(t, find.textContaining('已確認 萬寧'));
          await h.frame(2, steps: 3, stationary: false);
          await h.frame(3, steps: 6, stationary: false);
          await waitFor(t, find.textContaining('到 KFC 分叉，喺呢度右轉'));
          expect(h.status.icon, Icons.turn_right_rounded);
          if (signal != null && signal != MallSnapshotAccess.allowed) {
            expect(spoken.any((s) => s.contains('右轉')), isTrue);
            final mark = spoken.length;
            h.grant.send(signal);
            h.grant.send(
              MallSnapshotAccess.allowed,
            ); // late positive must not reopen this trip
            await t.pump();
            await t.pump(const Duration(milliseconds: 100));
            expect(
              find.textContaining('喺呢度右轉'),
              findsNothing,
              reason: 'Access revoked while the last turn is still fresh',
            );
            expect(find.byIcon(Icons.turn_right_rounded), findsNothing);
            await waitFor(t, find.textContaining('方向已停'));
            expect(spoken.skip(mark).any((s) => s.contains('右轉')), isFalse);
            expect(spoken.last, contains('方向已停'));
            final count = spoken.length;
            await h.tap('重聽目前狀態');
            expect(spoken.length, greaterThan(count));
            expect(spoken.last, contains('方向已停'));
            expect(spoken.skip(mark).any((s) => s.contains('右轉')), isFalse);
            expect(h.native.calls, contains('stop'));
            expect(h.grant.changes.hasListener, isFalse);
            expect(find.textContaining('喺呢度右轉'), findsNothing);
            expect(h.leases, 1);
            expect(
              spoken.last,
              contains(switch (signal) {
                MallSnapshotAccess.noAccess => '共享權限已失效',
                MallSnapshotAccess.newerVersion => '路網已更新',
                _ => '未能核對共享權限',
              }),
            );
            return;
          }
          await h.frame(5, steps: 9, stationary: false);
          await h.frame(6, steps: 12);
          expect(find.textContaining('店門喺右邊'), findsNothing);
          expect(find.text('完成導航'), findsNothing);
          await h.frame(6, steps: 12);
          await waitFor(t, find.textContaining('店門喺右邊'));
          // The completed route replaces the active camera status card with
          // a dedicated arrival panel. Assert its actual destination and side.
          expect(find.textContaining('已到 書店。店門喺右邊。呢度未有已錄回程。'), findsOneWidget);
          expect(find.text('完成導航').hitTestable(), findsOneWidget);
          expect(h.leases, 1);
          expect(h.comparedRefs, everyElement(startsWith('receiver feature')));
          await captureG15(t, 'shared-map-$cloud-arrival');
          await h.tap('完成導航');
          // Completion returns to the destination selection route, not the
          // underlying mall list (which remains offstage).
          await waitFor(t, find.text('開始導航'));
          expect(find.textContaining('目的地：書店 · 地下'), findsOneWidget);
          expect(find.byType(MallGuidancePage), findsNothing);
          expect(h.native.calls, contains('stop'));
        } finally {
          await h.close();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets(
    'ordinary auto start uses actual arrival, replan restricted to fresh same anchor; stale map stops',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup();
      try {
        await h.open();
        await t.pump(const Duration(seconds: 2));
        expect(h.directional, isFalse);
        await h.frame(3, stationary: false);
        expect(h.directional, isFalse);
        await h.frame(3);
        expect(h.directional, isFalse);
        await h.frame(3, ambiguousRef: 1);
        expect(h.directional, isFalse);
        await h.frame(3, words: ['2/F']);
        expect(h.directional, isFalse);
        // A valid recorded arrival with no directed route to the selected
        // shop must not be substituted for a route or declared reached.
        await h.frame(8);
        await h.frame(8);
        await waitFor(t, find.textContaining('未有通往目的地嘅已核對路線'));
        expect(h.goal, contains('書店'));
        expect(h.directional, isFalse);
        await h.frame(3);
        expect(h.directional, isFalse);
        await h.frame(3);
        await waitFor(t, find.textContaining('到 KFC 分叉，喺呢度右轉'));
        expect(h.status.icon, Icons.turn_right_rounded);
        expect(h.goal, contains('書店'));
        expect(
          h.comparedRefs,
          containsAll([
            for (final view in h.saved.views)
              utf8.decode(h.saved.media[view.featureSha]!),
          ]),
        );
        await h.captureGuide('g111-m4-auto-corridor-zh');
        // Pause old direction immediately, cancel keeps original goal and needs
        // fresh proof before another turn is spoken.
        await h.more();
        await h.tap('更改目的地', within: find.byType(BottomSheet));
        await waitFor(t, find.text('更改目的地'));
        expect(find.textContaining('方向已暫停'), findsWidgets);
        expect(find.byType(GuideRouteHeading), findsNothing);
        await h.tap('取消');
        expect(h.goal, contains('書店'));
        await h.frame(3);
        expect(h.directional, isFalse);
        await h.frame(3);
        expect(h.status.icon, Icons.turn_right_rounded);

        await h.more();
        await h.tap('更改目的地', within: find.byType(BottomSheet));
        await waitFor(t, find.text('更改目的地'));
        await h.tap('眼鏡舖 · 地下');
        await waitFor(t, find.textContaining('正重新核對位置去 眼鏡舖'));
        expect(h.goal, contains('書店'));
        expect(h.directional, isFalse);
        // A different valid recorded anchor isn't the last confirmed arrival.
        await h.frame(1);
        await h.frame(1);
        expect(h.goal, contains('書店'));
        expect(h.directional, isFalse);
        await h.frame(3);
        expect(h.goal, contains('書店'));
        await h.frame(3);
        expect(h.goal, contains('眼鏡舖'));
        expect(h.status.icon, Icons.arrow_upward_rounded);
        expect(h.leases, 1);
        await h.captureGuide('g111-m4-retarget-zh');

        // Map changes while destination dialog is open. No replan may substitute
        // a stale target or keep drawing walking directions.
        await h.more();
        await h.tap('更改目的地', within: find.byType(BottomSheet));
        await waitFor(t, find.text('更改目的地'));
        await h.mutateRevision();
        await h.tap('書店 · 地下');
        await waitFor(t, find.textContaining('路網已改變或無法讀取'));
        expect(find.byType(GuideRouteHeading), findsNothing);
        expect(h.native.calls, contains('stop'));
        expect(h.leases, 1);
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'compact English automatic timeout, known-start fallback same camera and fresh restricted anchor',
    (t) async {
      final h = _ActualIndoorHost(t, english: true, compact: true);
      await h.setup();
      try {
        await h.open();
        await h.frame(3, stationary: false);
        await h.frame(3, ambiguousRef: 1);
        expect(h.directional, isFalse);
        // Existing production clock is monotonic. A fake pump may advance it on
        // some executors; otherwise wait only the actual 12s alignment window.
        await t.pump(const Duration(seconds: 13));
        if (!find
            .textContaining('Recorded position is not confirmed')
            .evaluate()
            .any((_) => true)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 13)),
          );
          await t.pump(const Duration(milliseconds: 801));
        }
        await waitFor(
          t,
          find.textContaining('Recorded position is not confirmed'),
        );
        expect(h.directional, isFalse);
        expect(find.text('My location').hitTestable(), findsOneWidget);
        expect(
          // Recognition settings is now checked inside More by h5OpenAndClose.
          find.byTooltip('Repeat current status').hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byTooltip('Choose my known location').hitTestable(),
          findsOneWidget,
        );
        expect(find.byTooltip('More actions').hitTestable(), findsOneWidget);
        await h5OpenAndClose(t, english: true);
        await h.captureGuide('g111-m4-auto-timeout-en-compact');
        await h.tapRound('Choose my known location');
        await waitFor(t, find.text('Choose my known location'));
        final actual = mallStartLabel(h.settings, h.saved.map, h.f.corridor.id);
        await h.tap(actual);
        await waitFor(t, find.textContaining('Checking the recorded start'));
        expect(h.goal, contains('書店'));
        expect(h.leases, 1);
        await h.frame(1);
        await h.frame(1);
        expect(h.directional, isFalse);
        await h.frame(3);
        expect(h.directional, isFalse);
        await h.frame(3);
        await waitFor(t, find.textContaining('At KFC 分叉. Turn right here.'));
        expect(h.status.icon, Icons.turn_right_rounded);
        expect(h.leases, 1);
        await h.captureGuide('g111-m4-fallback-confirmed-en-compact');
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'actual daily multiple lifts announce intermediate floor and prohibit replan while riding',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup(layers: true);
      try {
        await h.open();
        await h.frame(3);
        await h.frame(3);
        expect(h.status.icon, Icons.turn_left_rounded);
        await h.frame(11, stationary: false, steps: 3);
        await h.frame(12, stationary: false, steps: 6);
        await waitFor(t, find.textContaining('升降機去 L7'));
        expect(h.status.message, isNot(contains('升降機去 L9')));
        expect(h.directional, isFalse);
        expect(h.goal, contains('L9'));
        await h.more();
        expect(find.text('更改目的地'), findsNothing);
        Navigator.of(t.element(find.byType(BottomSheet))).pop();
        await t.pumpAndSettle();
        await h.frame(13, steps: 6, words: ['L9']);
        expect(h.directional, isFalse);
        await h.frame(13, steps: 6, words: ['L7']);
        expect(h.directional, isFalse);
        await h.frame(13, steps: 6, words: ['L7']);
        expect(h.status.icon, Icons.turn_left_rounded);
        await h.frame(17, stationary: false, steps: 9);
        await h.frame(18, stationary: false, steps: 12);
        await waitFor(t, find.textContaining('升降機去 L9'));
        expect(h.directional, isFalse);
        await h.captureGuide('g111-m4-second-lift-zh');
        await h.frame(19, steps: 12, words: ['L9']);
        expect(h.directional, isFalse);
        await h.frame(19, steps: 12, words: ['L9']);
        await waitFor(t, find.textContaining('已確認 East exit。沿已錄通道直行'));
        expect(h.status.message, contains('沿已錄通道直行'));
        expect(h.leases, 1);
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
  testWidgets(
    'linked outdoor gate cannot accept arbitrary arrival or offer ordinary destination change',
    (t) async {
      final h = _ActualIndoorHost(t);
      await h.setup(linked: true);
      var transferred = 0;
      try {
        await h.openLinked(() => transferred++);
        expect(h.leases, 1);
        await h.frame(3);
        await h.frame(3);
        expect(transferred, 0);
        expect(h.directional, isFalse);
        await h.more();
        expect(find.text('選擇我身處嘅位置'), findsNothing);
        expect(find.text('更改目的地'), findsNothing);
        Navigator.of(t.element(find.byType(BottomSheet))).pop();
        await t.pumpAndSettle();
        await h.frame(1);
        expect(transferred, 0);
        await h.frame(1);
        expect(transferred, 1);
        expect(h.leases, 1);
        await h.more();
        expect(find.text('更改目的地'), findsNothing);
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
  // G74: entering the right-looking doorway on the wrong floor must not
  // transfer the task. Both contributors must postdate a contradiction.
  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      testWidgets(
        'G74 linked entrance rejects contradictory floor and explains next action en=$english compact=$compact',
        (t) async {
          final h = _ActualIndoorHost(t, english: english, compact: compact);
          await h.setup(linked: true);
          var entered = 0;
          try {
            await h.openLinked(() => entered++, realLayout: true);
            await h.frame(1);
            await h.frame(1, words: ['3/F']);
            expect(
              entered,
              0,
              reason:
                  'A matching image cannot override a contradictory floor sign',
            );
            expect(h.directional, isFalse);
            await h.frame(1, words: ['3/F']);
            expect(entered, 0);
            expect(
              h.fullStatus,
              contains(h.label('未能核對商場入口', 'Mall entrance not verified')),
            );
            expect(h.fullStatus, contains(h.label('樓層', 'floor')));
            await h.captureGuide('g74-7-hold-$english-$compact');
            await h.requirePrimaryVisible(h.label('停低', 'Stop'));
            await h.frame(1);
            expect(entered, 0);
            await h.frame(1);
            expect(entered, 0, reason: 'Two unsigned images cannot clear a known floor conflict.');
            await h.frame(1, words: ['G/F']);
            expect(entered, 0, reason: 'A floor sign alone is not a position and facing pair.');
            await h.frame(1);
            expect(entered, 1);
            expect(
              h.fullStatus,
              contains(h.label('已確認商場入口', 'Mall entrance confirmed')),
            );
            expect(h.fullStatus, contains(h.chosenShop.name));
            expect(h.leases, 1);
            await h.captureGuide('g74-7-confirmed-$english-$compact');
            await h.requirePrimaryVisible(h.label('直行', 'Go straight'));
          } finally {
            await h.close();
          }
        },
        variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      );
    }
  }

  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      testWidgets(
        'G74 wrong floor observation is not a confirmed location; two verified other landing images can name the floor but never release a turn en=$english compact=$compact',
        (t) async {
          final h = _ActualIndoorHost(t, english: english, compact: compact);
          await h.setup(layers: true);
          try {
            await h.open(realLayout: true);
            await h.frame(3);
            await h.frame(3);
            await h.frame(11, stationary: false, steps: 3);
            await h.frame(12, stationary: false, steps: 6);
            expect(h.fullStatus, contains(h.label('升降機去 L7', ' to L7.')));
            expect(
              h.fullStatus,
              isNot(contains(h.label('出𨋢後', 'After leaving the lift'))),
            ); // Future exit checks belong to the next stage.
            expect(h.fullStatus, contains(h.label('等候位置', 'waiting point')));
            expect(h.fullStatus, isNot(contains(h.label('請搭', 'Take lift'))));
            await h.captureGuide('g74-8-wait-$english-$compact');
            await h.requirePrimaryVisible(
              h.label('步行提示已停', 'Walking directions paused'),
            );
            await h.frame(12, steps: 6);
            expect(h.fullStatus, contains(h.label('請搭', 'Take lift')));
            expect(h.directional, isFalse);
            await h.captureGuide('g74-8-transfer-$english-$compact');
            await h.requirePrimaryVisible(h.label('請搭', 'Take lift'));
            await h.frame(12, steps: 6, stationary: false);
            expect(h.fullStatus, isNot(contains(h.label('請搭', 'Take lift'))));
            expect(h.directional, isFalse);
            await h.frame(
              13,
              steps: 6,
              words: ['L9'],
            ); // L7 image + L9 sign contradict.
            expect(h.fullStatus, contains(h.label('樓層牌', 'floor sign')));
            expect(
              h.fullStatus,
              isNot(contains(h.label('已確認身處 L9', 'Confirmed on L9'))),
            );
            await h.frame(
              19,
              steps: 6,
              words: ['L9'],
            ); // ONE matching frame at another known landing.
            expect(
              h.fullStatus,
              isNot(contains(h.label('已確認身處 L9', 'Confirmed on L9'))),
            );
            await h.frame(19, steps: 6, words: ['L9']);
            expect(
              h.fullStatus,
              contains(h.label('已確認身處 L9', 'Confirmed on L9')),
            );
            expect(h.fullStatus, contains('L7'));
            expect(h.directional, isFalse);
            await h.captureGuide('g74-8-wrong-floor-$english-$compact');
            await h.requirePrimaryVisible(h.label('停低', 'Stop'));
            await h.frame(13, steps: 6, words: ['L7']);
            expect(h.directional, isFalse);
            expect(
              h.fullStatus,
              isNot(contains(h.label('已確認身處 L9', 'Confirmed on L9'))),
            );
            await h.frame(13, steps: 6, words: ['L7']);
            expect(h.status.icon, Icons.turn_left_rounded);
            expect(
              h.fullStatus,
              contains(h.label('已確認 L7 出口', 'L7 exit confirmed')),
            );
            expect(h.goal, contains('Top Shop'));
            await h.captureGuide('g74-8-landed-$english-$compact');
            await h.requirePrimaryVisible(h.label('左轉', 'Turn left'));
          } finally {
            await h.close();
          }
        },
        variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      );
    }
  }
}

class _TripGrant extends MallShareCloud {
  final changes = StreamController<MallSnapshotAccess>.broadcast(sync: true);
  MallSnapshotAccess access = MallSnapshotAccess.allowed;
  @override
  String? get currentUid => 'recipient';
  void send(MallSnapshotAccess value) {
    access = value;
    changes.add(access);
  }

  @override
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) async* {
    yield access;
    yield* changes.stream;
  }

  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async => access;
}
