import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'support/h5_runtime_controls.dart';
import 'support/pump_real_io.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor, openPositionMenu;
import 'navigation_phase_b_test.dart' show controller;
import 'support/g68_direction_fixture.dart';
import 'navigation_test.dart' as fixture;
import 'recognition_session_test.dart' show Camera;
import 'support/mall_fixture.dart';

Future<MallStore> recordedMall(WidgetTester tester, MallFork fork) async {
  final root = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('mall-transfer-'),
  ))!;
  addTearDown(() => root.delete(recursive: true));
  return (await tester.runAsync(() async {
    final store = await MallStore.open(root: root, vault: TestVault());
    await store.saveRecording(fork.recording);
    return store;
  }))!;
}

void approach(fixture.Services gps) {
  for (int east = 0; east <= 190; east += 10) {
    gps.now += const Duration(seconds: 10);
    emitSyntheticPosition(gps, east.toDouble());
  }
}

void main() {
  for (final language in AppLanguage.values) {
    testWidgets(
      'unplanned indoor transfer in ${language.name} distinguishes empty, usable and manual entry',
      (tester) async {
        final english = language == AppLanguage.english;
        final settings = AppSettings.memory(language: language);
        addTearDown(settings.dispose);
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('mall-unplanned-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final store = (await tester.runAsync(
          () => MallStore.open(root: root, vault: TestVault()),
        ))!;
        Future<void> open(bool fromOutdoor) => tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: MallPage(
              settings: settings,
              fromOutdoor: fromOutdoor,
              openStore: () async => store,
            ),
          ),
        );
        final notice = find.textContaining(
          english ? 'Outdoor guidance ended' : '戶外導航已結束',
        );
        await open(true);
        await waitFor(tester, notice);
        final empty = tester.getSemantics(notice);
        expect(empty.flagsCollection.isLiveRegion, isTrue);
        expect(
          empty.label,
          contains(english ? 'No usable mall map' : '未有可用商場路網'),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => store.saveRecording(MallFork().recording));
        await open(true);
        await waitFor(tester, find.text('測試商場'));
        final available = tester.getSemantics(notice);
        expect(available.flagsCollection.isLiveRegion, isTrue);
        expect(available.label, contains(english ? 'Choose a mall' : '請揀商場'));
        expect(find.byType(MallGuidancePage), findsNothing);
        await open(false);
        await waitFor(tester, find.text('測試商場'));
        expect(notice, findsNothing);
      },
    );
  }

  testWidgets(
    'planning leaves the camera closed and handoff preferences apply once',
    (tester) async {
      final fork = MallFork();
      final store = await recordedMall(tester, fork);
      final settings = AppSettings.memory();
      MallPlan? plan;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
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
                child: const Text('plan'),
              ),
            ),
          ),
        ),
      );
      await tapLabel(tester, 'plan');
      await waitFor(tester, find.text('測試商場'));
      expect(find.text('新增商場並錄路'), findsNothing);
      await tapLabel(tester, '測試商場');
      await waitFor(tester, find.text('書店 · 地下'));
      await tapLabel(tester, '書店 · 地下');
      expect(find.text('開始導航'), findsNothing);
      // Both the original start and the verified approach at the fork lead
      // to this shop. Planning must not guess which one will be used.
      expect(find.text('選用這段室內路線'), findsNothing);
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · 萬寧 · 向 KFC');
      await tapLabel(tester, '選用這段室內路線');
      await waitForRealIo(
        tester,
        () => plan != null,
        description:
            'The verified route plan must return after the real map check',
      );
      await tester.pumpAndSettle();
      expect(plan?.summary, contains('地下 · 萬寧 · 向 KFC'));
      expect(plan?.shopId, fork.bookShop.id);
      expect(plan?.startId, fork.start.id);

      Future<void> reopen() => tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: MallPage(
            settings: settings,
            initialPlan: plan,
            fromOutdoor: true,
            recognize: false,
            openStore: () async => store,
          ),
        ),
      );
      await reopen();
      await waitFor(tester, find.text('去書店嘅路線已計好。'));
      expect(find.text('開始導航'), findsOneWidget);
      expect(find.byType(MallGuidancePage), findsNothing);
      for (final enabled in [false, true]) {
        await tapLabel(tester, '開始導航');
        final guidance = find.byType(MallGuidancePage);
        await waitFor(tester, guidance);
        expect(tester.widget<MallGuidancePage>(guidance).recognize, enabled);
        await tapLabel(tester, '結束導航');
        await waitFor(tester, find.text('開始導航'));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        final saved = await store.read((await store.list()).single);
        await store.setPassageStatus(saved, fork.book.id, blocked: true);
      });
      await reopen();
      await waitFor(tester, find.textContaining('商場路網已更改'));
      expect(find.text('開始導航'), findsNothing);
      expect(find.text('測試商場'), findsOneWidget);
    },
  );

  for (final enabled in [true, false]) {
    testWidgets(
      'handoff waits for confirmation and shutdown, recognition $enabled',
      (tester) async {
        final gps = fixture.Services();
        final nav = controller(gps);
        await nav.select(fixture.place());
        const MallPlan plan = (
          mapId: 'mall',
          version: 1,
          revision: 1,
          startId: 'start',
          shopId: 'shop',
          summary: '地下萬寧去書店',
        );
        final camera = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        final transfers = <MallPlan?>[];
        final speaker = fixture.RecordingNavigationSpeaker();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NavigationPage(
                settings: AppSettings.memory(),
                controller: nav,
                speech: fixture.SilentSpeech(),
                speaker: speaker,
                mapBuilder: (_, _) => const SizedBox(),
                visionFactory: () => camera,
                chooseIndoor: () async => plan,
                onIndoor: (chosen, recognize) {
                  expect(recognize, enabled);
                  expect(nav.state, NavigationState.paused);
                  expect(nav.destination!.id, fixture.place().id);
                  expect(gps.awake, isFalse);
                  expect(camera.disposed, 1);
                  transfers.add(chosen);
                },
              ),
            ),
          ),
        );
        if (find.text('預選室內路線').evaluate().isEmpty) {
          await tapLabel(tester, '其他選項：手動接續室內');
        }
        await tapLabel(tester, '預選室內路線');
        expect(find.text(plan.summary), findsOneWidget);
        await nav.select(fixture.place());
        await tester.pumpAndSettle();
        expect(find.text(plan.summary), findsNothing);
        if (find.text('預選室內路線').evaluate().isEmpty) {
          await tapLabel(tester, '其他選項：手動接續室內');
        }
        await tapLabel(tester, '預選室內路線');
        await tapLabel(tester, '開始導航');
        expect(find.text('核對入口或結束'), findsNothing);
        approach(gps);
        await tester.pumpAndSettle();
        expect(transfers, isEmpty);
        expect(speaker.words.last, contains('實際入口尚未核對'));
        await h5Repeat(tester, '重聽到達提示');
        expect(speaker.words.last, contains('實際入口尚未核對'));
        expect(camera.events.hasListener, isTrue);
        expect(camera.disposed, 0);
        if (!enabled) {
          await tester.tap(find.byTooltip('更多操作'));
          await tester.pumpAndSettle();
          await tapLabel(tester, '辨識設定');
          final toggle = await h5RevealSwitch(
            tester,
            'runtime-trip-recognition',
          );
          expect(tester.widget<Switch>(toggle).value, isTrue);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('runtime-recognition-done')),
          );
          await tester.pumpAndSettle();
          await tapLabel(tester, '關閉');
          expect(camera.disposed, 1);
        }
        await tester.tap(find.byTooltip('完成戶外導航'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(plan.summary),
          ),
          findsOneWidget,
        );
        expect(transfers, isEmpty);
        await tester.runAsync(() async {
          await tester.tap(find.text('手動選擇室內路線'));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(transfers, [plan]);
        expect(nav.state, NavigationState.paused);
        expect(nav.destination!.id, fixture.place().id);
        expect(find.textContaining('原戶外目的地已保留'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await camera.events.close();
        await gps.stream.close();
      },
    );
  }

  testWidgets(
    'cancelling retains outdoor guidance, losing GPS withdraws the transfer',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gps = fixture.Services();
      final nav = controller(gps);
      await nav.select(fixture.place());
      await nav.start();
      approach(gps);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: fixture.SilentSpeech(),
              speaker: fixture.RecordingNavigationSpeaker(),
              mapBuilder: (_, _) => const SizedBox(),
              onIndoor: (_, _) => fail('unexpected transfer'),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('完成戶外導航'));
      await tester.pumpAndSettle();
      expect(find.text('手動選擇室內路線'), findsNothing);
      await tapLabel(tester, '繼續導航');
      expect(nav.state, NavigationState.nearby);
      expect(gps.awake, isTrue);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tapLabel(tester, '手動選擇室內路線（未確認入口）');
      expect(find.text('手動選擇室內路線'), findsOneWidget);
      gps.now += const Duration(seconds: 1);
      emitSyntheticPosition(gps, 40);
      await tester.pumpAndSettle();
      expect(find.text('手動選擇室內路線'), findsNothing);
      expect(find.textContaining('暫時不能繼續去店舖'), findsOneWidget);
      await tapLabel(tester, '繼續導航');
      expect(nav.state, NavigationState.locationPoor);
      await tester.pumpWidget(const SizedBox());
      await gps.stream.close();
    },
  );
}
