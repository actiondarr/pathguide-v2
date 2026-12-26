import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'encrypted_route_store_test.dart' show MemoryRouteVault;
import 'outdoor_route_page_test.dart' show TestLocation, TestStore;

import 'outdoor_route_fixtures.dart';

OutdoorTrack original() => OutdoorTrack(
  segments: [
    [
      OutdoorPoint(metres(0, 0), at(0), 3, 1.4),
      OutdoorPoint(metres(15, 0), at(5), 3, 1.4),
      OutdoorPoint(metres(30, 0), at(10), 3, 1.4),
    ],
    [
      OutdoorPoint(metres(60, 0), at(20), 3, 1.4),
      OutdoorPoint(metres(75, 0), at(25), 3, 1.4),
      OutdoorPoint(metres(90, 0), at(30), 3, 1.4),
    ],
  ],
  marks: [
    OutdoorMark(
      kind: OutdoorMarkKind.junction,
      point: OutdoorPoint(metres(75, 0), at(25), 3, 1.4),
      segment: 1,
      pointIndex: 1,
    ),
  ],
  speeds: [(time: at(5), metresPerSecond: 1.4)],
  elapsed: elapsed(30),
  hasGap: true,
  atCapacity: false,
);

void observe(
  OutdoorGapRepairSession session,
  int t,
  int x, {
  double accuracy = 3,
  double speed = 1.4,
  double speedAccuracy = 0.2,
}) => session.fix(
  fix(t, x, 0, accuracy: accuracy, speed: speed, speedAccuracy: speedAccuracy),
  elapsed(t),
  at(t),
);

void walkBridge(OutdoorGapRepairSession session) {
  observe(session, 40, 30, speed: 0);
  observe(session, 41, 30, speed: 0);
  for (final (t, x) in [(44, 36), (47, 42), (50, 48), (53, 54), (56, 60)]) {
    observe(session, t, x);
  }
  observe(session, 57, 60, speed: 0);
  observe(session, 58, 60, speed: 0);
}

void main() {
  test('repair needs fresh stationary GPS at both boundaries; copy preserves original data and chronology', () {
    final source = original();
    final old = jsonEncode(source.toMap());
    final session = OutdoorGapRepairSession(source: source, leftSegment: 0);
    observe(session, 35, 60, speed: 0);
    observe(session, 36, 60, speed: 0);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
    observe(session, 37, 30, speed: 1.2);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
    expect(session.repairedCopy, throwsStateError);
    walkBridge(session);
    expect(session.phase, OutdoorGapRepairPhase.ready);
    final copy = session.repairedCopy();
    expect(jsonEncode(source.toMap()), old);
    expect(copy.segments.length, 3);
    expect(copy.originalSegmentCount, 2);
    expect(copy.traversalSegmentIndices, [0, 2, 1]);
    expect(copy.replayableSegmentIndices, [0, 2, 1]);
    expect(copy.hasVerifiedTraversalJoin(0, 2), isTrue);
    expect(copy.hasVerifiedTraversalJoin(2, 1), isTrue);
    expect(copy.hasVerifiedTraversalJoin(0, 1), isFalse);
    expect(copy.hasVerifiedTraversalJoin(1, 2), isFalse);
    expect(copy.segments[2].first.time, at(41));
    expect(copy.segments[2].last.time, at(56));
    expect(
      copy.segments[2].first.coordinate.distanceTo(metres(30, 0)),
      lessThan(0.001),
    );
    expect(
      copy.segments[2].last.coordinate.distanceTo(metres(60, 0)),
      lessThan(0.001),
    );
    expect(copy.gapRepairs.single.endWitnesses.last.time, at(58));
    expect(copy.marks.single.segment, 1);
    expect(copy.hasGap, isTrue);
    expect(copy.partiallyReplayable, isTrue);
    expect(copy.draftReason, OutdoorDraftReason.gap);
    expect(OutdoorGapRepairSession.canRepair(copy, 0), isFalse);
    final reopened = OutdoorTrack.fromMap(
      jsonDecode(jsonEncode(copy.toMap())) as Map,
    );
    expect(reopened.traversalSegmentIndices, [0, 2, 1]);
    expect(jsonEncode(reopened.toMap()), jsonEncode(copy.toMap()));

    // A legacy read (metadata absent) retains three chronological pieces,
    // but cannot treat the appended bridge as a verified join.
    final legacy = Map<String, Object>.from(copy.toMap())..remove('gapRepairs');
    final legacyTrack = OutdoorTrack.fromMap(legacy);
    expect(legacyTrack.hasGap, isTrue);
    expect(legacyTrack.replayableSegmentIndices, [0, 1, 2]);
    expect(legacyTrack.hasVerifiedTraversalJoin(0, 2), isFalse);
  });

  test('duplicate, stale, inaccurate and uncertain speed witnesses never start capture', () {
    final session = OutdoorGapRepairSession(source: original(), leftSegment: 0);
    observe(session, 40, 30, speed: 0);
    observe(session, 40, 30, speed: 0);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
    observe(session, 41, 30, speed: 0, accuracy: 12);
    observe(session, 42, 30, speed: 0);
    observe(session, 48, 30, speed: 0);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
    observe(session, 49, 30, speed: 0, speedAccuracy: 1);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
    observe(session, 50, 30, speed: 0);
    session.interrupt();
    observe(session, 51, 30, speed: 0);
    expect(session.phase, OutdoorGapRepairPhase.waitingStart);
  });

  test(
    'capture loss and background interruption never yield a repaired copy',
    () {
      final session = OutdoorGapRepairSession(
        source: original(),
        leftSegment: 0,
      );
      observe(session, 40, 30, speed: 0);
      observe(session, 41, 30, speed: 0);
      observe(session, 44, 36);
      session.tick(elapsed(70));
      expect(session.phase, OutdoorGapRepairPhase.failed);
      expect(session.repairedCopy, throwsStateError);
      final second = OutdoorGapRepairSession(
        source: original(),
        leftSegment: 0,
      );
      observe(second, 40, 30, speed: 0);
      observe(second, 41, 30, speed: 0);
      second.interrupt();
      expect(second.phase, OutdoorGapRepairPhase.failed);
    },
  );

  test(
    'corrupt repair metadata is rejected, timestamp history stays untouched',
    () {
      final session = OutdoorGapRepairSession(
        source: original(),
        leftSegment: 0,
      );
      walkBridge(session);
      final track = session.repairedCopy();
      final encoded = jsonDecode(jsonEncode(track.toMap())) as Map;
      final repair = (encoded['gapRepairs'] as List).single as Map;
      repair['bridge'] = 1;
      expect(() => OutdoorTrack.fromMap(encoded), throwsFormatException);
    },
  );

  test('repaired copy traverses original then actual bridge then next original, without borrowing fixes', () {
    final session = OutdoorGapRepairSession(source: original(), leftSegment: 0);
    walkBridge(session);
    final replay = OutdoorReplay(session.repairedCopy());
    void walk(int t, int x, {double speed = 1.4}) =>
        replay.fix(fix(t, x, 0, course: 90, speed: speed), elapsed(t), at(t));
    walk(0, 0, speed: 0);
    walk(3, 6);
    walk(6, 12);
    walk(9, 20);
    walk(12, 25);
    walk(15, 29);
    expect(replay.currentRecordedSegment, 2);
    expect(replay.atVerifiedRepairJoin, isTrue);
    expect(replay.positionMatched, isFalse);
    expect(replay.nextTurn, isNull);
    expect(replay.nearbyMarks, isEmpty);
    walk(
      18,
      75,
    ); // Cannot skip the bridge by jumping to the last recorded section.
    expect(replay.currentRecordedSegment, 2);
    expect(replay.inGap, isTrue);
    expect(replay.confirmEnd(elapsed(18)), isFalse);
    walk(21, 30, speed: 0);
    walk(24, 36);
    expect(replay.positionMatched, isTrue);
    expect(replay.currentRecordedSegment, 2);
    walk(27, 42);
    walk(30, 48);
    walk(33, 54);
    walk(36, 59);
    expect(replay.currentRecordedSegment, 1);
    expect(replay.atVerifiedRepairJoin, isTrue);
    expect(replay.positionMatched, isFalse);
    expect(replay.nextTurn, isNull);
    expect(replay.nearbyMarks, isEmpty);
    walk(39, 60, speed: 0);
    walk(42, 66);
    expect(replay.positionMatched, isTrue);
    walk(45, 76);
    expect(replay.takeNewMarks().single.segment, 1);
    expect(replay.partial, isTrue);
  });

  test(
    'encrypted save and reopen retains original and repaired copy separately',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'pathguide-g19-repair-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final vault = MemoryRouteVault();
      Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
        await EncryptedRouteStore.open(root: root, vault: vault, outdoor: true),
      );
      final source = original();
      final session = OutdoorGapRepairSession(source: source, leftSegment: 0);
      walkBridge(session);
      final copy = session.repairedCopy(), store = await open();
      await store.save('source-route', 'Original', source);
      await store.save('repair-copy', 'Repair copy', copy);
      final reopened = await open();
      final entries = (await reopened.list()).routes;
      expect(
        entries.map((entry) => entry.id),
        unorderedEquals(['source-route', 'repair-copy']),
      );
      final old = await reopened.read(
        entries.singleWhere((e) => e.id == 'source-route'),
      );
      final repaired = await reopened.read(
        entries.singleWhere((e) => e.id == 'repair-copy'),
      );
      expect(old.document.outdoor!.toMap(), source.toMap());
      expect(repaired.document.outdoor!.toMap(), copy.toMap());
      expect(repaired.published, isFalse);
      expect(repaired.document.outdoor!.partiallyReplayable, isTrue);
    },
  );

  testWidgets(
    'repair page explicitly starts GPS and saves only after review as a separate copy',
    (tester) async {
      final location = TestLocation(), store = TestStore();
      addTearDown(location.events.close);
      int time = 39;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OutdoorGapRepairPage(
                      settings: AppSettings.memory(),
                      original: original(),
                      leftSegment: 0,
                      sourceName: '原路',
                      location: location,
                      speaker: NullSpeaker(),
                      clock: () => elapsed(time),
                      wallClock: () => at(time),
                      openStore: () async => store,
                    ),
                  ),
                ),
                child: const Text('開啟補錄'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('開啟補錄'));
      await tester.pumpAndSettle();
      await tester.pump();
      expect(location.starts, 0);
      expect(store.writes, 0);
      await tester.tap(find.text('開始核對並補錄'));
      await tester.pump();
      expect(location.starts, 1);
      Future<void> emit(int t, int x, {double speed = 1.4}) async {
        time = t;
        location.events.add(fix(t, x, 0, speed: speed));
        await tester.pump();
      }

      await emit(40, 30, speed: 0);
      await emit(41, 30, speed: 0);
      for (final (t, x) in [(44, 36), (47, 42), (50, 48), (53, 54), (56, 60)]) {
        await emit(t, x);
      }
      await emit(57, 60, speed: 0);
      await emit(58, 60, speed: 0);
      expect(location.stops, greaterThanOrEqualTo(1));
      expect(store.writes, 0);
      final save = find.text('確認並另存副本');
      if (save.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          save,
          250,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      // Deliberate first fixture write failure; the review remains for retry.
      expect(store.writes, 1);
      expect(store.snapshot, isNull);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '確認並另存副本'))
            .onPressed,
        isNotNull,
      );
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.writes, 2);
      expect(store.snapshot!.document.outdoor!.traversalSegmentIndices, [
        0,
        2,
        1,
      ]);
    },
  );
}
