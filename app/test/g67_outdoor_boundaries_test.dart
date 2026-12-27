import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_recorder.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_map.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';

import 'outdoor_route_fixtures.dart';
import 'g19_outdoor_preview_test.dart' show repairedTrack;
import 'g21_outdoor_reverse_test.dart' as r21 show snapshot;
import 'outdoor_route_page_test.dart'
    show captureRecordingMap, TestStore, TestLocation, RecordingSpeaker;
import 'support/g15_capture.dart';
import 'support/outdoor_preview_scroll.dart';

OutdoorTrack pieces(List<int> lengths, List<int> attested) {
  final track = OutdoorTrack(
    segments: [
      for (var i = 0; i < lengths.length; i++)
        [
          OutdoorPoint(metres(i * 120, 0), at(i * 100), 3, 0),
          OutdoorPoint(
            metres(i * 120 + lengths[i], 0),
            at(i * 100 + 70),
            3,
            1.2,
          ),
        ],
    ],
    speeds: const [],
    marks: const [],
    elapsed: elapsed(lengths.length * 100),
    hasGap: true,
    atCapacity: false,
  );
  return attested.fold(
    track,
    (t, i) =>
        t.withManualGapConnection(i, connected: true, confirmedAt: at(700)),
  );
}

void main() {
  test('one replayable section: leading companion note is not an unknown gap or permission to turn', () {
    final r = OutdoorReplay(pieces([3, 83], [0]));
    expect(r.inGap, isTrue);
    expect(r.atManualGapConnection, isTrue);
    expect(r.currentRecordedSegment, 1);
    expect(r.positionMatched, isFalse);
    expect(r.nextTurn, isNull);
    expect(r.confirmEnd(elapsed(0)), isFalse);
  });
  test('one replayable section: trailing walked note persists without claiming onward guidance or full arrival', () {
    final r = OutdoorReplay(pieces([83, 3], [0]));
    expect(r.lastRecordedSection, isTrue);
    expect(r.nextManualGapConnection, isTrue);
    expect(r.partial, isTrue);
    expect(r.positionMatched, isFalse);
  });
  test('skipped short pieces: all intervening notes required, never claim a repaired GPS path', () {
    final matched = OutdoorReplay(pieces([30, 4, 32], [0, 1]));
    final mixed = OutdoorReplay(pieces([30, 4, 32], [0]));
    expect(matched.nextManualGapConnection, isTrue);
    expect(mixed.nextManualGapConnection, isFalse);
    expect(matched.nextVerifiedRepairJoin, isFalse);
    expect(mixed.positionMatched, isFalse);
    expect(OutdoorReplay(repairedTrack()).nextVerifiedRepairJoin, isTrue);
    expect(OutdoorReplay(repairedTrack()).nextManualGapConnection, isFalse);
  });
  test('a forward note never grants reverse permission or claims a mixed boundary is fully confirmed', () {
    final track = pieces([30, 3, 30], [0]);
    final f = OutdoorReplay(track);
    expect(f.nextPartlyNotedGap, isTrue);
    expect(f.nextManualGapConnection, isFalse);
    expect(
      () => OutdoorReplay.forDirection(
        r21.snapshot(track),
        OutdoorReplayDirection.reverse,
      ),
      throwsArgumentError,
    );
    final r = OutdoorReplay.forDirection(
      r21.snapshot(track, approved: {0, 2}),
      OutdoorReplayDirection.reverse,
    );
    expect(r.nextManualGapConnection, isFalse);
    expect(r.nextPartlyNotedGap, isFalse);
    expect(r.nextVerifiedRepairJoin, isFalse);
  });
  testWidgets(
    'iOS preview takes gestures inside map and provides accessible explicit zoom and full route',
    (t) async {
      final semantics = t.ensureSemantics();
      try {
        final capture = captureRecordingMap();
        await t.pumpWidget(
          MaterialApp(
            home: OutdoorRoutePreviewPage(
              name: 'Map',
              track: pieces([83, 3], [0]),
              english: true,
            ),
          ),
        );
        await t.pumpAndSettle();
        final view = t.widget<UiKitView>(find.byType(UiKitView));
        expect(view.gestureRecognizers, isNotEmpty);
        expect(find.byTooltip('Zoom in'), findsOneWidget);
        expect(find.byTooltip('Zoom out'), findsOneWidget);
        expect(find.byTooltip('Show full route'), findsOneWidget);
        expect(
          find.textContaining('Connection not checked (no GPS)'),
          findsNothing,
        );
        final zooms = capture;
        for (final (label, cmd) in [
          ('Zoom in', 'in'),
          ('Zoom out', 'out'),
          ('Show full route', 'fit'),
        ]) {
          expect(find.byTooltip(label), findsOneWidget);
          final f = find.byKey(ValueKey('outdoor-map-$cmd'));
          await scrollOutsideMapTo(t, f);
          final node = t.getSemantics(f).getSemanticsData();
          expect(node.hasAction(ui.SemanticsAction.tap), isTrue);
          expect(
            [node.label, node.tooltip].join(' '),
            contains(cmd == 'fit' ? 'Full route' : label),
          );
          await t.tap(f.hitTestable());
          await t.pumpAndSettle();
          expect(zooms.last, {'cameraAction': cmd});
        }
      } finally {
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );
  testWidgets(
    'browsing a recording does not stop accepted GPS samples; explicit follow uses the current fix',
    (t) async {
      final calls = captureRecordingMap();
      final rec = OutdoorRecorder()..fix(fix(0, 0, 0), elapsed(0), at(0));
      Future<void> render() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OutdoorRecordingMap(recorder: rec, english: false),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await render();
      expect(calls.first['position'], isNotNull);
      await t.tapAt(t.getCenter(find.byType(UiKitView)));
      await t.pumpAndSettle();
      expect(calls.last, {'cameraAction': 'browse'});
      expect(find.byTooltip('跟隨目前位置'), findsOneWidget);
      rec.fix(fix(3, 7, 0), elapsed(3), at(3));
      rec.fix(fix(6, 14, 0), elapsed(6), at(6));
      await render();
      expect(calls.last['position']['longitude'], metres(14, 0).longitude);
      expect(rec.pointCount, greaterThan(1));
      expect(calls.where((c) => c['cameraAction'] == 'follow'), isEmpty);
      await t.tap(find.byTooltip('跟隨目前位置'));
      await t.pumpAndSettle();
      expect(calls.last, {'cameraAction': 'follow'});
      expect(find.byTooltip('跟隨目前位置'), findsNothing);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );
  for (final leading in [true, false]) {
    testWidgets(
      'real replay presents and speaks recorded provenance, not an unresolved gap: leading=$leading',
      (t) async {
        final track = pieces(leading ? [3, 83] : [83, 3], [0]);
        final store = TestStore()..writes = 1;
        final snapshot = await store.save('gap-test', '測試路線', track);
        var now = 0;
        final gps = TestLocation(), voice = RecordingSpeaker();
        addTearDown(gps.events.close);
        final settings = AppSettings.memory();
        await settings.setNavigationRecognition(false);
        await t.pumpWidget(
          MaterialApp(
            home: OutdoorReplayPage(
              snapshot: snapshot,
              settings: settings,
              location: gps,
              speaker: voice,
              clock: () => elapsed(now),
              wallClock: () => at(now),
            ),
          ),
        );
        await t.tap(find.text('開始重行'));
        await t.pumpAndSettle();
        if (!leading) {
          for (final (x, time) in [
            (0, 0),
            (6, 3),
            (12, 6),
            (18, 9),
            (30, 15),
            (42, 21),
            (54, 27),
            (66, 33),
            (76, 38),
            (82, 41),
          ]) {
            now = time;
            gps.events.add(
              fix(
                time,
                x,
                0,
                course: x == 0 ? null : 90,
                courseAccuracy: x == 0 ? null : 6,
                speed: x == 0 ? 0 : 2,
              ),
            );
            await t.pumpAndSettle();
          }
        }
        final marker = leading ? '同行者' : '無下一段可用 GPS 指引';
        expect(voice.spoken.where((s) => s.contains(marker)), isNotEmpty);
        expect(find.textContaining(marker), findsAtLeastNWidgets(1));
        expect(
          voice.spoken.any(
            (s) => s.contains('前方實錄路線有缺口') || s.contains('你已確認到達'),
          ),
          isFalse,
        );
        if (leading) {
          expect(find.textContaining('核對起步方向').hitTestable(), findsNothing);
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  for (final (en, compact) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'schematic zoom, pan and reset preserve the original en=$en compact=$compact',
      (t) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        final track = pieces([83, 3], [0]);
        final snapshot = track.toMap();
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
              child: child!,
            ),
            home: OutdoorRoutePreviewPage(
              name: en ? 'Sample route' : '測試路線',
              track: track,
              english: en,
            ),
          ),
        );
        await t.pumpAndSettle();
        final viewer = find.byKey(const ValueKey('outdoor-coordinate-map'));
        await captureG15(
          t,
          'b67-map-top-${en ? "en" : "zh"}-${compact ? "compact" : "normal"}',
        );
        await scrollOutsideMapTo(t, viewer);
        expect(viewer, findsOneWidget);
        Matrix4 matrix() => t
            .widget<Transform>(
              find.byKey(const ValueKey('outdoor-map-transform')),
            )
            .transform;
        Future<void> press(String label) async {
          final cmd = switch (label) {
            'Zoom in' || '放大' => 'in',
            'Zoom out' || '縮小' => 'out',
            _ => 'fit',
          };
          final f = find.byKey(ValueKey('outdoor-map-$cmd'));
          await scrollOutsideMapTo(t, f);
          expect(find.byTooltip(label), findsOneWidget);
          await t.tap(f.hitTestable());
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        await press(en ? 'Zoom in' : '放大');
        final scale = matrix().getMaxScaleOnAxis();
        expect(scale, greaterThan(1));
        await press(en ? 'Zoom out' : '縮小');
        expect(matrix().getMaxScaleOnAxis(), lessThan(scale));
        await scrollOutsideMapTo(t, viewer);
        final finger = await t.startGesture(t.getCenter(viewer));
        await finger.moveBy(const Offset(1, -28));
        await t.pump();
        await finger.moveBy(const Offset(25, -22));
        await t.pump();
        await finger.up();
        await t.pumpAndSettle();
        expect(matrix().isIdentity(), isFalse);
        await press(en ? 'Show full route' : '顯示全條路線');
        expect(matrix().isIdentity(), isTrue);
        // Move two fingers on the rendered map. No route model or map
        // provider action is involved in inspecting historical evidence.
        await scrollOutsideMapTo(t, viewer);
        final centre = t.getCenter(viewer);
        final a = await t.startGesture(centre - const Offset(24, 0));
        final b = await t.startGesture(centre + const Offset(24, 0));
        await a.moveBy(const Offset(-12, 0));
        await b.moveBy(const Offset(12, 0));
        await t.pump();
        await a.moveBy(const Offset(-15, 0));
        await b.moveBy(const Offset(15, 0));
        await t.pump();
        expect(matrix().getMaxScaleOnAxis(), greaterThan(1.05));
        await a.up();
        await b.up();
        await t.pumpAndSettle();
        await press(en ? 'Show full route' : '顯示全條路線');
        expect(matrix().isIdentity(), isTrue);
        expect(track.toMap(), snapshot);
        await Scrollable.ensureVisible(t.element(viewer), alignment: 0.25);
        await captureG15(
          t,
          'b67-map-${en ? "en" : "zh"}-${compact ? "compact" : "normal"}',
        );
      },
    );
  }
}
