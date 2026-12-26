import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show waitFor;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'recognition_session_test.dart' as camera_fixture;
import 'support/g15_capture.dart';

void main() {
  for (final recognition in [true, false]) {
    testWidgets(
      'favourite explicit single tap, recognition preference $recognition',
      (t) async {
        captureRecordingMap();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        SharedPreferences.setMockInitialValues({});
        final prefs = await AppSettings.load();
        await prefs.setOutdoorRouteFavorite('fav', true);
        await prefs.recordCompletedOutdoorRoute('fav');
        if (!recognition) await prefs.setNavigationRecognition(false);
        final settings = await AppSettings.load();
        final location = TestLocation(), speaker = RecordingSpeaker();
        final camera = camera_fixture.Camera();
        addTearDown(location.events.close);
        var cameraStarts = 0, seconds = 0;
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('familiar-quick-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final store = (await t.runAsync(() async {
          final store = OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: TestVault(),
              outdoor: true,
            ),
          );
          await store.save('fav', '屋企去車站', cornerRoute());
          await store.save('ordinary', '普通路線', cornerRoute());
          await store.save('draft', '太短草稿', routeWith([(0, 0), (2, 0)]));
          return store;
        }))!;
        final semantics = t.ensureSemantics();
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: ListView(
                children: [
                  OutdoorRouteList(
                    settings: settings,
                    mode: OutdoorRouteListMode.ready,
                    startFavoritesImmediately: true,
                    openStore: () async => store,
                    replayBuilder: (snapshot, startImmediately) =>
                        OutdoorReplayPage(
                          settings: settings,
                          snapshot: snapshot,
                          startImmediately: startImmediately,
                          location: location,
                          speaker: speaker,
                          clock: () => elapsed(seconds),
                          wallClock: () => at(seconds),
                          visionFactory: () {
                            cameraStarts++;
                            return camera;
                          },
                          preview: const SizedBox(
                            key: ValueKey('quick-camera'),
                          ),
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
        await waitFor(t, find.text('屋企去車站'));
        expect(find.text('屋企去車站'), findsOneWidget);
        expect(find.text('太短草稿'), findsNothing);
        expect(find.textContaining('點按開始核對起點'), findsOneWidget);
        expect(location.starts, 0);
        expect(cameraStarts, 0);
        await t.longPress(find.text('屋企去車站'));
        await waitFor(t, find.byType(OutdoorRoutePreviewPage));
        expect(location.starts, 0);
        expect(cameraStarts, 0);
        await t.pageBack();
        await t.pumpAndSettle();
        await t.tap(find.text('普通路線'));
        await waitFor(t, find.text('開始重行'));
        expect(location.starts, 0);
        await t.pageBack();
        await t.pumpAndSettle();
        final favourite = find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '屋企去車站' &&
              w.onTap != null,
        );
        expect(
          favourite.hitTestable(),
          findsOneWidget,
          reason: 'Returning from a read-only route must not block the next one-tap walk',
        );
        await t.tap(favourite);
        if (recognition) {
          camera.ready.complete(
            const VisionSourceStatus(ok: true, message: '辨識中'),
          );
        }
        await waitFor(t, find.textContaining('等緊精確定位'));
        await t.pumpAndSettle();
        expect(find.text('開始重行'), findsNothing);
        expect(location.starts, 1);
        expect(cameraStarts, recognition ? 1 : 0);
        expect(
          speaker.spoken.any(
            (s) =>
                s.contains('已選擇熟路') &&
                s.contains('屋企去車站') &&
                s.contains('核對實錄路線'),
          ),
          isTrue,
        );
        expect(speaker.spoken.any((s) => s.contains('米後')), isFalse);
        if (recognition) await captureG15(t, 'build53-favourite-active');
        seconds = 1;
        location.events.add(fix(1, 22, 0));
        await t.pumpAndSettle();
        expect(find.textContaining('未喺錄製起點'), findsOneWidget);
        expect(speaker.spoken.last, contains('未喺錄製起點'));
        expect(speaker.spoken.any((s) => s.contains('米後')), isFalse);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.text('結束重行？'), findsOneWidget);
        await t.tap(find.text('確認結束'));
        await t.pumpAndSettle();
        expect(location.stops, 1);
        expect(cameraStarts, recognition ? 1 : 0);
        expect(settings.navigationRecognition, recognition);
        semantics.dispose();
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
