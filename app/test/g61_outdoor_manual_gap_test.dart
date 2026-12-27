import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g19_outdoor_preview_test.dart' show repairedTrack;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';

OutdoorTrack gapTrack({int count = 2}) {
  final segments = [
    for (var i = 0; i < count; i++)
      [
        for (var j = 0; j < 3; j++)
          OutdoorPoint(metres(i * 60 + 15 * j, 0), at(i * 20 + j * 5), 3, 1.4),
      ],
  ];
  return OutdoorTrack(
    segments: segments,
    marks: [
      OutdoorMark(
        kind: OutdoorMarkKind.junction,
        point: segments[1][1],
        segment: 1,
        pointIndex: 1,
      ),
    ],
    speeds: const [],
    elapsed: elapsed(count * 20),
    hasGap: true,
    atCapacity: false,
  );
}

Map<String, Object> withoutNotes(OutdoorTrack track) =>
    {...track.toMap()}..remove('manualGapConnections');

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
  for (var i = 0; i < 600 && !done; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 3)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(done, isTrue);
  expect(error, isNull);
  return result as T;
}

Future<void> tap(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  final date = DateTime.utc(2026, 12, 26, 4);
  test('manual continuity annotations are optional immutable metadata, multiple independent gaps and old serialization', () {
    final old = gapTrack(count: 3);
    expect(old.canAnnotateGap(0), isTrue);
    expect(old.canAnnotateGap(1), isTrue);
    expect(old.canAnnotateGap(2), isFalse);
    expect(OutdoorTrack.fromMap(old.toMap()).manualGapConnections, isEmpty);
    expect(old.toMap().containsKey('manualGapConnections'), isFalse);
    final both = old
        .withManualGapConnection(0, connected: true, confirmedAt: date)
        .withManualGapConnection(
          1,
          connected: true,
          confirmedAt: date.add(const Duration(minutes: 5)),
        );
    expect(old.manualGapConnections, isEmpty);
    expect(both.manualGapConnections.keys.toSet(), {0, 1});
    expect(withoutNotes(both), old.toMap());
    expect(both.distance, old.distance);
    expect(both.traversalSegmentIndices, old.traversalSegmentIndices);
    expect(both.replayableSegmentIndices, old.replayableSegmentIndices);
    expect(both.hasVerifiedTraversalJoin(0, 1), isFalse);
    expect(both.hasVerifiedTraversalJoin(1, 2), isFalse);
    expect(both.partiallyReplayable, isTrue);
    final reopened = OutdoorTrack.fromMap(both.toMap());
    expect(reopened.manualGapConnections, both.manualGapConnections);
    expect(
      reopened
          .withManualGapConnection(0, connected: false)
          .manualGapConnections
          .keys
          .toSet(),
      {1},
    );
    expect(
      () => old.withManualGapConnection(-1, connected: true, confirmedAt: date),
      throwsFormatException,
    );
    expect(
      () => old.withManualGapConnection(2, connected: true, confirmedAt: date),
      throwsFormatException,
    );
    expect(
      () => old.withManualGapConnection(
        0,
        connected: true,
        confirmedAt: date.toLocal(),
      ),
      throwsFormatException,
    );
    expect(
      () => OutdoorTrack.fromMap({
        ...old.toMap(),
        'manualGapConnections': [
          {'left': 2, 'confirmedAtMs': date.millisecondsSinceEpoch},
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => OutdoorTrack.fromMap({
        ...old.toMap(),
        'manualGapConnections': [
          {'left': 0, 'confirmedAtMs': date.millisecondsSinceEpoch},
          {'left': 0, 'confirmedAtMs': date.millisecondsSinceEpoch},
        ],
      }),
      throwsFormatException,
    );
    final repaired = repairedTrack();
    expect(repaired.canAnnotateGap(0), isFalse);
    expect(
      () => repaired.withManualGapConnection(
        0,
        connected: true,
        confirmedAt: date,
      ),
      throwsFormatException,
    );
  });

  test('physically attested gap still withdraws directions and requires independent next-segment localization', () {
    final track = gapTrack().withManualGapConnection(
      0,
      connected: true,
      confirmedAt: date,
    );
    final replay = OutdoorReplay(track);
    void walk(int t, int x, {double speed = 1.4}) => replay.fix(
      fix(t, x, 0, course: 90, courseAccuracy: 4, speed: speed),
      elapsed(t),
      at(t),
    );
    walk(0, 0, speed: 0);
    walk(1, 2); // independent post-start measured course
    walk(3, 6);
    expect(replay.positionMatched, isTrue);
    walk(6, 12);
    walk(9, 20);
    walk(12, 25);
    walk(15, 29);
    expect(replay.state, OutdoorReplayState.gap);
    expect(replay.currentRecordedSegment, 1);
    expect(replay.geometry.points.first, track.segments[1].first.coordinate);
    expect(replay.nextTurn, isNull);
    expect(replay.nextLandmark, isNull);
    expect(replay.takeNewMarks(), isEmpty);
    expect(replay.confirmEnd(elapsed(15)), isFalse);
    walk(18, 42);
    walk(21, 50);
    expect(replay.state, OutdoorReplayState.gap);
    expect(replay.positionMatched, isFalse);
    walk(24, 60, speed: 0);
    walk(25, 62);
    expect(replay.inGap, isTrue);
    walk(27, 66);
    expect(replay.inGap, isFalse);
    expect(replay.positionMatched, isTrue);
    walk(30, 76);
    expect(replay.takeNewMarks().single.segment, 1);
    walk(33, 84);
    walk(36, 89);
    expect(replay.canConfirmEnd, isTrue);
    expect(replay.partial, isTrue);
    expect(replay.confirmEnd(elapsed(36)), isTrue);
  });

  testWidgets(
    'actual saved preview confirmation cancel revoke independent gaps and encrypted copy preserve original',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('g61-gap-copy-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      final store = await disk(
        t,
        () async => OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        ),
      );
      final old = gapTrack(count: 3);
      final original = await disk(
        t,
        () => store.save('g61-original', 'Original', old),
      );
      var saves = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OutdoorRoutePreviewPage(
                      name: 'Original',
                      track: old,
                      english: false,
                      onSaveManualConnections: (updated) async {
                        saves++;
                        await store.save('g61-copy', 'Copy', updated);
                      },
                    ),
                  ),
                ),
                child: const Text('Open preview'),
              ),
            ),
          ),
        ),
      );
      await tap(t, find.text('Open preview'));
      final first = find.byKey(const ValueKey('outdoor-manual-gap-0'));
      final second = find.byKey(const ValueKey('outdoor-manual-gap-1'));
      final confirm = find.byKey(const ValueKey('outdoor-manual-gap-confirm'));
      final save = find.byKey(const ValueKey('outdoor-manual-gap-save-copy'));
      await tap(t, first);
      await tap(t, find.text('取消'));
      expect(find.text('標記接駁 1 已行過'), findsOneWidget);
      expect(save, findsNothing);
      expect(saves, 0);
      await tap(t, first);
      expect(find.textContaining('缺口內冇錄路方向'), findsOneWidget);
      await tap(t, confirm);
      expect(find.text('移除接駁 1 嘅步行註記'), findsOneWidget);
      await tap(t, second);
      await tap(t, confirm);
      expect(find.text('移除接駁 2 嘅步行註記'), findsOneWidget);
      await tap(t, first);
      await tap(t, find.text('取消'));
      expect(find.text('移除接駁 1 嘅步行註記'), findsOneWidget);
      await tap(t, first);
      await tap(t, confirm);
      expect(find.text('標記接駁 1 已行過'), findsOneWidget);
      expect(find.text('移除接駁 2 嘅步行註記'), findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      await captureG15(t, 'g61-manual-gap-copy-review');
      // Use the real touch, with real-IO zone for encrypted publication.
      await t.runAsync(() async {
        await t.tap(save);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      for (
        var i = 0;
        i < 400 && find.byType(OutdoorRoutePreviewPage).evaluate().isNotEmpty;
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 3)),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
      expect(saves, 1);
      final reopened = await disk(
        t,
        () async => OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        ),
      );
      final rows = (await disk(t, reopened.list)).routes;
      expect(rows.map((r) => r.id).toSet(), {'g61-original', 'g61-copy'});
      final savedOld = await disk(
        t,
        () => reopened.read(rows.singleWhere((r) => r.id == 'g61-original')),
      );
      final copy = await disk(
        t,
        () => reopened.read(rows.singleWhere((r) => r.id == 'g61-copy')),
      );
      expect(savedOld.manifestSha, original.manifestSha);
      expect(savedOld.document.outdoor!.toMap(), old.toMap());
      expect(copy.document.outdoor!.manualGapConnections.keys.toSet(), {1});
      expect(withoutNotes(copy.document.outdoor!), old.toMap());
      expect(copy.document.outdoor!.hasVerifiedTraversalJoin(1, 2), isFalse);
      expect(t.takeException(), isNull);
    },
  );
}
