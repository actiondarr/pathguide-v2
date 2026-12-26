import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show waitFor;
import 'outdoor_route_fixtures.dart';
import 'navigation_test.dart' as map_fixture;
import 'outdoor_route_page_test.dart' show captureRecordingMap;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'actual navigation hub shortcuts are verified favourites, select direction, reload on return',
    (t) async {
      captureRecordingMap();
      Future<void> ready(String name) => waitFor(
        t,
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == name &&
              w.onTap != null,
        ),
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final settings = AppSettings.memory();
      await settings.completeTaskIntroduction(AppTask.navigation);
      // Most recent favourite first; stale id and short draft must not appear.
      for (final id in ['ordinary', 'dual', 'oneway', 'short', 'absent']) {
        await settings.setOutdoorRouteFavorite(id, true);
      }
      await settings.recordCompletedOutdoorRoute('dual');
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('hub-favourite-fixture-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final store = (await t.runAsync(() async {
        final s = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: TestVault(),
            outdoor: true,
          ),
        );
        await s.save('ordinary', '普通收藏路線', cornerRoute());
        final dual = await s.save('dual', '已核對來回', cornerRoute());
        await s.save('oneway', '常用去程', cornerRoute());
        await s.save('short', '未可重行草稿', routeWith([(0, 0), (2, 0)]));
        await s.setReverseApproval(
          (await s.list()).routes.singleWhere((e) => e.id == 'dual'),
          dual,
          {0},
        );
        return s;
      }))!;
      final mapStore = map_fixture.MemoryStore()
        ..favorites = [
          SavedDestination.fromPlace(map_fixture.place(), '常去地圖目的地'),
        ];
      final semantics = t.ensureSemantics();
      final opened = <(String, OutdoorReplayDirection, bool)>[];
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          debugShowCheckedModeBanner: false,
          home: AppShell(
            settings: settings,
            openOutdoorStore: () async => store,
            destinationStore: mapStore,
            outdoorReplayBuilder: (snapshot, direction, startImmediately) {
              opened.add((snapshot.document.id, direction, startImmediately));
              return Scaffold(appBar: AppBar(), body: const Text('已打開重行測試入口'));
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('常用去程'), findsNothing);
      await t.tap(find.text('路線導航'));
      await ready('常用去程');
      await waitFor(t, find.text('常去地圖目的地'));
      expect(find.text('已核對來回'), findsOneWidget);
      expect(find.text('普通收藏路線'), findsOneWidget);
      expect(find.text('未可重行草稿'), findsNothing);
      expect(settings.outdoorRouteFavorites, isNot(contains('absent')));
      expect(opened, isEmpty);
      expect(find.byType(OutdoorRouteList), findsOneWidget);
      final labels = t.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData().label)
          .join('\n');
      expect(labels.indexOf('常用去程'), greaterThanOrEqualTo(0));
      // The three approved primary entries are now first, then the distinct
      // saved-route and map favourites groups, with real accessible controls.
      expect(labels.indexOf('搜尋目的地'), greaterThanOrEqualTo(0));
      expect(labels.indexOf('常用去程'), greaterThan(labels.indexOf('搜尋目的地')));
      expect(labels.indexOf('已核對來回'), greaterThan(labels.indexOf('搜尋目的地')));
      expect(labels.indexOf('常去地圖目的地'), greaterThan(labels.indexOf('搜尋目的地')));
      await captureG15(t, 'g23-favourite-hub');

      await t.ensureVisible(find.text('常用去程'));
      await t.pumpAndSettle();
      await t.longPress(find.text('常用去程'));
      await waitFor(t, find.byType(OutdoorRoutePreviewPage));
      expect(opened, isEmpty);
      await t.pageBack();
      await ready('常用去程');
      await t.ensureVisible(find.text('常用去程'));
      await t.pumpAndSettle();
      await t.tap(find.text('常用去程'));
      await waitFor(t, find.text('已打開重行測試入口'));
      expect(opened, [('oneway', OutdoorReplayDirection.forward, true)]);
      await t.pageBack();
      await ready('已核對來回');
      await t.ensureVisible(find.text('已核對來回'));
      await t.pumpAndSettle();
      await t.tap(find.text('已核對來回'));
      await waitFor(t, find.text('選擇行走方向'));
      expect(opened, hasLength(1));
      await captureG15(t, 'g23-favourite-hub-direction');
      await t.tap(find.text('回程'));
      await waitFor(t, find.text('已打開重行測試入口'));
      expect(opened.last, ('dual', OutdoorReplayDirection.reverse, true));
      await t.pageBack();
      await ready('常用去程');

      // Rename while the hub is displayed: do not start an outdated row.
      await t.runAsync(() async {
        await store.rename(
          (await store.list()).routes.singleWhere((e) => e.id == 'oneway'),
          '改名後去程',
        );
      });
      await t.ensureVisible(find.text('常用去程'));
      await t.pumpAndSettle();
      await t.tap(find.text('常用去程'));
      await ready('改名後去程');
      expect(find.text('常用去程'), findsNothing);
      expect(opened, hasLength(2));
      expect(find.textContaining('請重新核對路線'), findsOneWidget);

      // The full library remains available and returning refreshes hub after manager changes.
      await t.ensureVisible(find.text('熟悉路線'));
      await t.tap(find.text('熟悉路線'));
      await waitFor(t, find.text('熟悉路線'));
      await settings.setOutdoorRouteFavorite('oneway', false);
      await t.pageBack();
      await ready('已核對來回');
      expect(find.text('改名後去程'), findsNothing);
      expect(find.text('已核對來回'), findsOneWidget);
      semantics.dispose();
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'ordinary saved map favourite re-resolves in normal route preview and does not start before confirmation',
    (t) async {
      final settings = AppSettings.memory();
      await settings.completeTaskIntroduction(AppTask.navigation);
      final mapStore = map_fixture.MemoryStore()
        ..favorites = [
          SavedDestination.fromPlace(map_fixture.place(), '已收藏地圖地方'),
          SavedDestination(
            provider: MapProvider.apple,
            id: 'second',
            label: '次選地圖地方',
            savedAt: DateTime.utc(2026, 1, 1),
            applePlace: const Place(
              provider: MapProvider.apple,
              id: 'second',
              name: 'Second',
              address: 'Address',
              coordinate: Coordinate(22.3, 114.2),
            ),
          ),
          SavedDestination(
            provider: MapProvider.apple,
            id: 'third',
            label: '第三個收藏',
            savedAt: DateTime.utc(2026, 1, 1),
            applePlace: const Place(
              provider: MapProvider.apple,
              id: 'third',
              name: 'Third',
              address: 'Address',
              coordinate: Coordinate(22.3, 114.2),
            ),
          ),
          SavedDestination(
            provider: MapProvider.google,
            id: 'google',
            label: '另一平台',
            savedAt: DateTime.utc(2026, 1, 1),
          ),
        ]
        ..recent = [
          SavedDestination(
            provider: MapProvider.apple,
            id: 'recent',
            label: '只最近使用',
            savedAt: DateTime.utc(2026, 1, 2),
          ),
        ];
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const navChannel = MethodChannel('hk.pathguide/navigation');
      messenger.setMockMethodCallHandler(navChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'currentLocation') {
          return {
            'coordinate': map_fixture.point(0).toMap(),
            'accuracy': 3.0,
            'ageSeconds': 0.0,
            'sampledAtMillis': DateTime.now().millisecondsSinceEpoch,
          };
        }
        if (call.method == 'calculateRouteAlternatives') {
          expect(
            (call.arguments['destination'] as Map)['id'],
            map_fixture.place().id,
          );
          return [map_fixture.route().toMap()];
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(navChannel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      await t.pumpWidget(
        MaterialApp(
          home: AppShell(settings: settings, destinationStore: mapStore),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('路線導航'));
      await t.pumpAndSettle();
      expect(find.text('地圖收藏 · 重新規劃'), findsOneWidget);
      expect(find.text('已收藏地圖地方'), findsOneWidget);
      expect(find.text('次選地圖地方'), findsOneWidget);
      expect(find.text('第三個收藏'), findsNothing);
      expect(find.text('另一平台'), findsNothing);
      expect(find.text('只最近使用'), findsNothing);
      expect(calls, isEmpty);
      // A stale row must not silently open an unrelated destination.
      mapStore.favorites.removeAt(1);
      await t.ensureVisible(find.text('次選地圖地方'));
      await t.pumpAndSettle();
      await t.tap(find.text('次選地圖地方'));
      await t.pumpAndSettle();
      expect(find.text('次選地圖地方'), findsNothing);
      expect(find.text('地圖收藏已變更，請重新選擇。'), findsOneWidget);
      expect(calls, isEmpty);
      await t.ensureVisible(find.text('已收藏地圖地方'));
      await t.pumpAndSettle();
      await t.tap(find.text('已收藏地圖地方'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('開始導航'));
      expect(find.text('開始導航'), findsOneWidget);
      expect(find.text('香港測試地址'), findsOneWidget);
      expect(calls, contains('currentLocation'));
      expect(calls, contains('calculateRouteAlternatives'));
      expect(calls, isNot(contains('startLocation')));
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'empty favourite hub leaves familiar library and search available without opening storage',
    (t) async {
      final settings = AppSettings.memory();
      await settings.completeTaskIntroduction(AppTask.navigation);
      var opens = 0;
      await t.pumpWidget(
        MaterialApp(
          home: AppShell(
            settings: settings,
            openOutdoorStore: () async {
              opens++;
              throw StateError('not needed');
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('路線導航'));
      await t.pumpAndSettle();
      expect(find.text('收藏熟路'), findsNothing);
      expect(find.text('熟悉路線'), findsOneWidget);
      expect(find.text('搜尋目的地'), findsOneWidget);
      expect(opens, 0);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
