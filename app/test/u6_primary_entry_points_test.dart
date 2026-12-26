import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/task_home_page.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'navigation_test.dart' as map_fixture;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';

Future<void> compactOpen(
  WidgetTester tester,
  AppLanguage language,
  Widget child,
) async {
  final theme = await g15CaptureTheme(tester) ?? buildAppTheme();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppLanguageScope(
      language: language,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: page!,
        ),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final language in AppLanguage.values) {
    final english = language == AppLanguage.english;
    testWidgets('U6 compact home three direct entrances $language', (t) async {
      final selected = <String>[];
      final semantics = t.ensureSemantics();
      await compactOpen(
        t,
        language,
        TaskHomePage(
          onExplore: () => selected.add('recognition'),
          onNavigation: () => selected.add('navigation'),
          onMenu: () => selected.add('assistant'),
          onSettings: () => selected.add('settings'),
          onHelp: () => selected.add('help'),
        ),
      );
      final labels = [
        english ? 'Live object recognition' : '即時物件辨識',
        english ? 'Walking navigation' : '路線導航',
        english ? 'AI Assistant' : 'AI智能助手',
      ];
      for (final label in labels) {
        final target = find.byTooltip(label);
        expect(target.hitTestable(), findsOneWidget, reason: label);
        expect(t.getSize(target).shortestSide, greaterThanOrEqualTo(48));
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await captureG15(t, 'u6-home-compact-${language.name}');
      for (final label in labels) {
        await t.tap(find.byTooltip(label));
        await t.pump();
      }
      expect(selected, ['recognition', 'navigation', 'assistant']);
      expect(t.takeException(), isNull);
      semantics.dispose();
    });

    for (final rich in [true, false]) {
      testWidgets(
        'U6 hub top controls and scrollable shortcuts rich=$rich $language',
        (t) async {
          final root = (await t.runAsync(
            () => Directory.systemTemp.createTemp('hub-compact-u6-'),
          ))!;
          addTearDown(() => root.delete(recursive: true));
          final settings = AppSettings.memory(language: language);
          if (rich) {
            for (var i = 1; i <= 3; i++) {
              await settings.setOutdoorRouteFavorite('route$i', true);
            }
          }
          final store = (await t.runAsync(() async {
            final s = OutdoorRouteStore(
              await EncryptedRouteStore.open(
                root: root,
                vault: TestVault(),
                outdoor: true,
              ),
            );
            if (rich) {
              for (var i = 1; i <= 3; i++) {
                await s.save('route$i', 'Recorded route $i', cornerRoute());
              }
            }
            return s;
          }))!;
          final maps = map_fixture.MemoryStore()
            ..favorites = rich
                ? [
                    SavedDestination.fromPlace(
                      map_fixture.place(),
                      'Map favourite one',
                    ),
                    SavedDestination(
                      provider: MapProvider.apple,
                      id: 'map-two',
                      label: 'Map favourite two',
                      savedAt: DateTime.utc(2026, 1, 1),
                      applePlace: const Place(
                        provider: MapProvider.apple,
                        id: 'map-two',
                        name: 'Second',
                        address: 'Address',
                        coordinate: Coordinate(22.3, 114.2),
                      ),
                    ),
                  ]
                : [];
          final selections = <String>[];
          final recordedStarts = <String>[];
          final semantics = t.ensureSemantics();
          await compactOpen(
            t,
            language,
            NavigationHubPage(
              settings: settings,
              onBack: () {},
              onFamiliar: () => selections.add('familiar'),
              onManage: () => selections.add('manage'),
              onOutdoor: () => selections.add('search'),
              onIndoor: () => selections.add('indoor'),
              favouriteShortcuts: OutdoorRouteList(
                settings: settings,
                openStore: () async => store,
                showHeading: false,
                mode: OutdoorRouteListMode.ready,
                favoriteShortcutLimit: 3,
                startFavoritesImmediately: true,
                directionalReplayBuilder:
                    (snapshot, direction, startImmediately) {
                      recordedStarts.add(snapshot.document.id);
                      return const SizedBox();
                    },
              ),
              mapFavouriteShortcuts: MapFavouriteShortcuts(
                settings: settings,
                store: maps,
                provider: MapProvider.apple,
                onSelected: (destination) => selections.add(destination.label),
              ),
            ),
          );
          final search = find.byTooltip(
            english ? 'Search Destination' : '搜尋目的地',
          );
          final indoor = find.byTooltip(english ? 'Mall Navigation' : '商場導航');
          final familiar = find.byTooltip(english ? 'Familiar Routes' : '熟悉路線');
          final scroll = find
              .descendant(
                of: find.byKey(
                  const ValueKey('navigation-hub-favourites-scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first;
          Future<void> reach(Finder target, {double delta = 100}) async {
            if (target.evaluate().isEmpty) {
              // The lower list is lazy and loads the real encrypted fixture
              // asynchronously when mounted. Perform actual scrolling, yield
              // I/O, then require the original destination/shortcut to exist.
              for (
                var step = 0;
                step < 80 && target.evaluate().isEmpty;
                step++
              ) {
                final state = t.state<ScrollableState>(scroll);
                if ((delta > 0 &&
                        state.position.pixels <
                            state.position.maxScrollExtent - 5) ||
                    (delta < 0 &&
                        state.position.pixels >
                            state.position.minScrollExtent + 5)) {
                  await t.drag(scroll, Offset(0, -delta));
                }
                await t.pumpAndSettle();
                await t.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 50)),
                );
                await t.pumpAndSettle();
              }
            }
            expect(
              target,
              findsOneWidget,
              reason:
                  'Actual visible labels: ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(" | ")}',
            );
            await t.ensureVisible(target);
            await t.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget);
            expect(t.getSize(target).shortestSide, greaterThanOrEqualTo(48));
            expect(t.takeException(), isNull);
          }

          // The approved Build67 layout places the three primary entries before
          // the secondary companion/favourites list; compact text may scroll.
          await reach(familiar);
          final labels = t.semantics
              .simulatedAccessibilityTraversal()
              .map((node) => node.getSemanticsData().label)
              .join('\n');
          expect(labels, contains(english ? 'Familiar Routes' : '熟悉路線'));
          await reach(search);
          await reach(indoor);
          if (rich) {
            await reach(find.text('Recorded route 3'));
            expect(recordedStarts, isEmpty);
            await captureG15(t, 'u6-hub-rich-top-${language.name}');
            for (final name in [
              'Recorded route 3',
              'Recorded route 2',
              'Recorded route 1',
              'Map favourite one',
              'Map favourite two',
            ]) {
              await reach(find.text(name));
            }
            await captureG15(t, 'u6-hub-rich-maps-${language.name}');
            await t.tap(find.text('Map favourite two'));
            await t.pumpAndSettle();
            expect(selections, ['Map favourite two']);
          } else {
            expect(find.text('Recorded route 3'), findsNothing);
            expect(find.text('Map favourite one'), findsNothing);
            await captureG15(t, 'u6-hub-empty-${language.name}');
          }
          await reach(search, delta: -100);
          await t.tap(search);
          await t.pump();
          await reach(indoor);
          await t.tap(indoor);
          await t.pump();
          expect(selections, [
            ...(rich ? ['Map favourite two'] : <String>[]),
            'search',
            'indoor',
          ]);
          expect(recordedStarts, isEmpty);
          semantics.dispose();
          await t.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets(
      'U6 compact speed chooser fixed close and full semantics $language',
      (t) async {
        final settings = AppSettings.memory(language: language);
        final semantics = t.ensureSemantics();
        await compactOpen(t, language, SettingsPage(settings: settings));
        final row = find.byKey(const ValueKey('speech-speed-row'));
        final settingsScroll = find
            .descendant(
              of: find.byKey(const ValueKey('settings-page')),
              matching: find.byType(Scrollable),
            )
            .first;
        // Settings is a lazy ListView. At 2x English, earlier labels can
        // consume the complete viewport; mount the row by real scrolling
        // before asking ensureVisible for its render element.
        Future<void> revealSpeedRow() async {
          await t.scrollUntilVisible(
            row,
            80,
            scrollable: settingsScroll,
            maxScrolls: 20,
          );
          await t.ensureVisible(row);
          await t.pumpAndSettle();
        }

        await revealSpeedRow();
        expect(row.hitTestable(), findsOneWidget);
        expect(
          find.bySemanticsLabel(
            english ? 'Speech speed, currently 1× speed' : '播報速度，目前為 1 倍速',
          ),
          findsOneWidget,
        );
        await t.tap(row);
        await t.pumpAndSettle();
        final close = find.byKey(const ValueKey('speech-speed-close'));
        expect(close.hitTestable(), findsOneWidget);
        expect(t.getSize(close).shortestSide, greaterThanOrEqualTo(48));
        expect(
          find.bySemanticsLabel(
            english ? 'Speech speed 1× speed, selected' : '播報速度 1 倍速，已選取',
          ),
          findsOneWidget,
        );
        final scroll = find
            .descendant(
              of: find.byKey(const ValueKey('speech-speed-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        final closePosition = t.getRect(close);
        for (final rate in [
          english ? '0.8× speed' : '0.8 倍速',
          english ? '1× speed' : '1 倍速',
          english ? '1.2× speed' : '1.2 倍速',
        ]) {
          final target = find.text(rate).last;
          await t.scrollUntilVisible(target, 80, scrollable: scroll);
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
          expect(close.hitTestable(), findsOneWidget);
          expect(t.getRect(close), closePosition);
        }
        await captureG15(t, 'u6-speech-picker-${language.name}');
        await t.tap(close);
        await t.pumpAndSettle();
        expect(settings.speechSpeed, SpeechSpeed.normal);
        expect(close, findsNothing);
        await revealSpeedRow();
        await t.tap(row);
        await t.pumpAndSettle();
        final fast = find.text(english ? '1.2× speed' : '1.2 倍速');
        await t.scrollUntilVisible(
          fast,
          80,
          scrollable: scroll,
          maxScrolls: 16,
        );
        await t.ensureVisible(fast);
        await t.pumpAndSettle();
        await t.tap(fast);
        await t.pumpAndSettle();
        expect(settings.speechSpeed, SpeechSpeed.fast);
        expect(close, findsNothing);
        expect(t.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}
