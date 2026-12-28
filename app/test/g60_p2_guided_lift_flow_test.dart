import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'mall_page_test.dart' show field;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

Future<MallDraftRecord> recordWait(
  G60GuidedHost h, {
  bool uncertainStop = false,
}) async {
  await h.begin();
  await h.startPoint();
  await h.press('直行');
  await h.wait(find.text('拍攝到達前嘅畫面'));
  await h.press('拍攝到達前嘅畫面');
  await h.wait(find.text('拍攝固定位置／分叉'));
  await h.fork('A候梯');
  final before = await h.persisted();
  expect(before.snapshot.map!.segments, hasLength(1));
  expect(before.snapshot.map!.lifts, isEmpty);
  if (uncertainStop) h.native.stopStatus = 'stop_unconfirmed';
  expect(find.text('記錄升降機候梯點'), findsOneWidget);
  await h.press('記錄升降機候梯點');
  await h.enter('升降機組別', 'A組');
  await h.press('確認候梯位置');
  await h.wait(find.text(uncertainStop ? '重試停止相機' : '確認已到達另一樓層'));
  final pending = await h.persisted();
  expect(pending.entry.draftId, before.entry.draftId);
  expect(
    pending.snapshot.map!.segments.keys,
    before.snapshot.map!.segments.keys,
  );
  expect(pending.snapshot.map!.lifts, hasLength(1));
  expect(
    pending.snapshot.pendingLiftWaitId,
    pending.snapshot.map!.lifts.values.single.waitId,
  );
  expect(pending.snapshot.map!.lifts.values.single.exitId, isNull);
  expect(pending.snapshot.floor.label, '地下');
  expect(h.leases, 1);
  expect(h.stops, greaterThanOrEqualTo(1));
  expect(find.text('直行'), findsNothing);
  expect(find.byType(MallRecordPage), findsOneWidget);
  await h.expectNoPublished();
  return pending;
}

Future<void> chooseFloor(G60GuidedHost h, String floor) async {
  await h.press('確認已到達另一樓層');
  await h.enter('樓層名稱', floor);
  await h.press('已到達此樓層，繼續錄製');
}

Future<void> fillExit(G60GuidedHost h, List<String> ocr) async {
  h.ocr = ocr;
  await h.press('拍攝升降機出口');
  final name = field('起點名稱');
  await h.wait(name);
  expect(
    h.t.widget<TextField>(name).controller!.text,
    ocr.contains('L1') && ocr.contains('A出口') ? 'A出口' : 'L1A組升降機出口1',
    reason: 'Use a unique sign name or editable floor-and-group label, never an ambiguous shop name. This is not floor evidence.',
  );
  await h.enter('起點名稱', 'A出口');
  await h.press('右');
  await h.wait(find.text('確認同一組升降機 A組 嘅出口及面向'));
  expect(find.text('確認記低'), findsNothing);
  expect(find.text('確認出口樓層及面向'), findsOneWidget);
}

Future<void> confirmSign(G60GuidedHost h, String sign) async {
  await h.enter('現場樓層牌文字', sign);
  await h.press('確認出口樓層及面向');
}

void main() {
  testWidgets(
    'P2 actual same draft lift wait and floor selection reject origin and wrong-floor photo before fresh verified pair',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'P2 synthetic mall');
      await h.setup();
      try {
        final wait = await recordWait(h);
        final originViews = wait.snapshot.views.length;
        final sequenceAtWait = h.sequence;
        await captureG15(t, 'g60-p2-confirmed-wait-camera-stopped');

        await chooseFloor(h, 'G/F'); // alias of original 地下 must be rejected.
        await h.wait(find.textContaining('請核對實際到達嘅另一樓層'));
        final rejected = await h.persisted();
        expect(rejected.entry.revision, wait.entry.revision);
        expect(rejected.snapshot.floor.label, '地下');
        expect(rejected.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(h.leases, 1);
        expect(h.sequence, sequenceAtWait);

        await chooseFloor(h, 'L1');
        await h.wait(find.text('拍攝升降機出口'));
        final selected = await h.persisted();
        expect(selected.entry.draftId, wait.entry.draftId);
        expect(selected.snapshot.floor.label, 'L1');
        expect(selected.snapshot.map!.floors, hasLength(2));
        expect(
          selected.snapshot.pendingLiftWaitId,
          wait.snapshot.pendingLiftWaitId,
        );
        expect(selected.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(selected.snapshot.views.length, originViews);
        expect(h.leases, 2);
        expect(h.sequence, sequenceAtWait);
        await captureG15(t, 'g60-p2-selected-new-floor');

        // A positive OCR reading of a different floor is not enough.
        // Even a matching human sign entry must reject that actual L3 photo
        // when the declared target is L1.
        await fillExit(h, ['L3', 'A出口']);
        await confirmSign(h, 'L3');
        await h.wait(find.textContaining('樓層牌未能核對'));
        final wrong = await h.persisted();
        expect(wrong.entry.revision, selected.entry.revision);
        expect(wrong.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(wrong.snapshot.map!.starts, hasLength(1));
        expect(wrong.snapshot.views.length, originViews);
        expect(h.sequence, sequenceAtWait + 1);
        await h.expectNoPublished();

        // OCR can fail, but typing the floor without explicit visual
        // attestation must keep the confirmation disabled. Cancel instead of
        // claiming the synthetic checkerboard is real floor-sign evidence.
        await fillExit(h, []);
        final absent = find.ancestor(
          of: find.text('確認出口樓層及面向'),
          matching: find.byType(FilledButton),
        );
        expect(t.widget<FilledButton>(absent).onPressed, isNull);
        await h.enter('現場樓層牌文字', 'L1');
        await h.wait(find.text('我已親眼核實相片內固定樓層牌及面向'));
        final confirm = find.ancestor(
          of: find.text('確認出口樓層及面向'),
          matching: find.byType(FilledButton),
        );
        expect(t.widget<FilledButton>(confirm).onPressed, isNull);
        await h.press('取消');
        await h.wait(find.text('拍攝升降機出口'));
        final missing = await h.persisted();
        expect(missing.entry.revision, selected.entry.revision);
        expect(missing.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(missing.snapshot.views.length, originViews);
        expect(h.sequence, sequenceAtWait + 2);

        // A correctly photographed floor sign confirms only the floor.
        // Without a landmark name, even pressing Confirm cannot pair or save.
        h.ocr = ['L1'];
        await h.press('拍攝升降機出口');
        await h.wait(field('起點名稱'));
        expect(
          h.t.widget<TextField>(field('起點名稱')).controller!.text,
          'L1A組升降機出口1',
        );
        expect(h.t.widget<TextField>(field('現場樓層牌文字')).controller!.text, 'L1');
        // A suggested display name is editable and is never floor evidence.
        await h.enter('起點名稱', '');
        await h.press('確認出口樓層及面向');
        await h.wait(find.text('請填寫'));
        expect(
          (await h.persisted()).snapshot.map!.lifts.values.single.exitId,
          isNull,
        );
        expect((await h.persisted()).snapshot.views, hasLength(originViews));
        await h.press('取消');
        await h.wait(find.text('拍攝升降機出口'));

        await fillExit(h, ['L1', 'A出口']);
        await confirmSign(h, 'L1');
        await h.wait(find.textContaining('已配對 A組'));
        final paired = await h.persisted();
        expect(paired.entry.draftId, wait.entry.draftId);
        expect(paired.snapshot.pendingLiftWaitId, isNull);
        expect(paired.snapshot.map!.lifts.values.single.floorSign, 'L1');
        final exit = paired.snapshot.map!.lifts.values.single.exitId!;
        final exitNode = paired.snapshot.map!.anchorNode(exit)!;
        expect(exitNode.floorId, paired.snapshot.floor.id);
        expect(exitNode.name, 'A出口');
        expect(paired.snapshot.map!.starts, hasLength(2));
        expect(paired.snapshot.views.length, originViews + 1);
        expect(h.sequence, sequenceAtWait + 4);
        expect(h.leases, 2);
        expect(await h.t.runAsync(h.store.list), isEmpty);
        await captureG15(t, 'g60-p2-verified-paired-lift');
        expect(find.text('直行'), findsOneWidget);
        // At the next lift wait, a saved group name can be reused or changed.
        // Merely selecting a suggestion must not record another lift.
        await h.press('直行');
        await h.press('拍攝到達前嘅畫面');
        await h.fork('另一個候梯點');
        await h.press('記錄升降機候梯點');
        final groups = find.byTooltip('揀已錄升降機組別');
        await h.wait(groups);
        await t.ensureVisible(groups);
        await t.tap(groups);
        await t.pumpAndSettle();
        await h.press('A組');
        expect(t.widget<TextField>(field('升降機組別')).controller!.text, 'A組');
        expect((await h.persisted()).snapshot.map!.lifts, hasLength(1));
        await h.enter('升降機組別', 'B組');
        expect(t.widget<TextField>(field('升降機組別')).controller!.text, 'B組');
        await h.press('取消');
        expect((await h.persisted()).snapshot.map!.lifts, hasLength(1));
        await h.expectNoPublished();
        await h.keepAndLeave();
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'P2 actual unconfirmed camera stop, interrupted exit and process reopen retain only the same pending lift',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'P2 interrupted mall');
      await h.setup();
      try {
        final wait = await recordWait(h, uncertainStop: true);
        expect(find.text('確認已到達另一樓層'), findsNothing);
        expect(find.text('拍攝升降機出口'), findsNothing);
        h.native.stopStatus = 'stopped';
        await h.press('重試停止相機');
        await h.wait(find.text('確認已到達另一樓層'));
        expect(h.leases, 1);
        await chooseFloor(h, 'L1');
        await h.wait(find.text('拍攝升降機出口'));
        expect(h.leases, 2);
        final selected = await h.persisted();
        expect(
          selected.snapshot.pendingLiftWaitId,
          wait.snapshot.pendingLiftWaitId,
        );

        await fillExit(h, ['L1', 'A出口']);
        // Interrupt after an actual capture and before final human attestation.
        // The stale image cannot become an exit when the app resumes.
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pump(const Duration(milliseconds: 500));
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump(const Duration(milliseconds: 500));
        await confirmSign(h, 'L1');
        await h.wait(find.text('開啟出口錄路相機'));
        final interrupted = await h.persisted();
        expect(interrupted.entry.revision, selected.entry.revision);
        expect(
          interrupted.snapshot.pendingLiftWaitId,
          wait.snapshot.pendingLiftWaitId,
        );
        expect(interrupted.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(interrupted.snapshot.views.length, wait.snapshot.views.length);
        await captureG15(t, 'g60-p2-interrupted-exit-held');
        final leases = h.leases, sequence = h.sequence;
        await h.keepAndLeave();
        await h.close();
        await h.reopen();
        await h.showManagement();
        await h.press('繼續智能錄路草稿：P2 interrupted mall');
        await h.wait(find.text('開啟出口錄路相機'));
        expect(h.leases, leases);
        expect(h.sequence, sequence);
        final page = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(
          page.guidedSession!.pendingLiftWaitId,
          wait.snapshot.pendingLiftWaitId,
        );
        expect(page.recording.floor.label, 'L1');
        expect(page.recording.incomingId, isNull);
        expect(page.recording.direction, isNull);
        await h.press('開啟出口錄路相機');
        await h.wait(find.text('拍攝升降機出口'));
        expect(h.leases, leases + 1);
        await fillExit(h, ['L1', 'A出口']);
        await confirmSign(h, 'L1');
        await h.wait(find.textContaining('已配對 A組'));
        final paired = await h.persisted();
        expect(paired.entry.draftId, wait.entry.draftId);
        expect(paired.snapshot.pendingLiftWaitId, isNull);
        expect(paired.snapshot.map!.lifts.values.single.exitId, isNotNull);
        expect(paired.snapshot.views.length, wait.snapshot.views.length + 1);
        expect(h.sequence, sequence + 1);
        await h.keepAndLeave();
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'P2 cancelled guided lift resumes only at verified wait and cannot pair from arbitrary upper-floor start',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'P2 cancelled mall');
      await h.setup();
      try {
        final wait = await recordWait(h);
        Future<void> cancel() async {
          await h.press('取消升降機接駁');
          await h.press('保留候梯位置並取消');
          await h.wait(find.text('開啟錄路相機'));
          final cancelled = await h.persisted();
          expect(cancelled.entry.draftId, wait.entry.draftId);
          expect(cancelled.snapshot.pendingLiftWaitId, isNull);
          expect(cancelled.snapshot.map!.lifts.values.single.exitId, isNull);
          await h.expectNoPublished();
        }

        await cancel();
        await h.press('開啟錄路相機');
        await h.press('到達已錄位置後繼續');
        await h.press('南門，拍攝方向右邊');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('直行'));
        expect(find.text('繼續未配對升降機'), findsNothing);
        await h.press('更多操作');
        expect(find.textContaining('配對升降機 A組 ·'), findsNothing);
        await h.press('到達已錄位置後繼續');
        await h.press('A候梯，由南門行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('繼續未配對升降機'));
        await h.press('繼續未配對升降機');
        await h.wait(find.text('繼續未配對升降機 A組'));
        await h.press('確認候梯位置');
        await h.wait(find.text('確認已到達另一樓層'));
        final resumed = await h.persisted();
        expect(
          resumed.snapshot.pendingLiftWaitId,
          wait.snapshot.pendingLiftWaitId,
        );
        expect(resumed.snapshot.map!.lifts, hasLength(1));
        expect(resumed.snapshot.map!.lifts.values.single.exitId, isNull);
        await chooseFloor(h, 'L1');
        await h.wait(find.text('拍攝升降機出口'));
        await cancel();

        // At this upper floor a normal newly photographed start is NOT a
        // verified lift exit. The old manual pair menu must not be exposed.
        await h.press('開啟錄路相機');
        await h.wait(find.text('記錄起點'));
        h.ocr = ['普通起點'];
        await h.press('記錄起點');
        await h.enter('起點名稱', '普通起點');
        await h.press('右');
        await h.press('確認記低');
        await h.wait(find.text('已記低 普通起點'));
        await h.press('更多操作');
        expect(find.textContaining('配對升降機 A組 ·'), findsNothing);
        expect(find.text('繼續未配對升降機'), findsNothing);
        await h.press('返回錄路');
        final safe = await h.persisted();
        expect(safe.snapshot.map!.starts, hasLength(2));
        expect(safe.snapshot.pendingLiftWaitId, isNull);
        expect(safe.snapshot.map!.lifts.values.single.exitId, isNull);
        await h.keepAndLeave();
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
