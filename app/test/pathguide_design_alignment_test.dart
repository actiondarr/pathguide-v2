import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/task_home_page.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    AppLanguage language,
    Size size,
    double scale,
    Widget child,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      AppLanguageScope(
        language: language,
        child: MaterialApp(
          theme: buildAppTheme(),
          builder: (context, widget) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: widget!,
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
  }

  testWidgets('home matches the PDF circle hierarchy at 430 × 932', (
    tester,
  ) async {
    var tutorial = 0;
    await open(
      tester,
      AppLanguage.chinese,
      const Size(430, 932),
      1,
      TaskHomePage(
        onExplore: () {},
        onNavigation: () {},
        onMenu: () {},
        onSettings: () {},
        onHelp: () => tutorial++,
      ),
    );
    final primary = tester.getRect(find.byTooltip('即時物件辨識'));
    final nav = tester.getRect(find.byTooltip('路線導航'));
    final reading = tester.getRect(find.byTooltip('AI智能助手'));
    expect(primary.width, 156);
    expect(nav.width, 136);
    expect(reading.width, 136);
    expect(primary.center.dx, closeTo(215, 1));
    expect(primary.center.dy / 932, closeTo(.335, .03));
    expect(nav.center.dy / 932, closeTo(.676, .03));
    expect(nav.center.dy, reading.center.dy);
    expect(
      tester
          .widget<GuideRoundAction>(
            find.ancestor(
              of: find.byTooltip('路線導航'),
              matching: find.byType(GuideRoundAction),
            ),
          )
          .tone,
      GuideTone.green,
    );
    await tester.tap(find.text('使用教學'));
    expect(tutorial, 1);
  });

  testWidgets(
    'navigation hub is vertically centered and ordered like the design',
    (tester) async {
      await open(
        tester,
        AppLanguage.chinese,
        const Size(430, 932),
        1,
        NavigationHubPage(
          settings: AppSettings.memory(),
          onOutdoor: () {},
          onIndoor: () {},
          onBack: () {},
          onManage: () {},
        ),
      );
      final search = tester.getRect(find.byTooltip('去目的地'));
      final indoor = tester.getRect(find.byTooltip('我已在商場內'));
      expect(search.center.dx, closeTo(215, 1));
      expect(indoor.center.dx, closeTo(215, 1));
      expect(search.width, 128);
      expect(indoor.width, 116);
      expect(indoor.top, greaterThan(search.bottom));
      expect(
        tester.getTopLeft(find.text('錄路及管理（同行者）')).dy,
        greaterThan(indoor.bottom),
      );
    },
  );

  for (final language in AppLanguage.values) {
    testWidgets(
      '$language small screen with 2× text keeps home and hub actions reachable',
      (tester) async {
        final english = language == AppLanguage.english;
        final semantics = tester.ensureSemantics();

        var tutorial = 0;
        var manageTaps = 0;
        await open(
          tester,
          language,
          const Size(320, 568),
          2,
          TaskHomePage(
            onExplore: () {},
            onNavigation: () {},
            onMenu: () {},
            onSettings: () {},
            onHelp: () => tutorial++,
          ),
        );
        Future<void> reach(String label) async {
          final target = find.byTooltip(label);
          await tester.scrollUntilVisible(target, 160);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget);
          expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48));
          expect(find.bySemanticsLabel(label), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        await reach(english ? 'Live object recognition' : '即時物件辨識');
        await reach(english ? 'Walking navigation' : '路線導航');
        final label = english ? 'Getting started' : '使用教學';
        final help = find.text(label);
        await tester.scrollUntilVisible(help, 160);
        await tester.tap(help);
        expect(tutorial, 1);
        await open(
          tester,
          language,
          const Size(320, 568),
          2,
          NavigationHubPage(
            key: ValueKey(language),
            settings: AppSettings.memory(language: language),
            onOutdoor: () {},
            onIndoor: () {},
            onBack: () {},
            onManage: () => manageTaps++,
          ),
        );
        await reach(english ? 'Go to a destination' : '去目的地');
        await reach(english ? 'Already inside a mall' : '我已在商場內');
        final manage = find.text(
          english ? 'Record & manage routes (companion)' : '錄路及管理（同行者）',
        );
        await tester.scrollUntilVisible(manage, 160);
        final tile = find.ancestor(of: manage, matching: find.byType(ListTile));
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        expect(manageTaps, 1);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}
