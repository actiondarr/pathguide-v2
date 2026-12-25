import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_start_action.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'mall_page_test.dart' show waitFor;
import 'navigation_phase_b_test.dart' show controller;
import 'navigation_test.dart' as nav_fixture;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation, RecordingSpeaker;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

const longName = '測試商場出口附近長名稱及多段描述用來檢驗開始掣仍然可按';

Future<ThemeData?> layout(WidgetTester t, bool small) async {
  final theme = await g15CaptureTheme(t);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = small ? const Size(320, 568) : const Size(430, 932);
  addTearDown(t.view.reset);
  return theme;
}

Widget host(Widget child, ThemeData? theme, bool small, AppLanguage language) =>
    MaterialApp(
      theme: theme,
      debugShowCheckedModeBanner: false,
      builder: (context, content) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(small ? 2 : 1)),
        child: AppLanguageScope(language: language, child: content!),
      ),
      home: child,
    );

Future<void> fixed(
  WidgetTester t,
  String key,
  String label,
  String screenshot,
) async {
  final bar = find.byKey(ValueKey(key));
  final button = find.widgetWithText(FilledButton, label);
  expect(find.byType(GuideStartAction), findsOneWidget);
  expect(button, findsOneWidget);
  expect(button.hitTestable(), findsOneWidget);
  expect(t.widget<FilledButton>(button).onPressed, isNotNull);
  expect(t.getSize(button).height, greaterThanOrEqualTo(48));
  final before = t.getRect(bar);
  final scroller = find.byType(Scrollable).first;
  await t.drag(scroller, const Offset(0, -300));
  await t.pumpAndSettle();
  expect(t.getRect(bar), before);
  expect(button.hitTestable(), findsOneWidget);
  expect(t.takeException(), isNull);
  await captureG15(t, screenshot);
}

Future<Directory> temporary(WidgetTester t) async {
  final dir = (await t.runAsync(
    () => Directory.systemTemp.createTemp('g111-fixed-start-'),
  ))!;
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

void main() {
  for (final small in [false, true]) {
    final suffix = small ? '320-large' : '430-normal';
    for (final english in [false, true]) {
      final language = english ? AppLanguage.english : AppLanguage.chinese;
      final tag = '$suffix-${english ? 'en' : 'zh'}';
      testWidgets('Outdoor map preview fixed start and retry $tag', (t) async {
        final theme = await layout(t, small);
        final service = nav_fixture.Services();
        addTearDown(service.stream.close);
        final nav = controller(service);
        final settings = AppSettings.memory(language: language);
        await settings.setNavigationRecognition(false);
        final place = Place(
          provider: MapProvider.apple,
          id: 'long_test',
          name: longName,
          address: List.filled(5, '測試地址').join('，'),
          coordinate: nav_fixture.point(200),
        );
        await t.pumpWidget(
          host(
            Scaffold(
              body: NavigationPage(
                settings: settings,
                controller: nav,
                speaker: nav_fixture.RecordingNavigationSpeaker(),
                speech: nav_fixture.SilentSpeech(),
                mapBuilder: (_, _) => const SizedBox(height: 600),
              ),
            ),
            theme,
            small,
            language,
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(GuideStartAction), findsNothing);
        await nav.select(place);
        await t.pumpAndSettle();
        expect(service.starts, 0);
        await fixed(
          t,
          'outdoor-preview-start',
          english ? 'Start navigation' : '開始導航',
          'u4-outdoor-$tag',
        );
        await nav.end();
        await t.pumpAndSettle();
        expect(find.byType(GuideStartAction), findsNothing);
        service.routeFailure = StateError('fixture failure');
        await nav.select(place);
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('outdoor-preview-start')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(
            FilledButton,
            english ? 'Start navigation' : '開始導航',
          ),
          findsNothing,
        );
        expect(service.starts, 0);
      });
      testWidgets('Indoor selected route fixed start $tag', (t) async {
        final theme = await layout(t, small);
        final root = await temporary(t);
        final draft = MallRecording(
          id: 'mall-start',
          name: longName,
          floor: const MallFloor('g', '地下'),
        );
        final start = draft.recordStart(
          name: '入口位置及完整名稱測試',
          facing: '朝向商場大門附近走廊',
          capture: mallCapture(draft.id, 1),
        );
        draft.beginSegment(MallDirection.straight);
        draft.recordApproach(mallCapture(draft.id, 2));
        draft.finishSegment(
          name: '書店門外',
          capture: mallCapture(draft.id, 3),
          door: const MallDoorDetails(name: longName, side: MallSide.left),
        );
        final (store, saved) = (await t.runAsync(() async {
          final s = await MallStore.open(root: root, vault: TestVault());
          return (s, await s.saveRecording(draft));
        }))!;
        final settings = AppSettings.memory(language: language);
        await t.pumpWidget(
          host(
            MallPage(
              settings: settings,
              openStore: () async => store,
              management: false,
              fromOutdoor: true,
              initialPlan: (
                mapId: saved.map.id,
                version: saved.version,
                revision: saved.revision,
                startId: start.id,
                shopId: saved.map.shops.values.single.id,
                summary: longName,
              ),
              previewBuilder: (_) => const SizedBox(),
            ),
            theme,
            small,
            language,
          ),
        );
        await waitFor(t, find.byType(GuideStartAction));
        expect(find.byType(MallGuidancePage), findsNothing);
        await fixed(
          t,
          'indoor-preview-start',
          english ? 'Start guidance' : '開始導航',
          'u4-indoor-$tag',
        );
        expect(find.byType(MallGuidancePage), findsNothing);
      });
      testWidgets('Indoor-to-outdoor return fixed start $tag', (t) async {
        final theme = await layout(t, small);
        final root = await temporary(t);
        final f = ReturnFixture();
        final (mall, saved, outdoor) = (await t.runAsync(() async {
          final m = await MallStore.open(root: root, vault: TestVault());
          final o = OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: TestVault(),
              outdoor: true,
            ),
          );
          return (m, await m.saveRecording(f.fork.recording), o);
        }))!;
        final destinations = nav_fixture.MemoryStore()
          ..favorites = [
            SavedDestination.fromPlace(nav_fixture.place(), longName),
          ];
        final settings = AppSettings.memory(language: language);
        await t.pumpWidget(
          host(
            MallReturnPage(
              settings: settings,
              store: mall,
              saved: saved,
              initialShopId: f.fork.bookShop.id,
              destinationStore: destinations,
              openOutdoorStore: () async => outdoor,
              previewBuilder: (_) => const SizedBox(),
            ),
            theme,
            small,
            language,
          ),
        );
        await waitFor(t, find.byType(GuideStartAction));
        expect(find.byType(MallGuidancePage), findsNothing);
        await fixed(
          t,
          'indoor-return-start',
          english ? 'Start leaving the mall' : '開始離開商場',
          'u4-return-$tag',
        );
        expect(find.byType(MallGuidancePage), findsNothing);
      }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
      testWidgets('Recorded replay fixed start $tag', (t) async {
        final theme = await layout(t, small);
        final location = TestLocation();
        addTearDown(location.events.close);
        final snapshot = RouteSnapshot(
          RouteDocument(
            id: 'outdoor-test',
            name: longName,
            buildingId: 'outdoor',
            nodes: const [],
            edges: const [],
            source: RouteContentSource.outdoor,
            outdoor: cornerRoute(),
          ),
          1,
          true,
          'fixture',
        );
        final settings = AppSettings.memory(language: language);
        await settings.setNavigationRecognition(false);
        await t.pumpWidget(
          host(
            OutdoorReplayPage(
              snapshot: snapshot,
              settings: settings,
              location: location,
              speaker: RecordingSpeaker(),
              clock: () => elapsed(0),
              wallClock: () => at(0),
            ),
            theme,
            small,
            language,
          ),
        );
        await t.pumpAndSettle();
        expect(location.starts, 0);
        await fixed(
          t,
          'recorded-replay-start',
          english ? 'Start replay' : '開始重行',
          'u4-familiar-$tag',
        );
        expect(location.starts, 0);
      });
    }
  }
}
