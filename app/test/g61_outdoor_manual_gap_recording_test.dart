import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart'
    show disk, tap, gapTrack, withoutNotes;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation, captureRecordingMap;
import 'support/g15_capture.dart';

Future<void> saveTap(WidgetTester t, Finder save, Finder page) async {
  await t.ensureVisible(save);
  await t.pumpAndSettle();
  expect(save.hitTestable(), findsOneWidget);
  expect(t.widget<FilledButton>(save).onPressed, isNotNull);
  await t.runAsync(() async {
    await t.tap(save);
    await Future<void>.delayed(const Duration(milliseconds: 120));
  });
  for (var i = 0; i < 400 && page.evaluate().isNotEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 3)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(page, findsNothing);
}

void main() {
  test('manual-gap state applies only to consecutive original forward sections, never reverse or leading gaps', () {
    final track = gapTrack(count: 3).withManualGapConnection(
      0,
      connected: true,
      confirmedAt: DateTime.utc(2026, 12, 26),
    );
    final forward = OutdoorReplay(track);
    expect(forward.nextManualGapConnection, isTrue);
    expect(forward.atManualGapConnection, isFalse);
    void walk(int t, int x, {double speed = 1.4}) => forward.fix(
      fix(t, x, 0, course: 90, courseAccuracy: 4, speed: speed),
      elapsed(t),
      at(t),
    );
    walk(0, 0, speed: 0);
    walk(1, 2); // independent post-start measured course
    for (final (t, x) in [(3, 6), (6, 12), (9, 20), (12, 25), (15, 29)]) {
      walk(t, x);
    }
    expect(forward.state, OutdoorReplayState.gap);
    expect(forward.atManualGapConnection, isTrue);
    expect(forward.nextManualGapConnection, isFalse);
    expect(forward.positionMatched, isFalse);
    expect(forward.nextTurn, isNull);
    walk(18, 42);
    walk(21, 60, speed: 0);
    walk(22, 62);
    walk(24, 66);
    expect(forward.atManualGapConnection, isFalse);
    expect(forward.positionMatched, isTrue);
    final sha = 'a' * 64;
    final reverse = OutdoorReplay.forDirection(
      RouteSnapshot(
        RouteDocument(
          id: 'reverse-manual-gap',
          name: 'Reverse',
          buildingId: 'outdoor',
          nodes: const [],
          edges: const [],
          source: RouteContentSource.outdoor,
          outdoor: track,
        ),
        1,
        false,
        sha,
        reverseApproval: OutdoorReverseApproval(
          version: 1,
          manifestSha: sha,
          verifiedSegments: {0, 1, 2},
          confirmedAt: DateTime.utc(2026, 12, 26),
        ),
      ),
      OutdoorReplayDirection.reverse,
    );
    expect(reverse.nextManualGapConnection, isFalse);
    expect(reverse.atManualGapConnection, isFalse);
    final shortMiddle =
        OutdoorTrack(
          segments: [
            track.segments[0],
            [track.segments[1].first],
            track.segments[2],
          ],
          marks: const [],
          speeds: const [],
          elapsed: track.elapsed,
          hasGap: true,
          atCapacity: false,
        ).withManualGapConnection(
          0,
          connected: true,
          confirmedAt: DateTime.utc(2026, 12, 26),
        );
    expect(OutdoorReplay(shortMiddle).nextManualGapConnection, isFalse);
  });

  testWidgets(
    'actual fresh recording preview saves annotation on first route; actual saved route row revokes into separate encrypted copy',
    (t) async {
      final mapUpdates = captureRecordingMap();
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('g61-fresh-manual-gap-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
        await EncryptedRouteStore.open(root: root, vault: vault, outdoor: true),
      );
      final store = await disk(t, open);
      final location = TestLocation();
      final settings = AppSettings.memory();
      addTearDown(location.events.close);
      addTearDown(settings.dispose);
      final theme = await g15CaptureTheme(t);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final semantics = t.ensureSemantics();
      var seconds = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Column(
                children: [
                  FilledButton(
                    onPressed: () => Navigator.push<String>(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => OutdoorRecordingPage(
                          settings: settings,
                          location: location,
                          speaker: NullSpeaker(),
                          clock: () => elapsed(seconds),
                          wallClock: () => at(seconds),
                          openStore: () async => store,
                        ),
                      ),
                    ),
                    child: const Text('Open recorder'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.push<void>(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          body: OutdoorRouteList(
                            settings: settings,
                            openStore: () async => store,
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open library'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tap(t, find.text('Open recorder'));
      Future<void> go(int time, int east, {double accuracy = 3}) async {
        seconds = time;
        location.events.add(fix(time, east, 0, accuracy: accuracy));
        await t.pumpAndSettle();
      }

      for (final (time, east) in [(0, 0), (3, 6), (6, 12), (9, 18)]) {
        await go(time, east);
      }
      await tap(t, find.text('台階'));
      await go(10, 19, accuracy: 22);
      for (final (time, east) in [(14, 60), (17, 66), (20, 72), (23, 78)]) {
        await go(time, east);
      }
      await go(24, 79, accuracy: 22);
      for (final (time, east) in [(28, 120), (31, 126), (34, 132), (37, 138)]) {
        await go(time, east);
      }
      await tap(t, find.text('完成錄製，檢查路線'));
      expect(location.stops, greaterThanOrEqualTo(1));
      final review = find.byType(OutdoorRouteOverview);
      final old = t.widget<OutdoorRouteOverview>(review).track;
      expect(old.originalSegmentCount, 3);
      expect(old.hasGap, isTrue);
      expect(old.marks.single.kind, OutdoorMarkKind.steps);
      expect(old.manualGapConnections, isEmpty);
      expect((await disk(t, store.list)).routes, isEmpty);
      final nameField = find.byType(TextField);
      await t.ensureVisible(nameField);
      await t.enterText(nameField, 'Fresh continuity route');
      final first = find.byKey(const ValueKey('outdoor-manual-gap-0'));
      final confirm = find.byKey(const ValueKey('outdoor-manual-gap-confirm'));
      await tap(t, first);
      await tap(t, find.text('取消'));
      expect(
        t.widget<OutdoorRouteOverview>(review).track.manualGapConnections,
        isEmpty,
      );
      await tap(t, first);
      await tap(t, confirm);
      final edited = t.widget<OutdoorRouteOverview>(review).track;
      expect(edited.manualGapConnections.keys.toSet(), {0});
      expect(withoutNotes(edited), old.toMap());
      expect(edited.hasVerifiedTraversalJoin(0, 1), isFalse);
      expect((await disk(t, store.list)).routes, isEmpty);
      final lastOverview = mapUpdates.lastWhere((m) => m['overview'] == true);
      expect((lastOverview['segments'] as List).length, old.segments.length);
      expect(
        (lastOverview['marks'] as List).where(
          (m) => (m as Map)['role'] == 'manualGap',
        ),
        hasLength(2),
      );
      expect(
        find.bySemanticsLabel(RegExp('實地連通註記.*沒有 GPS 路段.*錄路方向.*下一段需重新定位')),
        findsOneWidget,
      );
      await captureG15(t, 'g61-fresh-gap-reviewed');
      await saveTap(
        t,
        find.widgetWithText(FilledButton, '儲存路線'),
        find.byType(OutdoorRecordingPage),
      );
      var rows = (await disk(t, store.list)).routes;
      expect(rows, hasLength(1));
      final original = await disk(t, () => store.read(rows.single));
      expect(original.version, 1);
      expect(original.document.outdoor!.toMap(), edited.toMap());

      // Open the actual route row and real preview callback. Revocation is
      // persisted only into a new copy, never the first saved route.
      await tap(t, find.text('Open library'));
      for (
        var i = 0;
        i < 300 && find.text('Fresh continuity route').evaluate().isEmpty;
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      final row = find.text('Fresh continuity route');
      expect(row.hitTestable(), findsOneWidget);
      await t.longPress(row);
      for (
        var i = 0;
        i < 300 && find.byType(OutdoorRoutePreviewPage).evaluate().isEmpty;
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(OutdoorRoutePreviewPage), findsOneWidget);
      expect(find.text('移除接駁 1 嘅步行註記'), findsOneWidget);
      await tap(t, first);
      await tap(t, confirm);
      expect(find.text('標記接駁 1 已行過'), findsOneWidget);
      expect((await disk(t, store.list)).routes, hasLength(1));
      final copySave = find.byKey(
        const ValueKey('outdoor-manual-gap-save-copy'),
      );
      await captureG15(t, 'g61-saved-gap-revoke-copy');
      await saveTap(t, copySave, find.byType(OutdoorRoutePreviewPage));
      final fresh = await disk(t, open);
      rows = (await disk(t, fresh.list)).routes;
      expect(rows, hasLength(2));
      final retained = await disk(
        t,
        () => fresh.read(rows.singleWhere((r) => r.id == original.document.id)),
      );
      final copy = await disk(
        t,
        () => fresh.read(rows.singleWhere((r) => r.id != original.document.id)),
      );
      expect(retained.manifestSha, original.manifestSha);
      expect(retained.document.outdoor!.toMap(), edited.toMap());
      expect(copy.version, 1);
      expect(copy.displayName, 'Fresh continuity route（接駁註記）');
      expect(copy.document.outdoor!.toMap(), old.toMap());
      expect(copy.reverseApproval, isNull);
      expect(t.takeException(), isNull);
      semantics.dispose();
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
