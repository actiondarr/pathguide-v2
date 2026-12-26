import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/route_memory/route_repair_analysis.dart';

import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'g111_multi_lift_engine_test.dart' as lift show graph;
import 'g19_outdoor_gap_repair_test.dart' as gps show original, walkBridge;
import 'g62_h2_covered_schema_test.dart' as roof show doc, passage, trackWith;
import 'outdoor_route_fixtures.dart' show at;

String hash(Object data) =>
    sha256.convert(utf8.encode(jsonEncode(data))).toString();
RouteRepairItem only(RouteRepairReport r, RepairIssueKind k) =>
    r.items.singleWhere((i) => i.kind == k);

void main() {
  test('same recorded entrance to two shops: reuse the walked common approach; an observed move affects only that shop and its own return', () {
    final f = ReturnFixture();
    final map = f.map;
    final a = f.fork.bookShop.id;
    final b = map.shops.keys.singleWhere((id) => id != a);
    final source = hash(map.toMap());
    final storedViews = [
      for (final edge in map.segments.values) ...edge.orderedViewIds,
    ];
    final base = RouteRepairAnalysis.mall(map);
    final common = base.sharedSegmentJourneys[f.fork.corridor.id]!;
    expect(
      common
          .where((j) => j.originId == f.fork.start.id)
          .map((j) => j.shopId)
          .toSet(),
      {a, b},
    );
    expect(base.shopsWithoutReturn, {b});
    final r = RouteRepairAnalysis.mall(map, reportedShopIds: {a});
    final issue = only(r, RepairIssueKind.reportedShop);
    expect(issue.journeys.map((j) => j.shopId).toSet(), {a});
    expect(
      issue.journeys.any((j) => !j.isReturn && j.originId == f.fork.start.id),
      isTrue,
    );
    expect(
      issue.journeys.any(
        (j) =>
            j.isReturn &&
            j.originId == f.start.id &&
            j.destinationId == f.exit.id,
      ),
      isTrue,
    );
    expect(
      issue.afterIds,
      isEmpty,
      reason: 'the proposed new shop has no observed door yet',
    );
    expect(issue.alternativeJourneys, isEmpty);
    expect(r.reusableSegmentIds, contains(f.fork.corridor.id));
    expect(r.reusableSegmentIds, isNot(contains(f.fork.book.id)));
    expect(hash(map.toMap()), source);
    expect([
      for (final edge in map.segments.values) ...edge.orderedViewIds,
    ], storedViews);
    expect(() => issue.journeys.clear(), throwsUnsupportedError);
    expect(() => r.reusableSegmentIds.clear(), throwsUnsupportedError);
  });

  test('closed shared corridor affects both shops from the entrance, not the independently walked return or unrelated approach', () {
    final f = ReturnFixture();
    final map = f.map.withPassageStatus(f.fork.corridor.id, blocked: true);
    final before = hash(map.toMap());
    final r = RouteRepairAnalysis.mall(map);
    final issue = only(r, RepairIssueKind.blockedSegment);
    final fromEntry = issue.journeys.where(
      (j) => j.originId == f.fork.start.id,
    );
    expect(
      fromEntry.map((j) => j.destinationId).toSet(),
      map.shops.keys.toSet(),
    );
    expect(issue.journeys.where((j) => j.isReturn), isEmpty);
    expect(issue.journeys.any((j) => j.originId == f.fork.glasses.id), isFalse);
    expect(
      issue.alternativeJourneys.where((j) => j.originId == f.fork.start.id),
      isEmpty,
    );
    expect(issue.beforeIds, contains(f.fork.start.id));
    expect(r.reusableSegmentIds, isNot(contains(f.fork.corridor.id)));
    expect(r.reusableSegmentIds, contains(f.first.id));
    expect(r.shopsWithoutReturn, isNot(contains(f.fork.bookShop.id)));
    expect(hash(map.toMap()), before);
    expect(map.segments[f.fork.corridor.id]!.blocked, isTrue);
  });

  test('verified alternate remains distinct from the blocked original; reports for another route/version/revision are ignored', () {
    final original = lift.graph(direct: true);
    final source = hash(original.toMap());
    const basis = (routeId: 'mall', version: 4, revision: 6);
    final current = RouteRepairAnalysis.mall(
      original,
      current: basis,
      reportedAt: basis,
      reportedSegmentIds: {'direct1'},
    );
    final reported = only(current, RepairIssueKind.reportedSegment);
    expect(
      reported.journeys.any(
        (j) => j.originId == 'start' && j.shopId == 'shop3',
      ),
      isTrue,
    );
    expect(
      reported.alternativeJourneys.any(
        (j) => j.originId == 'start' && j.shopId == 'shop3',
      ),
      isTrue,
    );
    expect(
      reported.journeys.any(
        (j) => j.originId == 'start' && j.shopId == 'shop1',
      ),
      isFalse,
    );
    for (final old in [
      (routeId: 'mall', version: 3, revision: 6),
      (routeId: 'other', version: 4, revision: 6),
      (routeId: 'mall', version: 4, revision: 5),
    ]) {
      final stale = RouteRepairAnalysis.mall(
        original,
        current: basis,
        reportedAt: old,
        reportedShopIds: {'shop3'},
        reportedSegmentIds: {'direct1'},
      );
      expect(stale.sourceChanged, isTrue);
      expect(stale.items, isEmpty);
      expect(stale.reusableSegmentIds, contains('direct1'));
    }
    expect(original.segments['direct1']!.blocked, isFalse);
    expect(hash(original.toMap()), source);
  });

  test('a new issue on the current detour is not hidden by the already blocked former route', () {
    final map = lift
        .graph(direct: true)
        .withPassageStatus('direct1', blocked: true);
    final r = RouteRepairAnalysis.mall(map, reportedSegmentIds: {'walk1'});
    final detour = only(r, RepairIssueKind.reportedSegment);
    expect(
      detour.journeys.any(
        (j) => j.originId == 'start' && j.destinationId == 'shop3',
      ),
      isTrue,
    );
    expect(
      detour.alternativeJourneys.any(
        (j) => j.originId == 'start' && j.destinationId == 'shop3',
      ),
      isFalse,
    );
    expect(map.segments['walk1']!.blocked, isFalse);
    expect(map.itinerary('start', 'shop3'), isNotNull);
  });

  test('unpaired lift and unfinished direction retain only the last known arrival, never a made-up exit/next turn', () {
    final initial = lift.graph(unpaired: true);
    final map = MallMap.fromMap(initial.id, initial.name, {
      ...initial.toMap(),
      'unfinished': {'walkG': 'left'},
    });
    final source = hash(map.toMap());
    final r = RouteRepairAnalysis.mall(map);
    final pair = only(r, RepairIssueKind.unpairedLift);
    expect(pair.targetId, 'walk1');
    expect(pair.beforeIds, ['walk1']);
    expect(pair.afterIds, isEmpty);
    expect(
      pair.journeys,
      isEmpty,
      reason: 'unknown where this unpaired lift would go',
    );
    final unfinished = only(r, RepairIssueKind.unfinishedPassage);
    expect(unfinished.beforeIds, ['walkG']);
    expect(unfinished.afterIds, isEmpty);
    expect(unfinished.detailIds, ['left']);
    expect(r.items.first.id, 'unpairedLift:walk1');
    expect(map.itinerary('start', 'shop3'), isNull);
    expect(map.itinerary('start', 'shop1'), isNotNull);
    expect(hash(map.toMap()), source);
  });

  test('GPS gap, manual continuity note and real rewalk remain different; no coordinates or verified joins created by analysis', () {
    final original = gps.original();
    final note = original.withManualGapConnection(
      0,
      connected: true,
      confirmedAt: at(100),
    );
    final originalHash = hash(original.toMap()), notedHash = hash(note.toMap());
    for (final track in [original, note]) {
      final r = RouteRepairAnalysis.outdoor(track);
      final issue = r.items.single;
      expect(
        issue.kind,
        identical(track, note)
            ? RepairIssueKind.manualGap
            : RepairIssueKind.gpsGap,
      );
      expect(issue.beforeIds, ['0']);
      expect(issue.afterIds, ['1']);
      expect(issue.repairLeftSegment, 0);
      expect(r.forwardSections, {0, 1});
      expect(r.returnSections, isEmpty);
      expect(track.hasVerifiedTraversalJoin(0, 1), isFalse);
      expect(track.segments, hasLength(2));
    }
    final session = OutdoorGapRepairSession(source: note, leftSegment: 0);
    gps.walkBridge(session);
    final repaired = session.repairedCopy();
    final r = RouteRepairAnalysis.outdoor(repaired);
    expect(r.items, isEmpty);
    expect(r.forwardSections, {0, 2, 1});
    expect(r.returnSections, isEmpty);
    expect(hash(note.toMap()), notedHash);
    expect(hash(original.toMap()), originalHash);
  });

  test('only a return approval bound to this version and manifest advertises approved sections', () {
    final track = gps.original();
    final doc = roof.doc(track);
    final sha = 'a' * 64;
    final approval = OutdoorReverseApproval(
      version: 3,
      manifestSha: sha,
      verifiedSegments: [0],
      confirmedAt: at(100),
    );
    RouteRepairReport check(int version, String manifest) =>
        RouteRepairAnalysis.outdoorSnapshot(
          RouteSnapshot(
            doc,
            version,
            false,
            manifest,
            reverseApproval: approval,
          ),
        );
    expect(check(3, sha).returnSections, {0});
    expect(check(2, sha).returnSections, isEmpty);
    expect(check(3, 'b' * 64).returnSections, isEmpty);
    expect(check(2, sha).forwardSections, {0, 1});
    expect(
      RouteRepairAnalysis.outdoor(
        track,
        reverseVerifiedSegments: {0, 10},
      ).returnSections,
      isEmpty,
    );
  });

  test('weak or missing GPS anchors do not offer a targeted repair; verified portions and actual short observations survive', () {
    final old = gps.original();
    final short = OutdoorTrack(
      segments: [
        old.segments.first,
        [old.segments[1].first],
      ],
      marks: const [],
      speeds: const [],
      elapsed: old.elapsed,
      hasGap: true,
      atCapacity: false,
    );
    final r = RouteRepairAnalysis.outdoor(short);
    expect(r.forwardSections, {0});
    expect(only(r, RepairIssueKind.shortSection).targetId, '1');
    final truncated = OutdoorTrack(
      segments: [old.segments.first],
      marks: const [],
      speeds: const [],
      elapsed: old.elapsed,
      hasGap: true,
      atCapacity: false,
    );
    final open = only(
      RouteRepairAnalysis.outdoor(truncated),
      RepairIssueKind.gpsGap,
    );
    expect(open.beforeIds, ['0']);
    expect(open.afterIds, isEmpty);
    expect(open.repairLeftSegment, isNull);
    final weak = OutdoorTrack(
      segments: [
        old.segments.first,
        [
          OutdoorPoint(
            old.segments[1].first.coordinate,
            old.segments[1].first.time,
            12,
            0,
          ),
          ...old.segments[1].skip(1),
        ],
      ],
      marks: const [],
      speeds: const [],
      elapsed: old.elapsed,
      hasGap: true,
      atCapacity: false,
    );
    expect(
      only(
        RouteRepairAnalysis.outdoor(weak),
        RepairIssueKind.gpsGap,
      ).repairLeftSegment,
      isNull,
    );
  });

  test('complete directed covered visual evidence is not GPS or reverse evidence; interrupted capture remains a review target', () {
    final completed = roof.trackWith([roof.passage()]);
    final completeHash = hash(completed.toMap());
    final r = RouteRepairAnalysis.outdoor(completed);
    expect(r.items.map((i) => i.kind), [RepairIssueKind.gpsGap]);
    expect(r.items.single.repairLeftSegment, isNull);
    expect(r.returnSections, isEmpty);
    expect(completed.hasVerifiedTraversalJoin(0, 1), isFalse);
    final interrupted = roof.trackWith([roof.passage(interrupted: true)]);
    final incompleteHash = hash(interrupted.toMap());
    final evidence = only(
      RouteRepairAnalysis.outdoor(interrupted),
      RepairIssueKind.incompleteCovered,
    );
    expect(evidence.targetId, 'p');
    expect(evidence.detailIds, ['forward', 'entry', 'exit']);
    expect(hash(completed.toMap()), completeHash);
    expect(hash(interrupted.toMap()), incompleteHash);
  });
}
