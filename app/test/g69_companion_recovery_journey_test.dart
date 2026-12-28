import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'g64_d3_targeted_repair_test.dart' show tapVisible;
import 'support/g60_guided_fixture.dart';
import 'support/g15_capture.dart';

// G69-8: use one newly recorded mall and its actual encrypted versions.
// Native camera/landmark data and movements are synthetic; no cloud or
// physical/VoiceOver field test is implied. No seeded MallFork or direct
// mutation of the library is allowed on this journey.
void main() {
  testWidgets(
    'G69-8 companion: newly recorded three-floor mall, two shops, close, targeted detour, restore and navigate on restored map',
    (t)=>runCompanionJourney(t),
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
/// Reuse the same recorded database for optional extended companion and traveller
/// checks. Null hooks leave the original Build69 journey exactly as before.
Future<void> runCompanionJourney(WidgetTester t,{
  Future<void> Function(Journey)? onGroundStart,
  Future<void> Function(Journey, String, String, String)? onLiftPaired,
  Future<void> Function(Journey)? onDraftReview,
  Future<void> Function(Journey)? onRepairReview,
  Future<void> Function(Journey)? onAfterRole,
  bool directLift = false,
  Future<void> Function(Journey)? onRepairStarted,
  Future<void> Function(Journey)? onAlternativeCaptured,
  Future<void> Function(Journey,String,String)? onRepaired,
  Future<void> Function(Journey)? openFromHome,
}) async {
      final h = G60GuidedHost(t, mapName: 'G69 合成三層商場');
      await h.setup();
      final j = Journey(h, typeAll: true);
      final semantics = t.ensureSemantics();
      var recoveryTaps = 0;
      Future<void> tap(Finder finder) async {
        await tapVisible(t, finder);
        recoveryTaps++;
        debugPrintSynchronously(
          'G69_COMPANION_RECOVERY_TAP $recoveryTaps $finder',
        );
      }

      Future<MallSavedMap> fresh(String id) => disk(t, () async {
        final store = await MallStore.open(root: h.root, vault: h.vault);
        return store.readCurrent(id);
      });
      Map<String, String> mediaHashes(MallSavedMap saved) => {
        for (final entry in saved.media.entries)
          entry.key: sha256.convert(entry.value).toString(),
      };
      try {
        // Existing genuine UI journey includes actual capture requests, journal,
        // save and an independently reopened encrypted store (not fixture seed).
        await j.record(onGroundStart:onGroundStart,fromHome:openFromHome!=null,
          onLiftPaired:onLiftPaired,onDraftReview:onDraftReview,directLift:directLift);
        final recorded = j.saved;
        final mapId = recorded.map.id;
        final original = mediaHashes(recorded);
        final book = recorded.map.search('書店').single;
        final startId = recorded.map.starts.values
            .singleWhere((s) => recorded.map.anchorNode(s.id)!.name == '萬寧')
            .id;
        final topId = j.selected.id;
        final oldPath = recorded.map.route(startId, book.id)!;
        final oldBookLeg = oldPath.last;
        expect(recorded.map.floors.length, 3);
        expect(recorded.map.shops.length, 2);
        expect(recorded.map.itinerary(startId, topId)!.liftLegs.length, 2);
        expect(oldBookLeg.blocked, isFalse);

        // Reopen management using the same library (after the initial real Save).
        await h.showManagement();
        await j.press(h.mapName, h.mapName);
        await h.wait(find.byType(TextField));
        await tap(find.text('管理定向路段'));
        final name =
            '${recorded.map.nodes[oldBookLeg.fromId]!.name} → ${recorded.map.nodes[oldBookLeg.toId]!.name}';
        await tap(find.text(name));
        await h.wait(find.text('將呢個方向標為長期封閉？'));
        await j.shot('g69-confirm-closure');
        await j.press('已核實封閉', 'Verified closed');
        await h.wait(find.text('已封閉，核實後重新開放'));
        final closed = await fresh(mapId);
        expect(closed.version, recorded.version);
        expect(closed.revision, greaterThan(recorded.revision));
        expect(closed.map.segments[oldBookLeg.id]!.blocked, isTrue);
        expect(closed.map.route(startId, book.id), isNull);
        expect(closed.map.itinerary(startId, topId), isNotNull);
        expect(mediaHashes(closed), original);
        await j.shot('g69-old-path-closed');
        debugPrintSynchronously(
          'G69_COMPANION_CLOSED version=${closed.version} revision=${closed.revision}',
        );

        // A fresh detour to the same shop never reopens the blocked segment.
        if(onRepairStarted==null) await tap(find.byKey(const ValueKey('mall-repair-review')));
        final repair = find.byKey(
          ValueKey('mall-target-repair-blockedSegment:${oldBookLeg.id}'),
        );
        await tap(onRepairStarted==null?repair:find.byKey(const ValueKey('mall-closure-record-alternative')));
        await h.wait(find.text('補錄指定項目'));
        expect(find.textContaining('建議樓層：地下'), findsOneWidget);
        final leasesBefore = h.leases;
        await j.shot('g69-targeted-repair');
        await j.press('繼續補錄', 'Continue to recording');
        await h.wait(find.text('商場同樓層'));
        await j.press('開始錄製', 'Start recording');
        await h.wait(find.byType(MallRecordPage));
        expect(h.leases, greaterThanOrEqualTo(leasesBefore));
        final recorder = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(recorder.repairBaseline, isNotNull);
        expect(recorder.recording.baseVersion, closed.version);
        expect(recorder.recording.incomingId, isNull);
        await onRepairStarted?.call(j);
        await j.press(
          '到達已錄位置後繼續',
          'Continue after reaching a recorded position',
        );
        await j.press(
          'KFC 分叉，由萬寧行過嚟嘅方向',
          'KFC 分叉, facing as you approach from 萬寧',
        );
        await j.press('我已到達，開始核對', 'I’m here, check position');
        await j.press('位置及面向相同，繼續', 'Same position and facing, continue');
        await j.approach('左轉', 'Turn left');
        h.ocr = ['書店'];
        await j.press('拍攝目的地店門', 'Capture destination entrance');
        await h.wait(find.text('確認目的地資料'));
        final dropdown = find.byType(DropdownButtonFormField<String>).last;
        await tap(dropdown);
        await tap(find.text('書店').last);
        await j.press('左邊', 'on your left');
        await j.press('確認目的地', 'Confirm destination');
        await h.wait(find.text('已記錄目的地：書店'));
        await onAlternativeCaptured?.call(j);
        await j.press('完成錄製，檢查路線', 'Finish recording and review route');
        await h.wait(find.byType(MallTopologyPage));
        final preview = t.widget<MallTopologyPage>(
          find.byType(MallTopologyPage),
        );
        expect(preview.unsaved, isTrue);
        expect(preview.canSave, isTrue);
        expect(
          jsonEncode(preview.beforeMap!.toMap()),
          jsonEncode(closed.map.toMap()),
        );
        final oldIds = closed.map.segments.keys.toSet();
        final addedIds = preview.map.segments.keys.toSet().difference(oldIds);
        expect(addedIds, hasLength(onAlternativeCaptured==null?1:2));
        final alternateId = addedIds.singleWhere((id)=>preview.map.shops[book.id]!.entrances.containsKey(id));
        expect(preview.map.segments[oldBookLeg.id]!.blocked, isTrue);
        expect((await fresh(mapId)).revision, closed.revision);
        await j.shot('g69-repair-compare-before-save');
        await onRepairReview?.call(j);
        await j.press('儲存路線', 'Save route');
        // One real Save. Read the authenticated on-disk successor while the
        // real asynchronous IO is pumped; never tap Save again. Then wait for
        // journal removal and for the application's own Navigator.pop.
        final saveDeadline = DateTime.now().add(const Duration(seconds: 30));
        var repaired = await fresh(mapId);
        while (repaired.version == closed.version &&
            DateTime.now().isBefore(saveDeadline)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 16));
          repaired = await fresh(mapId);
        }
        var pending = await disk(t, h.journal.list);
        while ((pending.isNotEmpty ||
                find.byType(MallRecordPage).evaluate().isNotEmpty) &&
            DateTime.now().isBefore(saveDeadline)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 16));
          pending = await disk(t, h.journal.list);
        }
        expect(find.byType(MallRecordPage), findsNothing);
        expect(pending, isEmpty);
        expect(repaired.version, recorded.version + 1);
        expect(repaired.map.shops.length, 2);
        expect(
          repaired.map.shops[book.id]!.entrances.length,
          book.entrances.length + 1,
        );
        expect(repaired.map.segments[oldBookLeg.id]!.blocked, isTrue);
        expect(
          repaired.map.route(startId, book.id)!.map((s) => s.id),
          contains(alternateId),
        );
        expect(
          repaired.map.route(startId, book.id)!.map((s) => s.id),
          isNot(contains(oldBookLeg.id)),
        );
        for (final entry in original.entries) {
          expect(mediaHashes(repaired)[entry.key], entry.value);
        }
        expect(await disk(t, h.journal.list), isEmpty);
        await j.shot('g69-repair-saved');
        debugPrintSynchronously(
          'G69_COMPANION_REPAIR version=${repaired.version} revision=${repaired.revision} alternate=1',
        );

        if(onRepaired!=null){
          j.saved=repaired;
          await onRepaired(j,book.id,alternateId);
          // The second role updates the same saved version while a direction
          // is active. Compare the restore to its actual new revision.
          repaired=await fresh(mapId);
          await h.close();await h.showManagement();await j.press(h.mapName,h.mapName);await h.wait(find.byType(TextField));
        }
        // Actual historical UI; inspecting is read-only and explicitly confirms restore.
        // Restoration is a different transaction. Wait until the parent
        // management page has actually consumed the Save result and the old
        // version control is enabled. Never count a disabled-button tap.
        final historyOpen = find.byKey(const ValueKey('mall-history-open'));
        if (historyOpen.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            historyOpen,
            180,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await j.press('查看舊版本', 'View old versions');
        await j.press(
          '查看版本 ${recorded.version}',
          'View version ${recorded.version}',
        );
        await h.wait(find.byType(MallTopologyPage));
        final history = t.widget<MallTopologyPage>(
          find.byType(MallTopologyPage),
        );
        expect(history.unsaved, isFalse);
        expect(history.canSave, isFalse);
        expect(history.historicalVersion, recorded.version);
        expect((await fresh(mapId)).revision, repaired.revision);
        await j.shot('g69-history-readonly');
        await t.pageBack();
        await t.pumpAndSettle();
        await j.press(
          '回退到版本 ${recorded.version}',
          'Restore version ${recorded.version}',
        );
        await h.wait(find.byKey(const ValueKey('mall-history-confirm')));
        await j.shot('g69-history-confirm');
        await j.press('確認回退', 'Confirm restore');
        final restoreDeadline = DateTime.now().add(const Duration(seconds: 30));
        var restored = await fresh(mapId);
        while (restored.version != recorded.version &&
            DateTime.now().isBefore(restoreDeadline)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 16));
          restored = await fresh(mapId);
        }
        await h.wait(find.text('目前使用版本 ${recorded.version}'));
        expect(restored.version, recorded.version);
        expect(restored.revision, repaired.revision + 1);
        expect(restored.map.segments[oldBookLeg.id]!.blocked, isTrue);
        expect(restored.map.segments.containsKey(alternateId), isFalse);
        expect(restored.map.route(startId, book.id), isNull);
        expect(mediaHashes(restored), original);
        expect((await disk(t, h.store.list)).single.versions, [
          recorded.version,
          repaired.version,
        ]);
        final oldMedia = await disk(t, () async {
          final es = await EncryptedRouteStore.open(
            root: h.root,
            vault: h.vault,
            mall: true,
          );
          return es.readMediaBatch(mapId, repaired.version);
        });
        expect({
          for (final entry in oldMedia.entries)
            entry.key: sha256.convert(entry.value).toString(),
        }, mediaHashes(repaired));
        await j.shot('g69-restored-closure-still-enforced');
        debugPrintSynchronously(
          'G69_COMPANION_RESTORED version=${restored.version} revision=${restored.revision} retainedVersions=2',
        );

        // Returning to the recorded mall, the original book leg remains closed.
        // Use the actual restored map and camera fixtures to navigate to the other
        // shop via both lifts; the same ID/recorded media remain in the same store.
        await h.close();
        await h.reopen();
        j.saved = await fresh(mapId);
        expect(j.saved.revision, restored.revision);
        expect(j.saved.map.route(startId, book.id), isNull);
        // Check the blocked destination from the actual non-management page,
        // not merely a direct graph query. The old closed leg is not a walking
        // start, cannot activate navigation, and must not start a camera lease.
        final deniedLeaseCount = h.leases;
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            debugShowCheckedModeBanner: false,
            home: MallPage(
              settings: h.settings,
              openStore: () async => h.store,
              management: false,
              previewBuilder: (_) => Image.memory(h.grid),
            ),
          ),
        );
        await h.wait(find.text(h.mapName));
        await j.press(h.mapName, h.mapName);
        await h.wait(find.byType(TextField));
        await j.enter(
          '搜尋店名、別名或舖號',
          'Search names, aliases or unit numbers',
          '書店',
        );
        final closedShop = find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '書店 · 地下',
        );
        await h.wait(closedShop);
        await t.ensureVisible(closedShop);
        await t.pumpAndSettle();
        final tile = t.widget<ListTile>(closedShop);
        expect(tile.onTap, isNull);
        expect(
          find.descendant(of: closedShop, matching: find.text('未有已核實開放路線。')),
          findsOneWidget,
        );
        expect(closedShop.hitTestable(), findsOneWidget);
        await t.tap(closedShop);
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('indoor-preview-start')),
          findsNothing,
        );
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(h.leases, deniedLeaseCount);
        await j.shot('g69-closed-shop-navigation-denied');
        await h.close();
        final top = j.saved.map.shops[topId]!;
        j.selected = top;
        final itinerary = j.saved.map.itinerary(startId, topId)!;
        expect(itinerary.liftLegs, hasLength(2));
        expect(
          j.saved.map.route(startId, topId)!.map((s) => s.id),
          isNot(contains(oldBookLeg.id)),
        );
        await j.navigate(openFromHome:openFromHome);
        await onAfterRole?.call(j);
        expect(h.cloud, isEmpty);
        expect(t.takeException(), isNull);
        debugPrintSynchronously(
          'G69_COMPANION_E2E ${jsonEncode({'sameMallId': true, 'floors': 3, 'shops': 2, 'recoveryKeyOrListTaps': recoveryTaps, 'journeyControlTaps': h.taps, 'inputs': h.inputs, 'checkpoints': j.shots, 'closureRetained': true, 'versions': 2, 'finalNavigationSyntheticFrames': j.delivered, 'cloud': h.cloud.length})}',
        );
      } finally {
        await h.close();
        j.preview.dispose();
        semantics.dispose();
      }
}
