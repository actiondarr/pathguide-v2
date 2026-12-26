import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/familiar_walk_review.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestLocation, TestStore, captureRecordingMap;
import 'support/g15_capture.dart';

OutdoorTrack splitTrack() {
  OutdoorPoint point(int seconds, int x, int y) =>
      OutdoorPoint(metres(x, y), at(seconds), 3, 1.4);
  final segments = [
    [point(0, 0, 0), point(10, 20, 0), point(20, 20, 20)],
    [point(70, 70, 40), point(80, 90, 40), point(90, 90, 70)],
  ];
  return OutdoorTrack(
    segments: segments,
    marks: [
      OutdoorMark(
        kind: OutdoorMarkKind.junction,
        point: segments.first[1],
        segment: 0,
        pointIndex: 1,
      ),
      OutdoorMark(
        kind: OutdoorMarkKind.steps,
        point: segments.last[1],
        segment: 1,
        pointIndex: 1,
      ),
    ],
    speeds: const [],
    elapsed: elapsed(90),
    hasGap: true,
    atCapacity: false,
  );
}

OutdoorTrack repairedTrack() {
  final original = splitTrack();
  OutdoorPoint still(int seconds, int x, int y) =>
      OutdoorPoint(metres(x, y), at(seconds), 3, 0);
  final first = still(101, 20, 20), last = still(120, 70, 40);
  return OutdoorTrack(
    segments: [
      ...original.segments,
      [first, OutdoorPoint(metres(40, 30), at(110), 3, 1.4), last],
    ],
    marks: original.marks,
    speeds: const [],
    elapsed: elapsed(112),
    hasGap: true,
    atCapacity: false,
    gapRepairs: [
      OutdoorGapJoin(
        leftSegment: 0,
        bridgeSegment: 2,
        startWitnesses: [still(100, 20, 20), first],
        endWitnesses: [still(121, 70, 40), still(122, 70, 40)],
      ),
    ],
  );
}

void main() {
  testWidgets(
    'short recorded sections labelled not replayable in map and semantics',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final semantics = t.ensureSemantics();
      final known = splitTrack();
      final track = OutdoorTrack(
        segments: [
          known.segments.first,
          [
            OutdoorPoint(metres(45, 30), at(40), 3, 1.4),
            OutdoorPoint(metres(50, 30), at(45), 3, 1.4),
          ],
          known.segments.last,
        ],
        marks: const [],
        speeds: const [],
        elapsed: elapsed(90),
        hasGap: true,
        atCapacity: false,
      );
      expect(track.replayableSegmentIndices, [0, 2]);
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: OutdoorRoutePreviewPage(
            name: '部分可用',
            track: track,
            english: false,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp('3 段已錄軌跡，2 段可重行，1 段未可重行')),
        findsOneWidget,
      );
      expect(find.textContaining('未可重行，保留實錄'), findsOneWidget);
      expect(find.textContaining('灰色虛線'), findsOneWidget);
      await captureG15(t, 'r1-short-segment-overview');
      semantics.dispose();
    },
  );

  testWidgets('partial route is not presented in the unusable-draft list', (
    t,
  ) async {
    final store = TestStore()..writes = 1;
    await store.save('partial', 'Usable sections', splitTrack());
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutdoorRouteList(
            settings: AppSettings.memory(language: AppLanguage.english),
            mode: OutdoorRouteListMode.drafts,
            openStore: () async => store,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Usable sections'), findsNothing);
    expect(find.text('No saved outdoor drafts.'), findsOneWidget);
  });

  testWidgets(
    'English preview retains readable legend and scrollable summary at 2x',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: OutdoorRoutePreviewPage(
            name: 'Split recording',
            track: splitTrack(),
            english: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byType(OutdoorRouteOverview), 180);
      expect(find.byType(OutdoorRouteOverview), findsOneWidget);
      await t.ensureVisible(find.textContaining('no connecting line').last);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'saved partial route is selectable; hold or explicit button previews without opening replay',
    (t) async {
      // The target is the portrait iPhone; use the same viewport whether
      // or not screenshot export is enabled. The 320/2x case is separate.
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final semantics = t.ensureSemantics();
      final store = TestStore()..writes = 1;
      final track = splitTrack();
      final snapshot = await store.save('split-preview', '實錄有缺口', track);
      expect(snapshot.published, isFalse);
      expect(track.partiallyReplayable, isTrue);
      var opened = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: Scaffold(
            body: OutdoorRouteList(
              settings: AppSettings.memory(),
              mode: OutdoorRouteListMode.ready,
              openStore: () async => store,
              replayBuilder: (s, startImmediately) {
                expect(startImmediately, isFalse);
                opened++;
                expect(s, snapshot);
                return const Scaffold(body: Text('replay entry'));
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('實錄有缺口'), findsOneWidget);
      expect(find.textContaining('部分路段可用'), findsOneWidget);
      await t.longPress(find.text('實錄有缺口'));
      await t.pumpAndSettle();
      expect(find.byType(OutdoorRoutePreviewPage), findsOneWidget);
      expect(find.byType(OutdoorRouteOverview), findsOneWidget);
      expect(find.textContaining('1 個可標示嘅斷段'), findsOneWidget);
      expect(find.textContaining('唔會用直線補接'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('錄製路線圖，2 段已錄軌跡，2 段可重行，0 段未可重行，2 個路標')),
        findsOneWidget,
      );
      expect(opened, 0);
      await captureG15(t, 'g19-outdoor-preview-fixture');
      await t.pageBack();
      await t.pumpAndSettle();
      final accessiblePreview = find.byTooltip('預覽戶外路線「實錄有缺口」');
      expect(accessiblePreview, findsOneWidget);
      await t.tap(accessiblePreview);
      await t.pumpAndSettle();
      expect(find.byType(OutdoorRoutePreviewPage), findsOneWidget);
      expect(opened, 0);
      final optionalRepair = find.text('補錄指定缺口（自選）');
      if (optionalRepair.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          optionalRepair,
          150,
          scrollable: find.byType(Scrollable).first,
        );
      } else {
        await t.ensureVisible(optionalRepair);
      }
      await t.pumpAndSettle();
      if (optionalRepair.hitTestable().evaluate().isEmpty) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, -180));
        await t.pumpAndSettle();
      }
      expect(optionalRepair.hitTestable(), findsOneWidget);
      await t.tap(optionalRepair.hitTestable());
      await t.pumpAndSettle();
      final repair = find.text('補錄缺口 1（另存副本）');
      if (repair.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          repair,
          150,
          scrollable: find.byType(Scrollable).first,
        );
      } else {
        await t.ensureVisible(repair);
      }
      await t.pumpAndSettle();
      if (repair.hitTestable().evaluate().isEmpty) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, -200));
        await t.pumpAndSettle();
      }
      expect(repair.hitTestable(), findsOneWidget);
      await t.tap(repair.hitTestable());
      await t.pumpAndSettle();
      expect(find.byType(OutdoorGapRepairPage), findsOneWidget);
      expect(find.text('開始核對並補錄'), findsOneWidget);
      expect(store.writes, 2);
      expect(opened, 0);
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.text('實錄有缺口'));
      await t.pumpAndSettle();
      expect(find.text('replay entry'), findsOneWidget);
      expect(opened, greaterThanOrEqualTo(1));
      expect(t.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'iOS preview map receives separate segments and actual gap endpoints, never a position request',
    (t) async {
      final calls = captureRecordingMap();
      final track = splitTrack();
      await t.pumpWidget(
        MaterialApp(
          home: OutdoorRoutePreviewPage(
            name: 'Gap',
            track: track,
            english: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      final args = calls.single;
      expect(args['overview'], isTrue);
      expect(args['nonReplayableSegments'], isEmpty);
      expect(args.containsKey('position'), isFalse);
      final expected = [
        for (final segment in track.segments)
          [for (final point in segment) point.coordinate.toMap()],
      ];
      expect(args['segments'], expected);
      final marks = (args['marks'] as List).cast<Map>();
      final gapPins = marks.where((m) => m['role'] == 'gap').toList();
      expect(gapPins, hasLength(2));
      expect(gapPins.map((m) => m['longitude']).toSet(), {
        track.segments.first.last.coordinate.longitude,
        track.segments.last.first.coordinate.longitude,
      });
      expect(marks.where((m) => m['role'] == 'mark'), hasLength(2));
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'repaired preview draws independent bridge and original endpoints, not a phantom second gap',
    (t) async {
      final calls = captureRecordingMap();
      final track = repairedTrack();
      await t.pumpWidget(
        MaterialApp(
          home: OutdoorRoutePreviewPage(
            name: 'Re-recorded bridge',
            track: track,
            english: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      final args = calls.single;
      expect(args['segments'], hasLength(3));
      final pins = (args['marks'] as List).cast<Map>();
      expect(pins.where((p) => p['role'] == 'gap'), isEmpty);
      expect(pins.where((p) => p['role'] == 'bridge'), hasLength(2));
      expect(
        pins.singleWhere((p) => p['role'] == 'end')['latitude'],
        track.segments[1].last.coordinate.latitude,
      );
      expect(
        find.textContaining('1 original breaks, 1 re-recorded separately'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  for (final (english, compact) in [
    (false, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'actual recorder review name first, split geometry and save without repairing (English: $english; compact: $compact)',
      (t) async {
        final location = TestLocation(), store = TestStore()..writes = 1;
        addTearDown(location.events.close);
        var time = 0;
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        String label(String zh, String en) => english ? en : zh;
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        if (compact) t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => OutdoorRecordingPage(
                        settings: settings,
                        location: location,
                        speaker: NullSpeaker(),
                        clock: () => elapsed(time),
                        wallClock: () => at(time),
                        openStore: () async => store,
                      ),
                    ),
                  ),
                  child: const Text('Record'),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('Record'));
        await t.pumpAndSettle();
        for (time = 0; time <= 15; time++) {
          location.events.add(fix(time, time * 2, 0));
        }
        time = 16;
        location.events.add(fix(time, 32, 0, accuracy: 35));
        time = 17;
        location.events.add(fix(time, 80, 15));
        for (time = 18; time <= 32; time++) {
          location.events.add(fix(time, 80, 15 + (time - 17) * 2));
        }
        await t.pumpAndSettle();
        expect(
          find.textContaining(label('軌跡有缺口', 'The track has a gap.')),
          findsOneWidget,
        );
        final finish = find.text(
          compact
              ? label('完成', 'Finish')
              : label('完成錄製，檢查路線', 'Finish recording and review route'),
        );
        expect(finish.hitTestable(), findsOneWidget);
        await t.tap(finish);
        await t.pumpAndSettle();
        expect(location.stops, 1);
        expect(find.byType(OutdoorRouteOverview), findsOneWidget);
        final overview = t.widget<OutdoorRouteOverview>(
          find.byType(OutdoorRouteOverview),
        );
        expect(overview.track.partiallyReplayable, isTrue);
        expect(overview.track.segments, hasLength(2));
        expect(
          find.textContaining(
            label('補錄缺段屬自選', 'Repairing missing sections is optional'),
          ),
          findsOneWidget,
        );
        final name = find.byType(TextField);
        final save = find.text(label('儲存路線', 'Save route'));
        expect(name.hitTestable(), findsOneWidget);
        expect(t.widget<TextField>(name).controller!.text, isEmpty);
        expect(save.hitTestable(), findsOneWidget);
        expect(
          find
              .text(
                compact
                    ? label('缺口內沒有錄路方向。', 'No recorded cues in gaps.')
                    : label(
                        '部分路線有缺口，缺口內沒有錄路方向。',
                        'Partial route: no recorded guidance in gaps.',
                      ),
              )
              .hitTestable(),
          findsOneWidget,
        );
        await captureG15(
          t,
          'g111-s6-outdoor-review-${compact ? 'compact' : 'regular'}-${english ? 'en' : 'zh'}',
        );
        // Reviewing geometry can scroll the required input out of sight.
        // Invalid Save must not write anything and should return directly to it.
        await t.ensureVisible(find.byType(OutdoorRouteOverview));
        await t.pumpAndSettle();
        expect(save.hitTestable(), findsOneWidget);
        await t.tap(save);
        await t.pumpAndSettle();
        expect(store.writes, 1);
        expect(store.snapshot, isNull);
        expect(name.hitTestable(), findsOneWidget);
        expect(t.widget<TextField>(name).focusNode!.hasFocus, isTrue);
        expect(
          find.text(
            label(
              '請輸入最多 120 字嘅路線名稱。',
              'Enter a route name of up to 120 characters.',
            ),
          ),
          findsOneWidget,
        );
        await t.enterText(name, '可用部分路段');
        expect(store.writes, 1);
        await t.pumpAndSettle();
        expect(save.hitTestable(), findsOneWidget);
        await t.tap(save);
        await t.pumpAndSettle();
        expect(
          store.snapshot!.document.outdoor!.toMap(),
          overview.track.toMap(),
        );
        expect(store.snapshot!.published, isFalse);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'familiar walk review uses same map and returns partial result without automatic merge',
    (t) async {
      final store = TestStore()..writes = 1;
      final track = splitTrack();
      String? outcome;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  outcome = await showDialog<String>(
                    context: context,
                    builder: (_) => FamiliarWalkReview(
                      track: track,
                      english: true,
                      openStore: () async => store,
                    ),
                  );
                },
                child: const Text('Review'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Review'));
      await t.pumpAndSettle();
      expect(find.byType(OutdoorRouteOverview), findsOneWidget);
      expect(find.text('Save familiar walk'), findsOneWidget);
      expect(find.text('Save as draft'), findsNothing);
      await t.tap(find.text('Save familiar walk'));
      await t.pumpAndSettle();
      expect(outcome, 'partial');
      expect(store.snapshot!.document.outdoor!.toMap(), track.toMap());
      expect(t.takeException(), isNull);
    },
  );
}
