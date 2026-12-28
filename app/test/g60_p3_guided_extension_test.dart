import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

// Pump independent real encrypted reads in the widget zone, avoiding a
// FakeAsync/SerialQueue deadlock. No test implementation replaces the store.
Future<T> disk<T>(WidgetTester t, Future<T> Function() operation) async {
  T? result;
  Object? error;
  bool done = false;
  unawaited(() async {
    try {
      result = await operation();
    } catch (e) {
      error = e;
    } finally {
      done = true;
    }
  }());
  for (var i = 0; i < 1200 && !done; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(done, isTrue);
  expect(error, isNull);
  return result as T;
}

Future<void> reveal(G60GuidedHost h, String text) async {
  final f = find.text(text);
  if (f.evaluate().isEmpty) {
    await h.t.scrollUntilVisible(
      f,
      100,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await h.press(text);
}

void main() {
  testWidgets(
    'P3 actual guided extension: old map retained until review, unpaired lift excluded, failed save and lost acknowledgement reconcile once',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final seed = MallFork();
        final second = MallRecording(
          id: seed.map.id,
          name: seed.map.name,
          floor: const MallFloor('l1', 'L1'),
          existing: MallSavedMap(
            seed.map,
            0,
            0,
            seed.recording.views,
            seed.recording.media,
          ),
        );
        final l1Start = second.recordStart(
          name: '一樓起點',
          facing: '向內',
          capture: mallCapture(seed.map.id, 18),
        );
        second.beginSegment(MallDirection.straight);
        second.recordApproach(mallCapture(seed.map.id, 19));
        second.finishSegment(
          name: '一樓店門',
          capture: mallCapture(seed.map.id, 20),
          door: const MallDoorDetails(name: '一樓店', side: MallSide.right),
        );
        final old = await disk(t, () => h.store.saveRecording(second));
        expect(old.version, 1);
        final oldUpper = old.map.search('一樓店').single;
        expect(old.map.itinerary(l1Start.id, oldUpper.id), isNotNull);
        expect(old.map.itinerary(seed.start.id, oldUpper.id), isNull);
        final oldGraph = jsonEncode(old.map.toMap());
        final refs = {
          for (final v in old.views) v.viewId: jsonEncode(v.toMap()),
        };
        final media = {
          for (final e in old.media.entries)
            e.key: sha256.convert(e.value).toString(),
        };
        bool failBefore = false, failAfter = false;
        int beforeCount = 0, afterCount = 0;
        final stages = <String, int>{};
        h.store = await disk(
          t,
          () => MallStore.open(
            root: h.root,
            vault: h.vault,
            checkpoint: (stage) async {
              stages.update(stage, (n) => n + 1, ifAbsent: () => 1);
              if (stage == 'beforeCatalogCommit') {
                beforeCount++;
                if (failBefore) {
                  failBefore = false;
                  throw const RouteStoreFailure(RouteProblem.io);
                }
              }
              if (stage == 'afterCatalogCommit') {
                afterCount++;
                if (failAfter) {
                  failAfter = false;
                  throw StateError('synthetic lost acknowledgement');
                }
              }
            },
          ),
        );
        Future<MallSavedMap> current() => disk(t, () async {
          final fresh = await MallStore.open(root: h.root, vault: h.vault);
          return fresh.readCurrent(old.map.id);
        });
        Future<void> unchanged() async {
          final saved = await current();
          expect(saved.version, old.version);
          expect(saved.revision, old.revision);
          expect(jsonEncode(saved.map.toMap()), oldGraph);
        }

        h.sequence =
            30; // avoid synthetic reference identity collision with seed
        await h.showManagement();
        await h.press('測試商場');
        await h.wait(
          find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == '搜尋店名、別名或舖號',
          ),
        );
        await reveal(h, '智能補錄本商場');
        await h.press('開始錄製');
        await h.wait(find.byType(MallRecordPage));
        MallRecordPage page() =>
            t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(page().recording.baseVersion, 1);
        expect(page().recording.incomingId, isNull);
        await unchanged();
        // Guided Start explicitly authorizes the camera in the setup form;
        // it must still await the companion's physical position choice.
        await h.wait(find.text('到達已錄位置後繼續'));
        expect(h.leases, 1);
        await h.press('到達已錄位置後繼續');
        await h.wait(find.text('揀要返回嘅已錄位置'));
        expect(page().recording.incomingId, isNull);
        expect(find.textContaining('選擇位置唔會自動定位'), findsOneWidget);
        // The companion deliberately taps the known approach only after physically
        // standing there in its recorded facing; cancellation must not move state.
        await h.press('取消');
        await t.pumpAndSettle();
        expect(find.byType(SimpleDialog), findsNothing);
        expect(page().recording.incomingId, isNull);
        await h.press('到達已錄位置後繼續');
        await h.press('KFC 分叉，由萬寧行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('左轉'));
        expect(page().recording.incomingId, seed.corridor.id);
        await h.press('左轉');
        await h.press('拍攝到達前嘅畫面');
        h.ocr = ['新店'];
        await h.press('拍攝目的地店門');
        await h.enter('目的地名稱', '新店');
        // Build61 exposes all three sides directly, without opening a dropdown.
        await h.press('左邊');
        await h.press('確認目的地');
        await h.wait(find.text('已記錄目的地：新店'));
        expect(page().recording.shopCount, old.map.shops.length + 1);
        await unchanged();
        // Continue from actual arrived facing (not an inferred reverse) and
        // record a new directed passage to the actual unpaired waiting point.
        await h.press('由目前位置繼續錄路');
        expect(page().recording.direction, isNull);
        await h.press('仍在店門，面向不變');
        await h.press('直行');
        await h.press('拍攝到達前嘅畫面');
        await h.fork('新候梯');
        await h.press('記錄升降機候梯點');
        await h.enter('升降機組別', '未配對組');
        await h.press('確認候梯位置');
        await h.wait(find.text('確認已到達另一樓層'));
        expect(
          (await h.persisted()).snapshot.map!.lifts.values.single.exitId,
          isNull,
        );
        await unchanged();
        await h.press('完成錄製，檢查未接通嘅升降機');
        await h.wait(find.byType(MallTopologyPage));
        final topology = t.widget<MallTopologyPage>(
          find.byType(MallTopologyPage),
        );
        expect(topology.unsaved, isTrue);
        expect(topology.canSave, isTrue);
        expect(topology.map.shops.length, old.map.shops.length + 1);
        expect(topology.map.segments.length, old.map.segments.length + 2);
        expect(topology.map.lifts.values.single.exitId, isNull);
        expect(topology.map.itinerary(seed.start.id, oldUpper.id), isNull);
        expect(
          topology.map.itinerary(
            seed.start.id,
            topology.map.search('新店').single.id,
          ),
          isNotNull,
        );
        await captureG15(t, 'g60-p3-unsaved-complete-map');
        await unchanged();
        // The first explicit Save now comes directly from the reviewed
        // topology. There is still no write until the actual enabled tap.
        failBefore = true;
        final topologySave = find.byKey(
          const ValueKey('mall-topology-save-map'),
        );
        expect(topologySave.hitTestable(), findsOneWidget);
        expect(t.widget<FilledButton>(topologySave).onPressed, isNotNull);
        await t.runAsync(() async {
          await t.tap(topologySave);
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        h.taps++;
        await t.pump(const Duration(milliseconds: 350));
        await h.wait(find.text('核對正式儲存結果'));
        expect(find.text('儲存路線'), findsNothing);
        expect(beforeCount, 1);
        expect(afterCount, 0);
        await unchanged();
        await captureG15(t, 'g60-p3-unconfirmed-no-write');
        await h.press('核對正式儲存結果');
        await h.wait(find.text('儲存路線'));
        await unchanged();
        // Second explicit Save really writes v2, but the acknowledgment is lost.
        // Existing store checks exact payload, and guided draft cleanup must not
        // produce v3 or repeat after the user leaves the page.
        failAfter = true;
        final saveButton = find.ancestor(
          of: find.text('儲存路線'),
          matching: find.byType(FilledButton),
        );
        for (var i = 0; i < 200; i++) {
          if (saveButton.evaluate().length == 1 &&
              t.widget<FilledButton>(saveButton).onPressed != null &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty) {
            break;
          }
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(saveButton.hitTestable(), findsOneWidget);
        expect(t.widget<FilledButton>(saveButton).onPressed, isNotNull);
        final beforeJournal = (await h.persisted()).entry.revision;
        debugPrintSynchronously(
          'P3 before retry Save control enabled journal=$beforeJournal',
        );
        expect(t.widget<FilledButton>(saveButton).onPressed, isNotNull);
        h.taps++;
        await t.runAsync(() async {
          await t.tap(saveButton);
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await t.pump(const Duration(milliseconds: 350));
        debugPrintSynchronously(
          'P3 after real Save tap busy=${find.byType(LinearProgressIndicator).evaluate().length} enabled=${saveButton.evaluate().isNotEmpty ? t.widget<FilledButton>(saveButton).onPressed != null : false}',
        );
        // The conservative lost-ack path may request an explicit verification.
        // Never press Save again after the after-commit hook.
        final check = find.text('核對正式儲存結果');
        final cleanup = find.text('路線已儲存');
        for (
          var i = 0;
          i < 400 &&
              find.byType(MallRecordPage).evaluate().isNotEmpty &&
              check.evaluate().isEmpty &&
              cleanup.evaluate().isEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        debugPrintSynchronously(
          'P3 after ack hooks before=$beforeCount after=$afterCount stages=$stages liveSession=${find.byType(MallRecordPage).evaluate().isNotEmpty ? page().guidedSession!.entry.revision : null} UI ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(' | ')}',
        );
        final afterAck = await current();
        debugPrintSynchronously(
          'P3 persisted after ack version=${afterAck.version} revision=${afterAck.revision}, busy=${find.byType(LinearProgressIndicator).evaluate().length}, journal=${(await disk(t, h.journal.list)).map((e) => e.revision).toList()}',
        );
        expect(afterAck.version, 2);
        if (check.evaluate().isNotEmpty) {
          expect(find.text('儲存路線'), findsNothing);
          await h.press('核對正式儲存結果');
        }
        if (cleanup.evaluate().isNotEmpty) {
          // Reported cleanup pending is not a second publication.
          debugPrintSynchronously(
            'P3 cleanup pending after confirmed publication',
          );
          await h.press('知道');
        }
        for (
          var i = 0;
          i < 400 && find.byType(MallRecordPage).evaluate().isNotEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(
          find.byType(MallRecordPage),
          findsNothing,
          reason: find
              .byType(Text)
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .whereType<String>()
              .join(' | '),
        );
        final saved = await current();
        expect(saved.version, 2);
        expect(saved.revision, old.revision + 1);
        expect(beforeCount, 2);
        expect(afterCount, 1);
        final rows = await disk(t, h.store.list);
        expect(rows.single.versions.toSet(), {1, 2});
        expect(saved.map.segments.length, old.map.segments.length + 2);
        final oldViews = {
          for (final v in saved.views) v.viewId: jsonEncode(v.toMap()),
        };
        for (final e in refs.entries) {
          expect(oldViews[e.key], e.value);
        }
        for (final e in media.entries) {
          expect(sha256.convert(saved.media[e.key]!).toString(), e.value);
        }
        expect(saved.map.itinerary(seed.start.id, oldUpper.id), isNull);
        expect(saved.map.itinerary(l1Start.id, oldUpper.id), isNotNull);
        expect(
          saved.map.itinerary(seed.start.id, saved.map.search('新店').single.id),
          isNotNull,
        );
        expect(saved.map.lifts.values.single.exitId, isNull);
        expect(await disk(t, h.journal.list), isEmpty);
        expect(h.cloud, isEmpty);
        expect(t.takeException(), isNull);
        debugPrintSynchronously(
          'P3 actual guided extension ${h.taps} taps ${h.inputs} inputs ${h.sequence - 30} captures; v1 retained until one v2 publication (prewrite failure + lost ack); old ${refs.length} refs ${media.length} media digests retained',
        );
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'P3 conflicted draft is abandoned only after explicit confirmation; renamed active map preserved',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        final fork = MallFork();
        final old = await disk(t, () => h.store.saveRecording(fork.recording));
        final extension = MallRecording(
          id: old.map.id,
          name: old.map.name,
          floor: MallFork.floor,
          existing: old,
        );
        final session = await disk(
          t,
          () => MallGuidedSession.begin(extension, h.store, h.journal),
        );
        final oldRow = (await disk(t, h.store.list)).single;
        // External user-authorized test-fixture operation changes the display name
        // without replacing any graph/reference; the stale draft must not resume.
        await disk(t, () => h.store.rename(oldRow, '已改名商場'));
        await h.showManagement();
        await h.press('繼續智能錄路草稿：測試商場');
        await h.wait(find.text('呢份草稿係舊路網'));
        expect(find.textContaining('不能續錄或導航'), findsOneWidget);
        expect(find.text('保留唯讀副本，騰出草稿位置'), findsOneWidget);
        expect(h.native.calls, isEmpty);
        await h.press('保留現狀');
        await h.wait(find.textContaining('正式路網已更改，未能安全續錄'));
        expect(find.byType(MallRecordPage), findsNothing);
        expect(
          (await disk(t, h.journal.list)).single.draftId,
          session.entry.draftId,
        );
        // Precise secondary action label finalized by production source owner.
        final draftAction = find.byTooltip('放棄呢份錄路草稿：測試商場');
        await h.wait(draftAction);
        await t.ensureVisible(draftAction);
        expect(draftAction.hitTestable(), findsOneWidget);
        await t.tap(draftAction);
        await t.pump(const Duration(milliseconds: 350));
        await h.press('取消');
        expect(
          (await disk(t, h.journal.list)).single.draftId,
          session.entry.draftId,
        );
        await t.tap(draftAction.hitTestable());
        await t.pump(const Duration(milliseconds: 350));
        await h.press('放棄呢份錄路草稿');
        await h.wait(find.text('已改名商場'));
        expect(await disk(t, h.journal.list), isEmpty);
        final saved = await disk(t, () => h.store.readCurrent(old.map.id));
        expect(saved.map.name, '已改名商場');
        expect(saved.version, old.version);
        expect(saved.revision, old.revision);
        expect(saved.map.toMap()['segments'], old.map.toMap()['segments']);
        expect(
          saved.views.map((v) => v.toMap()).toList(),
          old.views.map((v) => v.toMap()).toList(),
        );
        expect(h.native.calls, isEmpty);
        expect(h.cloud, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
