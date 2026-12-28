import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_health_review.dart';
import 'package:pathguide/mall/mall_journey_assessment.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';

import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

void main() {
  test('health counts real directed journeys, independent exits, recorded closure and unverified reference data', () {
    final f = ReturnFixture(), m = f.map;
    final health = MallRecordingHealth(m, m.viewOwners.keys.toSet());
    expect(health.outbound[f.fork.bookShop.id], RecordedJourneyStatus.complete);
    expect(
      health.returning[f.fork.bookShop.id],
      RecordedJourneyStatus.complete,
    );
    expect(health.unverifiedViews, 0);
    expect(health.map.gates, hasLength(1));
    expect(health.map.exits, hasLength(1));
    final missing = MallRecordingHealth(m, const {});
    expect(
      missing.outbound[f.fork.bookShop.id],
      RecordedJourneyStatus.requiresReview,
    );
    expect(
      missing.returning[f.fork.bookShop.id],
      RecordedJourneyStatus.requiresReview,
    );
    expect(missing.unverifiedViews, m.viewOwners.length);
    final closed = MallRecordingHealth(
      m.withPassageStatus(f.outward.id, blocked: true),
      m.viewOwners.keys.toSet(),
    );
    expect(closed.returning[f.fork.bookShop.id], RecordedJourneyStatus.blocked);
    expect(closed.outbound[f.fork.bookShop.id], RecordedJourneyStatus.complete);
    expect(closed.blockedPassages, 1);
    final f2 = MallFork();
    final noBack = MallRecordingHealth(f2.map, f2.map.viewOwners.keys.toSet());
    expect(noBack.returning[f2.bookShop.id], RecordedJourneyStatus.unavailable);
    expect(noBack.outbound[f2.bookShop.id], RecordedJourneyStatus.complete);
  });

  for (final en in [false, true]) {
    for (final large in [false, true]) {
      final suffix = '${en ? "en" : "zh"}-${large ? "2x" : "1x"}';
      testWidgets(
        'health screen distinguishes draft, authenticated data and field walk ($suffix)',
        (t) async {
          final m = ReturnFixture().map;
          final settings = AppSettings.memory(
            language: en ? AppLanguage.english : AppLanguage.chinese,
          );
          addTearDown(settings.dispose);
          final style = await g15CaptureTheme(t, measureRealLayout: true);
          t.view.physicalSize = large
              ? const Size(320, 568)
              : const Size(430, 932);
          final changes = StreamController<void>.broadcast();
          addTearDown(changes.close);
          final semantics = t.ensureSemantics();
          try {
            var trials = 0;
            Future<void> mount(bool draft) async {
              await t.pumpWidget(
                MaterialApp(
                  theme: style,
                  builder: (c, child) => MediaQuery(
                    data: MediaQuery.of(c)
                        .copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
                    child: child!,
                  ),
                  home: MallTopologyPage(
                    key: ValueKey(draft),
                    map: m,
                    settings: settings,
                    unsaved: draft,
                    verifiedViewIds: m.viewOwners.keys.toSet(),
                    snapshotInvalidated: changes.stream,
                    onTrial: () async => trials++,
                  ),
                ),
              );
              await t.pumpAndSettle();
              final panel = find.byKey(const ValueKey('mall-health-review'));
              final heading = find.text(
                en ? 'Recording health check' : '路網健康檢查',
              );
              final back = find.byKey(
                const ValueKey('mall-topology-return-review'),
              );
              Rect? fixedBack;
              if (draft) {
                expect(back.hitTestable(), findsOneWidget);
                fixedBack = t.getRect(back);
                expect(fixedBack.height, greaterThanOrEqualTo(48));
                expect(
                  t
                      .getSemantics(back)
                      .getSemanticsData()
                      .hasAction(ui.SemanticsAction.tap),
                  isTrue,
                );
              }
              // G76 adds a summary before the old detailed health panel. A
              // compact list builds distant children only after actual scrolling.
              // Keep the original expanded health, field and invalidation checks.
              if (heading.hitTestable().evaluate().isEmpty) {
                final list = find.byType(Scrollable).first;
                final position = t.state<ScrollableState>(list).position;
                final before = position.pixels;
                await t.scrollUntilVisible(heading, 160, scrollable: list);
                await t.pumpAndSettle();
                expect(position.pixels, greaterThan(before));
                debugPrint(
                  'G76_HEALTH_SCROLL $suffix draft=$draft offset=$before->${position.pixels}',
                );
              }
              expect(heading.hitTestable(), findsOneWidget);
              await t.tap(heading);
              await t.pumpAndSettle();
              expect(panel, findsOneWidget);
              if (draft) {
                expect(back.hitTestable(), findsOneWidget);
                expect(t.getRect(back), fixedBack);
                expect(
                  t
                      .getSemantics(back)
                      .getSemanticsData()
                      .hasAction(ui.SemanticsAction.tap),
                  isTrue,
                );
              }
            }

            Finder label(String zh, String english) =>
                find.textContaining(en ? english : zh);
            await mount(true);
            expect(
              label('草稿：本次修改未正式儲存', 'Draft: these changes are not published'),
              findsOneWidget,
            );
            expect(
              label('已試行：未有實地試行證據', 'Field walk: no field-walk evidence'),
              findsOneWidget,
            );
            expect(label('試行已錄路線', 'Walk-test a recorded route'), findsNothing);
            expect(trials, 0);
            await captureG15(t, 'g75-health-draft-$suffix');
            await mount(false);
            expect(
              label('已錄製：呢個版本已儲存', 'Recorded: this version is saved'),
              findsOneWidget,
            );
            expect(
              label('已試行：未有實地試行證據', 'Field walk: no field-walk evidence'),
              findsOneWidget,
            );
            expect(label('已核對去程：', 'Outbound data checked:'), findsOneWidget);
            expect(label('已核對回程：', 'Return data checked:'), findsOneWidget);
            expect(trials, 0);
            final trial = label('試行已錄路線', 'Walk-test a recorded route');
            await t.ensureVisible(trial);
            await t.pumpAndSettle();
            expect(trial.hitTestable(), findsOneWidget);
            await captureG15(t, 'g75-health-trial-$suffix');
            await t.tap(trial);
            await t.pumpAndSettle();
            expect(trials, 1);
            expect(
              label('已試行：未有實地試行證據', 'Field walk: no field-walk evidence'),
              findsOneWidget,
            );
            changes.add(null);
            await t.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('mall-health-review')),
              findsNothing,
            );
            expect(trial, findsNothing);
            expect(t.takeException(), isNull);
          } finally {
            semantics.dispose();
          }
        },
      );

      testWidgets(
        'guided lift shortcut requires approach and a distinct endpoint, can cancel and retry ($suffix)',
        (t) async {
          final h = G60GuidedHost(t, english: en, compact: large);
          await h.setup();
          final ax = t.ensureSemantics();
          try {
            await h.begin();
            expect(
              find.textContaining(h.l('第 1 步：', 'Step 1:')),
              findsOneWidget,
            );
            expect(
              find.textContaining(h.l('第 4 步：', 'Step 4:')),
              findsOneWidget,
            );
            await captureG15(t, 'g75-start-$suffix');
            await h.startPoint();
            final draft = t
                .widget<MallRecordPage>(find.byType(MallRecordPage))
                .recording;
            final before = draft.incomingId;
            // A no-frame stream cannot make the fixed lift control actionable.
            final normal = h.native.changeCapture!;
            h.native.changeCapture = (reply) => {
              ...normal(reply),
              'status': 'no_frame',
            };
            await h.press(h.l('直行', 'Straight'));
            await h.wait(find.textContaining(h.l('已暫存 0 張', '0 photos held')));
            final lift = find.bySemanticsLabel(
              h.l('已到升降機', 'At the lift waiting point'),
            );
            final liftButton = find
                .ancestor(of: lift, matching: find.byType(FilledButton))
                .first;
            expect(t.widget<FilledButton>(liftButton).onPressed, isNull);
            await t.ensureVisible(lift);
            await t.pump();
            final beforeRect = t.getRect(lift);
            h.native.changeCapture = normal;
            h.alternate = true;
            await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
            expect(t.getRect(lift), beforeRect);
            expect(t.widget<FilledButton>(liftButton).onPressed, isNotNull);
            if (g15CaptureFolder.isNotEmpty) {
              final instruction = find.textContaining(
                h.l(
                  '保持手機向前',
                  large ? 'Phone forward.' : 'Keep the phone facing forward',
                ),
              );
              expect(instruction.hitTestable(), findsOneWidget);
              expect(
                find.bySemanticsLabel(
                  h.l('保持手機向前。', 'Keep the phone facing forward.'),
                ),
                findsOneWidget,
              );
              expect(
                t.getRect(instruction).bottom,
                lessThanOrEqualTo(
                  t
                      .getRect(
                        find.byKey(const ValueKey('mall-record-action-dock')),
                      )
                      .top,
                ),
                reason: 'The full walking instruction remains visible above the fixed dock',
              );
            }
            await captureG15(t, 'g75-lift-button-$suffix');
            await t.tap(lift);
            await h.wait(
              find.text(
                h.l('揀沿路相片', large ? 'Choose photos' : 'Choose route photos'),
              ),
            );
            expect(draft.segmentCount, 0);
            expect(draft.lifts, isEmpty);
            h.ocr = ['A組候梯點'];
            h.alternate = false;
            await h.press(
              h.l('使用所選相片', large ? 'Use photos' : 'Use selected photos'),
            );
            await h.wait(find.text(h.l('確認分叉', 'Confirm junction')));
            expect(draft.segmentCount, 0);
            await h.press(h.l('取消', 'Cancel'));
            expect(draft.incomingId, before);
            expect(draft.segmentCount, 0);
            expect(draft.lifts, isEmpty);
            // The already reviewed approach is not an arrival. Retake the actual
            // endpoint, then confirm the lift group separately.
            final wait = find.bySemanticsLabel(
              h.l('拍攝升降機候梯位置', 'Capture lift waiting point'),
            );
            await h.wait(wait);
            await t.ensureVisible(wait);
            await t.pump();
            await t.tap(wait);
            await h.wait(find.text(h.l('確認分叉', 'Confirm junction')));
            await h.enter(h.l('位置名稱', 'Position name'), 'A組候梯點');
            await h.press(h.l('確認記低', 'Confirm and record'));
            await h.wait(
              find.textContaining(
                h.l('第 1 步：核對候梯位置', 'Step 1: check the waiting point'),
              ),
              busyAllowed: true,
            );
            expect(draft.segmentCount, 1);
            expect(draft.incomingId, isNot(before));
            expect(draft.lifts, isEmpty);
            await h.enter(h.l('升降機組別', 'Lift group'), 'A');
            await h.press(
              h.l('確認候梯位置', large ? 'Confirm wait' : 'Confirm waiting point'),
            );
            await h.wait(
              find.textContaining(
                h.l('第 2 步：轉換樓層', 'Step 2: travel in the lift'),
              ),
            );
            final saved = await h.persisted();
            expect(saved.snapshot.map!.lifts.values.single.exitId, isNull);
            expect(saved.snapshot.pendingLiftWaitId, isNotNull);
            expect(h.stops, greaterThan(0));
            await h.expectNoPublished();
            await captureG15(t, 'g75-lift-unpaired-$suffix');
            expect(t.takeException(), isNull);
          } finally {
            ax.dispose();
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets(
    'explicit save-and-leave reopens the same authenticated draft instead of publishing',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        await h.begin();
        await h.startPoint();
        final before = await h.persisted();
        await h.press('暫存及離開');
        await h.press('保留錄路進度並離開');
        await h.wait(find.text('繼續智能錄路草稿：${h.mapName}'));
        final after = await h.persisted();
        expect(after.entry.draftId, before.entry.draftId);
        expect(
          after.snapshot.map!.starts.keys,
          before.snapshot.map!.starts.keys,
        );
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'six task entry descriptions preserve all legitimate companion operations',
    (t) async {
      final s = AppSettings.memory();
      addTearDown(s.dispose);
      final labels = <String>[];
      void mark(String value) => labels.add(value);
      await t.pumpWidget(
        MaterialApp(
          home: RouteManagementPage(
            settings: s,
            loadDrafts: () async => (indoor: 1, outdoor: 1),
            onRecordOutdoor: () => mark('out'),
            onRecordIndoor: () => mark('in'),
            onManageOutdoor: () => mark('manage-out'),
            onManageMall: () => mark('manage-in'),
            onManageFloorLift: () => mark('lift'),
            onOutdoorDrafts: () => mark('draft-out'),
            onIndoorDrafts: () => mark('draft-in'),
            onAddDestination: () => mark('extend'),
            onCheckMall: () => mark('check'),
            onUpdateMall: () => mark('update'),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final desc in [
        '第一次記錄一條戶外或商場路線。',
        '由已錄商場加入新店或其他目的地。',
        '接續已保存嘅未完成錄製。',
        '處理封路、搬舖或者缺少嘅路段。',
        '核對去程同回程，準備實地試行。',
        '管理樓層、升降機、草稿同已錄路網。',
      ]) {
        expect(find.text(desc), findsOneWidget);
      }
      await t.ensureVisible(find.text('進階管理'));
      await t.tap(find.text('進階管理'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('樓層及升降機管理'));
      await t.tap(find.text('樓層及升降機管理'));
      expect(labels, ['lift']);
    },
  );

  testWidgets(
    'real saved mall review opens the existing trip selection only after explicit trial tap',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        final f = MallFork();
        final saved = (await t.runAsync(
          () => h.store.saveRecording(f.recording),
        ))!;
        await t.pumpWidget(
          MaterialApp(
            home: MallPage(
              settings: h.settings,
              management: true,
              companionTask: MallCompanionTask.check,
              openStore: () async => h.store,
              openJournal: () async => h.journal,
            ),
          ),
        );
        await h.press(saved.map.name);
        await h.wait(find.byType(MallTopologyPage));
        final panel = find.byKey(const ValueKey('mall-health-review'));
        await t.ensureVisible(panel);
        await t.tap(panel);
        await t.pumpAndSettle();
        final btn = find.text('試行已錄路線');
        await t.ensureVisible(btn);
        await t.pumpAndSettle();
        expect(btn.hitTestable(), findsOneWidget);
        expect(h.leases, 0);
        await t.tap(btn);
        await h.wait(find.text('搜尋店名、別名或舖號'));
        expect(h.leases, 0);
        expect(
          (await t.runAsync(h.store.list))!.single.activeVersion,
          saved.version,
        );
        expect(h.cloud, isEmpty);
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
