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
        'N1 familiar first, fixed destination and secondary mall ($english, $compact)',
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
          final familiar = l('照熟路行', 'Follow a familiar route');
          final goal = l('去目的地', 'Go to a destination');
          final indoor = l('我已在商場內', 'Already inside a mall');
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
          final labels = traversal();
          expect(labels.indexOf(favourite), greaterThanOrEqualTo(0));
          expect(labels.indexOf(favourite), lessThan(labels.indexOf(goal)));
          final goalAction = find.byTooltip(goal);
          final insideAction = find.byTooltip(indoor);
          expect(goalAction.hitTestable(), findsOneWidget);
          expect(insideAction.hitTestable(), findsOneWidget);
          expect(t.getSize(goalAction).shortestSide, greaterThanOrEqualTo(48));
          expect(
            t.getSize(insideAction).shortestSide,
            greaterThanOrEqualTo(48),
          );
          expect(find.bySemanticsLabel(manage), findsOneWidget);
          expect(labels.indexOf(goal), lessThan(labels.indexOf(indoor)));
          expect(labels.indexOf(indoor), lessThan(labels.indexOf(manage)));
          final goalRect = t.getRect(goalAction),
              insideRect = t.getRect(insideAction);
          if (!compact) {
            final sequence = [
              favourite,
              recent,
              map,
              familiar,
              goal,
              indoor,
              manage,
            ].map(labels.indexOf).toList();
            expect(sequence.every((i) => i >= 0), isTrue);
            expect(sequence, orderedEquals(sequence.toList()..sort()));
            expect(
              t.getBottomLeft(find.text(map)).dy,
              lessThan(t.getTopLeft(find.text(familiar)).dy),
            );
          }
          await captureG15(
            t,
            'g59-n1-hub-${english ? "en" : "zh"}-${compact ? "compact" : "normal"}',
          );
          final scroll = find
              .descendant(
                of: find.byKey(
                  const ValueKey('navigation-hub-favourites-scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first;
          for (final label in [favourite, recent, map, familiar]) {
            final target = find.text(label);
            if (target.evaluate().isEmpty) {
              await t.scrollUntilVisible(target, 100, scrollable: scroll);
            }
            await t.ensureVisible(target);
            await t.pumpAndSettle();
            expect(target.hitTestable(), findsOneWidget, reason: label);
            expect(t.getRect(goalAction), goalRect);
            expect(t.getRect(insideAction), insideRect);
            await t.tap(target);
            await t.pump();
          }
          await t.tap(goalAction);
          await t.tap(insideAction);
          final manageLabel = compact ? l('同行者管理', 'Companion routes') : manage;
          await t.tap(find.text(manageLabel));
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
            l('錄製／補錄商場路網', 'Record or extend mall maps'),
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
