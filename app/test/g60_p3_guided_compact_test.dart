import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';
import 'support/g75_guided_control_bounds.dart';

void main() {
  for (final (english, realLayout) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    final extra = realLayout ? ' real font and AX' : '';
    testWidgets(
      'P3 guided live status and door choices stay fixed at 320x568 2x with long floor ($english)$extra',
      (t) async {
        final h = G60GuidedHost(
          t,
          english: english,
          compact: true,
          mapName: 'P3 compact synthetic',
        );
        await h.setup();
        // Give the companion's typed setup/dialogs normal-size viewport while
        // retaining the exact 2x text. Test the actual recording dock at 320x568.
        try {
          await h.showManagement(measureRealLayout: realLayout);
          t.view.physicalSize = const Size(430, 932);
          await t.pumpAndSettle();
          await h.press(h.l('開始智能錄路', 'Start guided recording'));
          await h.enter(h.l('商場名稱', 'Mall name'), h.mapName);
          final floor = english
              ? List.filled(10, 'Long floor ').join().trim()
              : List.filled(25, '實際樓層').join();
          await h.enter(h.l('樓層名稱', 'Floor name'), floor);
          await h.press(h.l('開始錄製', 'Start recording'));
          await h.wait(find.byType(MallRecordPage));
          await h.startPoint();
          t.view.physicalSize = const Size(320, 568);
          await t.pumpAndSettle();
          final semantics = t.ensureSemantics();
          try {
            await h.press(h.l('直行', 'Straight'));
            h.alternate = true;
            final count = find.byKey(const ValueKey('guided-candidate-count'));
            await h.wait(count);
            await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
            final countText = find.descendant(
              of: count,
              matching: find.byType(Text),
            );
            expect(countText, findsOneWidget);
            final text = t.widget<Text>(countText);
            final preview = find.byKey(const ValueKey('mall-record-preview'));
            expect(preview, findsOneWidget);
            expect(t.getSize(preview).height, greaterThanOrEqualTo(64));
            expect(
              t.getRect(preview).bottom,
              lessThanOrEqualTo(t.getRect(count).top),
            );
            expect(text.data, startsWith(h.l('已暫存 2 張', '2 photos held')));
            expect(text.maxLines, 2);
            expect(text.overflow, TextOverflow.ellipsis);
            expect(text.semanticsLabel, contains(floor));
            expect(text.semanticsLabel, contains(h.l('相片未儲存', 'not saved')));
            final visible = Offset.zero & const Size(320, 568);
            expect(visible.contains(t.getRect(count).topLeft), isTrue);
            expect(t.getRect(count).bottom, lessThanOrEqualTo(568));
            final stop = find.bySemanticsLabel(
              h.l('停止取景，揀沿路相片', 'Stop capture and choose route photos'),
            );
            final manual = find.bySemanticsLabel(
              h.l('拍攝到達前嘅畫面', 'Photograph the view before arrival'),
            );
            expect(stop.hitTestable(), findsOneWidget);
            expect(manual.hitTestable(), findsOneWidget);
            if (realLayout) {
              final note = find.text(h.l('保持手機向前。', 'Phone forward.'));
              expect(note.hitTestable(), findsOneWidget);
              expect(
                find.bySemanticsLabel(
                  h.l('保持手機向前。', 'Keep the phone facing forward.'),
                ),
                findsOneWidget,
              );
              expect(
                t.getRect(note).top,
                greaterThanOrEqualTo(t.getRect(preview).bottom),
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
              debugPrint(
                'G75_FIXED_WALKING_INSTRUCTION ${h.l('保持手機向前。', 'Phone forward.')} rect=${t.getRect(note)}',
              );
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
            Finder buttonFor(Finder label) => find.ancestor(
              of: label,
              matching: find.byWidgetPredicate(
                (w) => w is FilledButton || w is OutlinedButton,
              ),
              matchRoot: true,
            );
            expect(t.getSize(buttonFor(stop)).height, greaterThanOrEqualTo(48));
            expect(
              t.getSize(buttonFor(manual)).height,
              greaterThanOrEqualTo(48),
            );
            expect(t.takeException(), isNull);
            await captureG15(
              t,
              'g60-p3-guided-compact-count-${english ? 'en' : 'zh'}${realLayout ? '-actual' : ''}',
            );
            h.alternate = false;
            if (realLayout) {
              final action = find.semantics.byPredicate((n) {
                final d = n.getSemanticsData();
                return d.label ==
                        h.l('拍攝到達前嘅畫面', 'Photograph the view before arrival') &&
                    d.hasAction(ui.SemanticsAction.tap);
              });
              expect(action, findsOneWidget);
              t.semantics.performAction(action, ui.SemanticsAction.tap);
            } else {
              await t.tap(manual);
            }
            await t.pump(const Duration(milliseconds: 350));
            final door = find.bySemanticsLabel(
              h.l('拍攝目的地店門', 'Capture destination entrance'),
            );
            await h.wait(door);
            expect(door.hitTestable(), findsOneWidget);
            h.ocr = ['測試店'];
            await t.tap(door);
            await t.pump(const Duration(milliseconds: 350));
            t.view.physicalSize = const Size(430, 932);
            await t.pump(const Duration(milliseconds: 350));
            await h.wait(
              find.text(h.l('確認目的地資料', 'Confirm destination details')),
            );
            await h.enter(h.l('目的地名稱', 'Destination name'), '測試店');
            await h.press(h.l('右邊', 'on your right'));
            await h.press(h.l('確認目的地', 'Confirm destination'));
            await h.wait(
              find.text(h.l('已記錄目的地：測試店', 'Destination recorded: 測試店')),
            );
            t.view.physicalSize = const Size(320, 568);
            await t.pumpAndSettle();
            final known = find.bySemanticsLabel(
              h.l('到達已錄位置後繼續', 'Continue after reaching a recorded position'),
            );
            final finish = find.bySemanticsLabel(
              h.l('完成錄製，檢查路線', 'Finish recording and review route'),
            );
            final fromHere = find.bySemanticsLabel(
              h.l('由目前位置繼續錄路', 'Continue recording from here'),
            );
            expect(known.hitTestable(), findsOneWidget);
            expect(finish.hitTestable(), findsOneWidget);
            expect(fromHere.hitTestable(), findsOneWidget);
            expect(
              t.getSize(buttonFor(known)).height,
              greaterThanOrEqualTo(48),
            );
            expect(t.takeException(), isNull);
            await captureG15(
              t,
              'g60-p3-guided-compact-door-${english ? 'en' : 'zh'}${realLayout ? '-actual' : ''}',
            );
            await h.expectNoPublished();
          } finally {
            semantics.dispose();
          }
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
