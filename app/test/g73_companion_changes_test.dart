import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_guided_session.dart';

import 'support/mall_fixture.dart';
import 'support/g60_guided_fixture.dart';
import 'g64_d3_targeted_repair_test.dart' show tapVisible;
import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;

import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';

import 'g64_d3_mall_history_test.dart' show seed;

import 'package:pathguide/mall/mall_record_page.dart';

import 'captured_route_store_test.dart' show TestVault;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('undo removes one fresh leaf, localizes nothing and retains every published media blob and other draft', () async {
    final root = await Directory.systemTemp.createTemp('g73-leaf-');
    addTearDown(() => root.delete(recursive: true));
    final fork = MallFork(),
        store = await MallStore.open(root: root, vault: TestVault()),
        journal = await MallDraftJournal.open(root: root, vault: TestVault());
    final saved = await store.saveRecording(fork.recording);
    final work = MallRecording(
      id: saved.map.id,
      name: saved.map.name,
      floor: MallFork.floor,
      existing: saved,
    );
    work.describeRepair(fork.book.id, [fork.bookShop.id]);
    final session = await MallGuidedSession.begin(work, store, journal);
    work.continueFrom(fork.corridor.id);
    work.beginSegment(MallDirection.left);
    work.recordApproach(mallCapture(fork.map.id, 31));
    final leaf = work.finishSegment(
      name: '新門口',
      capture: mallCapture(fork.map.id, 32),
      door: const MallDoorDetails(name: '新店', side: MallSide.left),
    );
    expect(work.undoableLeafId, leaf.id);
    await session.checkpoint();
    final reopened = await MallGuidedSession.restore(
      session.entry,
      store,
      journal,
    );
    expect(reopened.recording.undoableLeafId, isNull);
    expect(reopened.recording.incomingId, isNull);
    expect(reopened.recording.journalSnapshot().lastRecordedAnchorId, leaf.id);
    expect(reopened.recording.repairSegmentId, fork.book.id);
    expect(reopened.recording.repairShopIds, {fork.bookShop.id});
    work.undoLastLeaf(leaf.id);
    expect(work.incomingId, isNull);
    expect(work.undoableLeafId, isNull);
    await session.checkpoint();
    final cancelled = await MallGuidedSession.restore(
      session.entry,
      store,
      journal,
    );
    expect(
      cancelled.recording.build().shops.keys,
      unorderedEquals(saved.map.shops.keys),
    );
    expect(
      cancelled.recording.build().segments.keys,
      unorderedEquals(saved.map.segments.keys),
    );
    final unchanged = await store.readCurrent(saved.map.id);
    expect(unchanged.media.keys, unorderedEquals(saved.media.keys));
    expect(unchanged.revision, saved.revision);
    await expectLater(reopened.checkpoint(), throwsA(anything));
  });
  test('selected shop survives journal reopen without assigning an entrance, facing or synthetic route', () async {
    final root = await Directory.systemTemp.createTemp('g73-shop-review');
    addTearDown(() => root.delete(recursive: true));
    final f = MallFork(),
        store = await MallStore.open(root: root, vault: TestVault()),
        journal = await MallDraftJournal.open(root: root, vault: TestVault());
    final source = await store.saveRecording(f.recording),
        d = MallRecording(
          id: source.map.id,
          name: source.map.name,
          floor: MallFork.floor,
          existing: source,
        );
    expect(() => d.describeRepair(null, {'unknown'}), throwsFormatException);
    d.describeRepair(null, {f.bookShop.id});
    final begun = await MallGuidedSession.begin(d, store, journal);
    final saved = await MallGuidedSession.restore(begun.entry, store, journal);
    expect(saved.recording.repairSegmentId, isNull);
    expect(saved.recording.repairShopIds, {f.bookShop.id});
    expect(saved.recording.incomingId, isNull);
    expect((await store.readCurrent(source.map.id)).revision, source.revision);
  });
  test('historical reference time comes from verified photographs and not lookup time', () async {
    final root = await Directory.systemTemp.createTemp('g73-history-date');
    addTearDown(() => root.delete(recursive: true));
    final store = await MallStore.open(root: root, vault: TestVault()),
        sources = await seed(store);
    final historical = await store.readHistorical(
      sources.next,
      sources.old.version,
    );
    final actual =
        sources.old.views.map((v) => DateTime.parse(v.savedAtUtc)).toList()
          ..sort();
    expect(historical.latestPhotoAt, actual.last);
  });
  test('paired wait and a published branch are not undoable', () {
    final f = MallFork();
    expect(f.recording.undoableLeafId, f.glasses.id);
    f.recording.recordLiftWait('升降機');
    expect(f.recording.undoableLeafId, isNull);
    expect(() => f.recording.undoLastLeaf(f.glasses.id), throwsFormatException);
    final other = MallFork()..recording.markCommitted();
    expect(other.recording.undoableLeafId, isNull);
  });
  testWidgets(
    'more actions confirms a draft-only undo, never grants the earlier pose',
    (t) async {
      final h = G60GuidedHost(t, mapName: '撤銷測試');
      await h.setup();
      try {
        final j = Journey(h, typeAll: true);
        await h.begin();
        await j.start('南門');
        await j.approach('直行', 'Straight');
        expect(find.text('草稿已儲存 · 路網未發布'), findsNothing);
        expect(
          t
              .widget<Text>(
                find.byKey(const ValueKey('mall-draft-save-status')),
              )
              .data,
          contains('未保存相片'),
        );
        await j.fork('測試分叉');
        await j.press('更多操作', 'More actions');
        await j.press('撤銷上一個未發布末段', 'Undo last unpublished passage');
        await j.press('保留', 'Keep');
        expect((await h.persisted()).snapshot.map!.segments.length, 1);
        await j.press('更多操作', 'More actions');
        await j.press('撤銷上一個未發布末段', 'Undo last unpublished passage');
        await j.press('確認撤銷未發布末段', 'Confirm undo of unpublished passage');
        await h.wait(find.textContaining('已撤銷未發布末段'));
        final page = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(page.recording.incomingId, isNull);
        expect((await h.persisted()).snapshot.map!.segments, isEmpty);
        await h.expectNoPublished();
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'new route publication returns to the recorded mall and offers an inspection, not live navigation',
    (t) async {
      final h = G60GuidedHost(t, mapName: '覆核測試場');
      await h.setup();
      try {
        final j = Journey(h, typeAll: true);
        await h.begin();
        await j.start('南門');
        await j.approach('直行', 'Straight');
        await j.door('書店');
        await j.press('完成錄製，檢查路線', 'Finish recording and review route');
        await h.wait(find.byType(MallTopologyPage));
        await j.press('儲存路線', 'Save route');
        await h.wait(find.byKey(const ValueKey('mall-after-publication')));
        await tapVisible(
          t,
          find.byKey(const ValueKey('mall-after-publication')),
        );
        expect(find.textContaining('唔等於已實地驗證'), findsOneWidget);
        final leases = h.leases;
        await j.press(
          '檢查去程、回程同未完成位置',
          'Review outbound, return and unfinished recordings',
        );
        await h.wait(find.byType(MallTopologyPage));
        await tapVisible(
          t,
          find.byKey(const ValueKey('mall-destination-review')),
        );
        await h.wait(find.textContaining('已經有完整錄製資料'));
        expect(find.textContaining('需要補錄'), findsOneWidget);
        expect(h.leases, leases);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'public environment-change task selects the recorded lift approach without disabling a whole lift',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final f = MallFork();
        f.recording.continueFrom(f.corridor.id);
        f.recording.beginSegment(MallDirection.left);
        f.recording.recordApproach(mallCapture(f.map.id, 29));
        f.recording.finishSegment(
          name: '西大堂',
          capture: mallCapture(f.map.id, 30),
        );
        f.recording.recordLiftWait('西翼升降機');
        final saved = await disk(t, () => h.store.saveRecording(f.recording));
        await t.pumpWidget(
          MaterialApp(
            home: MallPage(
              settings: h.settings,
              management: true,
              companionTask: MallCompanionTask.update,
              openStore: () async => h.store,
              openJournal: () async => h.journal,
            ),
          ),
        );
        await h.wait(find.text(saved.map.name));
        await tapVisible(t, find.text(saved.map.name));
        await h.wait(find.text('商場環境有變'));
        await tapVisible(t, find.byKey(const ValueKey('mall-change-lift')));
        final lift = saved.map.lifts.values.single;
        await tapVisible(
          t,
          find.text(
            '${lift.group} · ${saved.map.floors[saved.map.anchorNode(lift.waitId)!.floorId]!.label}',
          ),
        );
        expect(find.textContaining('只影響呢個方向'), findsOneWidget);
        await h.press('取消');
        expect(
          (await disk(t, () => h.store.readCurrent(saved.map.id))).revision,
          saved.revision,
        );
      } finally {
        await h.close();
      }
    },
  );
  testWidgets(
    'report is not closure; confirmed closure continues repair without inferring position',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final f = MallFork(),
            saved = await disk(t, () => h.store.saveRecording(f.recording));
        await h.showManagement();
        await h.press(h.mapName);
        await h.wait(find.byType(TextField));
        await tapVisible(t, find.text('管理定向路段'));
        final title =
            '${f.map.nodes[f.book.fromId]!.name} → ${f.map.nodes[f.book.toId]!.name}';
        await tapVisible(t, find.text(title));
        expect(find.textContaining('受影響店舖：書店'), findsOneWidget);
        await h.press('只記錄問題（今次核對）');
        var current = await disk(t, () => h.store.readCurrent(saved.map.id));
        expect(current.revision, saved.revision);
        expect(current.map.segments[f.book.id]!.blocked, isFalse);
        await tapVisible(t, find.text(title));
        await h.press('已核實封閉');
        await h.wait(
          find.byKey(const ValueKey('mall-closure-record-alternative')),
        );
        current = await disk(t, () => h.store.readCurrent(saved.map.id));
        expect(current.map.itinerary(f.start.id, f.bookShop.id), isNull);
        expect(current.media.keys, unorderedEquals(saved.media.keys));
        await tapVisible(
          t,
          find.byKey(const ValueKey('mall-closure-record-alternative')),
        );
        await h.wait(find.text('補錄指定項目'));
        expect(find.textContaining('建議樓層：地下'), findsOneWidget);
        expect(h.leases, 0);
      } finally {
        await h.close();
      }
    },
  );
}
