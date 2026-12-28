import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_repair_review.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair_page.dart';
import 'package:pathguide/route_memory/route_repair_analysis.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'g19_outdoor_gap_repair_test.dart' show original;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation, TestStore;
import 'g60_p3_guided_extension_test.dart' show disk;
import 'support/g60_guided_fixture.dart';
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';
import 'support/outdoor_preview_scroll.dart';

Future<void> tapVisible(
  WidgetTester t,
  Finder f, {
  bool outsideMap = false,
}) async {
  if (f.evaluate().isEmpty) {
    if (outsideMap) {
      await scrollOutsideMapTo(t, f);
    } else {
      await t.scrollUntilVisible(
        f,
        180,
        scrollable: find.byType(Scrollable).first,
      );
    }
  }
  // Scroll after the expansion/layout has settled. On compact displays
  // a large expanded row may be taller than the viewport.
  for (var attempt = 0; attempt < 6; attempt++) {
    await Scrollable.ensureVisible(f.evaluate().single, alignment: .25);
    await t.pumpAndSettle();
    for (final alignment in [
      Alignment.center,
      Alignment.topCenter,
      Alignment.bottomCenter,
    ]) {
      final hit = f.hitTestable(at: alignment);
      if (hit.evaluate().length == 1) {
        final point = alignment.withinRect(t.getRect(hit));
        await t.tapAt(point);
        await t.pumpAndSettle();
        return;
      }
    }
    final top = t.getRect(f).top;
    final scroll = find.byType(Scrollable).first;
    final delta = Offset(0, top > 100 ? -120 : 120);
    if (outsideMap) {
      final rect = t.getRect(scroll);
      await t.dragFrom(Offset(rect.left + 5, rect.center.dy + 40), delta);
    } else {
      await t.drag(scroll, delta);
    }
    await t.pumpAndSettle();
  }
  fail('No actual hit target for $f; rect ${t.getRect(f)}');
}

void main() {
  testWidgets(
    'D3 management to specific closed passage, actual recorded detour, old/new review and one encrypted successor',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      final semantics = t.ensureSemantics();
      try {
        final fork = MallFork();
        final before = await disk(t, () async {
          final v = await h.store.saveRecording(fork.recording);
          return h.store.setPassageStatus(v, fork.book.id, blocked: true);
        });
        final originalGraph = jsonEncode(before.map.toMap());
        final media = {
          for (final pair in before.media.entries)
            pair.key: sha256.convert(pair.value).toString(),
        };
        h.sequence = 35;
        await h.showManagement();
        await h.press('測試商場');
        await h.wait(find.byType(MallRepairReviewPanel));
        await tapVisible(t, find.byKey(const ValueKey('mall-repair-review')));
        final repair = find.byKey(
          ValueKey('mall-target-repair-blockedSegment:${fork.book.id}'),
        );
        await t.scrollUntilVisible(
          repair,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await t.ensureVisible(repair);
        await captureG15(t, 'd3-mall-specific-repair-normal-zh');
        await tapVisible(t, repair);
        await h.wait(find.text('補錄指定項目'));
        expect(h.leases, 0);
        expect(find.textContaining('建議樓層：'), findsOneWidget);
        await h.press('繼續補錄');
        await h.wait(find.text('商場同樓層'));
        await captureG15(t, 'd3-mall-floor-suggestion-normal-zh');
        await h.press('開始錄製');
        await h.wait(find.byType(MallRecordPage));
        final page = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(page.repairBaseline, isNotNull);
        expect(page.recording.incomingId, isNull);
        expect(page.recording.baseVersion, before.version);
        expect(
          (await disk(t, () => h.store.readCurrent(fork.map.id))).revision,
          before.revision,
        );
        await h.wait(find.text('到達已錄位置後繼續'));
        await h.press('到達已錄位置後繼續');
        await h.wait(find.text('揀要返回嘅已錄位置'));
        expect(find.textContaining('選擇位置唔會自動定位'), findsOneWidget);
        await h.press('KFC 分叉，由萬寧行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('左轉'));
        await h.press('左轉');
        await h.press('拍攝到達前嘅畫面');
        h.ocr = ['書店'];
        await h.press('拍攝目的地店門');
        // A new, separately recorded entrance belongs to the same existing shop,
        // not a duplicate destination. Selection never bypasses the new capture.
        await h.wait(find.text('確認目的地資料'));
        final dropdown = find.byType(DropdownButtonFormField<String>).last;
        expect(dropdown, findsOneWidget);
        await tapVisible(t, dropdown);
        await tapVisible(t, find.text('書店').last);

        await h.press('左邊');
        await h.press('確認目的地');
        await h.wait(find.text('已記錄目的地：書店'));
        await h.press('完成錄製，檢查路線');
        await h.wait(find.byType(MallTopologyPage));
        final review = t.widget<MallTopologyPage>(
          find.byType(MallTopologyPage),
        );
        expect(review.unsaved, isTrue);
        expect(review.canSave, isTrue);
        expect(jsonEncode(review.beforeMap!.toMap()), originalGraph);
        expect(review.map.segments.length, before.map.segments.length + 1);
        expect(review.map.segments[fork.book.id]!.blocked, isTrue);
        expect(review.map.shops.containsKey(fork.bookShop.id), isTrue);
        expect(
          (await disk(t, () => h.store.readCurrent(fork.map.id))).version,
          before.version,
        );
        await captureG15(t, 'd3-mall-review-new-old-normal-zh');
        await tapVisible(t, find.text('查看原路網示意圖'));
        expect(
          t
              .widget<MallTopologyPage>(find.byType(MallTopologyPage).last)
              .unsaved,
          isFalse,
        );
        await t.pageBack();
        await t.pumpAndSettle();
        final save = find.byKey(const ValueKey('mall-topology-save-map'));
        expect(save.hitTestable(), findsOneWidget);
        await t.runAsync(() async {
          await t.tap(save);
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await t.pump(const Duration(milliseconds: 350));
        for (
          var i = 0;
          i < 1000 && find.byType(MallRecordPage).evaluate().isNotEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(find.byType(MallRecordPage), findsNothing);
        final saved = await disk(t, () async {
          final fresh = await MallStore.open(root: h.root, vault: h.vault);
          return fresh.readCurrent(fork.map.id);
        });
        expect(saved.version, before.version + 1);
        expect(saved.map.segments[fork.book.id]!.blocked, isTrue);
        expect(saved.map.segments.length, before.map.segments.length + 1);
        expect(saved.map.shops.length, before.map.shops.length);
        expect(
          saved.map.shops[fork.bookShop.id]!.entrances.length,
          before.map.shops[fork.bookShop.id]!.entrances.length + 1,
        );
        expect(saved.map.route(fork.start.id, fork.bookShop.id), isNotNull);
        expect(saved.map.segments[fork.book.id]!.blocked, isTrue);
        for (final pair in media.entries) {
          expect(sha256.convert(saved.media[pair.key]!).toString(), pair.value);
        }
        final storedOld = await disk(t, () async {
          final es = await EncryptedRouteStore.open(
            root: h.root,
            vault: h.vault,
            mall: true,
          );
          return es.read(fork.map.id, version: before.version);
        });
        expect(storedOld.version, before.version);
        expect(
          storedOld.document.mall!.segments.length,
          before.map.segments.length,
        );
        expect(
          (await disk(t, h.store.list)).single.versions,
          containsAll([before.version, saved.version]),
        );
        expect(h.cloud, isEmpty);
        await captureG15(t, 'd3-mall-saved-management-normal-zh');
        // Explicit historical rollback, in isolated synthetic library only.
        final rolled = await disk(t, () async {
          final es = await EncryptedRouteStore.open(
            root: h.root,
            vault: h.vault,
            mall: true,
          );
          await es.rollback(
            fork.map.id,
            before.version,
            expectedRevision: saved.revision,
          );
          return h.store.readCurrent(fork.map.id);
        });
        expect(rolled.version, before.version);
        expect(rolled.map.segments[fork.book.id]!.blocked, isTrue);
        expect(rolled.map.route(fork.start.id, fork.bookShop.id), isNull);
        expect(
          (await disk(t, h.store.list)).single.versions,
          contains(saved.version),
        );
        expect(t.takeException(), isNull);
      } finally {
        semantics.dispose();
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('D3 stale saved map cannot start a targeted recorder', (t) async {
    final h = G60GuidedHost(t, english: true);
    await h.setup();
    final fork = MallFork();
    final before = await disk(t, () async {
      final v = await h.store.saveRecording(fork.recording);
      return h.store.setPassageStatus(v, fork.book.id, blocked: true);
    });
    await h.showManagement();
    await h.press(fork.map.name);
    await h.wait(find.byType(MallRepairReviewPanel));
    await tapVisible(t, find.byKey(const ValueKey('mall-repair-review')));
    final repair = find.byKey(
      ValueKey('mall-target-repair-blockedSegment:${fork.book.id}'),
    );
    await t.scrollUntilVisible(
      repair,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await disk(
      t,
      () => h.store.setPassageStatus(before, fork.glasses.id, blocked: true),
    );
    await tapVisible(t, repair);
    await h.wait(
      find.textContaining('Source changed or could not be verified'),
    );
    expect(h.leases, 0);
    expect(find.byType(MallRecordPage), findsNothing);
    expect(await disk(t, h.journal.list), isEmpty);
    expect(h.cloud, isEmpty);
    await h.close();
  });

  testWidgets(
    'D3 compact English report observation scoped to same graph, not a closure',
    (t) async {
      final map = MallFork().map;
      final before = jsonEncode(map.toMap());
      final semantics = t.ensureSemantics();

      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      RouteRepairItem? target;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                MallRepairReviewPanel(
                  map: map,
                  settings: AppSettings.memory(language: AppLanguage.english),
                  onRepairTarget: (item) async => target = item,
                ),
              ],
            ),
          ),
        ),
      );
      // g15 capture theme intentionally sets normal dimensions: restore compact.
      t.view.physicalSize = const Size(320, 568);
      await tapVisible(t, find.byKey(const ValueKey('mall-repair-review')));
      await tapVisible(
        t,
        find.text('Report a noticed issue (this review only)'),
      );
      final dropdown = find.byKey(const ValueKey('mall-report-shop-0'));
      await tapVisible(t, dropdown);
      final reportedShop = map.search('書店').single;
      final expectedLabel = [
        map.floors[reportedShop.floorId]!.label,
        reportedShop.name,
        if (reportedShop.detail.isNotEmpty) reportedShop.detail,
      ].join(' · ');
      // Require the disambiguating recorded floor and unit in the report list.
      await tapVisible(t, find.text(expectedLabel).last);
      await tapVisible(t, find.text('Add shop to this review'));
      final button = find.byKey(
        ValueKey(
          'mall-target-repair-reportedShop:${map.search('書店').single.id}',
        ),
      );
      await t.scrollUntilVisible(
        button,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(button);
      await captureG15(t, 'd3-mall-reported-shop-compact-en');
      await tapVisible(t, button);
      expect(target!.kind, RepairIssueKind.reportedShop);
      expect(target!.journeys.map((j) => j.shopId).toSet(), {
        map.search('書店').single.id,
      });
      expect(jsonEncode(map.toMap()), before);
      expect(
        map.route(map.startingApproaches.first, map.search('書店').single.id),
        isNotNull,
      );
      expect(t.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'D3 outdoor overview partial recorded sections, real targeted GPS repair and no write if source changed',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final location = TestLocation(), store = TestStore()..writes = 1;
      addTearDown(location.events.close);
      var time = 39;
      var changed = false;
      final track = original();
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Builder(
            builder: (context) => OutdoorRoutePreviewPage(
              name: 'Verified sections',
              track: track,
              english: true,
              onRepairGap: (left) async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OutdoorGapRepairPage(
                      settings: AppSettings.memory(
                        language: AppLanguage.english,
                      ),
                      original: track,
                      leftSegment: left,
                      sourceName: 'Verified sections',
                      location: location,
                      speaker: NullSpeaker(),
                      clock: () => elapsed(time),
                      wallClock: () => at(time),
                      openStore: () async => store,
                      validateSource: () async => !changed,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.text(
          'Outbound: 2 recorded sections; return: 0 verified sections.',
        ),
        findsOneWidget,
      );
      await tapVisible(t, find.text('Optional targeted repair'), outsideMap: true);
      final repair = find.text('Repair gap 1 · save a copy');
      await tapVisible(t, repair, outsideMap: true);
      expect(location.starts, 0);
      await tapVisible(t, find.text('Start verification and recording'));
      expect(location.starts, 1);
      Future<void> emit(int s, int x, {double speed = 1.4}) async {
        time = s;
        location.events.add(fix(s, x, 0, speed: speed));
        await t.pump();
      }

      await emit(40, 30, speed: 0);
      await emit(41, 30, speed: 0);
      for (final (s, x) in [(44, 36), (47, 42), (50, 48), (53, 54), (56, 60)]) {
        await emit(s, x);
      }
      await emit(57, 60, speed: 0);
      await emit(58, 60, speed: 0);
      expect(find.text('Compare recordings (not saved)'), findsOneWidget);
      await captureG15(t, 'd3-outdoor-compare-normal-en');
      changed = true;
      final save = find.text('Confirm and save a copy');
      await tapVisible(t, save, outsideMap: true);
      expect(store.writes, 1);
      expect(store.snapshot, isNull);
      expect(
        find.textContaining('Source changed. The save cannot be verified.'),
        findsOneWidget,
      );
      changed = false;
      await tapVisible(t, save, outsideMap: true);
      expect(store.writes, 2);
      expect(store.snapshot!.document.outdoor!.traversalSegmentIndices, [
        0,
        2,
        1,
      ]);
      expect(track.gapRepairs, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
