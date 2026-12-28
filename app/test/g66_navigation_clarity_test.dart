import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/platform_navigation.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g66_navigation_arrival_test.dart' show testStore, record, place, venue;
import 'mall_page_test.dart' show tapLabel, waitFor, photoReply, analyzeReply;
import 'navigation_test.dart' as gps;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('saved Apple venue is resolved again by exact provider identifier; no substituted or stale POI', () async {
    const channel = MethodChannel('test/66-saved-venue');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final service = NativeNavigationServices(
      MapProvider.apple,
      channel: channel,
    );
    var answers = [place(identifier: 'unrelated').toMap()];
    var queries = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'searchPlaces');
      queries++;
      return answers;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final saved = SavedDestination.fromPlace(place(), 'my label');
    await expectLater(
      service.resolve(saved),
      throwsA(isA<NavigationFailure>()),
    );
    answers = [place(east: 270).toMap()];
    final fresh = await service.resolve(saved);
    expect(fresh.coordinate.distanceTo(gps.point(270)), lessThan(.01));
    expect(queries, 2);
    final old = SavedDestination.fromPlace(place(identifier: null), 'old');
    expect((await service.resolve(old)).appleVenueId, isNull);
    expect(queries, 2);
  });
  for (final en in [false, true]) {
    testWidgets(
      'map preview favourite, remove and deduplicated recent (${en ? 'en compact' : 'zh normal'})',
      (t) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = en ? const Size(320, 568) : const Size(430, 932);
        addTearDown(t.view.reset);
        final service = gps.Services(),
            store = gps.MemoryStore(),
            dest = place();
        final nav = NavigationController(
          searchService: service,
          routeService: service,
          location: service,
          store: store,
          clock: () => service.now,
        );
        final language = en ? AppLanguage.english : AppLanguage.chinese;
        final entry = SavedDestination.fromPlace(dest, '測試商場');
        store.recent = [entry];
        await t.pumpWidget(
          AppLanguageScope(
            language: language,
            child: MaterialApp(
              theme: theme,
              debugShowCheckedModeBanner: false,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(en ? 2 : 1)),
                child: child!,
              ),
              home: Scaffold(
                body: NavigationPage(
                  settings: AppSettings.memory(language: language),
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  speaker: gps.RecordingNavigationSpeaker(),
                  mapBuilder: (_, _) => const SizedBox(),
                ),
              ),
            ),
          ),
        );
        await nav.select(dest);
        await t.pumpAndSettle();
        final fav = en ? 'Save destination' : '收藏目的地';
        final favLabel = en
            ? t.element(find.byType(NavigationPage)).tr('收藏目的地')
            : fav;
        await tapLabel(t, favLabel);
        await tapLabel(
          t,
          en ? t.element(find.byType(NavigationPage)).tr('儲存') : '儲存',
        );
        final undo = en ? 'Saved · Remove favourite' : '已收藏 · 取消收藏';
        await waitFor(t, find.text(undo));
        expect((await store.load()).favorites, hasLength(1));
        await t.ensureVisible(find.text(undo));
        await captureG15(t, '66-saved-${en ? 'en-compact' : 'zh-normal'}');
        await tapLabel(t, undo);
        await waitFor(t, find.text(favLabel));
        expect((await store.load()).favorites, isEmpty);
        await nav.favorite('測試商場');
        await nav.end();
        await t.pumpAndSettle();
        // Ending a selected preview returns to the top of the search page,
        // even when the former compact preview was scrolled to its controls.
        final destinationScroll = find
            .descendant(
              of: find.byKey(const ValueKey('navigation-home')),
              matching: find.byType(Scrollable),
            )
            .first;
        final position = t.state<ScrollableState>(destinationScroll).position;
        expect(position.pixels, closeTo(position.minScrollExtent, .01));
        final more = find.text(en ? 'More destinations' : '更多目的地');
        if (more.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            more,
            -130,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(more);
        await t.pumpAndSettle();
        expect(more.hitTestable(), findsOneWidget);
        await t.tap(more);
        await t.pumpAndSettle();
        final deduplicated = find.text(
          en ? 'No other recent destinations.' : '未有其他最近目的地。',
        );
        if (deduplicated.evaluate().isEmpty) {
          final modalList = find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Scrollable),
              )
              .first;
          await t.scrollUntilVisible(deduplicated, 130, scrollable: modalList);
        }
        await t.ensureVisible(deduplicated);
        expect(deduplicated, findsOneWidget);
        await captureG15(t, '66-recent-${en ? 'en-compact' : 'zh-normal'}');
        await t.pumpWidget(const SizedBox());
        await service.stream.close();
      },
    );
    testWidgets(
      'empty familiar list provides outdoor search in one action (${en ? 'en' : 'zh'})',
      (t) async {
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('b66-empty-familiar-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final s = (await t.runAsync(
          () async => OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: TestVault(),
              outdoor: true,
            ),
          ),
        ))!;
        int taps = 0;
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = en ? const Size(320, 568) : const Size(430, 932);
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: ListView(
                children: [
                  OutdoorRouteList(
                    settings: AppSettings.memory(
                      language: en ? AppLanguage.english : AppLanguage.chinese,
                    ),
                    openStore: () async => s,
                    mode: OutdoorRouteListMode.ready,
                    onSearchDestination: () => taps++,
                  ),
                ],
              ),
            ),
          ),
        );
        final action = en ? 'Search for an outdoor destination' : '搜尋戶外目的地';
        await waitFor(t, find.text(action));
        await captureG15(t, '66-empty-familiar-${en ? 'en' : 'zh'}');
        await tapLabel(t, action);
        expect(taps, 1);
      },
    );
  }
  testWidgets(
    'existing recorded entrance can pair without re-recording or losing original media',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final s = (await t.runAsync(testStore))!,
          m = (await t.runAsync(() => record(s, identity: null)))!;
      final d = MallRecording(
        id: m.saved.map.id,
        name: m.saved.map.name,
        floor: m.fork.recording.floor,
        existing: m.saved,
      );
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      var sequence = 0;
      final native = RouteNativeFixture()
        ..changeCapture = (result) => photoReply(result, grid, ++sequence);
      native.attach();
      const landmark = MethodChannel('hk.pathguide/route_landmark');
      native.messenger.setMockMethodCallHandler(landmark, (call) async {
        if (call.method == 'cancel') return null;
        return analyzeReply(
          Map<String, Object?>.from(call.arguments as Map),
          grid.sublist(0, 3),
        );
      });
      addTearDown(() => native.messenger.setMockMethodCallHandler(landmark, null));
      addTearDown(native.detach);
      const channel = MethodChannel('hk.pathguide/navigation');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'currentLocation' => {
            'coordinate': gps.point(200).toMap(),
            'accuracy': 4,
            'ageSeconds': 0,
          },
          'searchPlaces' => [
            place(identifier: null, name: '無固定識別').toMap(),
            place().toMap(),
          ],
          _ => null,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        MaterialApp(
          home: MallRecordPage(
            settings: AppSettings.memory(),
            recording: d,
            store: s,
            previewBuilder: (_) => const SizedBox(),
          ),
        ),
      );
      await tapLabel(t, '開啟錄路相機');
      await waitFor(t, find.text('到達已錄位置後繼續'));
      await tapLabel(t, '到達已錄位置後繼續');
      await tapLabel(t, '萬寧，向 KFC');
      await tapLabel(t, '我已到達，開始核對');
      await tapLabel(t, '位置及面向相同，繼續');
      await waitFor(t, find.text('左轉'));
      expect(d.incomingId, m.fork.start.id);
      await tapLabel(t, '更多操作');
      await tapLabel(t, '連接戶外入口');
      // A live recorder shows its spinner behind these nonopaque dialogs.
      // Wait for the specific accessible control, not for every animation.
      Future<void> pressDialog(Finder target) async {
        for (var i = 0; i < 150 && target.evaluate().isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(target, findsOneWidget);
        await t.ensureVisible(target);
        await t.pump(const Duration(milliseconds: 350));
        expect(target.hitTestable(), findsOneWidget);
        await t.tap(target);
        await t.pump(const Duration(milliseconds: 350));
      }

      await pressDialog(find.text('選填：配對地圖上嘅商場'));
      await pressDialog(find.text('搜尋 Apple 地圖'));
      expect(find.text('無固定識別'), findsNothing);
      final chosen = find.widgetWithText(ListTile, '測試商場');
      await pressDialog(chosen);
      await pressDialog(find.text('確認連接'));
      await waitFor(t, find.textContaining('已連接戶外入口'));
      expect(d.currentOutdoorGate?.appleVenueId, venue);
      // Store the same companion graph and authenticated original photographs.
      final updated = (await t.runAsync(() => s.saveRecording(d)))!;
      expect(updated.version, m.saved.version + 1);
      expect(updated.media.keys, unorderedEquals(m.saved.media.keys));
      for (final key in updated.media.keys) {
        expect(updated.media[key], orderedEquals(m.saved.media[key]!));
      }
      final history = (await t.runAsync(
        () => s.readHistorical(updated, m.saved.version),
      ))!;
      expect(history.map.gates[m.fork.start.id]!.appleVenueId, isNull);
      final latest = (await t.runAsync(() => s.readCurrent(updated.map.id)))!;
      expect(latest.map.gates[m.fork.start.id]!.appleVenueId, venue);
      await t.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
