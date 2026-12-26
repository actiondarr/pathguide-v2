import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'navigation_test.dart' as gps;
import 'support/g15_capture.dart';

void main() {
  for (final en in [false, true]) {
    for (final large in [false, true]) {
      testWidgets('67 hub → four shortcuts → lookup → verify only ($en/$large)', (
        t,
      ) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = large
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        final semantics = t.ensureSemantics();
        final language = en ? AppLanguage.english : AppLanguage.chinese;
        final settings = AppSettings.memory(language: language);
        final service = gps.Services(), store = gps.MemoryStore();
        final out = gps.RecordingNavigationSpeaker();
        SavedDestination entry(int i) => SavedDestination.fromPlace(
          Place(
            provider: MapProvider.apple,
            id: 'test-$i',
            coordinate: gps.point(200.0 + i),
            name: 'Test station $i',
            address: 'Synthetic $i',
          ),
          en ? 'Sample station $i' : '測試地點$i',
        );
        store.favorites = [entry(1), entry(2)];
        store.recent = [entry(1), entry(3), entry(4), entry(5)];
        final nav = NavigationController(
          searchService: service,
          routeService: service,
          location: service,
          store: store,
          clock: () => service.now,
        );
        var showingSearch = false;
        final name = 'g67-${en ? 'en' : 'zh'}-${large ? 'large' : 'normal'}';
        await t.pumpWidget(
          AppLanguageScope(
            language: language,
            child: MaterialApp(
              theme: theme,
              debugShowCheckedModeBanner: false,
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
                child: child!,
              ),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (c, set) => showingSearch
                      ? NavigationPage(
                          settings: settings,
                          controller: nav,
                          speech: gps.SilentSpeech(),
                          speaker: out,
                          mapBuilder: (_, _) => const SizedBox(),
                          onBack: () => set(() => showingSearch = false),
                        )
                      : NavigationHubPage(
                          settings: settings,
                          onOutdoor: () => set(() => showingSearch = true),
                          onIndoor: () {},
                          onManage: () {},
                          onFamiliar: () {},
                          onBack: () {},
                        ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Finder key(String s) => find.byKey(ValueKey(s));
        final entries = [
          'familiar',
          'search',
          'mall',
        ].map((s) => key('nav-entry-$s')).toList();
        expect(entries.first, findsOneWidget);
        await captureG15(t, '$name-hub');
        if (large) {
          final widths = <double>{};
          for (final f in entries) {
            await t.scrollUntilVisible(
              f,
              110,
              scrollable: find.byType(Scrollable).first,
            );
            widths.add(t.getSize(f).width);
          }
          expect(widths.length, 1);
          await t.scrollUntilVisible(
            entries.first,
            -120,
            scrollable: find.byType(Scrollable).first,
          );
        } else {
          expect(entries.map((f) => t.getSize(f).width).toSet().length, 1);
        }
        if (!large) {
          expect(entries.map((f) => t.getSize(f).height).toSet().length, 1);
          expect(
            t.getBottomLeft(entries.last).dy,
            lessThan(t.view.physicalSize.height * .65),
          );
        }
        await t.scrollUntilVisible(
          entries[1],
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(t.element(entries[1]), alignment: .5);
        await t.pumpAndSettle();
        expect(entries[1].hitTestable(), findsOneWidget);
        await t.tap(entries[1]);
        await t.pumpAndSettle();
        final tiles = List.generate(4, (i) => key('destination-shortcut-$i'));
        for (final f in tiles) {
          expect(f, findsOneWidget);
        }
        expect(t.getSize(key('destination-circle-0')), const Size.square(64));
        expect(t.getTopLeft(tiles[1]).dy, t.getTopLeft(tiles[0]).dy);
        if (large) {
          expect(
            t.getTopLeft(tiles[2]).dy,
            greaterThan(t.getTopLeft(tiles[0]).dy),
          );
        }
        expect(key('destination-shortcut-4'), findsNothing);
        await captureG15(t, '$name-search');
        final input = find.byType(TextField);
        await t.scrollUntilVisible(
          input,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await t.enterText(input, 'test');
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        final results = key('destination-results');
        expect(
          results,
          findsOneWidget,
          reason:
              'state=${nav.state}, count=${nav.results.length}, notice=${nav.message}',
        );
        expect(
          t.widget<Focus>(key('destination-results-focus')).focusNode!.hasFocus,
          isTrue,
        );
        expect(tiles.first, findsNothing);
        expect(nav.destination, isNull);
        expect(service.starts, 0);
        expect(service.calculations, 0);
        expect(out.words.where((s) => s.contains('1')), [
          en
              ? 'Found 1 place. Check the name and address.'
              : '找到 1 個地點，請核對名稱及地址。',
        ]);
        expect(t.getTopLeft(results).dy, greaterThanOrEqualTo(-0.01));
        expect(
          t.getBottomLeft(results).dy,
          lessThanOrEqualTo(t.view.physicalSize.height),
        );
        if (!large) expect(t.getTopLeft(results).dy, lessThan(450));
        await captureG15(t, '$name-results');
        final row = find.text('測試目的地');
        await t.scrollUntilVisible(
          row,
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(t.element(row), alignment: .5);
        await t.pumpAndSettle();
        expect(row.hitTestable(), findsOneWidget);
        await t.tap(row);
        await t.pumpAndSettle();
        expect(nav.state, NavigationState.preview);
        expect(service.calculations, 1);
        expect(service.starts, 0);
        // End this selected preview. The next trip starts with real saved
        // destinations, not the previous search's results.
        await nav.end();
        await t.pumpAndSettle();
        final position = t
            .state<ScrollableState>(
              find
                  .descendant(
                    of: key('navigation-home'),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position.pixels, closeTo(position.minScrollExtent, .01));
        await t.scrollUntilVisible(
          tiles.first,
          -100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tiles.first, findsOneWidget);
        expect(key('destination-results'), findsNothing);
        expect(service.starts, 0);
        await t.pumpWidget(const SizedBox());
        await t.pump();
        await service.stream.close();
        semantics.dispose();
      });
    }
  }
  testWidgets(
    'cancelled or offline lookup never restores old results or starts a walk',
    (t) async {
      final service = gps.Services(),
          speaker = gps.RecordingNavigationSpeaker();
      final nav = NavigationController(
        searchService: service,
        routeService: service,
        location: service,
        store: gps.MemoryStore(),
        clock: () => service.now,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: speaker,
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final input = find.byType(TextField);
      Future<void> query(String s) async {
        await t.ensureVisible(input);
        await t.enterText(input, s);
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pump();
      }

      var pending = Completer<List<Place>>();
      service.searchPending = pending;
      await query('old');
      final cancel = find.text('取消查詢');
      await t.ensureVisible(cancel);
      await t.tap(cancel);
      await t.pumpAndSettle();
      pending.complete([gps.place()]);
      await t.pumpAndSettle();
      expect(find.text('測試目的地'), findsNothing);
      expect(find.byKey(const ValueKey('destination-results')), findsNothing);
      expect(service.starts, 0);
      expect(service.calculations, 0);
      pending = Completer<List<Place>>();
      service.searchPending = pending;
      await query('offline');
      pending.completeError(const NavigationFailure('offline', '網絡中斷，請稍後重試。'));
      await t.pumpAndSettle();
      expect(find.text('網絡中斷，請稍後重試。'), findsOneWidget);
      expect(
        t
            .widget<Focus>(
              find.byKey(const ValueKey('destination-results-focus')),
            )
            .focusNode!
            .hasFocus,
        isTrue,
      );
      expect(find.text('測試目的地'), findsNothing);
      expect(service.starts, 0);
      expect(service.calculations, 0);
      service.searchPending = Completer<List<Place>>();
      await query('nothing');
      service.searchPending!.complete([]);
      await t.pumpAndSettle();
      expect(find.text('找不到目的地，請修改名稱或地址。'), findsOneWidget);
      expect(service.starts, 0);
      expect(service.calculations, 0);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await service.stream.close();
    },
  );
  testWidgets(
    'result is accessible via one live region when system announcements are unavailable',
    (t) async {
      final handle = t.ensureSemantics(),
          service = gps.Services(),
          out = gps.RecordingNavigationSpeaker();
      final nav = NavigationController(
        searchService: service,
        routeService: service,
        location: service,
        store: gps.MemoryStore(),
        clock: () => service.now,
      );
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(accessibleNavigation: true, supportsAnnounce: false),
            child: child!,
          ),
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speaker: out,
              speech: gps.SilentSpeech(),
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final field = find.byType(TextField);
      await t.ensureVisible(field);
      await t.enterText(field, 'fixture');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      final count = find.text('找到 1 個地點，請核對名稱及地址。');
      expect(t.getSemantics(count).flagsCollection.isLiveRegion, isTrue);
      expect(out.words, isEmpty);
      expect(service.calculations, 0);
      expect(service.starts, 0);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await service.stream.close();
      handle.dispose();
    },
  );
  testWidgets(
    'unsupported map-provider coordinate focuses the explanation, never guesses a place',
    (t) async {
      final service = _GoogleFixture();
      final nav = NavigationController(
        searchService: service,
        routeService: service,
        location: service,
        store: gps.MemoryStore(),
        clock: () => service.now,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speaker: gps.RecordingNavigationSpeaker(),
              speech: gps.SilentSpeech(),
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final field = find.byType(TextField);
      await t.ensureVisible(field);
      await t.enterText(field, 'https://maps.apple.com/?ll=22.3,114.2');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.textContaining('此地圖服務需要地點資料'), findsOneWidget);
      expect(
        t
            .widget<Focus>(
              find.byKey(const ValueKey('destination-results-focus')),
            )
            .focusNode!
            .hasFocus,
        isTrue,
      );
      expect(nav.destination, isNull);
      expect(service.starts, 0);
      expect(service.calculations, 0);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await service.stream.close();
    },
  );
}

class _GoogleFixture extends gps.Services {
  @override
  MapProvider get provider => MapProvider.google;
}
