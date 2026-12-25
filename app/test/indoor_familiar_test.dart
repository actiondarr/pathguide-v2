import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show field, tapLabel, waitFor, openPositionMenu;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

String shopKey(String map, String shop) => jsonEncode([map, shop]);

List<int> semanticOrder(SemanticsNode node) {
  var root = node;
  while (root.parent != null) {
    root = root.parent!;
  }
  final ids = <int>[];
  void visit(SemanticsNode item) {
    ids.add(item.id);
    for (final child in item.debugListChildrenInOrder(
      DebugSemanticsDumpOrder.traversalOrder,
    )) {
      visit(child);
    }
  }

  visit(root);
  return ids;
}

MallRecording secondMall() {
  final recording = MallRecording(
    id: 'other-mall',
    name: '第二商場',
    floor: const MallFloor('two', '二樓'),
  );
  recording.recordStart(
    name: '第二商場入口',
    facing: '向走廊',
    capture: mallCapture('other-mall', 31),
  );
  recording.beginSegment(MallDirection.straight);
  recording.recordApproach(mallCapture('other-mall', 32));
  recording.finishSegment(
    name: '書店門外',
    capture: mallCapture('other-mall', 33),
    door: const MallDoorDetails(name: '書店', side: MallSide.left),
  );
  return recording;
}

void main() {
  testWidgets(
    'pin favourite/recent above global and map search; verify IDs and no auto navigation',
    (tester) async {
      final fork = MallFork();
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('indoor-familiar-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final (store, saved, second) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        final saved = await store.saveRecording(fork.recording);
        final second = await store.saveRecording(secondMall());
        final blocked = await store.setPassageStatus(
          saved,
          fork.glasses.id,
          blocked: true,
        );
        return (store, blocked, second);
      }))!;
      final blocked = saved.map.search('眼鏡舖').single;
      final otherBook = second.map.search('書店').single;
      final settings = AppSettings.memory();
      final bookKey = shopKey(saved.map.id, fork.bookShop.id);
      final otherKey = shopKey(second.map.id, otherBook.id);
      await settings.rememberIndoorDestination(otherKey);
      await settings.rememberIndoorDestination(bookKey);
      await settings.rememberIndoorDestination(bookKey, favorite: true);
      await settings.rememberIndoorDestination(
        shopKey(saved.map.id, blocked.id),
        favorite: true,
      );
      await settings.rememberIndoorDestination(
        shopKey('deleted-map', 'deleted-shop'),
        favorite: true,
      );
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: MallPage(
            settings: settings,
            openStore: () async => store,
            management: false,
          ),
        ),
      );
      final first = find.text('書店 · 測試商場 · 地下');
      final recent = find.text('書店 · 第二商場 · 二樓');
      final globalSearch = field('搜尋商場、店名或舖號');
      await waitFor(tester, first);
      expect(
        first,
        findsOneWidget,
        reason: 'favourite and recent deduplicate by map/shop ID',
      );
      expect(
        recent,
        findsOneWidget,
        reason: 'same name in different map is a different destination',
      );
      expect(find.textContaining('眼鏡舖 · 測試商場'), findsNothing);
      expect(
        tester.getTopLeft(first).dy,
        lessThan(tester.getTopLeft(globalSearch).dy),
      );
      final firstNode = tester.getSemantics(first);
      final searchNode = tester.getSemantics(globalSearch);
      final traversal = semanticOrder(firstNode);
      expect(
        traversal.indexOf(firstNode.id),
        lessThan(traversal.indexOf(searchNode.id)),
      );
      expect(traversal.indexOf(searchNode.id), isNonNegative);
      expect(firstNode.label, contains('收藏'));
      expect(tester.getSemantics(recent).label, contains('最近'));
      await captureG15(tester, 'g24-indoor-familiar-global');
      // The saved section stays above search while typing unrelated search text.
      await tester.enterText(globalSearch, '眼鏡舖');
      await waitFor(tester, find.text('未有已核實開放路線。'));
      expect(first, findsOneWidget);
      final blockedTile = find.widgetWithText(ListTile, '眼鏡舖 · 測試商場 · 地下');
      expect(tester.widget<ListTile>(blockedTile).onTap, isNull);
      // A direct shortcut opens only the existing confirmation screen, not camera.
      await tester.enterText(globalSearch, '');
      FocusManager.instance.primaryFocus?.unfocus();
      await waitFor(tester, recent);
      await tapLabel(tester, '書店 · 第二商場 · 二樓');
      await waitFor(tester, find.text('開始導航'));
      expect(find.text('目的地：書店 · 二樓'), findsOneWidget);
      expect(find.text('唯一已錄步行起點'), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      // The known-start alternative keeps the previous sole-start compact
      // confirmation and explicit door-only check.
      await tapLabel(tester, '選擇我身處嘅位置');
      expect(find.text('去書店嘅路線已計好。'), findsOneWidget);
      expect(find.text('唯一已錄步行起點'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text('二樓 · 第二商場入口 · 向走廊'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('二樓 · 第二商場入口 · 向走廊')).label,
        contains('二樓'),
      );
      await captureG15(tester, 'g111-indoor-sole-start');
      // Preserve explicit zero-length arrival verification without presenting
      // the destination itself as another walking start.
      await tapLabel(tester, '更改起點／已在店門');
      await openPositionMenu(tester);
      await tapLabel(tester, '二樓 · 書店門外 · 由 第二商場入口 行近嘅面向（已在店門，只核對位置）');
      await waitFor(tester, find.text('核對店門位置'));
      expect(find.text('開始導航'), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      await tester.pageBack();
      await waitFor(tester, find.text('測試商場'));
      // Manually open the map instead: map-specific favourites remain before its search.
      await tapLabel(tester, '測試商場');
      final mapFavourite = find.text('收藏：書店 · 地下');
      final mapSearch = field('搜尋店名、別名或舖號');
      await waitFor(tester, mapFavourite);
      expect(
        tester.getTopLeft(mapFavourite).dy,
        lessThan(tester.getTopLeft(mapSearch).dy),
      );
      final mapFavoriteNode = tester.getSemantics(mapFavourite);
      final mapSearchNode = tester.getSemantics(mapSearch);
      final mapOrder = semanticOrder(mapFavoriteNode);
      expect(mapOrder.indexOf(mapSearchNode.id), isNonNegative);
      expect(
        mapOrder.indexOf(mapFavoriteNode.id),
        lessThan(mapOrder.indexOf(mapSearchNode.id)),
      );
      expect(find.textContaining('收藏：眼鏡舖'), findsNothing);
      expect(find.textContaining('第二商場入口'), findsNothing);
      await captureG15(tester, 'g24-indoor-familiar-selected-map');
      await tapLabel(tester, '收藏：書店 · 地下');
      await waitFor(tester, find.text('開始導航'));
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      await tapLabel(tester, '選擇我身處嘅位置');
      await waitFor(tester, find.text('請選擇實際出發位置'));
      expect(find.text('開始導航'), findsNothing);
      await captureG15(tester, 'g111-indoor-multiple-starts');
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · 萬寧 · 向 KFC');
      await waitFor(tester, find.text('開始導航'));
      expect(find.text('地下 · 萬寧 · 向 KFC'), findsOneWidget);
      expect(find.byType(MallGuidancePage), findsNothing);
      await captureG15(tester, 'g24-indoor-familiar-confirm');
      // Deliberate non-default location choice remains valid after selecting
      // the same destination again through a different shortcut.
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · KFC 分叉 · 由 萬寧 行近嘅面向');
      await tester.enterText(mapSearch, '眼鏡舖');
      await tester.pumpAndSettle();
      await tester.enterText(mapSearch, '');
      FocusManager.instance.primaryFocus?.unfocus();
      await waitFor(tester, mapFavourite);
      await tapLabel(tester, '收藏：書店 · 地下');
      await waitFor(tester, find.text('開始導航'));
      expect(find.text('地下 · KFC 分叉 · 由 萬寧 行近嘅面向'), findsOneWidget);
      expect(
        settings.indoorRecent.contains(otherKey),
        isTrue,
        reason: 'opening shortcut does not consume or start a trip',
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'stale local shortcut rechecks active map and refuses obsolete confirmation',
    (tester) async {
      final fork = MallFork();
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('indoor-stale-shortcut-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final (store, saved) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        return (store, await store.saveRecording(fork.recording));
      }))!;
      final settings = AppSettings.memory();
      await settings.rememberIndoorDestination(
        shopKey(saved.map.id, fork.bookShop.id),
        favorite: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MallPage(
            settings: settings,
            management: false,
            openStore: () async => store,
          ),
        ),
      );
      await waitFor(tester, find.text('測試商場'));
      await tapLabel(tester, '測試商場');
      await waitFor(tester, find.text('收藏：書店 · 地下'));
      // Only the synthetic fixture is mutated after opening the map.
      await tester.runAsync(
        () => store.setPassageStatus(saved, fork.book.id, blocked: true),
      );
      await tapLabel(tester, '收藏：書店 · 地下');
      await waitFor(tester, find.text('商場路網已更改，請重新選店舖及起點。'));
      expect(find.text('收藏：書店 · 地下'), findsNothing);
      expect(find.text('開始導航'), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      final tile = find.widgetWithText(ListTile, '書店 · 地下');
      expect(tester.widget<ListTile>(tile).onTap, isNull);
    },
  );

  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name} narrow 2x indoor saved shortcut has full tap target',
      (tester) async {
        final fork = MallFork();
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('indoor-familiar-large-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final (store, saved) = (await tester.runAsync(() async {
          final store = await MallStore.open(root: root, vault: TestVault());
          return (store, await store.saveRecording(fork.recording));
        }))!;
        final settings = AppSettings.memory(language: language);
        await settings.rememberIndoorDestination(
          shopKey(saved.map.id, fork.bookShop.id),
          favorite: true,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();

        await tester.pumpWidget(
          MaterialApp(
            home: MallPage(
              settings: settings,
              management: false,
              openStore: () async => store,
            ),
          ),
        );
        final shortcut = find.text('書店 · 測試商場 · 地下');
        await waitFor(tester, shortcut);
        expect(shortcut.hitTestable(), findsOneWidget);
        expect(tester.getSemantics(shortcut).flagsCollection.isButton, isTrue);
        expect(
          tester.getSemantics(shortcut).label,
          contains(language == AppLanguage.chinese ? '收藏' : 'Favourite'),
        );
        expect(tester.takeException(), isNull);
        await tapLabel(tester, '書店 · 測試商場 · 地下');
        final autoStart = find.text(
          language == AppLanguage.chinese ? '開始導航' : 'Start guidance',
        );
        await waitFor(tester, autoStart);
        expect(autoStart.hitTestable(), findsOneWidget);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(find.byType(MallGuidancePage), findsNothing);
        await tapLabel(
          tester,
          language == AppLanguage.chinese
              ? '選擇我身處嘅位置'
              : 'Choose my known location',
        );
        await waitFor(
          tester,
          find.text(
            language == AppLanguage.chinese
                ? '請選擇實際出發位置'
                : 'Choose your actual starting position',
          ),
        );
        expect(
          find.text(
            language == AppLanguage.chinese ? '開始導航' : 'Start guidance',
          ),
          findsNothing,
        );
        await openPositionMenu(tester);
        await tapLabel(tester, '地下 · 萬寧 · 向 KFC');
        final confirm = find.text(
          language == AppLanguage.chinese ? '開始導航' : 'Start guidance',
        );
        await waitFor(tester, confirm);
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}
