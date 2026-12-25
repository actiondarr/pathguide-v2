import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'support/g15_capture.dart';

Future<OutdoorRouteStore> testStore(WidgetTester t, OutdoorTrack track) async {
  final store = (await t.runAsync(() async {
    final root = await Directory.systemTemp.createTemp('return-ui-');
    addTearDown(() => root.delete(recursive: true));
    final store = OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: root,
        vault: TestVault(),
        outdoor: true,
      ),
    );
    await store.save('returnroute', '測試熟路', track);
    return store;
  }))!;
  return store;
}

Future<void> verify(
  WidgetTester t,
  OutdoorRouteStore s,
  Set<int> indices,
) async {
  await t.runAsync(() async {
    final entry = (await s.list()).routes.single;
    final snapshot = await s.read(entry);
    await s.setReverseApproval(entry, snapshot, indices);
  });
}

void main() {
  testWidgets(
    'companion approval is explicit, favourite asks direction only when approved, return start is labelled',
    (t) async {
      captureRecordingMap();
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final semantics = t.ensureSemantics();

      final store = await testStore(t, cornerRoute());
      final settings = AppSettings.memory();
      await settings.setOutdoorRouteFavorite('returnroute', true);
      await settings.setNavigationRecognition(false);
      final location = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(location.events.close);
      final selected = <OutdoorReplayDirection>[];
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Scaffold(
            body: ListView(
              children: [
                OutdoorRouteList(
                  settings: settings,
                  openStore: () async => store,
                  startFavoritesImmediately: true,
                  mode: OutdoorRouteListMode.ready,
                  directionalReplayBuilder: (snapshot, direction, immediate) {
                    selected.add(direction);
                    return OutdoorReplayPage(
                      settings: settings,
                      snapshot: snapshot,
                      direction: direction,
                      startImmediately: immediate,
                      location: location,
                      speaker: speaker,
                      clock: () => elapsed(60),
                      wallClock: () => at(60),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await waitFor(t, find.text('測試熟路'));
      await t.longPress(find.text('測試熟路'));
      await waitFor(t, find.byType(OutdoorRoutePreviewPage));
      await tapLabel(t, '同行者核對回程');
      await tapLabel(t, '第 1 段，已實地核對回程');
      await tapLabel(t, '儲存回程核對');
      await tapLabel(t, '取消');
      expect(
        (await t.runAsync(
          () async => store.read((await store.list()).routes.single),
        ))!.canReplayReverse,
        isFalse,
      );
      await tapLabel(t, '儲存回程核對');
      await tapLabel(t, '已實地核對，儲存');
      await waitFor(t, find.text('回程核對已儲存。'));
      expect(
        (await t.runAsync(
          () async => store.read((await store.list()).routes.single),
        ))!.canReplayReverse,
        isTrue,
      );
      expect(find.bySemanticsLabel(RegExp('已核對 1 段')), findsWidgets);
      await captureG15(t, 'g110-return-verified');
      await t.pageBack();
      await waitFor(t, find.text('測試熟路'));
      await waitFor(
        t,
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '測試熟路' &&
              w.onTap != null,
        ),
      );
      await t.tap(find.text('測試熟路'));
      await waitFor(t, find.text('選擇行走方向'));
      expect(location.starts, 0);
      await captureG15(t, 'g110-return-direction-choice');
      await tapLabel(t, '取消');
      expect(selected, isEmpty);
      await t.pumpAndSettle();
      expect(find.text('選擇行走方向'), findsNothing);
      await waitFor(
        t,
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '測試熟路' &&
              w.onTap != null,
        ),
      );
      await t.tap(find.text('測試熟路'));
      await waitFor(t, find.text('選擇行走方向'));
      await tapLabel(t, '回程');
      await waitFor(t, find.text('測試熟路 · 回程'));
      expect(selected.single, OutdoorReplayDirection.reverse);
      expect(location.starts, 1);
      expect(speaker.spoken.where((s) => s.contains('回程。')), hasLength(1));
      expect(find.text('開始回程'), findsNothing);
      await captureG15(t, 'g110-return-guidance');
      semantics.dispose();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'revocation while direction confirmation is open cannot launch reverse',
    (t) async {
      final store = await testStore(t, cornerRoute());
      await verify(t, store, {0});
      final settings = AppSettings.memory();
      int opened = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                OutdoorRouteList(
                  settings: settings,
                  openStore: () async => store,
                  directionalReplayBuilder: (_, _, _) {
                    opened++;
                    return const Text('opened');
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await waitFor(t, find.text('測試熟路'));
      await t.tap(find.text('測試熟路'));
      await waitFor(t, find.text('選擇行走方向'));
      await verify(t, store, {});
      await tapLabel(t, '回程');
      await waitFor(t, find.textContaining('暫時未能開啟呢條路線'));
      expect(opened, 0);
      await t.tap(find.text('測試熟路'));
      await waitFor(t, find.text('opened'));
      expect(find.text('選擇行走方向'), findsNothing);
      expect(opened, 1);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'companion editor rejects concurrent change and restores previous selection',
    (t) async {
      captureRecordingMap();
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = await testStore(t, cornerRoute());
      final settings = AppSettings.memory();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                OutdoorRouteList(
                  settings: settings,
                  openStore: () async => store,
                ),
              ],
            ),
          ),
        ),
      );
      await waitFor(t, find.text('測試熟路'));
      await t.longPress(find.text('測試熟路'));
      await waitFor(t, find.byType(OutdoorRoutePreviewPage));
      await tapLabel(t, '同行者核對回程');
      await tapLabel(t, '第 1 段，已實地核對回程');
      // Synthetic concurrent approval revision, not real user data.
      // Rename intentionally preserves the recording revision, so exercise
      // a true permission update instead.
      await verify(t, store, {0});
      await tapLabel(t, '儲存回程核對');
      await tapLabel(t, '已實地核對，儲存');
      await waitFor(t, find.textContaining('暫時未能核實儲存結果'));
      final checkbox = t.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(checkbox.value, isFalse);
      // The concurrent permission is untouched; the editor did not overwrite
      // or imply its own save succeeded. A fresh preview shows actual state.
      expect(
        (await t.runAsync(
          () async => store.read((await store.list()).routes.single),
        ))!.canReplayReverse,
        isTrue,
      );
      await t.pageBack();
      await waitFor(
        t,
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '測試熟路' &&
              w.onTap != null,
        ),
      );
      await t.longPress(find.text('測試熟路'));
      await waitFor(t, find.byType(OutdoorRoutePreviewPage));
      await tapLabel(t, '同行者核對回程');
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tapLabel(t, '清除全部核對');
      await tapLabel(t, '儲存回程核對');
      await tapLabel(t, '確認撤銷');
      await waitFor(t, find.text('回程核對已儲存。'));
      expect(
        (await t.runAsync(
          () async => store.read((await store.list()).routes.single),
        ))!.canReplayReverse,
        isFalse,
      );
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'partial return explicit and large text; invalid approval cannot begin',
    (t) async {
      captureRecordingMap();
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final a = cornerRoute();
      final track = OutdoorTrack(
        segments: [
          a.segments.first,
          [
            for (var i = 0; i < 7; i++)
              OutdoorPoint(metres(70 + i * 10, 30), at(50 + i * 5), 3, 1.4),
          ],
        ],
        marks: const [],
        speeds: const [],
        elapsed: elapsed(90),
        hasGap: true,
        atCapacity: false,
      );
      final store = await testStore(t, track);
      await verify(t, store, {1});
      final settings = AppSettings.memory(language: AppLanguage.english);
      await settings.setNavigationRecognition(false);
      final location = TestLocation();
      addTearDown(location.events.close);
      final snapshot = (await t.runAsync(
        () async => store.read((await store.list()).routes.single),
      ))!;
      expect(snapshot.canReplayReverse, isTrue);
      expect(
        OutdoorReplay.forDirection(
          snapshot,
          OutdoorReplayDirection.reverse,
        ).partial,
        isTrue,
      );
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: OutdoorReplayPage(
              settings: settings,
              snapshot: snapshot,
              direction: OutdoorReplayDirection.reverse,
              refreshReverseApproval: () async => null,
              location: location,
              speaker: RecordingSpeaker(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final partial = find.text(
        'Partial return only. Full-trip arrival is not verified.',
      );
      await t.scrollUntilVisible(partial, 50);
      expect(partial, findsOneWidget);
      await tapLabel(t, 'Start return');
      await waitFor(
        t,
        find.text(
          'Return approval changed or could not be verified. Return to the route list and select again.',
        ),
      );
      expect(location.starts, 0);
      expect(find.text('Start return'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
