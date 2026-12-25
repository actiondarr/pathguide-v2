import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';

import 'g19_outdoor_preview_test.dart' show splitTrack;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';

OutdoorTrack coveredOverviewFixture({required bool complete}) {
  final original = splitTrack();
  OutdoorPoint still(int time, int east, int north) =>
      OutdoorPoint(metres(east, north), at(time), 3, 0);
  OutdoorCoveredAnchor anchor(
    String id,
    String name,
    int time,
    OutdoorCoveredAction action,
  ) => OutdoorCoveredAnchor(
    id: id,
    name: name,
    level: 'bridge upper deck',
    facing: 'toward the fixed pillar',
    viewId: 'view-$id',
    action: action,
    capturedAt: at(time),
    headingDegrees: 90,
    headingSampledAt: at(time + 1),
    headingBeforeDegrees: 90,
    headingBeforeSampledAt: at(time - 1),
  );
  return OutdoorTrack(
    segments: original.segments,
    marks: original.marks,
    speeds: original.speeds,
    elapsed: original.elapsed,
    hasGap: true,
    atCapacity: false,
    coveredPassages: [
      OutdoorCoveredPassage(
        id: 'covered01',
        leftSegment: 0,
        anchors: [
          anchor(
            'entry',
            'Synthetic entrance',
            22,
            OutdoorCoveredAction.straight,
          ),
          if (complete)
            anchor('exit', 'Synthetic exit', 68, OutdoorCoveredAction.exit),
        ],
        entryWitnesses: [still(20, 20, 20), still(21, 20, 20)],
        exitWitnesses: complete ? [still(70, 70, 40), still(71, 70, 40)] : [],
        interrupted: !complete,
      ),
    ],
  );
}

void main() {
  for (final complete in [false, true]) {
    testWidgets(
      'covered overview ${complete ? "verified seam" : "partial only"} retains true GPS breaks',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        final track = coveredOverviewFixture(complete: complete);
        final original = splitTrack();
        expect(track.coveredPassages.single.usableFor(track), complete);
        expect(track.distance, original.distance);
        expect(
          track.segments.map((s) => s.map((p) => p.toMap())),
          original.segments.map((s) => s.map((p) => p.toMap())),
        );
        final semantics = t.ensureSemantics();
        try {
          await t.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: await g15CaptureTheme(t),
              home: OutdoorRoutePreviewPage(
                name: 'Synthetic covered route',
                track: track,
                english: true,
              ),
            ),
          );
          await t.pumpAndSettle();
          final tile = find.byKey(
            const ValueKey('outdoor-covered-preview-covered01'),
          );
          await t.ensureVisible(tile);
          await t.pumpAndSettle();
          expect(find.text('Recorded covered passages'), findsOneWidget);
          expect(
            find.textContaining(
              complete
                  ? 'Entry and exit evidence recorded'
                  : 'Incomplete evidence',
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              'No level, distance or straight gap line is inferred',
            ),
            findsOneWidget,
          );
          await t.tap(tile);
          await t.pumpAndSettle();
          final entrance = find.text('Synthetic entrance');
          await t.ensureVisible(entrance);
          await t.pumpAndSettle();
          expect(entrance, findsOneWidget);
          expect(find.textContaining('bridge upper deck'), findsWidgets);
          expect(
            find.text('Synthetic exit'),
            complete ? findsOneWidget : findsNothing,
          );
          await captureG15(
            t,
            complete
                ? 'g62-covered-preview-normal-complete'
                : 'g62-covered-preview-normal-partial',
          );
          expect(t.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }
  testWidgets(
    'hybrid continuity note saves a new version without altering recorded evidence',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final original = coveredOverviewFixture(complete: true);
      OutdoorTrack? proposed;
      final semantics = t.ensureSemantics();
      try {
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => OutdoorRoutePreviewPage(
                        name: 'Synthetic hybrid route',
                        track: original,
                        english: true,
                        onSaveManualConnections: (updated) async {
                          proposed = updated;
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
        await t.tap(find.text('Open preview'));
        await t.pumpAndSettle();
        final mark = find.byKey(const ValueKey('outdoor-manual-gap-0'));
        await t.ensureVisible(mark);
        await t.pumpAndSettle();
        expect(mark.hitTestable(), findsOneWidget);
        await t.tap(mark);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('outdoor-manual-gap-confirm')));
        await t.pumpAndSettle();
        expect(find.text('Save continuity note version'), findsOneWidget);
        expect(find.text('Save continuity note copy'), findsNothing);
        await captureG15(t, 'g62-covered-preview-note-new-version');
        await t.tap(find.byKey(const ValueKey('outdoor-manual-gap-save-copy')));
        await t.pumpAndSettle();
        expect(proposed, isNotNull);
        expect(proposed!.manualGapConnections.containsKey(0), isTrue);
        expect(original.manualGapConnections, isEmpty);
        expect(
          proposed!.coveredPassages.single.toMap(),
          original.coveredPassages.single.toMap(),
        );
        expect(proposed!.distance, original.distance);
        expect(
          proposed!.segments.map((s) => s.map((p) => p.toMap())),
          original.segments.map((s) => s.map((p) => p.toMap())),
        );
        expect(t.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );
}
