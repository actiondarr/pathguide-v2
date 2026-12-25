import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show waitFor;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

void main() {
  testWidgets(
    'saved mall long press previews recorded floor graph; button equivalent and ordinary tap stay distinct',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('g19-topology-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final fork = MallFork();
      final (store, saved) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        final recorded = await recordLift(store, fork);
        return (
          store,
          await store.setPassageStatus(recorded, fork.book.id, blocked: true),
        );
      }))!;
      final settings = AppSettings.memory();
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: MallPage(
            settings: settings,
            management: false,
            openStore: () async => store,
          ),
        ),
      );
      final tile = find.text(saved.map.name);
      await waitFor(tester, tile);
      final previewButton = find.byTooltip('查看 ${saved.map.name} 路網示意圖');
      expect(previewButton, findsOneWidget);
      expect(
        tester.getSemantics(previewButton).flagsCollection.isButton,
        isTrue,
      );
      await tester.longPress(tile);
      await waitFor(tester, find.byType(MallTopologyPage));
      expect(find.text('路網示意圖'), findsOneWidget);
      expect(find.text('跨樓層升降機連接'), findsOneWidget);
      final lift = saved.map.lifts.values.single;
      expect(
        find.byKey(ValueKey('mall-topology-lift-${lift.waitId}')),
        findsOneWidget,
      );
      expect(
        find.textContaining('West lobby → L7 · West exit'),
        findsOneWidget,
      );
      expect(find.byType(MallGuidancePage), findsNothing);
      await captureG15(tester, 'g19-indoor-topology-lift');
      final closedPassage = find.byKey(
        ValueKey('mall-topology-passage-${fork.book.id}'),
      );
      await tester.scrollUntilVisible(
        closedPassage,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: closedPassage, matching: find.text('已封閉，唔可通行')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('L7'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('L7'));
      await captureG15(tester, 'g19-indoor-topology-upper');
      expect(find.text('East exit'), findsWidgets);
      expect(find.text('Cafe door'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MallTopologyPage), findsNothing);
      await tester.tap(previewButton);
      await waitFor(tester, find.byType(MallTopologyPage));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await waitFor(tester, find.text('搜尋店名、別名或舖號'));
      expect(find.byType(MallTopologyPage), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      semantics.dispose();
    },
  );

  testWidgets('unpaired lift is explicitly not a cross-floor connection', (
    tester,
  ) async {
    final fork = MallFork();
    fork.recording.continueFrom(fork.corridor.id);
    fork.recording.beginSegment(fork.map.turns.values.first);
    fork.recording.recordApproach(mallCapture(fork.recording.id, 11));
    fork.recording.finishSegment(
      name: 'Underspecified lift',
      capture: mallCapture(fork.recording.id, 12),
    );
    fork.recording.recordLiftWait('Unpaired');
    final map = fork.recording.build();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: MallTopologyPage(map: map, settings: AppSettings.memory()),
      ),
    );
    expect(find.textContaining('未配對出口（唔可作跨層導航）'), findsOneWidget);
    expect(find.textContaining('Underspecified lift →'), findsNothing);
  });
}
