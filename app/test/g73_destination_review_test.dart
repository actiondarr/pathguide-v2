import 'dart:async';
import 'dart:io';

import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'mall_lift_test.dart' show recordLift;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'captured_route_store_test.dart' show TestVault;

import 'package:flutter/material.dart';
import 'package:pathguide/mall/mall_journey_assessment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'support/mall_fixture.dart';

void main() {
  test('verified open paths, alternate entrance, closure, evidence and incorrect return stay distinct', () {
    final fork = MallFork(),
        m = fork.map,
        closed = m.withPassageStatus(fork.book.id, blocked: true);
    RecordedJourneyAssessment assess(
      m, {
      bool back = false,
      Set<String>? views,
    }) => RecordedJourneyAssessment.assess(
      m,
      shopId: fork.bookShop.id,
      startId: fork.start.id,
      returning: back,
      verifiedViewIds: views,
    );
    expect(
      assess(m, views: m.viewOwners.keys.toSet()).status,
      RecordedJourneyStatus.complete,
    );
    expect(assess(m).status, RecordedJourneyStatus.requiresReview);
    expect(assess(m, views: {}).missingViews, contains(fork.start.viewId));
    expect(assess(m, back: true).status, RecordedJourneyStatus.needsRecording);
    expect(assess(closed, views: m.viewOwners.keys.toSet()).blocked, {
      fork.book.id,
    });
    final detour = MallFork(alternateRoute: true);
    final dm = detour.map.withPassageStatus(detour.book.id, blocked: true);
    final alt = RecordedJourneyAssessment.assess(
      dm,
      shopId: detour.bookShop.id,
      startId: detour.start.id,
      returning: false,
      verifiedViewIds: dm.viewOwners.keys.toSet(),
    );
    expect(alt.status, RecordedJourneyStatus.complete);
    expect(alt.route!.walkingSegments.last.id, detour.detour!.id);
    expect(alt.fieldVerified, isFalse);
  });
  test(
    'shop return requires actual outward walk and cannot borrow inbound facing',
    () {
      final f = ReturnFixture(), map = f.map;
      RecordedJourneyAssessment assess(MallMap m, String start) =>
          RecordedJourneyAssessment.assess(
            m,
            shopId: f.fork.bookShop.id,
            startId: start,
            returning: true,
            exitId: f.exit.id,
            verifiedViewIds: m.viewOwners.keys.toSet(),
          );
      final actual = assess(map, f.start.id);
      expect(actual.route!.walkingSegments.map((s) => s.id), [
        f.first.id,
        f.outward.id,
      ]);
      expect(actual.status, RecordedJourneyStatus.complete);
      expect(actual.fieldVerified, isFalse);
      expect(
        assess(map, f.fork.start.id).status,
        RecordedJourneyStatus.unavailable,
      );
      expect(
        assess(
          map.withPassageStatus(f.outward.id, blocked: true),
          f.start.id,
        ).status,
        RecordedJourneyStatus.blocked,
      );
    },
  );
  test('cross-floor summary requires a paired lift and authenticated independent exit view', () async {
    final root = await Directory.systemTemp.createTemp('g73-pair-review');
    addTearDown(() => root.delete(recursive: true));
    final f = MallFork(),
        store = await MallStore.open(root: root, vault: TestVault());
    final saved = await recordLift(store, f),
        map = saved.map,
        lift = map.lifts.values.single;
    RecordedJourneyAssessment assess(MallMap m, Set<String> verified) =>
        RecordedJourneyAssessment.assess(
          m,
          shopId: map.search('Cafe').single.id,
          startId: f.start.id,
          returning: false,
          verifiedViewIds: verified,
        );
    final views = saved.views.map((v) => v.viewId).toSet();
    expect(assess(map, views).status, RecordedJourneyStatus.complete);
    final exitView = map.starts[lift.exitId]!.viewId;
    final missing = assess(map, {...views}..remove(exitView));
    expect(missing.status, RecordedJourneyStatus.requiresReview);
    expect(missing.missingViews, {exitView});
    final raw = map.toMap()
      ..['lifts'] = [MallLift(lift.group, lift.waitId).toMap()];
    final unpaired = assess(MallMap.fromMap(map.id, map.name, raw), views);
    expect(unpaired.status, RecordedJourneyStatus.needsRecording);
    expect(unpaired.unpaired, contains(lift.waitId));
    expect(unpaired.route, isNull);
  });
  testWidgets(
    'destination review reports two directions, invalidation removes old result',
    (t) async {
      final fork = MallFork(), changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      await t.pumpWidget(
        MaterialApp(
          home: MallTopologyPage(
            map: fork.map,
            settings: AppSettings.memory(),
            version: 2,
            revision: 5,
            verifiedViewIds: fork.map.viewOwners.keys.toSet(),
            snapshotInvalidated: changes.stream,
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('mall-destination-review')));
      await t.pumpAndSettle();
      expect(find.textContaining('已經有完整錄製資料'), findsOneWidget);
      expect(find.textContaining('需要補錄'), findsOneWidget);
      changes.add(null);
      await t.pump();
      await t.pump();
      expect(
        find.byKey(const ValueKey('mall-destination-review')),
        findsNothing,
      );
    },
  );
  testWidgets('the actual route preview offers a destination-first review', (
    tester,
  ) async {
    final fork = MallFork();
    await tester.pumpWidget(
      MaterialApp(
        home: MallTopologyPage(map: fork.map, settings: AppSettings.memory()),
      ),
    );
    expect(
      find.byKey(const ValueKey('mall-destination-review')),
      findsOneWidget,
    );
  });
}
