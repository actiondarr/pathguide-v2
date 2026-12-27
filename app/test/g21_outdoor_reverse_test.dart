import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'encrypted_route_store_test.dart' show MemoryRouteVault, fails;
import 'outdoor_route_fixtures.dart';
import 'g19_outdoor_gap_repair_test.dart' show original, walkBridge;

final hash = 'a' * 64;

RouteDocument document(OutdoorTrack track) => RouteDocument(
  id: 'reverse-fixture',
  name: 'Fixture',
  buildingId: 'outdoor',
  nodes: const [],
  edges: const [],
  source: RouteContentSource.outdoor,
  outdoor: track,
);

RouteSnapshot snapshot(
  OutdoorTrack track, {
  Set<int>? approved,
  int version = 1,
  String manifest = '',
  String? approvalHash,
  int? approvalVersion,
}) {
  final actual = manifest.isEmpty ? hash : manifest;
  return RouteSnapshot(
    document(track),
    version,
    track.draftReason == null,
    actual,
    reverseApproval: approved == null
        ? null
        : OutdoorReverseApproval(
            version: approvalVersion ?? version,
            manifestSha: approvalHash ?? actual,
            verifiedSegments: approved,
            confirmedAt: at(999),
          ),
  );
}

OutdoorTrack partial() => OutdoorTrack(
  segments: [
    for (var i = 0; i < 3; i++)
      [
        for (var k = 0; k < 4; k++)
          OutdoorPoint(metres(i * 60 + 10 * k, 0), at(i * 25 + k * 5), 3, 1.4),
      ],
  ],
  marks: const [],
  speeds: const [],
  elapsed: elapsed(66),
  hasGap: true,
  atCapacity: false,
);

void main() {
  test('reverse requires exact attestation; forward remains unaffected by missing or stale approval', () {
    final track = cornerRoute();
    for (final item in [
      snapshot(track),
      snapshot(track, approved: {0}, approvalHash: 'b' * 64),
      snapshot(track, approved: {0}, approvalVersion: 2),
      snapshot(track, approved: {99}),
    ]) {
      expect(item.canReplayReverse, isFalse);
      expect(
        () => OutdoorReplay.forDirection(item, OutdoorReplayDirection.reverse),
        throwsArgumentError,
      );
      expect(
        OutdoorReplay.forDirection(
          item,
          OutdoorReplayDirection.forward,
        ).startCoordinate.distanceTo(metres(0, 0)),
        lessThan(.001),
      );
    }
    expect(
      OutdoorReverseApproval.tryParse({'companionAttested': false}),
      isNull,
    );
    final approved = snapshot(track, approved: {0});
    expect(approved.canReplayReverse, isTrue);
    expect(
      OutdoorReverseApproval.tryParse(approved.reverseApproval!.toMap())!
          .validFor(track, 1, hash),
      isTrue,
    );
  });

  test('reverse uses original positions in reverse, recomputes turn, suppresses forward marks, verifies arrival', () {
    final source = cornerRoute(
      marks: [
        OutdoorMark(
          kind: OutdoorMarkKind.turnLeft,
          point: OutdoorPoint(metres(30, 20), at(25), 3, 1.4),
          segment: 0,
          pointIndex: 5,
        ),
        OutdoorMark(
          kind: OutdoorMarkKind.text,
          point: OutdoorPoint(metres(30, 10), at(20), 3, 1.4),
          segment: 0,
          pointIndex: 4,
          text: 'Forward-only cue',
        ),
      ],
    );
    final before = jsonEncode(source.toMap());
    final r = OutdoorReplay.forDirection(
      snapshot(source, approved: {0}),
      OutdoorReplayDirection.reverse,
    );
    expect(r.direction, OutdoorReplayDirection.reverse);
    expect(r.startCoordinate.distanceTo(metres(30, 30)), lessThan(.001));
    expect(r.endCoordinate.distanceTo(metres(0, 0)), lessThan(.001));
    expect(
      r.geometry.points,
      source.segments.single.reversed.map((p) => p.coordinate).toList(),
    );
    void walk(
      int t,
      int x,
      int y, {
      double? course = 180,
      double speed = 1.4,
    }) => r.fix(
      fix(
        t,
        x,
        y,
        course: course,
        courseAccuracy: course == null ? null : 4,
        speed: speed,
      ),
      elapsed(t),
      at(t),
    );
    walk(0, 30, 30, speed: 0);
    expect(r.state, OutdoorReplayState.checkingDirection);
    expect(r.positionMatched, isFalse);
    expect(r.startFacing(180, elapsed(0)), OutdoorFacing.aligned);
    expect(r.startFacing(0, elapsed(0)), OutdoorFacing.opposite);
    walk(1, 30, 28);
    walk(3, 30, 24);
    expect(r.positionMatched, isTrue);
    walk(6, 30, 12);
    expect(r.nextTurn?.left, isFalse);
    expect(r.nearbyMarks, isEmpty);
    expect(r.nextLandmark, isNull);
    expect(r.takeNewMarks(), isEmpty);
    walk(10, 30, 3);
    walk(13, 24, 0, course: 270);
    walk(16, 15, 0, course: 270);
    walk(19, 6, 0, course: 270);
    walk(22, 2, 0, course: 270);
    expect(r.canConfirmEnd, isTrue);
    expect(r.partial, isFalse);
    expect(r.confirmEnd(elapsed(22)), isTrue);
    expect(r.state, OutdoorReplayState.arrived);
    expect(jsonEncode(source.toMap()), before);
  });

  test('reverse partial traversal starts at approved section, pauses at skipped gaps, never accepts omitted terminal as full arrival', () {
    final r = OutdoorReplay.forDirection(
      snapshot(partial(), approved: {0, 2}),
      OutdoorReplayDirection.reverse,
    );
    expect(r.currentRecordedSegment, 2);
    expect(r.startCoordinate.distanceTo(metres(150, 0)), lessThan(.001));
    expect(r.endCoordinate.distanceTo(metres(0, 0)), lessThan(.001));
    expect(r.partial, isTrue);
    void walk(int t, int x, {double speed = 1.4}) => r.fix(
      fix(t, x, 0, course: 270, courseAccuracy: 4, speed: speed),
      elapsed(t),
      at(t),
    );
    walk(0, 150, speed: 0);
    walk(1, 148);
    walk(3, 144);
    walk(6, 135);
    walk(9, 126);
    walk(12, 124);
    expect(r.inGap, isTrue);
    expect(r.currentRecordedSegment, 0);
    expect(r.nextRecordedStart!.distanceTo(metres(30, 0)), lessThan(.001));
    expect(r.nextTurn, isNull);
    expect(r.positionMatched, isFalse);
    walk(15, 90);
    expect(r.inGap, isTrue);
    walk(18, 30, speed: 0);
    walk(20, 26);
    walk(21, 24);
    expect(r.positionMatched, isTrue);
    expect(r.currentRecordedSegment, 0);
    expect(r.inGap, isFalse);
    final missingTerminal = OutdoorReplay.forDirection(
      snapshot(partial(), approved: {1}),
      OutdoorReplayDirection.reverse,
    );
    expect(missingTerminal.inGap, isTrue);
    expect(missingTerminal.currentRecordedSegment, 1);
    expect(
      missingTerminal.nextRecordedStart!.distanceTo(metres(90, 0)),
      lessThan(.001),
    );
    expect(
      missingTerminal.endCoordinate.distanceTo(metres(60, 0)),
      lessThan(.001),
    );
    expect(missingTerminal.partial, isTrue);
  });

  test('reverse approved repair remains separate and needs new independent start evidence', () {
    final session = OutdoorGapRepairSession(source: original(), leftSegment: 0);
    walkBridge(session);
    final repaired = session.repairedCopy();
    expect(repaired.traversalSegmentIndices, [0, 2, 1]);
    final replay = OutdoorReplay.forDirection(
      snapshot(repaired, approved: {0, 1, 2}),
      OutdoorReplayDirection.reverse,
    );
    void walk(int t, int x, {double speed = 1.4}) => replay.fix(
      fix(t, x, 0, course: 270, courseAccuracy: 4, speed: speed),
      elapsed(t),
      at(t),
    );
    walk(0, 90, speed: 0);
    walk(1, 88);
    walk(3, 84);
    walk(6, 78);
    walk(9, 70);
    walk(12, 66);
    walk(15, 64);
    expect(replay.inGap, isTrue);
    expect(replay.currentRecordedSegment, 2);
    expect(replay.atVerifiedRepairJoin, isFalse);
    expect(replay.positionMatched, isFalse);
    walk(18, 60, speed: 0);
    expect(replay.inGap, isTrue);
    expect(replay.positionMatched, isFalse);
    expect(replay.nextTurn, isNull);
    walk(20, 56);
    walk(21, 54);
    expect(replay.positionMatched, isTrue);
    expect(replay.inGap, isFalse);
    expect(replay.currentRecordedSegment, 2);
    walk(24, 48);
    walk(27, 42);
    walk(30, 36);
    walk(33, 34);
    expect(replay.inGap, isTrue);
    expect(replay.currentRecordedSegment, 0);
    walk(36, 30, speed: 0);
    walk(38, 26);
    walk(39, 24);
    expect(replay.positionMatched, isTrue);
    expect(replay.currentRecordedSegment, 0);
    expect(replay.partial, isTrue);
  });

  test('encrypted approval persists with exact version, rename preserves, revoke and new version do not inherit', () async {
    final root = await Directory.systemTemp.createTemp('pathguide-a4-test-');
    addTearDown(() => root.delete(recursive: true));
    final vault = MemoryRouteVault();
    Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
      await EncryptedRouteStore.open(root: root, vault: vault, outdoor: true),
    );
    final store = await open(), track = cornerRoute();
    final saved = await store.save('reverse-fixture', 'Fixture', track);
    final entry = (await store.list()).routes.single;
    expect(saved.canReplayReverse, isFalse);
    await expectLater(
      store.setReverseApproval(entry, saved, {99}),
      throwsA(fails(RouteProblem.invalid)),
    );
    await expectLater(
      store.setReverseApproval(
        entry,
        RouteSnapshot(saved.document, saved.version, true, 'b' * 64),
        {0},
      ),
      throwsA(fails(RouteProblem.conflict)),
    );
    final approved = await store.setReverseApproval(entry, saved, {0});
    expect(approved.canReplayReverse, isTrue);
    expect(approved.manifestSha, saved.manifestSha);
    expect(
      jsonEncode(approved.document.toMap()),
      jsonEncode(saved.document.toMap()),
    );
    final reopened = await open();
    var currentEntry = (await reopened.list()).routes.single;
    expect((await reopened.read(currentEntry)).canReplayReverse, isTrue);
    await expectLater(
      reopened.setReverseApproval(entry, saved, {}),
      throwsA(fails(RouteProblem.conflict)),
    );
    await reopened.rename(currentEntry, 'Renamed');
    currentEntry = (await reopened.list()).routes.single;
    final renamed = await reopened.read(currentEntry);
    expect(renamed.canReplayReverse, isTrue);
    expect(renamed.displayName, 'Renamed');
    final revoked = await reopened.setReverseApproval(
      currentEntry,
      renamed,
      {},
    );
    expect(revoked.canReplayReverse, isFalse);
    expect(revoked.manifestSha, saved.manifestSha);
    currentEntry = (await reopened.list()).routes.single;
    final again = await reopened.setReverseApproval(currentEntry, revoked, {0});
    expect(again.canReplayReverse, isTrue);
    currentEntry = (await reopened.list()).routes.single;
    final next = await reopened.store.save(
      saved.document,
      token: reopened.store.capture(saved.document.id),
      expectedRevision: currentEntry.revision,
      activate: true,
    );
    expect(next.version, 2);
    expect(next.canReplayReverse, isFalse);
    expect(
      (await reopened.read((await reopened.list()).routes.single))
          .canReplayReverse,
      isFalse,
    );
    expect(
      (await reopened.store.read(
        saved.document.id,
        version: 1,
      )).canReplayReverse,
      isTrue,
    );
    currentEntry = (await reopened.list()).routes.single;
    await reopened.delete(currentEntry);
    expect((await reopened.list()).routes, isEmpty);
    await expectLater(
      reopened.store.read(saved.document.id, version: 1),
      throwsA(fails(RouteProblem.notFound)),
    );
  });
}
