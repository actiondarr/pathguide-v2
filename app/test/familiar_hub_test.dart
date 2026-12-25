import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'support/g15_capture.dart';

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'familiar first, separate new route and management ($english)',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        final calls = <String>[];
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        final semantics = t.ensureSemantics();
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            home: Scaffold(
              body: NavigationHubPage(
                settings: settings,
                onBack: () {},
                onOutdoor: () => calls.add('new'),
                onIndoor: () => calls.add('indoor'),
                onFamiliar: () => calls.add('familiar'),
                onManage: () => calls.add('manage'),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final a = english ? 'Follow a familiar route' : '照熟路行';
        final b = english ? 'Search for a destination' : '搜尋目的地';
        final c = english ? 'Record & manage routes (companion)' : '錄路及管理（同行者）';
        expect(
          t.getTopLeft(find.text(a)).dy,
          lessThan(t.getTopLeft(find.text(b)).dy),
        );
        final order = t.semantics
            .simulatedAccessibilityTraversal()
            .map((n) => n.getSemanticsData().label)
            .join('\n');
        expect(order.indexOf(a), greaterThanOrEqualTo(0));
        expect(order.indexOf(a), lessThan(order.indexOf(b)));
        await t.tap(find.text(a));
        await t.pump();
        await t.tap(find.text(b));
        await t.pump();
        await t.ensureVisible(find.text(c));
        await t.pumpAndSettle();
        await t.tap(find.text(c));
        expect(calls, ['familiar', 'new', 'manage']);
        if (!english) {
          await t.scrollUntilVisible(find.text(a), -200);
          await captureG15(t, 'build52-familiar-hub');
        }
        semantics.dispose();
      },
    );
  }
  testWidgets('real hub direct recorded route entry does not start a route', (
    t,
  ) async {
    final settings = AppSettings.memory();
    await settings.completeTaskIntroduction(AppTask.navigation);
    await t.pumpWidget(PathGuideApp(settings: settings));
    await t.pumpAndSettle();
    await t.tap(find.text('路線導航'));
    await t.pumpAndSettle();
    await t.tap(find.text('照熟路行'));
    await t.pumpAndSettle();
    expect(find.byType(OutdoorRouteList), findsOneWidget);
    expect(find.text('照熟路行'), findsOneWidget);
    expect(find.text('開始重行'), findsNothing);
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
