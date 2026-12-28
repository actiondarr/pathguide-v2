import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'g60_p4_companion_journey_test.dart' show Journey;
import 'g60_p3_guided_extension_test.dart' show disk;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';
import 'support/g75_guided_control_bounds.dart';

/// Use the production Flutter semantics action for every button in the reader
/// configuration. There is no pointer fallback if an accessibility tap is
/// missing. The fixture injects sensor/photos and text as a virtual keyboard;
/// this is not a real iOS VoiceOver test.
class _ControlJourney extends Journey {
  _ControlJourney(super.h, this.reader) : super(typeAll: true);
  final bool reader;
  int axTaps = 0;
  @override
  Future<void> press(String zh, String en) async {
    if (!reader) return super.press(zh, en);
    final controlHit = await control(zh, en);
    var node = t.getSemantics(controlHit.finder);
    if (!node.getSemanticsData().hasAction(ui.SemanticsAction.tap)) {
      // Some widgets (notably the regular-size companion entry) deliberately
      // exclude the visual child from semantics. Use its actual, independently
      // labelled outer node; never deliver a pointer tap as accessibility.
      final label = l(zh, en);
      final wrapper = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label == label &&
            w.properties.onTap != null,
      );
      final named = find.semantics.byPredicate((candidate) {
        final data = candidate.getSemanticsData();
        return data.hasAction(ui.SemanticsAction.tap) &&
            (data.label == label ||
                data.label.split('\n').contains(label) ||
                data.tooltip == label);
      });
      if (named.evaluate().isEmpty) {
        // The original four failures were partially visible pointer targets
        // outside the traversable semantics viewport. Scroll by the actual
        // accessibility action, not ensureVisible or a coordinate fallback.
        expect(wrapper, findsOneWidget);
        final scrollable = find
            .ancestor(of: wrapper, matching: find.byType(Scrollable))
            .first;
        final position = t.state<ScrollableState>(scrollable).position;
        final viewport = t.getRect(scrollable);
        final beforeSettle = position.pixels, beforeRect = t.getRect(wrapper);
        await t.pumpAndSettle();
        debugPrint(
          'G75_AX_SETTLED $label pixels=$beforeSettle->${position.pixels} rect=$beforeRect->${t.getRect(wrapper)} viewport=$viewport max=${position.maxScrollExtent} named=${named.evaluate().length}',
        );
        for (var n = 0; n < 10 && named.evaluate().isEmpty; n++) {
          final oldPixels = position.pixels, rect = t.getRect(wrapper);
          final action = rect.center.dy < viewport.top
              ? ui.SemanticsAction.scrollDown
              : ui.SemanticsAction.scrollUp;
          final scroll = find.semantics.byPredicate(
            (candidate) => candidate.getSemanticsData().hasAction(action),
          );
          expect(
            scroll,
            findsOneWidget,
            reason: 'Real scrollable semantics for $label',
          );
          t.semantics.performAction(scroll, action);
          await t.pumpAndSettle();
          expect(
            position.pixels,
            isNot(oldPixels),
            reason: 'Semantic scroll must move actual scroll position',
          );
          debugPrint(
            'G75_AX_SCROLL $label pixels=$oldPixels->${position.pixels} rect=$rect->${t.getRect(wrapper)} viewport=$viewport',
          );
        }
      }
      expect(
        named,
        findsOneWidget,
        reason: 'Exactly one actual accessible action for $label',
      );
      node = named.evaluate().single;
      debugPrint('G75_AX_OUTER_SEMANTICS $label node=${node.id} tap=true');
    }
    final data = node.getSemanticsData();
    expect(data.hasAction(ui.SemanticsAction.tap), isTrue, reason: l(zh, en));
    expect(
      data.label.isNotEmpty || data.tooltip.isNotEmpty,
      isTrue,
      reason: l(zh, en),
    );
    final target = find.semantics.byPredicate((n) => n.id == node.id);
    expect(target, findsOneWidget);
    if (zh == '儲存路線') {
      await t.runAsync(() async {
        t.semantics.performAction(target, ui.SemanticsAction.tap);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
    } else {
      t.semantics.performAction(target, ui.SemanticsAction.tap);
    }
    debugPrint('G75_AX_TAP ${l(zh, en)}');
    axTaps++;
    h.taps++;
    await t.pump(const Duration(milliseconds: 350));
  }
}

void main() {
  for (final size in [const Size(430, 932), const Size(320, 568)]) {
    for (final scale in [1.0, 2.0]) {
      for (final en in [false, true]) {
        for (final reader in [false, true]) {
          final suffix =
              '${size.width.toInt()}x${size.height.toInt()}-${scale.toInt()}x-${en ? 'en' : 'zh'}-${reader ? 'ax' : 'touch'}';
          testWidgets('G75 companion full control matrix $suffix', (t) async {
            t.platformDispatcher.accessibilityFeaturesTestValue =
                FakeAccessibilityFeatures(
                  accessibleNavigation: reader,
                  supportsAnnounce: reader,
                );
            addTearDown(
              t.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
            final h = G60GuidedHost(
              t,
              english: en,
              compact: scale == 2,
              smallNormal: size.width == 320 && scale == 1,
            );
            await h.setup();
            final j = _ControlJourney(h, reader);
            final handle = t.ensureSemantics();
            Future<void> shot(String step) =>
                captureG15(t, 'g75-$suffix-$step');
            Future<void> visible(String zh, String eng) async {
              final target = find.textContaining(h.l(zh, eng));
              await h.wait(target, busyAllowed: true);
              await t.ensureVisible(target);
              await t.pump();
              expect(
                target.hitTestable(),
                findsOneWidget,
                reason: 'instruction: ${h.l(zh, eng)}',
              );
            }

            try {
              final outdoor = (await t.runAsync(
                () async => OutdoorRouteStore(
                  await EncryptedRouteStore.open(
                    root: h.root,
                    vault: h.vault,
                    outdoor: true,
                  ),
                ),
              ))!;
              final theme = await g15CaptureTheme(t, measureRealLayout: true);
              t.view.devicePixelRatio = 1;
              t.view.physicalSize = size;
              addTearDown(t.view.reset);
              await t.pumpWidget(
                MaterialApp(
                  theme: theme,
                  debugShowCheckedModeBanner: false,
                  builder: (c, child) => MediaQuery(
                    data: MediaQuery.of(c).copyWith(
                      textScaler: TextScaler.linear(scale),
                      accessibleNavigation: reader,
                    ),
                    child: AppLanguageScope(
                      language: h.settings.language,
                      child: child!,
                    ),
                  ),
                  home: AppShell(
                    settings: h.settings,
                    navigationMallStore: () async => h.store,
                    recordingMallJournal: () async => h.journal,
                    openOutdoorStore: () async => outdoor,
                    recordingPreview: (_) =>
                        Image.memory(h.grid, fit: BoxFit.cover),
                  ),
                ),
              );
              await j.press('路線導航', 'Walking navigation');
              if (find
                  .text(h.l('開始前', 'Before you start'))
                  .evaluate()
                  .isNotEmpty) {
                await j.press('開始', 'Start');
              }
              await j.press('錄路及管理（同行者）', 'Record & manage routes (companion)');
              await shot('01-task-hub');
              await j.press('錄製新路線', 'Record a new route');
              await j.press('錄製商場路線', 'Record a mall route');
              await j.enter('商場名稱', 'Mall name', h.mapName);
              await j.enter('樓層名稱', 'Floor name', '地下');
              await j.press('開始錄製', 'Start recording');
              await visible('面向商場入面', 'face into the mall');
              await shot('02-start');
              await j.start('南門');
              final persisted = await h.persisted();
              final firstDraft = persisted.entry.draftId;
              await j.press('直行', 'Straight');
              h.alternate = true;
              await h.wait(
                find.textContaining(h.l('已暫存 2 張', '2 photos held')),
              );
              // Assert the fixed controls in their initial position, before
              // the generic test helper scrolls any action into view.
              if (size.width == 320) {
                for (final (zh, en) in [
                  ('已到分叉或固定地標', 'At the junction or landmark'),
                  ('已到店門', 'At the shop entrance'),
                  ('已到升降機', 'At the lift waiting point'),
                  ('停止取景，揀沿路相片', 'Stop capture and choose route photos'),
                  ('拍攝到達前嘅畫面', 'Photograph the view before arrival'),
                ]) {
                  expectFullyVisibleGuidedControl(t, h.l(zh, en));
                }
              }
              final shortInstruction = size.width < 360 && scale > 1;
              await visible(
                '保持手機向前',
                shortInstruction
                    ? 'Phone forward.'
                    : 'Keep the phone facing forward',
              );
              if (shortInstruction) {
                final note = find.text(h.l('保持手機向前。', 'Phone forward.'));
                expect(
                  find.bySemanticsLabel(
                    h.l('保持手機向前。', 'Keep the phone facing forward.'),
                  ),
                  findsOneWidget,
                );
                expect(
                  t.getRect(note).bottom,
                  lessThanOrEqualTo(
                    t
                        .getRect(
                          find.byKey(const ValueKey('mall-record-action-dock')),
                        )
                        .top,
                  ),
                );
              }
              for (final control in [
                ('已到分叉或固定地標', 'At the junction or landmark'),
                ('已到店門', 'At the shop entrance'),
                ('已到升降機', 'At the lift waiting point'),
                ('拍攝到達前嘅畫面', 'Photograph the view before arrival'),
              ]) {
                final hit = await j.control(control.$1, control.$2);
                expect(hit.finder.hitTestable(at: hit.at), findsOneWidget);
                if (reader) {
                  expect(
                    t
                        .getSemantics(hit.finder)
                        .getSemanticsData()
                        .hasAction(ui.SemanticsAction.tap),
                    isTrue,
                  );
                }
              }
              final walking = await j.control(
                '已到升降機',
                'At the lift waiting point',
              );
              await t.ensureVisible(walking.finder);
              await t.pump();
              await shot('03-walking-controls');
              await j.press('已到升降機', 'At the lift waiting point');
              await visible(
                '沿路參照只用嚟核對行程進度',
                'Earlier photos check passage progress only',
              );
              await shot('04-candidate-roles');
              h.ocr = ['A候梯'];
              h.alternate = false;
              await j.press('使用所選相片', 'Use selected photos');
              await j.enter('位置名稱', 'Position name', 'A候梯');
              await j.press('確認記低', 'Confirm and record');
              await j.control('確認候梯位置', 'Confirm waiting point');
              await shot('05-wait-confirm');
              await j.lift('A組', 'L1', 'A出口', waitingDialogOpen: true);
              expect((await h.persisted()).entry.draftId, firstDraft);
              await shot('06-paired-exit');
              await j.press('直行', 'Straight');
              h.alternate = true;
              await h.wait(
                find.textContaining(h.l('已暫存 2 張', '2 photos held')),
              );
              await j.press('已到店門', 'At the shop entrance');
              await visible(
                '只揀行近呢個店門之前嘅相',
                'Choose a photo taken before you reached this shop door',
              );
              h.ocr = ['茶店'];
              h.alternate = false;
              await j.press('使用所選相片', 'Use selected photos');
              await j.enter('目的地名稱', 'Destination name', '茶店');
              await j.press(
                '確認目的地，入口：右邊',
                'Confirm destination, entrance: on your right',
              );
              await h.wait(
                find.text(h.l('已記錄目的地：茶店', 'Destination recorded: 茶店')),
              );
              await shot('07-shop-confirmed');
              await j.press('完成錄製，檢查路線', 'Finish recording and review route');
              await h.wait(find.byType(MallTopologyPage));
              final review = t.widget<MallTopologyPage>(
                find.byType(MallTopologyPage),
              );
              expect(review.unsaved, isTrue);
              expect(review.canSave, isTrue);
              final save = find.byKey(const ValueKey('mall-topology-save-map'));
              final back = find.byKey(
                const ValueKey('mall-topology-return-review'),
              );
              final saveRect = t.getRect(save), backRect = t.getRect(back);
              for (final action in [save, back]) {
                expect(action.hitTestable(), findsOneWidget);
                expect(t.getSize(action).height, greaterThanOrEqualTo(48));
                expect(
                  t
                      .getSemantics(action)
                      .getSemanticsData()
                      .hasAction(ui.SemanticsAction.tap),
                  isTrue,
                );
              }
              // The new summary offers the same read-only health review in
              // a direct action, without scrolling to an unbuilt old panel.
              await j.press('查看未完成部分', 'Review unfinished recordings');
              await h.wait(find.byType(AlertDialog));
              final health = find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byKey(const ValueKey('mall-health-review')),
              );
              expect(health, findsOneWidget);
              expect(
                find.textContaining(
                  h.l('已核對回程：0/1', 'Return data checked: 0/1'),
                ),
                findsOneWidget,
              );
              expect(
                find.textContaining(
                  h.l('已試行：未有實地試行證據', 'Field walk: no field-walk evidence'),
                ),
                findsOneWidget,
              );
              expect(
                find.text(h.l('試行已錄路線', 'Walk-test a recorded route')),
                findsNothing,
              );
              await visible('已核對去程：', 'Outbound data checked:');
              await shot('08-draft-health');
              await j.press('返回', 'Back');
              await t.pumpAndSettle();
              expect(find.byType(AlertDialog), findsNothing);
              expect(find.byType(MallTopologyPage), findsOneWidget);
              expect(t.getRect(save), saveRect);
              expect(t.getRect(back), backRect);
              expect(save.hitTestable(), findsOneWidget);
              expect(back.hitTestable(), findsOneWidget);
              await h.expectNoPublished();
              await j.press('儲存路線', 'Save route');
              for (
                var i = 0;
                i < 1200 && find.byType(MallRecordPage).evaluate().isNotEmpty;
                i++
              ) {
                await t.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 2)),
                );
                await t.pump(const Duration(milliseconds: 16));
              }
              expect(find.byType(MallRecordPage), findsNothing);
              final receipt = find.byKey(
                const ValueKey('mall-after-publication'),
              );
              await h.wait(receipt);
              final title = find.descendant(
                of: receipt,
                matching: find.text(
                  h.l(
                    '已儲存「${h.mapName}」：下一步',
                    '“${h.mapName}” saved: next steps',
                  ),
                ),
              );
              expect(title, findsOneWidget);
              final list = await disk(t, h.store.list);
              expect(list, hasLength(1));
              final saved = await disk(
                t,
                () => h.store.readCurrent(list.single.id),
              );
              expect(saved.map.id, persisted.snapshot.mapId);
              expect(saved.version, 1);
              expect(saved.revision, 1);
              expect(list.single.versions, [1]);
              expect(await disk(t, () => h.store.isCurrent(saved)), isTrue);
              expect(saved.map.floors, hasLength(2));
              expect(saved.map.shops, hasLength(1));
              expect(saved.map.lifts.values.single.exitId, isNotNull);
              expect(await disk(t, h.journal.list), isEmpty);
              expect(h.cloud, isEmpty);
              expect(t.takeException(), isNull);
              expect(j.axTaps, reader ? h.taps : 0);
              debugPrint(
                'G75_COMPANION_MATRIX $suffix controlTaps=${h.taps} ax=${j.axTaps} input=${h.inputs} cloud=0',
              );
            } finally {
              handle.dispose();
              j.preview.dispose();
              await h.close();
            }
          }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
        }
      }
    }
  }
}
