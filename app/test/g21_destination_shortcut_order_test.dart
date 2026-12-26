import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'navigation_test.dart' show MemoryStore, Services, SilentSpeech, place;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'saved destinations are above search in visual and accessibility order',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 932);
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      final services = Services();
      final destination = place();
      final store = MemoryStore()
        ..favorites = [SavedDestination.fromPlace(destination, '常去測試地點')]
        ..recent = [
          SavedDestination(
            provider: MapProvider.apple,
            id: 'recent-fixture',
            label: '最近測試地點',
            savedAt: DateTime.utc(2026, 1, 1),
            applePlace: destination,
          ),
        ];
      final nav = NavigationController(
        searchService: services,
        routeService: services,
        location: services,
        store: store,
        clock: () => services.now,
      );
      var openedRecordedRoutes = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: SilentSpeech(),
              speaker: NullSpeaker(),
              mapBuilder: (_, _) => const Text('測試地圖'),
              onBack: () {},
              onRecordedRoutes: () => openedRecordedRoutes++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final heading = find.text('收藏及最近目的地');
      final favorite = find.bySemanticsLabel('常去測試地點');
      final recent = find.bySemanticsLabel('最近測試地點');
      final field = find.byType(TextField);
      final search = find.widgetWithText(FilledButton, '搜尋');
      final voice = find.widgetWithText(OutlinedButton, '講出目的地');
      expect(heading, findsOneWidget);
      expect(favorite, findsOneWidget);
      expect(recent, findsOneWidget);
      expect(
        tester.getBottomLeft(heading).dy,
        lessThanOrEqualTo(tester.getTopLeft(field).dy),
      );
      expect(
        tester.getBottomLeft(favorite).dy,
        lessThanOrEqualTo(tester.getTopLeft(field).dy),
      );
      expect(
        tester.getBottomLeft(recent).dy,
        lessThanOrEqualTo(tester.getTopLeft(field).dy),
      );
      expect(
        tester.getBottomLeft(field).dy,
        lessThanOrEqualTo(tester.getTopLeft(search).dy),
      );
      expect(
        tester.getTopLeft(search).dy,
        closeTo(tester.getTopLeft(voice).dy, 2),
      );
      final traversal = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData().label)
          .toList();
      expect(
        traversal,
        containsAllInOrder([
          '收藏及最近目的地',
          '更多目的地',
          '常去測試地點',
          '最近測試地點',
          '輸入地點或已錄店舖',
          '搜尋',
          '講出目的地',
        ]),
      );
      expect(services.starts, 0);
      expect(services.calculations, 0);
      await captureG15(tester, 'g21-familiar-destination-first');

      final recorded = find.text('改用熟悉路線');
      await tester.ensureVisible(recorded);
      await tester.tap(recorded);
      expect(openedRecordedRoutes, 1);
      await tester.ensureVisible(favorite);
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      // Selecting a frequent destination calculates a fresh preview, never
      // starts moving or bypasses the normal route confirmation.
      expect(nav.state, NavigationState.preview);
      expect(services.calculations, 1);
      expect(services.starts, 0);
      await tester.ensureVisible(find.text('開始導航'));
      expect(find.text('開始導航'), findsOneWidget);
      expect(store.favorites.single.label, '常去測試地點');
      expect(store.recent.single.label, '最近測試地點');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await services.stream.close();
      semantics.dispose();
    },
  );
}
