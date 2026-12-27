import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'support/g68_direction_fixture.dart';
import 'support/h5_runtime_controls.dart';
import 'support/g15_capture.dart';

import 'navigation_test.dart' as fixture;

NavigationController controller(fixture.Services services) =>
    NavigationController(
      searchService: services,
      routeService: services,
      location: services,
      store: fixture.MemoryStore(),
      clock: () => services.now,
      wallClock: () => syntheticNavigationWall(services),
    );

Widget page(
  NavigationController nav,
  fixture.RecordingNavigationSpeaker speaker, {
  double textScale = 1,
}) => MaterialApp(
  home: Scaffold(
    bottomNavigationBar: const SizedBox(height: 80),
    body: MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        textScaler: TextScaler.linear(textScale),
      ),
      child: NavigationPage(
        settings: AppSettings.memory(),
        controller: nav,
        speech: fixture.SilentSpeech(),
        speaker: speaker,
        mapBuilder: (_, _) => const SizedBox(height: 800, child: Text('路線地圖')),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'large text keeps navigation controls visible while content scrolls',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final services = fixture.Services();
      final nav = controller(services);
      final speaker = fixture.RecordingNavigationSpeaker();
      await nav.select(fixture.place());
      await nav.start();
      confirmSyntheticDirection(
        services,
        nav,
        course: 90,
        firstEast: 1,
        secondEast: 2,
      );
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: page(nav, speaker, textScale: 2),
        ),
      );
      await tester.pumpAndSettle();
      final controls = find.byKey(const ValueKey('guide-primary-controls'));
      final before = tester.getRect(controls);
      for (final name in ['重聽下一步', '暫停導航', '更多操作', '結束導航', '暫停導航並求助']) {
        expect(find.byTooltip(name).hitTestable(), findsOneWidget);
        expect(find.bySemanticsLabel(name), findsOneWidget);
        expect(
          tester.getSize(find.byTooltip(name)).height,
          greaterThanOrEqualTo(48),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byKey(const ValueKey('guide-camera-scroll')),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(controls), before);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('目前位置'), findsOneWidget);
      await tester.tap(find.text('關閉'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      final recognitionEntry = find.widgetWithText(OutlinedButton, '辨識設定');
      await tester.ensureVisible(recognitionEntry);
      expect(recognitionEntry.hitTestable(), findsOneWidget);
      await tester.tap(recognitionEntry);
      await tester.pumpAndSettle();
      await h5RevealSwitch(tester, 'runtime-object-speech');
      final settingsDone = find.byKey(
        const ValueKey('runtime-recognition-done'),
      );
      expect(settingsDone.hitTestable(), findsOneWidget);
      await tester.tap(settingsDone);
      await tester.pumpAndSettle();
      expect(recognitionEntry.hitTestable(), findsOneWidget);
      final closeMenu = find.text('關閉');
      await tester.ensureVisible(closeMenu);
      await tester.tap(closeMenu);
      await tester.pumpAndSettle();
      expect(find.byTooltip('更多操作').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await repeatVerifiedNavigation(tester);
      expect(speaker.words.last, contains('距離下一步'));

      const captureDir = String.fromEnvironment('NAVIGATION_TEST_CAPTURE_DIR');
      if (captureDir.isNotEmpty) {
        await tester.runAsync(() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(captureDir).create(recursive: true);
          await File('$captureDir/navigation-active-2x.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      // Stream cancellation can complete outside the widget test's fake clock.
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('暫停導航'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.paused);
      expect(services.awake, false);
      expect(find.byTooltip('繼續導航').hitTestable(), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('繼續導航'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      confirmSyntheticDirection(
        services,
        nav,
        course: 90,
        firstEast: 1,
        secondEast: 2,
      );
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.navigating);
      await tester.tap(find.byTooltip('結束導航'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '繼續導航'))
            .autofocus,
        true,
      );
      await tester.tap(find.text('繼續導航'));
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.navigating);
      await tester.tap(find.byTooltip('結束導航'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('確認結束'));
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.idle);
      expect(services.awake, false);
      expect(find.byKey(const ValueKey('navigation-controls')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await services.stream.close();
      semantics.dispose();
    },
  );

  testWidgets('location retry returns to preview before starting navigation', (
    tester,
  ) async {
    final services = fixture.Services()..nextFix = fixture.fix(0, accuracy: 80);
    final nav = controller(services);
    await nav.select(fixture.place());
    await tester.pumpWidget(page(nav, fixture.RecordingNavigationSpeaker()));
    await tester.pumpAndSettle();
    expect(find.text('開始導航'), findsNothing);
    await tester.ensureVisible(find.text('重新取得路線'));
    services.nextFix = fixture.fix(0);
    await tester.tap(find.text('重新取得路線'));
    await tester.pumpAndSettle();
    expect(nav.state, NavigationState.preview);
    expect(services.starts, 0);
    await tester.scrollUntilVisible(
      find.text('開始導航'),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('navigation-home')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('開始導航'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await services.stream.close();
  });

  testWidgets('submitting a search dismisses the destination keyboard', (
    tester,
  ) async {
    final services = fixture.Services();
    final nav = controller(services);
    await tester.pumpWidget(page(nav, fixture.RecordingNavigationSpeaker()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '測試目的地');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      true,
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      false,
    );
    expect(find.widgetWithText(ListTile, '測試目的地'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await services.stream.close();
  });

  test(
    'an address reply after pause cannot describe an old position',
    () async {
      final services = DelayedAddressServices();
      final nav = controller(services);
      await nav.select(fixture.place());
      await nav.start();
      final response = nav.currentPosition();
      await nav.pause();
      services.addressReply.complete('舊地址');
      expect(await response, isNot(contains('舊地址')));
      nav.dispose();
      await services.stream.close();
    },
  );
  for (final compact in [false, true]) {
    testWidgets('H5 actual map guidance settings screenshot ($compact)', (
      t,
    ) async {
      final theme = await g15CaptureTheme(t);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = compact
          ? const Size(320, 568)
          : const Size(430, 932);
      addTearDown(t.view.reset);
      final services = fixture.Services();
      final nav = controller(services);
      final speaker = fixture.RecordingNavigationSpeaker();
      await nav.select(fixture.place());
      await nav.start();
      confirmSyntheticDirection(
        services,
        nav,
        course: 90,
        firstEast: 1,
        secondEast: 2,
      );
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
            child: child!,
          ),
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: fixture.SilentSpeech(),
              speaker: speaker,
              mapBuilder: (_, _) =>
                  const SizedBox(height: 800, child: Text('路線地圖')),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final action = find.byTooltip('更多操作');
      expect(action.hitTestable(), findsOneWidget);
      await captureG15(t, 'h5-map-guidance-${compact ? 'compact' : 'normal'}');
      await t.tap(action);
      await t.pumpAndSettle();
      final settingsAction = find.widgetWithText(OutlinedButton, '辨識設定');
      await t.ensureVisible(settingsAction);
      expect(settingsAction.hitTestable(), findsOneWidget);
      await t.tap(settingsAction);
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('runtime-trip-recognition')),
        findsOneWidget,
      );
      await captureG15(t, 'h5-map-settings-${compact ? 'compact' : 'normal'}');
      final done = find.byKey(const ValueKey('runtime-recognition-done'));
      expect(done.hitTestable(), findsOneWidget);
      await t.tap(done);
      await t.pumpAndSettle();
      expect(settingsAction.hitTestable(), findsOneWidget);
      final closeMenu = find.text('關閉');
      if (closeMenu.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          closeMenu,
          100,
          scrollable: find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      await t.ensureVisible(closeMenu);
      expect(closeMenu.hitTestable(), findsOneWidget);
      await t.tap(closeMenu);
      await t.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      await repeatVerifiedNavigation(t);
      expect(speaker.words.last, contains('距離下一步'));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await services.stream.close();
    });
  }
}

class DelayedAddressServices extends fixture.Services {
  final addressReply = Completer<String?>();
  @override
  Future<String?> address(Coordinate coordinate) => addressReply.future;
}
