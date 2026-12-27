import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair_page.dart';

import 'g19_outdoor_gap_repair_test.dart' as gps;

import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/mall/mall_record_dialogs.dart';

import 'support/mall_fixture.dart';
import 'g61_outdoor_manual_gap_test.dart' show disk;
import 'outdoor_route_page_test.dart' show TestLocation, RecordingSpeaker;
import 'g64_d3_outdoor_history_test.dart' show HistoryFixture, realTap, visible;
import 'support/g15_capture.dart';
import 'support/outdoor_preview_scroll.dart';
import 'support/g71_test_events.dart';

class AuditStack extends NavigatorObserver {
  final active = <Route<dynamic>>[], popped = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) { active.add(route); }
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    active.remove(route); popped.add(route);
  }
}

class DelayedHistoryStore extends OutdoorRouteStore {
  DelayedHistoryStore(super.store);
  final requested = Completer<void>(), release = Completer<void>(), returned = Completer<void>();
  @override
  Future<RouteSnapshot> readHistorical(RouteLibraryEntry e, int v) async {
    requested.complete();
    await release.future;
    try {
      return await super.readHistorical(e, v);
    } finally {
      returned.complete();
    }
  }
}

// Read-only file operations run on the real scheduler. Never wait for every
// animation (e.g. a progress indicator) to end before the scheduler can run.
Future<void> waitOn(WidgetTester t, Finder target) async {
  for (var i = 0; i < 450; i++) {
    await t.pump(const Duration(milliseconds: 20));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 3)),
    );
    if (target.evaluate().isNotEmpty) {
      await t.pump(const Duration(milliseconds: 360));
      return;
    }
  }
  expect(target, findsOneWidget);
}

Future<void> boundedPress(WidgetTester t, Finder target) async {
  await waitOn(t, target);
  await t.ensureVisible(target);
  await t.pump(const Duration(milliseconds: 360));
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target);
  await t.pump(const Duration(milliseconds: 360));
}

void main() {
  testWidgets(
    'Same-ID real saved GPS repair receipt discards stale originating preview and reloads selected revision',
    (t) async {
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final nav=AuditStack();
      final f = HistoryFixture();
      await t.runAsync(f.prepare);
      addTearDown(f.dispose);
      await t.pumpWidget(
        MaterialApp(
          navigatorObservers:[nav],
          theme: await g15CaptureTheme(t),
          home: Scaffold(
            body: OutdoorRouteList(
              settings: AppSettings.memory(language: AppLanguage.english),
              mode: OutdoorRouteListMode.ready,
              openStore: () async => f.store,
            ),
          ),
        ),
      );
      final name = find.text('Synthetic covered walk');
      await waitOn(t, name);
      Future<void> open() async {
        await boundedPress(
          t,
          find.byTooltip('Preview outdoor route "Synthetic covered walk"'),
        );
        await waitOn(t, find.byType(OutdoorRoutePreviewPage));
      }

      await open();
      final originalPreview=nav.active.last;
      expect(nav.active.length,2);
      debugPrint('b66 receipt: first preview open');
      Future<void> seek(Finder button) async {
        if (button.evaluate().isEmpty) {
          await scrollOutsideMapTo(t, button);
        }
        await boundedPress(t, button);
      }

      await seek(find.text('Optional targeted repair'));
      await seek(find.text('Repair gap 1 · save new version'));
      debugPrint('b66 receipt: pressed repair');
      final child = find.byType(OutdoorGapRepairPage);
      await waitOn(t, child);
      // Let this genuine protected-store preflight finish in its own zone before
      // asking the same serialized owner to publish from runAsync.
      await waitOn(
        t,
        find.descendant(
          of: child,
          matching: find.text('Synthetic covered walk'),
        ),
      );
      debugPrint('b66 receipt: child preflight returned');
      final c = t.widget<OutdoorGapRepairPage>(child);
      expect(c.sourceSnapshot!.version, 2);
      final s = OutdoorGapRepairSession(
        source: c.original,
        leftSegment: c.leftSegment,
      );
      gps.observe(s, 40, 20, speed: 0);
      gps.observe(s, 41, 20, speed: 0);
      for (var i = 1; i <= 8; i++) {
        gps.observe(s, 41 + i * 3, 20 + i * 5);
      }
      gps.observe(s, 66, 60, speed: 0);
      gps.observe(s, 67, 60, speed: 0);
      expect(s.phase, OutdoorGapRepairPhase.ready);
      final receipt = (await disk(
        t,
        () async => (await c.openStore!()).saveRevision(
          c.sourceEntry!,
          c.sourceSnapshot!,
          s.repairedCopy(),
        ),
      ));
      debugPrint('b66 receipt: protected successor saved');
      expect(receipt.version, 3);
      // Isolate the list/preview contract. The child screen's normal GPS button
      // and Save controls are exercised separately by g19_outdoor_gap_repair.
      final activeChild=nav.active.last;
      expect(nav.active.length,3);
      Navigator.pop(t.element(child), receipt.document.id);
      for (var i=0;i<260 && (nav.active.length!=1 || find.byType(OutdoorRoutePreviewPage).evaluate().isNotEmpty);i++){
        await t.pump(const Duration(milliseconds:24));
        await t.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:3)));
      }
      expect(nav.popped,containsAllInOrder([activeChild,originalPreview]),reason:'the saved child and its stale preview must actually be popped');
      expect(nav.active.length,1);
      // The route's name also appears on the outgoing preview. Wait for the
      // list's actual enabled eye button, not the duplicate display name.
      await waitOn(t,find.byWidgetPredicate((w)=>w is IconButton && w.tooltip=='Preview outdoor route "Synthetic covered walk"' && w.onPressed!=null).hitTestable());
      debugPrint('b66 receipt: returned to list');
      expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
      await open();
      final updated = t.widget<OutdoorRoutePreviewPage>(
        find.byType(OutdoorRoutePreviewPage),
      );
      expect(updated.currentVersion, 3);
      expect(updated.track.gapRepairs, hasLength(1));
      expect(
        updated.track.coveredPassages.single.toMap(),
        c.original.coveredPassages.single.toMap(),
      );
      expect(updated.reverseVerifiedSegments, isEmpty);
      expect((await disk(t, () => f.entry)).versions, [1, 2, 3]);
      expect(t.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
  testWidgets(
    'Leaving a preview cancels pending history; no unsolicited screen or catalog change',
    (t) async {
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final f = HistoryFixture();
      await t.runAsync(f.prepare);
      addTearDown(f.dispose);
      final delayed = DelayedHistoryStore(f.store.store);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OutdoorRouteList(
              settings: AppSettings.memory(language: AppLanguage.english),
              mode: OutdoorRouteListMode.ready,
              openStore: () async => delayed,
            ),
          ),
        ),
      );
      final name = find.text('Synthetic covered walk');
      await visible(t, name);
      await realTap(
        t,
        find.byTooltip('Preview outdoor route "Synthetic covered walk"'),
      );
      await visible(t, find.byType(OutdoorRoutePreviewPage));
      await realTap(t, find.byKey(const ValueKey('outdoor-history')));
      await boundedPress(t, find.byKey(const ValueKey('outdoor-history-version-1')));
      try {
        await pumpToEvent(t, () => delayed.requested.isCompleted, 'history read entered');
        await t.pageBack();
        await visible(t, name);
      } finally {
        if (!delayed.release.isCompleted) delayed.release.complete();
      }
      await pumpToEvent(t, () => delayed.returned.isCompleted, 'actual historical read returned');
      await t.pumpAndSettle();
      expect(find.byType(OutdoorRecordingHistoryPage), findsNothing);
      expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
      expect(name, findsOneWidget);
      expect((await t.runAsync(() => f.entry))!.revision, f.v2Entry.revision);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Stale forward snapshot: before start, selected historical revision changes; no direction, GPS or camera start',
    (t) async {
      final f = HistoryFixture();
      await t.runAsync(f.prepare);
      addTearDown(f.dispose);
      final location = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(location.events.close);
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: OutdoorReplayPage(
            settings: AppSettings.memory(language: AppLanguage.english),
            snapshot: f.v2,
            location: location,
            speaker: speaker,
            refreshForwardSnapshot: () => f.store.readCurrentSelection(
              f.v2Entry,
              version: f.v2.version,
              manifestSha: f.v2.manifestSha,
            ),
          ),
        ),
      );
      final key = find.byKey(const ValueKey('recorded-replay-start'));
      await visible(t, key);
      await t.runAsync(() async {
        final prior = await f.store.readHistorical(f.v2Entry, 1);
        await f.store.restoreVersion(f.v2Entry, f.v2, prior);
      });
      await realTap(t, key);
      await visible(
        t,
        find.textContaining('Outbound navigation has not started'),
      );
      expect(
        speaker.spoken.any(
          (s) => s.contains('Outbound navigation has not started'),
        ),
        isTrue,
      );
      expect(location.starts, 0);
      expect(key, findsNothing);
      await captureG15(t, 'b66-companion-normal-en-stale-forward');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'A physical old door decision cannot be skipped in the real destination form',
    (t) async {
      final theme = await g15CaptureTheme(t);
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final f = MallFork();
      final shop = f.bookShop;
      MallPointEntry? returned;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  returned = await showDialog<MallPointEntry>(
                    context: ctx,
                    builder: (_) => MallPointDialog(
                      settings: AppSettings.memory(),
                      kind: MallPointKind.door,
                      nodes: const [],
                      shops: [shop],
                      photoLabels: const ['新舖門'],
                      nearbySignLabels: const [],
                      guidedDoorSide: true,
                      doorsToReview: f.recording.doorsToReview,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await realTap(t, find.text('Open'));
      await realTap(t, find.text('新目的地'));
      await realTap(t, find.text(shop.name).last);
      final review = find.byKey(ValueKey('mall-door-review-${f.book.id}'));
      expect(review, findsOneWidget);
      await realTap(t, find.text('確認目的地'));
      expect(find.text('請現場核對，或取消保留原資料。'), findsOneWidget);
      expect(returned, isNull);
      await t.ensureVisible(review);
      await t.pumpAndSettle();
      await captureG15(t, 'b66-companion-normal-zh-old-shop-entrance');
      await realTap(t, review);
      await realTap(t, find.text('已核實不再是這間店入口').last);
      final side = find.byType(OutlinedButton).first;
      await realTap(t, side);
      await realTap(t, find.text('確認目的地'));
      expect(returned?.door?.reviewedOldDoors, {f.book.id: false});
      expect(t.takeException(), isNull);
    },
  );
}
