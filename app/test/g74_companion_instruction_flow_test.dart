import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

void main() {
  testWidgets(
    'No usable photo: keep both arrival actions fixed and disabled, then verify a junction from the actual recorded origin',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        await h.begin();
        await h.startPoint();
        final normal = h.native.changeCapture!;
        h.native.changeCapture = (reply) => {
          ...normal(reply),
          'status': 'no_frame',
        };
        await h.press('直行');
        await h.wait(find.textContaining('已暫存 0 張'));
        final arrival = find.widgetWithText(FilledButton, '已到分叉或固定地標');
        final door = find.widgetWithText(FilledButton, '已到店門');
        expect(t.widget<FilledButton>(arrival).onPressed, isNull);
        expect(t.widget<FilledButton>(door).onPressed, isNull);
        final manual = find.text('拍攝到達前嘅畫面');
        final before = t.getTopLeft(manual);
        final draft = t
            .widget<MallRecordPage>(find.byType(MallRecordPage))
            .recording;
        expect(draft.segmentCount, 0);
        h.native.changeCapture = normal;
        h.alternate = true;
        await h.wait(find.textContaining('已暫存 2 張'));
        expect(t.getTopLeft(manual), before);
        expect(t.widget<FilledButton>(arrival).onPressed, isNotNull);
        await h.press('已到分叉或固定地標');
        await h.wait(find.text('揀沿路相片'));
        expect(find.textContaining('由上一個位置行近呢個分叉'), findsOneWidget);
        h.ocr = ['近升降機分叉'];
        await h.press('使用所選相片');
        await h.wait(find.text('確認分叉'));
        expect(find.textContaining('由「南門」行到呢個分叉'), findsOneWidget);
        await h.press('取消');
        expect(draft.segmentCount, 0);
        await h.expectNoPublished();
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  for (final en in [false, true]) {
    for (final large in [false, true]) {
      testWidgets(
        'First companion: instructions, fixed arrival controls, separate evidence and unsaved route ($en/$large)',
        (t) async {
          final h = G60GuidedHost(t, english: en, compact: large);
          await h.setup();
          final ax = t.ensureSemantics();
          final suffix = '${en ? "en" : "zh"}-${large ? "2x" : "1x"}';
          Future<void> shot(String step) =>
              captureG15(t, 'g74-companion-$step-$suffix');
          Finder label(String zh, String eng) =>
              find.bySemanticsLabel(h.l(zh, eng));
          Future<void> visibleInstruction(
            String zh,
            String eng,
            String step,
          ) async {
            final note = find.textContaining(h.l(zh, eng));
            expect(note, findsOneWidget);
            await t.ensureVisible(note);
            await t.pump();
            await shot(step);
            expect(
              note.hitTestable(),
              findsOneWidget,
              reason: 'instruction rectangle: ${t.getRect(note)}',
            );
          }

          try {
            await h.begin();
            await visibleInstruction(
              '面向商場入面',
              'face into the mall',
              '01-start',
            );
            await h.press(h.l('記錄起點', 'Record starting point'));
            await h.wait(find.text(h.l('確認起點', 'Confirm starting point')));
            await visibleInstruction(
              '核對樓層：地下',
              'Check the floor: 地下',
              '02-confirm',
            );
            await h.enter(h.l('起點名稱', 'Start name'), '南門');
            await h.press(h.l('右', 'Right'));
            await h.press(h.l('確認記低', 'Confirm and record'));
            await h.wait(find.text(h.l('已記低 南門', 'Recorded 南門')));
            await h.press(h.l('直行', 'Straight'));
            h.alternate = true;
            await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
            await visibleInstruction(
              '保持手機向前',
              large ? 'Phone forward.' : 'Keep the phone facing forward',
              '03-walking',
            );
            if (large) {
              expect(
                label('保持手機向前。', 'Keep the phone facing forward.'),
                findsOneWidget,
              );
            }
            final landmark = label('已到分叉或固定地標', 'At the junction or landmark');
            final shop = label('已到店門', 'At the shop entrance');
            final manual = label(
              '拍攝到達前嘅畫面',
              'Photograph the view before arrival',
            );
            expect(landmark.hitTestable(), findsOneWidget);
            expect(shop.hitTestable(), findsOneWidget);
            expect(t.getRect(landmark).top, lessThan(t.getRect(manual).top));
            expect(t.getRect(shop).top, lessThan(t.getRect(manual).top));
            final draft = t
                .widget<MallRecordPage>(find.byType(MallRecordPage))
                .recording;
            expect(draft.segmentCount, 0);
            await t.tap(shop);
            await h.wait(
              find.text(
                h.l('揀沿路相片', large ? 'Choose photos' : 'Choose route photos'),
              ),
            );
            await visibleInstruction(
              '只揀行近呢個店門之前嘅相',
              'Choose a photo taken before you reached this shop door',
              '04-select',
            );
            expect(draft.segmentCount, 0);
            h.ocr = ['茶店'];
            h.alternate = false;
            await h.press(
              h.l('使用所選相片', large ? 'Use photos' : 'Use selected photos'),
            );
            await h.wait(
              find.text(h.l('確認目的地資料', 'Confirm destination details')),
            );
            expect(draft.segmentCount, 0);
            final side = find.bySemanticsLabel(
              h.l(
                '確認目的地，入口：右邊',
                'Confirm destination, entrance: on your right',
              ),
            );
            await t.ensureVisible(side);
            await t.pump();
            await t.tap(side);
            await h.wait(
              find.text(h.l('已記錄目的地：茶店', 'Destination recorded: 茶店')),
            );
            await visibleInstruction(
              '可以加另一間店',
              'Add another shop',
              '05-after-shop',
            );
            expect(draft.shopCount, 1);
            expect(draft.segmentCount, 1);
            await h.expectNoPublished();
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
}
