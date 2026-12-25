import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor, openPositionMenu;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

Future<Directory> temp(WidgetTester t) async {
  final root = (await t.runAsync(
    () => Directory.systemTemp.createTemp('g111-m4-entry-'),
  ))!;
  addTearDown(() => root.delete(recursive: true));
  return root;
}

Future<T> completeIo<T>(WidgetTester t, Future<T> Function() work) async {
  T? result;
  Object? failure;
  var complete = false;
  work().then(
    (value) {
      result = value;
      complete = true;
    },
    onError: (Object error) {
      failure = error;
      complete = true;
    },
  );
  for (var i = 0; i < 1000 && !complete; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await t.pump(const Duration(milliseconds: 10));
  }
  expect(complete, isTrue);
  if (failure != null) throw failure!;
  return result as T;
}

Future<void> tapFromTop(WidgetTester t, String label) async {
  final scrollable = find
      .descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      )
      .first;
  final position = t.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.minScrollExtent);
  await t.pumpAndSettle();
  final target = find.text(label);
  for (var i = 0; i < 80 && target.hitTestable().evaluate().isEmpty; i++) {
    final next = (position.pixels + 100)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (next == position.pixels) break;
    position.jumpTo(next);
    await t.pumpAndSettle();
  }
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target.hitTestable());
  await t.pumpAndSettle();
}

void main() {
  for (final (english, compact) in [
    (false, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'daily actual mall entry verifies automatic location only after Start; manual remains optional ($english,$compact)',
      (t) async {
        final root = await temp(t);
        final fork = MallFork();
        final (store, saved) = (await t.runAsync(() async {
          final s = await MallStore.open(root: root, vault: TestVault());
          return (s, await s.saveRecording(fork.recording));
        }))!;
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        await settings.setNavigationRecognition(false);
        await settings.rememberIndoorDestination(
          jsonEncode([saved.map.id, fork.bookShop.id]),
          favorite: true,
        );
        final native = RouteNativeFixture()
          ..changeCapture = (_) => {'status': 'no_frame'};
        native.attach();
        addTearDown(native.detach);
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        if (compact) t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        String label(String zh, String en) => english ? en : zh;
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            debugShowCheckedModeBanner: false,
            home: MallPage(
              settings: settings,
              management: false,
              openStore: () async => store,
              previewBuilder: (_) => const SizedBox(),
            ),
          ),
        );
        final favorite = '書店 · 測試商場 · 地下';
        await waitFor(t, find.text(favorite));
        await tapLabel(t, favorite);
        final start = find.text(label('開始導航', 'Start guidance'));
        await waitFor(t, start);
        expect(start.hitTestable(), findsOneWidget);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(find.text('地下 · 萬寧 · 向 KFC'), findsNothing);
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(native.calls.where((c) => c == 'start'), isEmpty);
        await captureG15(
          t,
          'g111-m4-auto-entry-${english ? 'en' : 'zh'}-${compact ? 'compact' : 'normal'}',
        );
        // Explicit manual fallback still requires a choice among real starts,
        // but it can be cancelled back to auto without opening the camera.
        await tapFromTop(t, label('使用已知起點', 'Use a recorded starting point'));
        await waitFor(t, find.byType(DropdownButtonFormField<String>));
        expect(start, findsNothing);
        await openPositionMenu(t);
        await tapLabel(t, '地下 · 萬寧 · 向 KFC');
        await t.pumpAndSettle();
        expect(start.hitTestable(), findsOneWidget);
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(native.calls.where((c) => c == 'start'), isEmpty);
        await captureG15(
          t,
          'g111-m4-known-entry-${english ? 'en' : 'zh'}-${compact ? 'compact' : 'normal'}',
        );
        await tapFromTop(
          t,
          label('改為自動核對位置', 'Switch to automatic location check'),
        );
        expect(start.hitTestable(), findsOneWidget);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(native.calls.where((c) => c == 'start'), isEmpty);
        await t.tap(start.hitTestable());
        await waitFor(t, find.byType(MallGuidancePage));
        final guide = t.widget<MallGuidancePage>(find.byType(MallGuidancePage));
        expect(guide.automaticStart, isTrue);
        expect(guide.shopId, fork.bookShop.id);
        expect(guide.exitId, isNull);
        expect(guide.onEntranceVerified, isNull);
        expect(guide.saved.version, saved.version);
        expect(guide.saved.revision, saved.revision);
        // The new guidance page uses the explicit auto-localizer path; no
        // matching live frame is supplied in this selection fixture.
        expect(find.text('地下 · 萬寧 · 向 KFC'), findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets('stale selected daily map must refuse auto Start before camera', (
    t,
  ) async {
    final root = await temp(t);
    final fork = MallFork();
    final (store, saved) = (await t.runAsync(() async {
      final s = await MallStore.open(root: root, vault: TestVault());
      return (s, await s.saveRecording(fork.recording));
    }))!;
    final settings = AppSettings.memory();
    addTearDown(settings.dispose);
    await settings.rememberIndoorDestination(
      jsonEncode([saved.map.id, fork.bookShop.id]),
      favorite: true,
    );
    final native = RouteNativeFixture()..attach();
    addTearDown(native.detach);
    await t.pumpWidget(
      MaterialApp(
        home: MallPage(
          settings: settings,
          management: false,
          openStore: () async => store,
          previewBuilder: (_) => const SizedBox(),
        ),
      ),
    );
    final favorite = '書店 · 測試商場 · 地下';
    await waitFor(t, find.text(favorite));
    await tapLabel(t, favorite);
    final start = find.text('開始導航');
    await waitFor(t, start);
    expect(start.hitTestable(), findsOneWidget);
    final changed = await completeIo(
      t,
      () => store.setPassageStatus(saved, fork.book.id, blocked: true),
    );
    expect(changed.revision, greaterThan(saved.revision));
    await t.tap(start.hitTestable());
    await waitFor(t, find.text('商場路網已更改，請重新選店舖及起點。'));
    expect(find.byType(MallGuidancePage), findsNothing);
    expect(native.calls.where((c) => c == 'start'), isEmpty);
    expect(start, findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
    'manual two-lift preview shows actual intermediate target floor, not final floor on first lift',
    (t) async {
      final root = await temp(t);
      final (store, saved, groundStart) = (await t.runAsync(() async {
        final s = await MallStore.open(root: root, vault: TestVault());
        final g = MallRecording(
          id: 'two-lift',
          name: '雙升降機商場',
          floor: const MallFloor('g', '地下'),
        );
        final start = g.recordStart(
          name: '入口',
          facing: '向候梯區',
          capture: mallCapture(g.id, 1),
        );
        g.beginSegment(MallDirection.straight);
        g.recordApproach(mallCapture(g.id, 2));
        final waitA = g.finishSegment(
          name: 'A候梯',
          capture: mallCapture(g.id, 3),
        );
        g.recordLiftWait('A');
        final first = await s.saveRecording(g);
        final one = MallRecording(
          id: g.id,
          name: g.name,
          floor: const MallFloor('one', 'L1'),
          existing: first,
        );
        final exitA = one.recordStart(
          name: 'A出口',
          facing: '向B候梯',
          capture: mallCapture(g.id, 4),
        );
        one.pairLift(waitA.id, 'L1');
        one.beginSegment(MallDirection.straight);
        one.recordApproach(mallCapture(g.id, 5));
        final waitB = one.finishSegment(
          name: 'B候梯',
          capture: mallCapture(g.id, 6),
        );
        one.recordLiftWait('B');
        final second = await s.saveRecording(one);
        final three = MallRecording(
          id: g.id,
          name: g.name,
          floor: const MallFloor('three', 'L3'),
          existing: second,
        );
        three.recordStart(
          name: 'B出口',
          facing: '向店',
          capture: mallCapture(g.id, 7),
        );
        three.pairLift(waitB.id, 'L3');
        three.beginSegment(MallDirection.straight);
        three.recordApproach(mallCapture(g.id, 8));
        three.finishSegment(
          name: '店門',
          capture: mallCapture(g.id, 9),
          door: const MallDoorDetails(name: '三樓店', side: MallSide.left),
        );
        expect(exitA.id, isNotEmpty);
        return (s, await s.saveRecording(three), start.id);
      }))!;
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      final shop = saved.map.shops.values.single;
      expect(
        saved.map
            .itinerary(groundStart, shop.id)!
            .liftLegs
            .map((leg) => leg.targetFloorId),
        ['one', 'three'],
      );
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: MallPage(
            settings: settings,
            openStore: () => Future.value(store),
          ),
        ),
      );
      await waitFor(t, find.text(saved.map.name));
      await tapLabel(t, saved.map.name);
      await waitFor(t, find.text('三樓店 · L3'));
      await tapLabel(t, '三樓店 · L3');
      expect(find.text('開始導航'), findsNothing);
      await openPositionMenu(t);
      await tapLabel(t, '地下 · 入口 · 向候梯區');
      await t.pumpAndSettle();
      expect(find.textContaining('乘搭 A 升降機到 L1'), findsOneWidget);
      expect(find.textContaining('乘搭 B 升降機到 L3'), findsOneWidget);
      expect(find.textContaining('乘搭 A 升降機到 L3'), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      expect(find.text('開始導航').hitTestable(), findsOneWidget);
      await captureG15(t, 'g111-m4-manual-two-lift-preview');
    },
  );
}
