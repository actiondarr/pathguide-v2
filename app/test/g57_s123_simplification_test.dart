import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/menu/menu_reader.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_compound_mall_search_test.dart' show recordedMall;
import 'mall_page_test.dart' show tapLabel, waitFor, openPositionMenu;
import 'navigation_test.dart' as nav_fixture;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';

Future<Directory> directory(WidgetTester t) async {
  final root = (await t.runAsync(
    () => Directory.systemTemp.createTemp('g57-s123-'),
  ))!;
  addTearDown(() => root.delete(recursive: true));
  return root;
}

Future<ThemeData?> setupLayout(WidgetTester t, bool compact) async {
  final theme = await g15CaptureTheme(t);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
  addTearDown(t.view.reset);
  return theme;
}

Widget app(Widget child, ThemeData? theme, bool compact) => MaterialApp(
  theme: theme,
  debugShowCheckedModeBanner: false,
  builder: (context, content) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
    child: content!,
  ),
  home: child,
);

OutdoorTrack partialTrack() => OutdoorTrack(
  segments: [
    for (final (offset, time) in [(0, 0), (60, 20)])
      [
        for (final index in [0, 1, 2])
          OutdoorPoint(
            metres(offset + index * 15, 0),
            at(time + index * 5),
            3,
            1.4,
          ),
      ],
  ],
  marks: const [],
  speeds: const [],
  elapsed: elapsed(30),
  hasGap: true,
  atCapacity: false,
);

class CompoundSpeech extends nav_fixture.SilentSpeech {
  @override
  Future<MenuSpeechResult> listen({
    required bool allowNetwork,
    required void Function(String) onPartial,
    required void Function(MenuSpeechPhase) onPhase,
  }) async => const MenuSpeechResult(
    MenuSpeechOutcome.finalText,
    text: '我想去 APM Cafe House 3樓',
  );
}

void main() {
  for (final compact in [false, true]) {
    final suffix = compact ? 'compact' : 'normal';
    testWidgets('S1 actual hub recent and favourite verified routes $suffix', (
      t,
    ) async {
      final theme = await setupLayout(t, compact);
      final root = await directory(t);
      final settings = AppSettings.memory();
      await settings.completeTaskIntroduction(AppTask.navigation);
      await settings.setOutdoorRouteFavorite('favorite', true);
      for (final id in [
        'old',
        'recent',
        'partial',
        'favorite',
        'bad',
        'removed',
      ]) {
        await settings.recordCompletedOutdoorRoute(id);
      }
      final store = (await t.runAsync(() async {
        final s = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: TestVault(),
            outdoor: true,
          ),
        );
        await s.save('favorite', '收藏去程', cornerRoute());
        await s.save('recent', '最近來回', cornerRoute());
        final entry = (await s.list()).routes.singleWhere(
          (e) => e.id == 'recent',
        );
        await s.setReverseApproval(entry, await s.read(entry), {0});
        await s.save('partial', '最近缺口路線', partialTrack());
        await s.save('old', '較早重行', cornerRoute());
        await s.save('bad', '不可用草稿', routeWith([(0, 0), (2, 0)]));
        return s;
      }))!;
      final opened = <(String, OutdoorReplayDirection, bool)>[];
      await t.pumpWidget(
        app(
          AppShell(
            settings: settings,
            destinationStore: nav_fixture.MemoryStore(),
            openOutdoorStore: () async => store,
            outdoorReplayBuilder: (snapshot, direction, start) {
              opened.add((snapshot.document.id, direction, start));
              return Scaffold(appBar: AppBar(), body: const Text('重行核對測試入口'));
            },
          ),
          theme,
          compact,
        ),
      );
      await t.pumpAndSettle();
      await tapLabel(t, '路線導航');
      await waitFor(t, find.text('收藏去程'));
      await t.ensureVisible(find.text('收藏去程'));
      await t.pumpAndSettle();
      expect(find.text('收藏去程').hitTestable(), findsOneWidget);
      expect(opened, isEmpty);
      final recentHeader = find.text('最近完成重行');
      if (recentHeader.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          recentHeader,
          120,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(recentHeader, findsOneWidget);
      await t.ensureVisible(recentHeader);
      await t.pumpAndSettle();
      expect(find.text('收藏去程'), findsOneWidget);
      expect(find.text('最近缺口路線'), findsOneWidget);
      expect(find.text('不可用草稿'), findsNothing);
      expect(settings.outdoorRouteRecent, isNot(contains('removed')));
      await captureG15(t, 'g57-s1-hub-$suffix');
      await tapLabel(t, '最近缺口路線');
      await waitFor(t, find.text('重行核對測試入口'));
      expect(opened, [('partial', OutdoorReplayDirection.forward, true)]);
      await t.pageBack();
      await waitFor(
        t,
        find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              (w.title as Text).data == '最近來回' &&
              w.onTap != null,
        ),
      );
      await tapLabel(t, '最近來回');
      await waitFor(t, find.text('選擇行走方向'));
      expect(opened, hasLength(1));
      await tapLabel(t, '回程');
      await waitFor(t, find.text('重行核對測試入口'));
      expect(opened.last, ('recent', OutdoorReplayDirection.reverse, true));
      await t.pageBack();
      // A recent-only row must still exist when all favourite flags removed.
      await settings.setOutdoorRouteFavorite('favorite', false);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        app(
          AppShell(
            initialSection: AppSection.navigation,
            settings: settings,
            destinationStore: nav_fixture.MemoryStore(),
            openOutdoorStore: () async => store,
          ),
          theme,
          compact,
        ),
      );
      await waitFor(t, find.text('最近完成重行'));
      expect(opened, hasLength(2));
      await t.pumpWidget(const SizedBox());
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

    testWidgets(
      'S2 same text and voice search distinguishes linked shop and map $suffix',
      (t) async {
        final theme = await setupLayout(t, compact);
        final root = await directory(t);
        final store = (await t.runAsync(() async {
          final m = await MallStore.open(root: root, vault: TestVault());
          final linked = recordedMall(id: 'linked');
          linked.continueFrom(linked.build().starts.keys.single);
          linked.connectGate(
            MallGate(
              linked.build().starts.keys.single,
              nav_fixture.place().coordinate,
              accuracy: 3,
              stepFree: true,
            ),
          );
          await m.saveRecording(linked);
          await m.saveRecording(
            recordedMall(
              id: 'without-gate',
              name: 'MegaBox',
              floor: '4樓',
              detail: '410',
            ),
          );
          return m;
        }))!;
        final settings = AppSettings.memory();
        final service = nav_fixture.Services();
        addTearDown(service.stream.close);
        final nav = NavigationController(
          searchService: service,
          routeService: service,
          location: service,
          store: nav_fixture.MemoryStore(),
          clock: () => service.now,
        );
        await t.pumpWidget(
          app(
            Scaffold(
              body: NavigationPage(
                settings: settings,
                controller: nav,
                speech: CompoundSpeech(),
                speaker: NullSpeaker(),
                openMallStore: () async => store,
                mapBuilder: (_, _) => const SizedBox(),
              ),
            ),
            theme,
            compact,
          ),
        );
        await t.pumpAndSettle();
        // Both known shops retain their actual mall+floor+unit identity.
        await t.enterText(find.byType(TextField), 'Cafe House');
        await tapLabel(t, '搜尋');
        final linked = 'Cafe House · APM · 3樓 · 701';
        final noGate = 'Cafe House · MegaBox · 4樓 · 410';
        Future<void> waitSearch() async {
          for (var i = 0; i < 1000 && nav.busy; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
            await t.pump(const Duration(milliseconds: 20));
          }
          expect(nav.busy, isFalse);
          await t.pumpAndSettle();
        }

        await waitSearch();
        await t.scrollUntilVisible(
          find.text(noGate),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        final disabled = find.widgetWithText(ListTile, noGate);
        expect(t.widget<ListTile>(disabled).onTap, isNull);
        expect(t.widget<ListTile>(disabled).enabled, isFalse);
        expect(service.calculations, 0);
        expect(service.starts, 0);
        await captureG15(t, 'g57-s2-results-$suffix');
        // Use the exact page ListView, not the first arbitrary Scrollable
        // (which could belong to a text field). Start from its top and move
        // through real lazy-layout children until the action is hit-testable.
        // This also handles a child that is mounted but just out of view.
        Future<void> tapSearchPageAction(String label) async {
          final list = find.byKey(const ValueKey('navigation-home'));
          final scrollable = find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first;
          final target = find.text(label);
          final position = t.state<ScrollableState>(scrollable).position;
          position.jumpTo(position.minScrollExtent);
          await t.pumpAndSettle();
          for (
            var attempt = 0;
            attempt < 80 && target.hitTestable().evaluate().isEmpty;
            attempt++
          ) {
            final next = (position.pixels + 100)
                .clamp(position.minScrollExtent, position.maxScrollExtent)
                .toDouble();
            if (next == position.pixels) break;
            position.jumpTo(next);
            await t.pumpAndSettle();
          }
          expect(target.hitTestable(), findsOneWidget, reason: label);
          if (label == linked) expect(find.text(noGate), findsNothing);
          await t.tap(target.hitTestable());
          await t.pump(const Duration(milliseconds: 350));
        }

        // Voice uses the same compound matching, independently of typed search.
        await tapSearchPageAction('講出目的地');
        await waitSearch();
        // Search completion must produce the correct compound query result.
        // Selecting it through the actual visible ListTile must not start GPS.
        await tapSearchPageAction(linked);
        expect(find.text(noGate), findsNothing);
        await waitFor(t, find.text('開始導航'));
        expect(nav.destination?.name, linked);
        expect(nav.destination?.address, 'APM · 已錄入口');
        expect(service.calculations, 1);
        expect(service.starts, 0);
        expect(find.text('開始導航').hitTestable(), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(find.text('講出目的地'), findsNothing);
        await captureG15(t, 'g57-s2-linked-confirm-$suffix');
        // Changing destination remains an explicit, accessible way back.
        await tapSearchPageAction('修改目的地');
        await waitFor(t, find.byType(TextField));
        expect(nav.destination, isNull);
        expect(service.calculations, 1);
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          'APM Cafe House 3樓',
        );
        expect(service.starts, 0);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'S3 planning requires actual chosen start when multiple $suffix',
      (t) async {
        final theme = await setupLayout(t, compact);
        final root = await directory(t);
        final fork = MallFork();
        final store = (await t.runAsync(() async {
          final m = await MallStore.open(root: root, vault: TestVault());
          await m.saveRecording(fork.recording);
          return m;
        }))!;
        final settings = AppSettings.memory();
        MallPlan? plan;
        await t.pumpWidget(
          app(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    plan = await Navigator.of(context).push<MallPlan>(
                      MaterialPageRoute(
                        builder: (_) => MallPage(
                          settings: settings,
                          planning: true,
                          openStore: () async => store,
                        ),
                      ),
                    );
                  },
                  child: const Text('計劃'),
                ),
              ),
            ),
            theme,
            compact,
          ),
        );
        await tapLabel(t, '計劃');
        await waitFor(t, find.text('測試商場'));
        await tapLabel(t, '測試商場');
        await waitFor(t, find.text('搜尋店名、別名或舖號'));
        await tapLabel(t, '書店 · 地下');
        expect(find.text('選用這段室內路線'), findsNothing);
        expect(find.text('開始導航'), findsNothing);
        expect(find.byType(MallGuidancePage), findsNothing);
        await openPositionMenu(t);
        await captureG15(t, 'g57-s3-multiple-start-$suffix');
        await tapLabel(t, '地下 · 萬寧 · 向 KFC');
        await t.pumpAndSettle();
        expect(find.text('選用這段室內路線').hitTestable(), findsOneWidget);
        await captureG15(t, 'g57-s3-explicit-start-$suffix');
        await tapLabel(t, '選用這段室內路線');
        await waitForRealIo(
          t,
          () => plan != null,
          description: 'The explicitly selected start must be authenticated and returned',
        );
        await t.pumpAndSettle();
        expect(plan?.startId, fork.start.id);
        expect(plan?.shopId, fork.bookShop.id);
        expect(find.byType(MallGuidancePage), findsNothing);
      },
    );
  }
}
