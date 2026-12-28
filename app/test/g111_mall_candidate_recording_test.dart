import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_candidate_recording.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show analyzeReply, photoReply, tapLabel, waitFor;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

MallCandidateFrame synthetic(
  int sequence, {
  int view = 1,
  int generation = 2,
  int? picture,
  Map<String, Object?> overrides = const {},
}) {
  final base = mallCapture('candidate', sequence);
  final frame = RouteKeyframe(base.frame.bytes, 64, 64, {
    ...base.frame.observation,
    'clockEpoch': 'clock',
    'cameraHealth': 'clear',
    'viewEpoch': view,
    'ageMs': 10.0,
    ...overrides,
  });
  final rng = Random(picture ?? sequence);
  return MallCandidateFrame(
    capture: MallCapture(frame, base.analysis),
    generation: generation,
    thumbnail: Uint8List.fromList(List.generate(256, (_) => rng.nextInt(256))),
  );
}

MallCandidateBuffer buffer() => MallCandidateBuffer(
  routeId: 'candidate',
  routeVersion: 1,
  generation: 2,
  incomingId: 'start',
  direction: MallDirection.straight,
);

// A failed assertion must still dispose the real recorder before removing
// the native stream mock. Otherwise the next test receives its late cancel.
List<String> recordCameraEventReceipts(RouteNativeFixture native) {
  final calls = <String>[];
  native.messenger.setMockMethodCallHandler(RouteNativeFixture.events, (
    call,
  ) async {
    calls.add(call.method);
    return null;
  });
  return calls;
}

Future<void> drainCameraEventReceipts(
  WidgetTester t,
  List<String> events,
) async {
  int count(String method) => events.where((call) => call == method).length;
  for (var i = 0; i < 60 && count('cancel') < count('listen'); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await t.pump(const Duration(milliseconds: 10));
  }
  await t.pump();
  expect(
    count('cancel'),
    count('listen'),
    reason: 'Each actual event stream listen must receive cancel before its handler is detached',
  );
  debugPrint('G76-CANDIDATE-STREAM-RECEIPTS: $events');
}

class RecordingHost {
  RecordingHost(this.t, {this.english = false});
  final WidgetTester t;
  final bool english;
  late final MallStore store;
  late final Directory root;
  final vault = TestVault();
  late final MallRecording draft;
  late final AppSettings settings;
  late final RouteNativeFixture native;
  int sequence = 0, analyzed = 0;
  List<String> cameraEvents = const [];
  bool recordingOpened = false;
  bool useAlternate = true;
  String label(String zh, String en) => english ? en : zh;
  List<String> get captures =>
      native.calls.where((c) => c == 'captureKeyframe').toList();
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final alt = File('test/fixtures/route_camera/synthetic-detail-grid-alt.jpg')
      .readAsBytesSync();

  Future<void> open({bool compact = false}) async {
    root = (await t.runAsync(
      () => Directory.systemTemp.createTemp('g111-candidates-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    store = (await t.runAsync(() => MallStore.open(root: root, vault: vault)))!;
    draft = MallRecording(id: 'candidate', name: '測試商場', floor: MallFork.floor)
      ..recordStart(
        name: '入口',
        facing: '向前',
        capture: mallCapture('candidate', 20),
      );
    settings = AppSettings.memory(
      language: english ? AppLanguage.english : AppLanguage.chinese,
    );
    addTearDown(settings.dispose);
    native = RouteNativeFixture()
      ..changeCapture = (result) {
        final n = ++sequence;
        final reply = photoReply(
          result,
          useAlternate && n.isEven ? alt : grid,
          n,
        );
        return reply;
      };
    native.attach();
    cameraEvents = recordCameraEventReceipts(native);
    addTearDown(native.detach);
    const method = MethodChannel('hk.pathguide/route_landmark');
    native.messenger.setMockMethodCallHandler(method, (call) async {
      if (call.method == 'cancel') return null;
      analyzed++;
      return analyzeReply(
        Map<String, Object?>.from(call.arguments as Map),
        Uint8List.fromList([1, sequence, 2]),
      );
    });
    addTearDown(() => native.messenger.setMockMethodCallHandler(method, null));
    final theme = await g15CaptureTheme(t);
    t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
    t.view.devicePixelRatio = 1;
    if (compact) t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        debugShowCheckedModeBanner: false,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<MallSavedMap>(
                MaterialPageRoute(
                  builder: (_) => MallRecordPage(
                    settings: settings,
                    store: store,
                    recording: draft,
                    previewBuilder: (_) => const SizedBox(),
                  ),
                ),
              ),
              child: const Text('Open companion recorder'),
            ),
          ),
        ),
      ),
    );
    await tapLabel(t, 'Open companion recorder');
    recordingOpened = true;
    await tapLabel(
      t,
      label('開啟錄路相機', compact ? 'Start camera' : 'Start recording camera'),
    );
    await waitFor(t, find.text(label('直行', 'Straight')));
    expect(native.current!['monitorHealth'], isTrue);
    expect(native.current!.containsKey('trackWalking'), isFalse);
    await tapLabel(t, label('直行', 'Straight'));
  }

  Future<void> start({bool compact = false}) async {
    await tapLabel(
      t,
      label(
        '開始沿路自動取景',
        compact ? 'Auto capture' : 'Start automatic capture along route',
      ),
    );
  }

  Future<void> waitCount(int n) async =>
      waitFor(t, find.textContaining(label('已暫存 $n 張', '$n held for review')));

  Future<void> review({bool compact = false}) async {
    await tapLabel(
      t,
      label(
        '停止取景，揀沿路相片',
        compact ? 'Choose photos' : 'Stop capture and choose route photos',
      ),
    );
    await waitFor(
      t,
      find.text(
        label('揀沿路相片', compact ? 'Choose photos' : 'Choose route photos'),
      ),
    );
  }

  Future<void> decodedReviewImages() async {
    // The real widget uses MemoryImage, whose codec completes asynchronously
    // in tests. Wait for both selected fixture JPEGs to be drawn, not a mock
    // colored placeholder or a frame captured before decode.
    final imageWidgets = find.byType(Image);
    expect(imageWidgets, findsAtLeastNWidgets(2));
    final decoded = find.byWidgetPredicate(
      (w) => w is RawImage && w.image != null,
    );
    for (var i = 0; i < 60 && decoded.evaluate().length < 2; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(decoded.evaluate().length, greaterThanOrEqualTo(2));
  }

  Future<MallSavedMap> reopen() async {
    // The directory actor's tail was last created by the UI save in the
    // tester's fake-async zone. Run the reopened read in that same zone and
    // pump while actual filesystem/crypto work progresses. Awaiting the
    // actor's fake-zone future wholly in runAsync deadlocks the fixture.
    MallSavedMap? saved;
    Object? error;
    var done = false;
    unawaited(() async {
      try {
        final reopened = await MallStore.open(root: root, vault: vault);
        saved = await reopened.readCurrent(draft.id);
      } catch (e) {
        error = e;
      } finally {
        done = true;
      }
    }());
    for (var i = 0; i < 240 && !done; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(done, isTrue, reason: 'Encrypted store reopen did not complete');
    expect(error, isNull);
    expect(saved, isNotNull);
    return saved!;
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    // Allow channel stop/cancellation to drain before removing the fixture.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    if (recordingOpened) expect(cameraEvents, contains('listen'));
    await drainCameraEventReceipts(t, cameraEvents);
  }
}

void main() {
  test('bounded ordered history, duplicate curation, normal view epoch progression', () {
    final b = buffer();
    expect(b.add(synthetic(1)), isTrue);
    expect(b.add(synthetic(2, picture: 1)), isFalse);
    expect(
      b.add(synthetic(2, picture: 2)),
      isFalse,
      reason: 'duplicate sequence watermark',
    );
    for (var i = 3; i < 17; i++) {
      expect(b.add(synthetic(i, view: i < 8 ? 1 : 2)), isTrue);
    }
    final sequence = b.frames
        .map((f) => f.capture.frame.observation['sequence'])
        .toList();
    expect(sequence, [1, 10, 11, 12, 13, 14, 15, 16]);
    expect(b.frames, hasLength(8));
    expect(b.add(synthetic(17, view: 1)), isFalse);
    final selection = MallCandidateSelection(
      approach: b.frames.last.capture,
      intermediate: [b.frames.first.capture, b.frames[1].capture],
    );
    expect(selection.intermediate, hasLength(2));
    expect(
      () => MallCandidateSelection(
        approach: b.frames.last.capture,
        intermediate: b.frames.take(3).map((f) => f.capture),
      ),
      throwsArgumentError,
    );
  });

  test('rejects invalid provenance, stale sequence/time, camera rotation, health and cross-session', () {
    for (final change in <Map<String, Object?>>[
      {'routeId': 'foreign'},
      {'routeVersion': 2},
      {'cameraHealth': 'shake'},
      {'rotationDegrees': 180},
      {'ageMs': 1001},
      {'viewEpoch': -1},
      {'session': 'foreign'},
      {'generation': 99},
      {'clockEpoch': 'foreign'},
      {'capturedHostSeconds': double.nan},
    ]) {
      final b = buffer();
      expect(b.add(synthetic(1)), isTrue);
      expect(
        b.add(synthetic(2, overrides: change)),
        isFalse,
        reason: change.toString(),
      );
    }
    final b = buffer();
    expect(b.add(synthetic(1)), isTrue);
    expect(b.add(synthetic(2, generation: 99)), isFalse);
    expect(b.add(synthetic(3)), isTrue);
    b.clear();
    expect(b.frames, isEmpty);
    expect(b.add(synthetic(2)), isFalse);
    expect(
      b.add(synthetic(4, overrides: {'capturedHostSeconds': 2.0})),
      isFalse,
    );
  });

  for (final (english, compact) in [
    (false, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'real companion smart capture review, cancellation, explicit approach and manual endpoint ($english,$compact)',
      (t) async {
        final h = RecordingHost(t, english: english);
        try {
          await h.open(compact: compact);
          await h.start(compact: compact);
          await h.waitCount(2);
          expect(h.draft.hasApproach, isFalse);
          expect(h.draft.segmentCount, 0);
          expect(h.native.calls.where((c) => c == 'start'), hasLength(1));
          await captureG15(
            t,
            'g111-m1-collect-${english
                ? 'en-compact'
                : compact
                ? 'zh-compact'
                : 'zh'}',
          );
          await h.review(compact: compact);
          final selected = h.label(
            '候選 2：選作到達前相片',
            compact
                ? 'Before-arrival photo 2'
                : 'Photo 2: use as the before-arrival photo',
          );
          await t.ensureVisible(find.text(selected));
          await t.pumpAndSettle();
          expect(find.text(selected).hitTestable(), findsOneWidget);
          await t.tap(find.text(selected));
          await t.pumpAndSettle();
          if (compact) {
            final semantics = t.ensureSemantics();
            expect(
              find.bySemanticsLabel(
                h.label(
                  '候選 2：選作到達前相片',
                  'Photo 2: use as the before-arrival photo',
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.bySemanticsLabel(h.label('使用所選相片', 'Use selected photos')),
              findsOneWidget,
            );
            semantics.dispose();
          }
          await h.decodedReviewImages();
          await captureG15(
            t,
            'g111-m1-review-${english
                ? 'en-compact'
                : compact
                ? 'zh-compact'
                : 'zh'}',
          );
          await tapLabel(
            t,
            h.label(
              compact ? '取消，手動拍' : '取消，手動補拍',
              compact ? 'Cancel' : 'Cancel and capture manually',
            ),
          );
          await t.pumpAndSettle();
          expect(h.draft.hasApproach, isFalse);
          expect(h.draft.segmentCount, 0);
          // Restart, choose a real accepted approach and one distinct earlier
          // reference. No passage or persisted image exists yet.
          await h.start(compact: compact);
          await h.waitCount(2);
          await h.review(compact: compact);
          await t.ensureVisible(find.text(selected));
          await t.pumpAndSettle();
          expect(find.text(selected).hitTestable(), findsOneWidget);
          await t.tap(find.text(selected));
          await t.pumpAndSettle();
          final earlier = find.text(
            h.label('加入途中參考相片 1', 'Add reference photo 1 along route'),
          );
          await t.ensureVisible(earlier);
          await t.pumpAndSettle();
          expect(earlier.hitTestable(), findsOneWidget);
          await t.tap(earlier);
          await t.pumpAndSettle();
          final readback = find.text(
            h.label('到達前相片：2；途中參考：1張', 'Before arrival 2 · References 1'),
          );
          expect(readback.hitTestable(), findsOneWidget);
          final semantics = t.ensureSemantics();
          expect(
            find.bySemanticsLabel(
              h.label(
                '已選相片 2 作到達前相片，另有 1 張途中參考相片',
                'Photo 2 selected as the before-arrival photo, 1 route reference photos selected',
              ),
            ),
            findsOneWidget,
          );
          semantics.dispose();
          await h.decodedReviewImages();
          // Keep the first (earlier) actual image visible alongside the fixed
          // selected readback and approval controls in the captured frame.
          await t.ensureVisible(find.byType(Image).first);
          await t.pumpAndSettle();
          expect(readback.hitTestable(), findsOneWidget);
          await captureG15(
            t,
            'g111-m2-selected-earlier-${english
                ? 'en-compact'
                : compact
                ? 'zh-compact'
                : 'zh'}',
          );
          await tapLabel(
            t,
            h.label('使用所選相片', compact ? 'Use photos' : 'Use selected photos'),
          );
          final endpoint = h.label(
            '拍攝目的地店門',
            compact ? 'Destination entrance' : 'Capture destination entrance',
          );
          await waitFor(t, find.text(endpoint));
          expect(h.draft.hasApproach, isTrue);
          expect(h.draft.pendingIntermediateCount, 1);
          expect(h.draft.segmentCount, 0);
          expect((await t.runAsync(h.store.list))!, isEmpty);

          // Human still physically captures the actual endpoint and confirms its
          // name + side. Do not use the candidate as a destination photograph.
          final beforeEndpoint = h.sequence;
          await tapLabel(t, endpoint);
          if (compact) {
            // Existing modal details are tested separately; resize for text entry.
            t.view.physicalSize = const Size(430, 932);
            t.platformDispatcher.clearTextScaleFactorTestValue();
            await t.pump(const Duration(milliseconds: 350));
          }
          await waitFor(
            t,
            find.text(h.label('確認目的地資料', 'Confirm destination details')),
          );
          final name = find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.decoration?.labelText == h.label('目的地名稱', 'Destination name'),
          );
          await waitFor(t, name);
          await t.enterText(name, '測試書店');
          await tapLabel(
            t,
            h.label('入口位於行走方向嘅邊一側', 'Entrance side as you approached'),
          );
          await tapLabel(t, h.label('右邊', 'on your right'));
          await tapLabel(t, h.label('確認目的地', 'Confirm destination'));
          await waitFor(
            t,
            find.text(h.label('已記錄目的地：測試書店', 'Destination recorded: 測試書店')),
          );
          expect(h.sequence, greaterThan(beforeEndpoint));
          expect(h.draft.segmentCount, 1);
          expect(h.draft.newIntermediateCount, 1);
          expect(h.native.calls.where((c) => c == 'start'), hasLength(1));
          await captureG15(
            t,
            'g111-m2-manual-endpoint-${english
                ? 'en'
                : compact
                ? 'zh-compact'
                : 'zh'}',
          );
          final finish = find.text(
            h.label('完成錄製，檢查路線', 'Finish recording and review route'),
          );
          expect(finish.hitTestable(), findsOneWidget);
          await t.tap(finish);
          await t.pump(const Duration(milliseconds: 350));
          await waitFor(t, find.byType(MallTopologyPage));
          final topology = t.widget<MallTopologyPage>(
            find.byType(MallTopologyPage),
          );
          expect(topology.unsaved, isTrue);
          expect(
            topology.map.segments.values.single.intermediateViewIds,
            hasLength(1),
          );
          expect(topology.map.search('測試書店'), hasLength(1));
          expect((await t.runAsync(h.store.list))!, isEmpty);
          expect(h.native.calls.where((c) => c == 'stop'), hasLength(1));
          final passage = find.byKey(
            ValueKey(
              'mall-topology-passage-${topology.map.segments.values.single.id}',
            ),
          );
          // Newly added route-health summary precedes the details. At 320x568
          // with 2x English fonts the passage tile is initially outside the
          // lazy list. Exercise the actual review scroll, not an absent element.
          final topologyList = find.descendant(
            of: find.byType(MallTopologyPage),
            matching: find.byType(ListView),
          );
          expect(topologyList, findsOneWidget);
          final scroll = find.descendant(
            of: topologyList,
            matching: find.byType(Scrollable),
          );
          expect(scroll, findsOneWidget);
          await t.scrollUntilVisible(passage, 120, scrollable: scroll);
          await t.pumpAndSettle();
          if (compact) {
            expect(
              t.state<ScrollableState>(scroll).position.pixels,
              greaterThan(0),
            );
          }
          expect(passage.hitTestable(), findsOneWidget);
          final referenceLabel = find.descendant(
            of: passage,
            matching: find.textContaining(
              h.label(
                '1 張較早沿途參照（進度證據，唔係終點）',
                '1 earlier reference views (progress only, not arrival)',
              ),
            ),
          );
          expect(referenceLabel, findsOneWidget);
          expect(referenceLabel.hitTestable(), findsOneWidget);
          await captureG15(
            t,
            'g111-m4-unsaved-topology-${english
                ? 'en'
                : compact
                ? 'zh-compact'
                : 'zh'}',
          );
          final returnReview = find.byKey(
            const ValueKey('mall-topology-return-review'),
          );
          expect(returnReview.hitTestable(), findsOneWidget);
          await t.tap(returnReview);
          await t.pumpAndSettle();
          await waitFor(t, find.text(h.label('儲存路線', 'Save route')));
          expect(
            (await t.runAsync(h.store.list))!,
            isEmpty,
            reason: 'Returning from read-only preview never saves the map',
          );
          await tapLabel(t, h.label('儲存路線', 'Save route'));
          await waitFor(t, find.text('Open companion recorder'));
          final saved = await h.reopen();
          final edge = saved.map.segments.values.single;
          expect(edge.intermediateViewIds, hasLength(1));
          expect(edge.orderedViewIds, hasLength(3));
          final ordered = [
            for (final id in edge.orderedViewIds)
              saved.views.singleWhere((view) => view.viewId == id),
          ];
          expect(ordered.every((view) => view.nodeId == edge.id), isTrue);
          final seq = ordered
              .map((view) => view.observation['sequence'] as int)
              .toList();
          expect(seq[0], lessThan(seq[1]));
          expect(seq[1], lessThan(seq[2]));
          expect(seq[2], greaterThan(beforeEndpoint));
          expect(saved.map.search('測試書店'), hasLength(1));
          expect(
            saved.media.keys,
            containsAll([
              for (final view in ordered) ...[view.imageSha, view.featureSha!],
            ]),
          );
          expect(h.draft.newIntermediateCount, 0);
        } finally {
          await h.close();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets(
    'late view change during analysis and review cannot install approach; manual fallback',
    (t) async {
      final h = RecordingHost(t);
      try {
        await h.open();
        h.native.latestViewEpoch = 9;
        await h.start();
        await h.waitCount(0);
        for (var i = 0; i < 15; i++) {
          await t.pump(const Duration(milliseconds: 100));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
        }
        expect(h.analyzed, greaterThan(0));
        expect(h.draft.hasApproach, isFalse);
        expect(find.textContaining('已暫存 0 張'), findsOneWidget);
        await tapLabel(t, '停止取景，揀沿路相片');
        await waitFor(t, find.textContaining('未有可覆核嘅清晰候選'));
        h.native.latestViewEpoch = null;
        await h.start();
        await h.waitCount(2);
        await h.review();
        await tapLabel(t, '候選 1：選作到達前相片');
        h.native.latestViewHealth = 'shake';
        await tapLabel(t, '使用所選相片');
        await waitFor(t, find.textContaining('候選已過期'));
        expect(h.draft.hasApproach, isFalse);
        h.native.latestViewHealth = null;
        await tapLabel(t, '拍攝到達前嘅畫面');
        await waitFor(t, find.text('拍攝目的地店門'));
        expect(h.draft.hasApproach, isTrue);
        expect(h.native.calls.where((c) => c == 'start'), hasLength(1));
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'one approved smart approach without extra views still reviews unsaved map before saving',
    (t) async {
      final h = RecordingHost(t);
      try {
        await h.open();
        await h.start();
        await h.waitCount(2);
        await h.review();
        await tapLabel(t, '候選 2：選作到達前相片');
        await tapLabel(t, '使用所選相片');
        await waitFor(t, find.text('拍攝目的地店門'));
        expect(h.draft.pendingIntermediateCount, 0);
        await tapLabel(t, '拍攝目的地店門');
        await waitFor(t, find.text('確認目的地資料'));
        final name = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == '目的地名稱',
        );
        await waitFor(t, name);
        await t.enterText(name, '單相測試店');
        await tapLabel(t, '入口位於行走方向嘅邊一側');
        await tapLabel(t, '右邊');
        await tapLabel(t, '確認目的地');
        await waitFor(t, find.text('完成錄製，檢查路線'));
        expect(h.draft.newIntermediateCount, 0);
        await tapLabel(t, '完成錄製，檢查路線');
        await waitFor(t, find.byType(MallTopologyPage));
        expect((await t.runAsync(h.store.list))!, isEmpty);
        await t.tap(find.byKey(const ValueKey('mall-topology-return-review')));
        await t.pumpAndSettle();
        await waitFor(t, find.text('儲存路線'));
        expect((await t.runAsync(h.store.list))!, isEmpty);
        await tapLabel(t, '儲存路線');
        await waitFor(t, find.text('Open companion recorder'));
        final saved = await h.reopen();
        expect(saved.map.segments.values.single.intermediateViewIds, isEmpty);
        expect(saved.map.search('單相測試店'), hasLength(1));
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'manual action cancels pending smart request, late result not applied',
    (t) async {
      final h = RecordingHost(t);
      try {
        await h.open();
        h.native.delayCapture = true;
        await h.start();
        for (var i = 0; i < 20 && h.native.captureReply == null; i++) {
          await t.pump(const Duration(milliseconds: 100));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
        }
        expect(h.native.captureReply, isNotNull);
        final late = h.native.captureReply!;
        final oldResponse = h.native.capturedResponse;
        h.native.delayCapture = false;
        await tapLabel(t, '拍攝到達前嘅畫面');
        await waitFor(t, find.text('拍攝目的地店門'));
        late.complete(oldResponse);
        await t.pumpAndSettle();
        expect(h.draft.hasApproach, isTrue);
        expect(h.draft.segmentCount, 0);
        expect(h.native.calls, contains('cancelKeyframe'));
        expect(h.native.calls.where((c) => c == 'start'), hasLength(1));
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'background/interruption withdraws open review and retains manual draft',
    (t) async {
      final h = RecordingHost(t);
      try {
        await h.open();
        await h.start();
        await h.waitCount(2);
        await h.review();
        await tapLabel(t, '候選 1：選作到達前相片');
        h.native.sendEvent('paused');
        await waitFor(t, find.text('候選已撤回。返回手動錄路。'));
        final use = find.widgetWithText(FilledButton, '使用所選相片');
        expect(t.widget<FilledButton>(use).onPressed, isNull);
        await tapLabel(t, '取消，手動補拍');
        await waitFor(t, find.text('開啟錄路相機'));
        expect(h.draft.hasApproach, isFalse);
        expect(h.draft.segmentCount, 0);
        expect(h.draft.unfinished, isNotEmpty);
      } finally {
        await h.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'camera curation rejects dark or low detail before landmark analysis',
    (t) async {
      final native = RouteNativeFixture();
      native.attach();
      final cameraEvents = recordCameraEventReceipts(native);
      addTearDown(native.detach);
      final camera = MallCamera();
      const channel = MethodChannel('hk.pathguide/route_landmark');
      var analyzeCalls = 0;
      native.messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        analyzeCalls++;
        return analyzeReply(
          Map<String, Object?>.from(call.arguments as Map),
          Uint8List.fromList([1, 2, 3]),
        );
      });
      addTearDown(
        () => native.messenger.setMockMethodCallHandler(channel, null),
      );
      try {
        await t.runAsync(() async {
          await camera.start('candidate', 1, monitorHealth: true);
          expect(await camera.captureCandidate(), isNull);
          expect(analyzeCalls, 0);
          await camera.stop();
        });
      } finally {
        camera.dispose();
        await t.pump();
        expect(cameraEvents, contains('listen'));
        await drainCameraEventReceipts(t, cameraEvents);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
