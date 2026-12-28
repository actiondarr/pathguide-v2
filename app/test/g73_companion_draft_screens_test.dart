import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g15_capture.dart' show captureG15;
import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

void main() {
  for (final en in [false, true]) {
    for (final display in ['normal', 'small', 'double']) {
      final tag = '${en ? 'en' : 'zh'}-$display';
      testWidgets(
        'G73 guided extension actual draft repair uncertainty and verified saved receipt $tag',
        (t) async {
          final h = G60GuidedHost(
            t,
            mapName: '測試商場',
            english: en,
            smallNormal: display == 'small',
            compact: display == 'double',
          );
          final j = Journey(h, typeAll: false);
          String l(String zh, String eng) => en ? eng : zh;
          final semantics = t.ensureSemantics();
          await h.setup();
          try {
            bool fail = false;
            h.store = await disk(
              t,
              () => MallStore.open(
                root: h.root,
                vault: h.vault,
                checkpoint: (stage) async {
                  if (fail && stage == 'beforeCatalogCommit') {
                    fail = false;
                    throw const RouteStoreFailure(RouteProblem.io);
                  }
                },
              ),
            );
            final f = MallFork();
            final old = await disk(t, () => h.store.saveRecording(f.recording));
            final closed = await disk(
              t,
              () => h.store.setPassageStatus(old, f.book.id, blocked: true),
            );
            final rec = MallRecording(
              id: closed.map.id,
              name: closed.map.name,
              existing: closed,
              floor: MallFork.floor,
            );
            rec.describeRepair(f.book.id, [f.bookShop.id]);
            rec.continueFrom(f.corridor.id);
            rec.beginSegment(MallDirection.left);
            rec.recordApproach(mallCapture(rec.id, 31));
            rec.finishSegment(
              name: '新門口',
              capture: mallCapture(rec.id, 32),
              door: MallDoorDetails(
                name: f.bookShop.name,
                aliases: f.bookShop.aliases,
                existingShopId: f.bookShop.id,
                reviewedOldDoors: {
                  for (final id in rec.doorsToReview(f.bookShop.id, null).keys)
                    id: false,
                },
                detail: '108',
                side: MallSide.left,
              ),
            );
            final session = await disk(
              t,
              () => MallGuidedSession.begin(rec, h.store, h.journal),
            );
            await h.showManagement();
            await j.press(
              '查看草稿進度：${rec.name}',
              'View draft progress: ${rec.name}',
            );
            await h.wait(find.byType(AlertDialog));
            final noted = find.textContaining(
              l('草稿冇保存你目前位置', 'The draft does not store your current position'),
            );
            await t.ensureVisible(noted);
            await t.pump();
            expect(noted, findsOneWidget);
            await captureG15(t, 'g73-managed-draft-progress-$tag');
            await j.press('返回', 'Back');
            await j.press(
              '繼續智能錄路草稿：${rec.name}',
              'Resume guided recording: ${rec.name}',
            );
            await h.wait(find.byType(MallRecordPage));
            expect(
              t
                  .widget<MallRecordPage>(find.byType(MallRecordPage))
                  .recording
                  .incomingId,
              isNull,
            );
            final detail = find.byKey(
              const ValueKey('mall-repair-target-details'),
            );
            await h.wait(detail);
            expect(detail.hitTestable(), findsOneWidget);
            await t.tap(detail);
            await t.pump(const Duration(milliseconds: 450));
            final detailText = find.textContaining(
              l('今次只補錄：', 'Record only: '),
            );
            expect(detailText, findsOneWidget);
            await t.ensureVisible(detailText);
            await t.pump();
            await captureG15(t, 'g73-managed-resumed-repair-target-$tag');
            await j.press('返回', 'Back');
            await j.press('完成錄製，檢查路線', 'Finish recording and review route');
            await h.wait(find.byType(MallTopologyPage));
            final page = t.widget<MallTopologyPage>(
              find.byType(MallTopologyPage),
            );
            expect(page.beforeMap!.segments[f.book.id]!.blocked, isTrue);
            expect(page.map.itinerary(f.start.id, f.bookShop.id), isNotNull);
            final panel = find.text(
              l('補錄前後對照（未儲存）', 'Before and after repair (not saved)'),
            );
            if (panel.evaluate().isEmpty) {
              await t.scrollUntilVisible(
                panel,
                150,
                scrollable: find.byType(Scrollable).first,
              );
            }
            await Scrollable.ensureVisible(
              panel.evaluate().single,
              alignment: .12,
            );
            await t.pump(const Duration(milliseconds: 300));
            await captureG15(t, 'g73-managed-unsaved-repair-comparison-$tag');
            expect(
              (await disk(t, () => h.store.readCurrent(rec.id))).revision,
              closed.revision,
            );
            fail = true;
            await j.press('儲存路線', 'Save route');
            final check = find.text(l('核對正式儲存結果', 'Check publication result'));
            await h.wait(check);
            await t.ensureVisible(check);
            await t.pump();
            expect(
              (await disk(t, () => h.store.readCurrent(rec.id))).revision,
              closed.revision,
            );
            expect(
              (await disk(t, () => h.journal.read(rec.id)))!.entry.draftId,
              session.entry.draftId,
            );
            await captureG15(t, 'g73-managed-write-unconfirmed-$tag');
            await j.press('核對正式儲存結果', 'Check publication result');
            await j.press('儲存路線', 'Save route');
            final receipt = find.byKey(
              const ValueKey('mall-after-publication'),
            );
            await h.wait(receipt);
            await t.ensureVisible(receipt);
            await t.pump();
            final title = l(
              '已儲存「${rec.name}」：下一步',
              '“${rec.name}” saved: next steps',
            );
            final next = find.text(title);
            await t.ensureVisible(next);
            await t.pump();
            expect(next.hitTestable(), findsOneWidget);
            await t.tap(next);
            await t.pumpAndSettle();
            final review = find.text(
              l(
                '檢查去程、回程同未完成位置',
                'Review outbound, return and unfinished recordings',
              ),
            );
            await Scrollable.ensureVisible(t.element(review), alignment: .4);
            await t.pumpAndSettle();
            expect(review.hitTestable(), findsOneWidget);
            await captureG15(t, 'g73-managed-saved-available-$tag');
            final committed = await disk(t, () => h.store.readCurrent(rec.id));
            expect(committed.version, closed.version + 1);
            expect(committed.map.segments[f.book.id]!.blocked, isTrue);
            expect(
              committed.map.itinerary(f.start.id, f.bookShop.id),
              isNotNull,
            );
            expect(h.leases, 0);
            expect(t.takeException(), isNull);
          } finally {
            await h.close();
            semantics.dispose();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
}
