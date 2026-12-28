import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'mall_page_test.dart' show field;
import 'support/g60_guided_fixture.dart';
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'interruption during an endpoint form: typed words return only after recapturing same passage, no stale endpoint or duplicate map',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'D1 isolated mall');
      await h.setup();
      try {
        await h.begin();
        await h.startPoint();
        await h.press('直行');
        await h.press('拍攝到達前嘅畫面');
        await h.press('拍攝固定位置／分叉');
        await h.enter('位置名稱', 'Named companion junction');
        final shots = h.sequence;
        h.native.sendEvent('paused');
        await h.wait(find.text('相機已暫停。'));
        await h.press('確認記低');
        await h.wait(find.textContaining('今次未記低終點'));
        await h.expectNoPublished();
        final draft = (await h.persisted()).snapshot;
        expect(draft.map!.segments, isEmpty);
        expect(
          draft.map!.nodes.values.where(
            (n) => n.name == 'Named companion junction',
          ),
          isEmpty,
        );
        await h.press('開啟錄路相機');
        await h.press('到達已錄位置後繼續');
        await h.press('南門，拍攝方向右邊');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.press('直行');
        await h.press('拍攝到達前嘅畫面');
        await h.press('拍攝固定位置／分叉');
        await h.wait(field('位置名稱'));
        expect(h.sequence, greaterThan(shots));
        expect(
          t.widget<TextField>(field('位置名稱')).controller!.text,
          'Named companion junction',
        );
        expect(find.textContaining('已帶回上次輸入的文字'), findsOneWidget);
        await captureG15(t, 'g64-d1-mall-restored-text');
        await h.press('確認記低');
        await h.wait(find.text('已記低 Named companion junction'));
        final committed = (await h.persisted()).snapshot;
        expect(committed.map!.segments, hasLength(1));
        await h.expectNoPublished();
        await h.keepAndLeave();
        await h.close();
        await h.reopen();
        await h.showManagement();
        await h.press('繼續智能錄路草稿：D1 isolated mall');
        await h.wait(find.text('開啟錄路相機'));
        final reopened = t
            .widget<MallRecordPage>(find.byType(MallRecordPage))
            .recording;
        expect(reopened.incomingId, isNull);
        expect(reopened.direction, isNull);
        expect(reopened.hasApproach, false);
        await h.expectNoPublished();
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
