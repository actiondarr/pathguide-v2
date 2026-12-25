import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_candidate_recording.dart';
import 'package:pathguide/mall/mall_topology_page.dart';

import 'support/g60_guided_fixture.dart';

void main() {
  test('Q6 recommendation preserves mandatory endpoint capacity and ordered earlier views', () {
    expect(recommendedMallCandidateIndices(0, 2), isNull);
    expect(recommendedMallCandidateIndices(1, 2)!.earlier, isEmpty);
    expect(recommendedMallCandidateIndices(2, 2)!.earlier, [0]);
    expect(recommendedMallCandidateIndices(8, 2)!.earlier, [0, 3]);
    expect(recommendedMallCandidateIndices(8, 1)!.earlier, [0]);
    expect(recommendedMallCandidateIndices(8, 0)!.earlier, isEmpty);
    expect(recommendedMallCandidateIndices(8, 0)!.approach, 7);
  });

  testWidgets(
    'Q1 explicit setup requests one lease, denial blocks capture, retry is explicit',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'Q1 permission fixture');
      await h.setup();
      try {
        await h.showManagement();
        await h.press('開始智能錄路');
        await h.enter('商場名稱', h.mapName);
        await h.enter('樓層名稱', '地下');
        expect(h.leases, 0);
        await h.press('取消');
        expect(h.leases, 0);
        await h.press('開始智能錄路');
        await h.enter('商場名稱', h.mapName);
        await h.enter('樓層名稱', '地下');
        h.native.startStatus = 'permission';
        await h.press('開始錄製');
        await h.wait(find.byType(MallRecordPage));
        await h.wait(find.text('請喺系統設定允許領路通使用相機。'));
        expect(h.leases, 1);
        expect(find.text('記錄起點'), findsNothing);
        expect(h.sequence, 0);
        expect((await h.persisted()).snapshot.map, isNull);
        await h.expectNoPublished();
        h.native.startStatus = 'running';
        await h.press('開啟錄路相機');
        await h.wait(find.text('記錄起點'));
        expect(h.leases, 2);
        expect(h.sequence, 0);
        await h.keepAndLeave();
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  for (final named in [false, true]) {
    testWidgets(
      'Q4/Q5 door side required and pending sign keeps prior review (named=$named)',
      (t) async {
        final h = G60GuidedHost(t, mapName: 'Q5 sign fixture');
        await h.setup();
        try {
          await h.begin();
          await h.startPoint();
          h.ocr = ['商店招牌'];
          await h.press('更多操作');
          await h.press('拍沿路店招');
          await h.wait(find.text('店名'));
          await h.press(named ? '採用店名' : '稍後覆核');
          await h.press('直行');
          await h.press('拍攝接近相片');
          h.ocr = ['測試店'];
          await h.press('拍攝目的地店門');
          await h.enter('目的地名稱', '測試店');
          expect(find.text('左邊'), findsOneWidget);
          expect(find.text('右邊'), findsOneWidget);
          expect(find.text('正前方'), findsOneWidget);
          await h.press('確認目的地');
          await h.wait(find.text('請揀入口一側'));
          expect((await h.persisted()).snapshot.map!.shops, isEmpty);
          await h.press('正前方');
          await h.press('確認目的地');
          await h.wait(find.text('已記錄目的地：測試店'));
          await h.press('完成本次錄製，覆核未儲存路網');
          await h.wait(find.byType(MallTopologyPage));
          expect(
            t.widget<MallTopologyPage>(find.byType(MallTopologyPage)).canSave,
            isFalse,
          );
          expect(
            find.byKey(const ValueKey('mall-topology-save-map')),
            findsNothing,
          );
          await h.expectNoPublished();
          await h.press('返回錄路覆核');
          await h.wait(find.text('儲存路網'));
          final save = find.ancestor(
            of: find.text('儲存路網'),
            matching: find.byType(FilledButton),
          );
          expect(t.widget<FilledButton>(save).onPressed == null, !named);
          // Explicitly skip the pending sign and inspect the exact graph again.
          await h.press('略過店招');
          await h.press('覆核完整路網（未儲存）');
          await h.wait(find.byType(MallTopologyPage));
          expect(
            t.widget<MallTopologyPage>(find.byType(MallTopologyPage)).canSave,
            isTrue,
          );
          await h.expectNoPublished();
          await h.press('返回錄路覆核');
          await t.pumpAndSettle();
          expect(find.byType(MallTopologyPage), findsNothing);
          await h.keepAndLeave();
          await h.expectNoPublished();
          expect(t.takeException(), isNull);
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
