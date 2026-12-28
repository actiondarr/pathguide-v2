import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'support/g15_capture.dart';

void main() {
  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      testWidgets(
        'N1 familiar first, equal primary entries then management and shortcuts ($english, $compact)',
        (t) async {
          final settings = AppSettings.memory(
            language: english ? AppLanguage.english : AppLanguage.chinese,
          );
          final calls = <String>[];
          final semantics = t.ensureSemantics();
          final theme = await g15CaptureTheme(t);
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = compact
              ? const Size(320, 568)
              : const Size(430, 932);
          addTearDown(t.view.reset);
          String l(String zh, String en) => english ? en : zh;
          final favourite = l('收藏熟路', 'Favourite walk');
          final recent = l('最近成功路線', 'Recently completed route');
          final map = l('收藏地圖目的地', 'Saved map destination');
          final familiar = l('熟悉路線', 'Familiar Routes');
          final goal = l('搜尋目的地', 'Search Destination');
          final indoor = l('商場導航', 'Mall Navigation');
          final manage = l('錄路及管理（同行者）', 'Record & manage routes (companion)');
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
                child: child!,
              ),
              home: Scaffold(
                body: NavigationHubPage(
                  settings: settings,
                  onBack: () => calls.add('back'),
                  onFamiliar: () => calls.add('familiar'),
                  onOutdoor: () => calls.add('goal'),
                  onIndoor: () => calls.add('indoor'),
                  onManage: () => calls.add('manage'),
                  favouriteShortcuts: Column(
                    children: [
                      GuideManagementEntry(
                        title: favourite,
                        icon: Icons.star,
                        onPressed: () => calls.add('favourite'),
                      ),
                      GuideManagementEntry(
                        title: recent,
                        icon: Icons.history,
                        onPressed: () => calls.add('recent'),
                      ),
                    ],
                  ),
                  mapFavouriteShortcuts: GuideManagementEntry(
                    title: map,
                    icon: Icons.map,
                    onPressed: () => calls.add('map'),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          String traversal() => t.semantics
              .simulatedAccessibilityTraversal()
              .map((n) => n.getSemanticsData().label)
              .join('\n');
          final scroll = find.byType(Scrollable).first;
          Future<void> show(Finder target, {bool up = false}) async {
            if (target.evaluate().isEmpty) {
              await t.scrollUntilVisible(
                target,
                up ? -130 : 130,
                scrollable: scroll,
              );
            }
            await t.ensureVisible(target);
            await t.pumpAndSettle();
          }

          final goalAction = find.byTooltip(goal);
          final insideAction = find.byTooltip(indoor);
          if (!compact) {
            final labels = traversal();
            final order = [
              familiar,
              goal,
              indoor,
              manage,
            ].map(labels.indexOf).toList();
            expect(order.every((i) => i >= 0), isTrue);
            expect(order, orderedEquals(order.toList()..sort()));
            expect(t.getRect(goalAction).width, t.getRect(insideAction).width);
            expect(
              t.getRect(insideAction).top,
              greaterThan(t.getRect(goalAction).bottom),
            );
          }
          await captureG15(
            t,
            'g59-n1-hub-${english ? "en" : "zh"}-${compact ? "compact" : "normal"}',
          );
          for (final label in [favourite, recent, map, familiar]) {
            final target = find.text(label);
            await show(target, up: label == familiar);
            expect(target.hitTestable(), findsOneWidget, reason: label);
            await t.tap(target);
            await t.pump();
          }
          for (final target in [
            goalAction,
            insideAction,
            find.bySemanticsLabel(manage),
          ]) {
            await show(target);
            expect(target.hitTestable(), findsOneWidget);
            expect(t.getSize(target).shortestSide, greaterThanOrEqualTo(48));
            await t.tap(target);
            await t.pump();
          }
          expect(calls, [
            'favourite',
            'recent',
            'map',
            'familiar',
            'goal',
            'indoor',
            'manage',
          ]);
          expect(t.takeException(), isNull);
          semantics.dispose();
        },
      );

      testWidgets(
        'N1 companion management has seven separate accessible actions ($english,$compact)',
        (t) async {
          final theme = await g15CaptureTheme(t);
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = compact
              ? const Size(320, 568)
              : const Size(430, 932);
          addTearDown(t.view.reset);
          final settings = AppSettings.memory(
            language: english ? AppLanguage.english : AppLanguage.chinese,
          );
          final calls = <String>[];
          final semantics = t.ensureSemantics();
          String l(String zh, String en) => english ? en : zh;
          final labels = [
            l('錄製商場路線', 'Record a mall route'),
            l('錄製戶外路線', 'Record outdoor route'),
            l('已錄戶外路線', 'Recorded outdoor routes'),
            l('商場路網管理', 'Manage mall maps'),
            l('樓層及升降機管理', 'Manage floors and lifts'),
            l('戶外草稿', 'Outdoor drafts'),
            l('室內草稿', 'Indoor drafts'),
          ];
          final heading = l('錄路及管理（同行者）', 'Record & manage routes (companion)');
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
                child: child!,
              ),
              home: RouteManagementPage(
                settings: settings,
                onRecordIndoor: () => calls.add(labels[0]),
                onRecordOutdoor: () => calls.add(labels[1]),
                onManageOutdoor: () => calls.add(labels[2]),
                onManageMall: () => calls.add(labels[3]),
                onManageFloorLift: () => calls.add(labels[4]),
                onOutdoorDrafts: () => calls.add(labels[5]),
                onIndoorDrafts: () => calls.add(labels[6]),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(find.bySemanticsLabel(heading), findsOneWidget);
          await captureG15(
            t,
            'g59-n1-companion-${english ? "en" : "zh"}-${compact ? "compact" : "normal"}',
          );
          final scroll = find.byType(Scrollable).first;
          for (final label in labels) {
            if (label==labels.first || label==labels[2]) {
              final group=find.text(label==labels.first?l('錄製新路線','Record a new route'):l('進階管理','Advanced tools'));
              await t.ensureVisible(group);await t.pumpAndSettle();await t.tap(group);await t.pumpAndSettle();
            }
            final target = find.text(label);
            if (target.evaluate().isEmpty) {
              await t.scrollUntilVisible(target, 100, scrollable: scroll);
            }
            await t.ensureVisible(target);
            await t.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget);
            expect(find.bySemanticsLabel(label), findsOneWidget);
            expect(
              t
                  .getSize(
                    find.ancestor(of: target, matching: find.byType(ListTile)),
                  )
                  .shortestSide,
              greaterThanOrEqualTo(48),
            );
            await t.tap(target);
          }
          expect(calls, orderedEquals(labels));
          expect(t.takeException(), isNull);
          semantics.dispose();
        },
      );
    }
  }
}
