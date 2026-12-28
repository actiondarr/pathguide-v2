import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show analyzeReply, photoReply, tapLabel, waitFor;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';
import 'support/g15_capture.dart';

class _RecordedShop {
  _RecordedShop() {
    gate = draft.recordStart(
      name: 'A入口',
      facing: '向商場內',
      capture: mallCapture(draft.id, 1),
    );
    draft.connectGate(
      MallGate(
        gate.id,
        const Coordinate(22.317, 114.174),
        accuracy: 4,
        stepFree: true,
      ),
    );
    draft.beginSegment(MallDirection.straight);
    draft.recordApproach(mallCapture(draft.id, 2));
    arrival = draft.finishSegment(
      name: '書店門外',
      capture: mallCapture(draft.id, 3),
      door: const MallDoorDetails(name: '書店', side: MallSide.right),
    );
  }
  final draft = MallRecording(
    id: 'arrival-departure-fixture',
    name: '測試商場',
    floor: const MallFloor('floor-g', '地下'),
  );
  late final MallStart gate;
  late final MallSegment arrival;
}

RouteNativeFixture _mockCamera() {
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  var sequence = 40;
  final native = RouteNativeFixture()
    ..changeCapture = (result) => photoReply(result, grid, ++sequence);
  native.attach();
  addTearDown(native.detach);
  const vision = MethodChannel('hk.pathguide/route_landmark');
  native.messenger.setMockMethodCallHandler(vision, (call) async {
    if (call.method == 'cancel') return null;
    return analyzeReply(
      Map<String, Object?>.from(call.arguments as Map),
      Uint8List.fromList([sequence, 1, 2]),
      text: const ['A入口'],
    );
  });
  addTearDown(() => native.messenger.setMockMethodCallHandler(vision, null));
  return native;
}

void main() {
  testWidgets(
    'companion records a separate actual departure and outward arrival, cancels then confirms exit, saves and reopens',
    (tester) async {
      tester.view.physicalSize = const Size(450, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = _RecordedShop();
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('record-mall-departure-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      final (store, original) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: vault);
        return (store, await store.saveRecording(fixture.draft));
      }))!;
      final draft = MallRecording(
        id: original.map.id,
        name: original.map.name,
        floor: fixture.draft.floor,
        existing: original,
      );
      final native = _mockCamera();
      MallSavedMap? returned;
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  returned = await Navigator.of(context).push<MallSavedMap>(
                    MaterialPageRoute(
                      builder: (_) => MallRecordPage(
                        settings: AppSettings.memory(),
                        recording: draft,
                        store: store,
                        previewBuilder: (_) => const SizedBox(),
                      ),
                    ),
                  );
                },
                child: const Text('Open recorder'),
              ),
            ),
          ),
        ),
      );
      await tapLabel(tester, 'Open recorder');
      await tapLabel(tester, '開啟錄路相機');
      await tapLabel(tester, '到達已錄位置後繼續');
      await tapLabel(tester, 'A入口，向商場內');
      await tapLabel(tester, '我已到達，開始核對');
      await tapLabel(tester, '位置及面向相同，繼續');
      await waitFor(tester, find.text('左轉'));
      expect(draft.incomingId, fixture.gate.id);
      expect(
        find.text('記錄戶外出口'),
        findsNothing,
        reason: 'An inward start alone is not an outward exit.',
      );
      await tapLabel(tester, '更多操作');
      await tapLabel(tester, '到達已錄位置後繼續');
      await tapLabel(tester, '書店門外，由A入口行過嚟嘅方向');
      await tapLabel(tester, '我已到達，開始核對');
      await tapLabel(tester, '位置及面向相同，繼續');
      await waitFor(tester, find.text('由目的地另錄離開方向'));
      expect(
        find.text('記錄戶外出口'),
        findsNothing,
        reason: 'The destination is not the matching outdoor gate.',
      );
      // Two live checks have already run. Neither saved a departure.
      final beforeDeparture = native.calls.length;
      expect(native.calls.where((call) => call == 'captureKeyframe'), hasLength(2));
      await tapLabel(tester, '由目的地另錄離開方向');
      await tester.pumpAndSettle();
      expect(find.text('另錄離開方向'), findsOneWidget);
      await captureG15(tester, 'g110-a5-departure-confirm');
      await tapLabel(tester, '取消');
      expect(draft.incomingId, fixture.arrival.id);
      expect(native.calls.skip(beforeDeparture).where((call) => call == 'captureKeyframe'), isEmpty);
      await tapLabel(tester, '由目的地另錄離開方向');
      await tapLabel(tester, '已面向離開方向，拍攝');
      await waitFor(tester, find.textContaining('已另錄 書店門外'));
      final departure = draft.build().starts[draft.incomingId]!;
      expect(departure.nodeId, fixture.arrival.toId);
      expect(departure.id, isNot(fixture.gate.id));
      expect(departure.viewId, isNot(fixture.arrival.endViewId));
      expect(
        draft.segmentCount,
        1,
        reason: 'New pose must not fabricate reverse segments.',
      );
      final destination = original.map.shops.values.single;
      expect(draft.build().route(fixture.gate.id, destination.id), isNotNull);
      expect(
        native.calls.skip(beforeDeparture).where((call) => call == 'captureKeyframe'),
        hasLength(1),
      );
      expect(find.text('記錄戶外出口'), findsNothing);

      await tapLabel(tester, '直行');
      await tapLabel(tester, '拍攝到達前嘅畫面');
      await waitFor(tester, find.text('拍攝固定位置／分叉'));
      await tapLabel(tester, '拍攝固定位置／分叉');
      await waitFor(tester, find.text('確認分叉'));
      final position = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(position);
      await tester.tap(position);
      await tester.pumpAndSettle();
      await tester.tap(find.text('A入口').hitTestable().last);
      await tester.pumpAndSettle();
      await tapLabel(tester, '確認記低');
      await waitFor(tester, find.text('記錄戶外出口'));
      final arrival = draft.incomingId!;
      final mapBeforeExit = draft.build();
      expect(mapBeforeExit.segments[arrival]!.fromId, departure.nodeId);
      expect(mapBeforeExit.segments[arrival]!.toId, fixture.gate.nodeId);
      expect(
        mapBeforeExit.segments[arrival]!.endViewId,
        isNot(fixture.gate.viewId),
      );
      expect(draft.segmentCount, 2);
      expect(
        native.calls.skip(beforeDeparture).where((call) => call == 'captureKeyframe'),
        hasLength(3),
      );

      Future<void> chooseGate() async {
        await tapLabel(tester, '記錄戶外出口');
        final option = find.textContaining('A入口 · 向商場內 · ');
        expect(option, findsOneWidget);
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(find.text('確認實際戶外出口'), findsOneWidget);
      }

      await chooseGate();
      await captureG15(tester, 'g110-a5-outward-exit-confirm');
      await tapLabel(tester, '取消');
      expect(draft.exits, isEmpty);
      await chooseGate();
      await tapLabel(tester, '已實際到達並面向戶外');
      await waitFor(tester, find.text('已記錄戶外出口：A入口。路線未儲存。'));
      expect(draft.exits.single.gateStartId, fixture.gate.id);
      expect(draft.exits.single.arrivalSegmentId, arrival);
      expect(
        find.text('記錄戶外出口'),
        findsNothing,
        reason: 'Same outward arrival cannot be linked twice.',
      );
      expect(
        native.calls.skip(beforeDeparture).where((call) => call == 'captureKeyframe'),
        hasLength(3),
        reason: 'Use independently recorded outward arrival, not an inward image or fabricated duplicate.',
      );
      await tapLabel(tester, '完成錄製，檢查路線');
      await waitFor(tester, find.text('已核實戶外出口：A入口'));
      await captureG15(tester, 'g110-a5-recorded-exit-review');
      await tapLabel(tester, '儲存路線');
      await waitFor(tester, find.text('Open recorder'));
      expect(returned, isNotNull);
      // Keep the path-scoped store actor in the Flutter test zone and pump
      // actual file I/O between frames. Awaiting a newly opened actor from
      // runAsync after a widget-originated write can strand the fake-zone tail.
      MallSavedMap? reopenedResult;
      Object? reopenError;
      final reopenFuture = MallStore.open(root: root, vault: vault)
          .then((reopened) => reopened.readCurrent(original.map.id))
          .then<void>(
            (saved) => reopenedResult = saved,
            onError: (Object error) => reopenError = error,
          );
      for (
        var i = 0;
        i < 1200 && reopenedResult == null && reopenError == null;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      expect(reopenError, isNull);
      expect(
        reopenedResult,
        isNotNull,
        reason: 'Reopen must complete from disk',
      );
      await reopenFuture;
      final reopened = reopenedResult!;
      final exit = reopened.map.exits.values.single;
      expect(exit.gateStartId, fixture.gate.id);
      expect(exit.arrivalSegmentId, arrival);
      expect(reopened.map.route(fixture.gate.id, destination.id), isNotNull);
      expect(reopened.map.starts[departure.id]?.nodeId, fixture.arrival.toId);
      expect(reopened.map.segments.length, 2);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
  testWidgets(
    'English outward confirmation cannot link a stale arrival after camera interruption',
    (tester) async {
      tester.view.physicalSize = const Size(450, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = _RecordedShop();
      final draft = fixture.draft;
      draft.recordStart(
        name: '書店門外',
        facing: 'Along the photographed direction',
        capture: mallCapture(draft.id, 4),
        existingNodeId: fixture.arrival.toId,
      );
      draft.beginSegment(MallDirection.straight);
      draft.recordApproach(mallCapture(draft.id, 5));
      final outward = draft.finishSegment(
        name: 'A入口',
        existingNodeId: fixture.gate.nodeId,
        capture: mallCapture(draft.id, 6),
      );
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('stale-outward-arrival-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final store = (await tester.runAsync(
        () => MallStore.open(root: root, vault: TestVault()),
      ))!;
      final native = _mockCamera();
      await tester.pumpWidget(
        MaterialApp(
          home: MallRecordPage(
            settings: AppSettings.memory(language: AppLanguage.english),
            recording: draft,
            store: store,
            previewBuilder: (_) => const SizedBox(),
          ),
        ),
      );
      await tapLabel(tester, 'Start recording camera');
      await tapLabel(tester, 'Record outdoor exit');
      final option = find.textContaining('A入口 · 向商場內 · ');
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(find.text('Confirm actual outdoor exit'), findsOneWidget);
      native.sendEvent('paused');
      await waitFor(tester, find.text('Camera paused.'));
      await tapLabel(tester, 'At the actual gate, facing outdoors');
      expect(draft.incomingId, isNull);
      expect(
        draft.exits,
        isEmpty,
        reason: 'A stale modal cannot attest an arrival invalidated by interruption.',
      );
      await tapLabel(tester, 'Start recording camera');
      expect(find.text('Record outdoor exit'), findsNothing);
      await tapLabel(tester, 'Continue after reaching a recorded position');
      await tapLabel(tester, 'A入口, facing as you approach from 書店門外');
      await tapLabel(tester, 'I’m here, check position');
      await tapLabel(tester, 'Same position and facing, continue');
      await waitFor(tester, find.text('Record outdoor exit'));
      expect(draft.incomingId, outward.id);
      await tapLabel(tester, 'Record outdoor exit');
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tapLabel(tester, 'At the actual gate, facing outdoors');
      await waitFor(
        tester,
        find.text('Outdoor exit recorded: A入口. The route is not saved yet.'),
      );
      expect(draft.exits.single.arrivalSegmentId, outward.id);
      expect(draft.exits.single.gateStartId, fixture.gate.id);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
