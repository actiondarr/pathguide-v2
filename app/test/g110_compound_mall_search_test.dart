import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show field, tapLabel, waitFor;
import 'navigation_test.dart' show MemoryStore, Services, SilentSpeech;
import 'support/mall_fixture.dart';

MallRecording recordedMall({
  String id = 'compound-mall',
  String name = 'APM',
  String floor = '3樓',
  String shop = 'Cafe House',
  String detail = '701',
}) {
  final recording = MallRecording(
    id: id,
    name: name,
    // Deliberately opaque ID — it is not a searchable floor name.
    floor: MallFloor('floor-opaque-$id', floor),
  );
  recording.recordStart(
    name: '已錄入口',
    facing: '向店舖',
    capture: mallCapture(id, 1),
  );
  recording.beginSegment(MallDirection.straight);
  recording.recordApproach(mallCapture(id, 2));
  recording.finishSegment(
    name: '店舖門外',
    capture: mallCapture(id, 3),
    door: MallDoorDetails(
      name: shop,
      side: MallSide.right,
      detail: detail,
      aliases: const ['咖啡舖'],
    ),
  );
  return recording;
}

void main() {
  test('single recorded fields, normalized width/case and empty results remain compatible', () {
    final map = recordedMall().build();
    for (final query in ['Cafe', 'house', '咖啡', '701', 'ＣＡＦＥ', ' cafe  ', '']) {
      expect(map.search(query).single.name, 'Cafe House', reason: query);
    }
    expect(map.search('APM'), isEmpty);
    expect(map.search('apm', includeMallOnly: true).single.name, 'Cafe House');
    expect(map.search('不存在'), isEmpty);
    expect(map.search('，、'), isEmpty);
  });

  test('compound name, alias, mall, floor and detail match in any order', () {
    final map = recordedMall().build();
    for (final query in [
      'APM Cafe House',
      'Cafe House APM',
      'apm咖啡舖',
      '咖啡舖ＡＰＭ',
      'APM 3樓 Cafe House 701',
      '701 Cafe House APM L3',
      'ＡＰＭ，咖啡舖、３／Ｆ；７０１',
      'APM / 咖啡舖 / 三樓',
      'Cafe House 3F',
      'APM 701',
      '701 三層 咖啡舖',
      'APM三樓CafeHouse701',
    ]) {
      expect(map.search(query).single.detail, '701', reason: query);
    }
  });

  test('wrong mall/floor, unmatched leftovers and near names never match', () {
    final map = recordedMall().build();
    for (final query in [
      'Other Mall Cafe House 3樓',
      'APM Cafe House 4樓',
      'APM Cafe House 13樓',
      'APM Cafe House L30',
      'APM Cafe House floor-opaque-compound-mall',
      'APM Cafe House 702',
      'APM Cafe House 未錄',
      'APM Cafe Hause 3樓',
      'APM 3樓',
      'APM Cafe House 3樓 4樓',
      'APM Cafe House APM',
      'APM Cafe House L3 701 701',
    ]) {
      expect(map.search(query, includeMallOnly: true), isEmpty, reason: query);
    }
  });

  test('a larger floor number cannot split into another known unit and smaller floor', () {
    final map = recordedMall(detail: '1').build();
    expect(map.search('APM Cafe House 13樓'), isEmpty);
    expect(map.search('APM Cafe House L31'), isEmpty);
    // When the user explicitly separated the unit and floor, both are valid.
    expect(map.search('APM Cafe House 1 3樓').single.detail, '1');
    expect(map.search('APM Cafe House L3 1').single.detail, '1');
  });

  test('explicit ground/basement labels stay separate; meaningful unit slash retained', () {
    final ground = recordedMall(floor: '地下', detail: 'A/12').build();
    expect(ground.search('APM 咖啡舖 G/F A/12').single.detail, 'A/12');
    expect(ground.search('APM 咖啡舖 A12'), isEmpty);
    expect(ground.search('APM 咖啡舖 1樓'), isEmpty);
    final basement = recordedMall(floor: 'B1').build();
    expect(basement.search('APM 咖啡舖 地庫一樓').single.name, 'Cafe House');
    expect(basement.search('APM 咖啡舖 LG'), isEmpty);
    final bare = recordedMall(floor: '3').build();
    expect(bare.search('APM 咖啡舖 三樓').single.name, 'Cafe House');
  });

  test('local outdoor shop lookup uses each saved map independently', () async {
    final root = await Directory.systemTemp.createTemp('compound-mall-search-');
    addTearDown(() => root.delete(recursive: true));
    final store = await MallStore.open(root: root, vault: TestVault());
    await store.saveRecording(recordedMall(id: 'mall-a'));
    await store.saveRecording(
      recordedMall(id: 'mall-b', name: 'MegaBox', floor: '4樓', detail: '410'),
    );
    expect(
      (await searchMallShops(store, 'Ｃａｆｅ　Ｈｏｕｓｅ　ＡＰＭ　３Ｆ')).single.map.id,
      'mall-a',
    );
    expect((await searchMallShops(store, 'Cafe House')).length, 2);
    expect(await searchMallShops(store, 'APM Cafe House 4樓'), isEmpty);
    expect(await searchMallShops(store, 'MegaBox 咖啡舖 701'), isEmpty);
    expect(await searchMallShops(store, 'APM 未錄店舖'), isEmpty);
  });

  testWidgets(
    'indoor entry shows only matching recorded shop and no false result',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('compound-mall-indoor-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final store = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        await store.saveRecording(recordedMall(id: 'mall-a'));
        await store.saveRecording(
          recordedMall(
            id: 'mall-b',
            name: 'MegaBox',
            floor: '4樓',
            detail: '410',
          ),
        );
        return store;
      }))!;
      await tester.pumpWidget(
        MaterialApp(
          home: MallPage(
            settings: AppSettings.memory(),
            openStore: () async => store,
            management: false,
          ),
        ),
      );
      final search = field('搜尋商場、店名或舖號');
      await waitFor(tester, search);
      await tester.enterText(search, 'ＡＰＭ三樓咖啡舖');
      final result = find.text('Cafe House · APM · 3樓');
      await waitFor(tester, result);
      expect(result, findsOneWidget);
      expect(find.text('Cafe House · MegaBox · 4樓'), findsNothing);
      await tester.enterText(search, 'APM Cafe House 4樓');
      await waitFor(tester, find.text('搵唔到配對嘅商場或店舖。'));
      expect(result, findsNothing);
      await tester.enterText(search, 'APM');
      await waitFor(tester, result);
      expect(result, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'outdoor destination entry uses compound local results without starting navigation',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('compound-mall-outdoor-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final store = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        await store.saveRecording(recordedMall(id: 'mall-a'));
        await store.saveRecording(
          recordedMall(
            id: 'mall-b',
            name: 'MegaBox',
            floor: '4樓',
            detail: '410',
          ),
        );
        return store;
      }))!;
      final services = Services();
      final nav = NavigationController(
        searchService: services,
        routeService: services,
        location: services,
        store: MemoryStore(),
        clock: () => services.now,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: SilentSpeech(),
              speaker: NullSpeaker(),
              openMallStore: () async => store,
              onBack: () {},
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'APM Cafe House 3樓');
      await tapLabel(tester, '搜尋');
      final label = find.text('Cafe House · APM · 3樓 · 701');
      await waitFor(tester, label);
      expect(label, findsOneWidget);
      expect(find.text('只能由室內開始。未有已錄戶外入口；請使用商場導航。'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.ancestor(of: label, matching: find.byType(ListTile)),
            )
            .enabled,
        isFalse,
      );
      expect(find.textContaining('地圖地點 · 戶外步行'), findsOneWidget);
      expect(find.text('Cafe House · MegaBox · 4樓 · 410'), findsNothing);
      expect(services.starts, 0);
      expect(services.calculations, 0);
      expect(nav.destination, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await services.stream.close();
    },
  );
}
