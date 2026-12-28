import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g19_outdoor_preview_test.dart' show splitTrack;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show waitFor, field;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

Finder enabledMenu(String label) => find.byWidgetPredicate(
  (w) => w is PopupMenuButton && w.tooltip == label && w.enabled,
);

Future<void> finishIo(WidgetTester tester, Future<void> operation) async {
  var done = false;
  Object? error;
  operation.then<void>(
    (_) => done = true,
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  for (var i = 0; i < 1200 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  expect(done, isTrue, reason: 'I/O did not finish');
  if (error != null) throw error!;
}

void main() {
  testWidgets(
    'indoor selection manages only its own encrypted map, preserves IDs and recorded geometry',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('g20-mall-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      final (store, saved) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: vault);
        final saved = await recordLift(store, MallFork());
        return (store, saved);
      }))!;
      final original = saved.map.name;
      final settings = AppSettings.memory();
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: false,
          home: MallPage(
            settings: settings,
            management: false,
            openStore: () async => store,
          ),
        ),
      );
      final management = find.byTooltip('管理「$original」：改名或刪除');
      await waitFor(tester, management);
      expect(tester.getSemantics(management).flagsCollection.isButton, isTrue);
      await captureG15(tester, 'g20-indoor-list');
      await tester.tap(management);
      await tester.pumpAndSettle();
      await captureG15(tester, 'g20-indoor-menu');
      await tester.tap(find.text('改名「$original」'));
      await tester.pumpAndSettle();
      await tester.enterText(field('新名稱'), '測試商場新名');
      await tester.pumpAndSettle();
      await tester.tap(find.text('儲存新名稱'));
      await waitFor(tester, find.byTooltip('管理「測試商場新名」：改名或刪除'));
      await finishIo(tester, () async {
        final reopened = await MallStore.open(root: root, vault: vault);
        final updated = await reopened.readCurrent(saved.map.id);
        expectSync(updated.map.name, '測試商場新名');
        expectSync(updated.map.id, saved.map.id);
        expectSync(updated.version, saved.version);
        expectSync(updated.revision, saved.revision);
        expectSync(
          jsonEncode(updated.map.toMap()),
          jsonEncode(saved.map.toMap()),
        );
        expectSync(await reopened.isCurrent(saved), isTrue);
        expectSync(updated.views.length, saved.views.length);
        expectSync(updated.media, saved.media);
      }());
      final renamedMenu = find.byTooltip('管理「測試商場新名」：改名或刪除');
      await tester.tap(renamedMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('刪除整個商場「測試商場新名」'));
      await waitFor(tester, find.text('刪除整個商場'));
      expect(
        find.textContaining('${saved.map.starts.length} 個起點'),
        findsOneWidget,
      );
      expect(
        find.textContaining('${saved.map.shops.length} 間店舖'),
        findsOneWidget,
      );
      await captureG15(tester, 'g20-indoor-delete-confirm');
      await tester.tap(find.text('取消'));
      await waitFor(tester, enabledMenu('管理「測試商場新名」：改名或刪除'));
      await finishIo(tester, () async {
        expectSync((await store.list()).single.id, saved.map.id);
      }());
      await tester.tap(renamedMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('刪除整個商場「測試商場新名」'));
      await waitFor(tester, find.text('刪除整個商場'));
      await tester.tap(find.text('刪除整個商場'));
      await waitFor(tester, find.textContaining('呢部手機未有商場路網。'));
      expect(find.text('呢部手機未有商場路網。可以接收同行者分享嘅路網，或者請同行者先錄路。'), findsOneWidget);
      // An empty library can receive a separate shared mall map. Opening
      // the real receiver must not create a map, publish, or start navigation.
      final receive = find.text('接收商場路網');
      await tester.ensureVisible(receive);
      await tester.pumpAndSettle();
      expect(receive.hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.ancestor(of: receive, matching: find.byType(OutlinedButton)),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(receive);
      await tester.pumpAndSettle();
      final sharing = find.byType(MallSharePage);
      expect(sharing, findsOneWidget);
      expect(tester.widget<MallSharePage>(sharing).canPublish, isFalse);
      expect(find.text('從「檔案」匯入路網'), findsOneWidget);
      expect(find.text('匯出路網去「檔案」'), findsNothing);
      await tester.pageBack();
      await waitFor(tester, find.textContaining('呢部手機未有商場路網。'));
      await finishIo(tester, () async {
        final reopened = await MallStore.open(root: root, vault: vault);
        expectSync(await reopened.list(), isEmpty);
        expectSync(await reopened.isCurrent(saved), isFalse);
      }());
      semantics.dispose();
    },
  );

  testWidgets(
    'outdoor ready selection rename and delete preserve other route, exact recording hash and version',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('g20-outdoor-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      final (store, original) = (await tester.runAsync(() async {
        final store = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        );
        final original = await store.save('first', '測試熟路', splitTrack());
        await store.save('other', '其他路線', splitTrack());
        return (store, original);
      }))!;
      final settings = AppSettings.memory();
      await settings.recordCompletedOutdoorRoute('other');
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: ListView(
              children: [
                OutdoorRouteList(
                  settings: settings,
                  mode: OutdoorRouteListMode.ready,
                  openStore: () async => store,
                ),
              ],
            ),
          ),
        ),
      );
      final management = find.byTooltip('管理「測試熟路」：收藏、改名或刪除');
      await waitFor(tester, management);
      await tester.tap(management);
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏「測試熟路」'));
      await waitFor(tester, find.text('收藏熟路'));
      expect(settings.outdoorRouteFavorites, ['first']);
      expect(settings.outdoorRouteRecent, ['other']);
      expect(
        tester.getTopLeft(find.text('收藏熟路')).dy,
        lessThan(tester.getTopLeft(find.text('最近完成重行')).dy),
      );
      await waitFor(tester, enabledMenu('管理「測試熟路」：收藏、改名或刪除'));
      await captureG15(tester, 'build52-route-shortcuts');
      await captureG15(tester, 'g20-outdoor-list');
      await tester.tap(management);
      await tester.pumpAndSettle();
      await tester.tap(find.text('改名「測試熟路」'));
      await tester.pumpAndSettle();
      await tester.enterText(field('新名稱'), '熟路改名');
      await tester.pumpAndSettle();
      await tester.tap(find.text('儲存新名稱'));
      await waitFor(tester, find.byTooltip('管理「熟路改名」：收藏、改名或刪除'));
      expect(settings.outdoorRouteFavorites, ['first']);
      await finishIo(tester, () async {
        final reopened = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        );
        final entry = (await reopened.list()).routes.firstWhere(
          (e) => e.id == 'first',
        );
        final updated = await reopened.read(entry);
        expectSync(entry.name, '熟路改名');
        expectSync(updated.displayName, '熟路改名');
        expectSync(entry.revision, 1);
        expectSync(updated.version, original.version);
        expectSync(updated.manifestSha, original.manifestSha);
        expectSync(
          jsonEncode(updated.document.toMap()),
          jsonEncode(original.document.toMap()),
        );
        final stale = RouteLibraryEntry(
          id: entry.id,
          name: original.document.name,
          revision: 1,
          versions: entry.versions,
          rollbackVersions: [],
          draftVersion: entry.draftVersion,
          activeVersion: entry.activeVersion,
        );
        try {
          await reopened.rename(stale, "舊名競爭");
          throw StateError("Rename unexpectedly succeeded");
        } on RouteStoreFailure catch (e) {
          expectSync(e.problem, RouteProblem.conflict);
        }
        try {
          await reopened.delete(stale);
          throw StateError("Delete unexpectedly succeeded");
        } on RouteStoreFailure catch (e) {
          expectSync(e.problem, RouteProblem.conflict);
        }
      }());
      final renamedMenu = find.byTooltip('管理「熟路改名」：收藏、改名或刪除');
      await tester.tap(renamedMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('刪除整條路線「熟路改名」'));
      await tester.pumpAndSettle();
      await captureG15(tester, 'g20-outdoor-delete-confirm');
      await tester.tap(find.text('取消'));
      await waitFor(tester, enabledMenu('管理「熟路改名」：收藏、改名或刪除'));
      await tester.tap(renamedMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('刪除整條路線「熟路改名」'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('刪除'));
      await waitFor(tester, find.byTooltip('管理「其他路線」：收藏、改名或刪除'));
      for (var i = 0; i < 1200 && renamedMenu.evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      expect(renamedMenu, findsNothing);
      expect(settings.outdoorRouteFavorites, isEmpty);
      expect(settings.outdoorRouteRecent, ['other']);
      await finishIo(tester, () async {
        final reopened = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        );
        expectSync((await reopened.list()).routes.map((e) => e.id), ['other']);
      }());
    },
  );
}
