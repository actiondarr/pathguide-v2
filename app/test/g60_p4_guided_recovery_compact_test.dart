import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g60_guided_fixture.dart';

void main() {
  testWidgets(
    'P4 compact guided recovery modals keep, cancel and discard only the actual synthetic draft',
    (t) async {
      final h = G60GuidedHost(
        t,
        english: true,
        compact: true,
        mapName: 'Compact recovery test mall',
      );
      await h.setup();
      final j = Journey(h, typeAll: false);
      final semantics = t.ensureSemantics();
      try {
        await h.showManagement();
        await j.press('開始智能錄路', 'Start guided recording');
        await j.enter('商場名稱', 'Mall name', h.mapName);
        await j.enter('樓層名稱', 'Floor name', 'Ground');
        await j.press('開始錄製', 'Start recording');
        await h.wait(find.byType(MallRecordPage));
        await j.start('South gate');
        await j.approach('直行', 'Straight');
        await j.fork('Lift lobby');
        await j.press('記錄升降機候梯點', 'Record lift waiting point');
        await j.enter('升降機組別', 'Lift group', 'A');
        await j.press('確認候梯位置', 'Confirm waiting point');
        await j.control('確認已到達另一樓層', 'Confirm arrival on another floor');
        final pending = await h.persisted();
        expect(pending.snapshot.pendingLiftWaitId, isNotNull);
        await j.press('取消升降機接駁', 'Cancel lift connection');
        await j.control('繼續接駁', 'Keep pairing');
        await j.control('保留候梯位置並取消', 'Keep waiting point and cancel');
        expect(t.takeException(), isNull);
        await j.press('繼續接駁', 'Keep pairing');
        await j.control('確認已到達另一樓層', 'Confirm arrival on another floor');
        expect((await h.persisted()).entry.revision, pending.entry.revision);
        await j.press('取消升降機接駁', 'Cancel lift connection');
        await j.press('保留候梯位置並取消', 'Keep waiting point and cancel');
        await j.control('開啟錄路相機', 'Start recording camera');
        final cancelled = await h.persisted();
        expect(cancelled.snapshot.pendingLiftWaitId, isNull);
        expect(cancelled.snapshot.map!.lifts.values.single.exitId, isNull);
        await j.press('開啟錄路相機', 'Start recording camera');
        await j.press(
          '到達已錄位置後繼續',
          'Continue after reaching a recorded position',
        );
        await j.press(
          'Lift lobby，由South gate行過嚟嘅方向',
          'Lift lobby, facing as you approach from South gate',
        );
        await j.press('我已到達，開始核對','I’m here, check position');
        await j.press('位置及面向相同，繼續','Same position and facing, continue');
        await j.press('繼續未配對升降機', 'Resume unpaired lift');
        await j.control('確認候梯位置', 'Confirm waiting point');
        expect(t.takeException(), isNull);
        await j.press('取消', 'Cancel');
        await j.press('繼續未配對升降機', 'Resume unpaired lift');
        await j.press('確認候梯位置', 'Confirm waiting point');
        await j.control('確認已到達另一樓層', 'Confirm arrival on another floor');
        expect(
          (await h.persisted()).snapshot.pendingLiftWaitId,
          pending.snapshot.pendingLiftWaitId,
        );
        await t.pageBack();
        await t.pump(const Duration(milliseconds: 350));
        await j.control('返回錄路', 'Keep recording');
        await j.control('放棄本次錄製', 'Discard this recording');
        await j.control('保留錄路進度並離開', 'Keep progress and leave');
        expect(t.takeException(), isNull);
        await j.press('返回錄路', 'Keep recording');
        await t.pageBack();
        await t.pump(const Duration(milliseconds: 350));
        await j.press('保留錄路進度並離開', 'Keep progress and leave');
        await j.control(
          '繼續智能錄路草稿：${h.mapName}',
          'Resume guided recording: ${h.mapName}',
        );
        expect(
          (await h.persisted()).snapshot.pendingLiftWaitId,
          pending.snapshot.pendingLiftWaitId,
        );
        await j.press(
          '放棄呢份錄路草稿：${h.mapName}',
          'Discard recording draft: ${h.mapName}',
        );
        await j.control('放棄呢份錄路草稿', 'Discard this recording draft');
        expect(t.takeException(), isNull);
        await j.press('取消', 'Cancel');
        expect((await h.persisted()).entry.draftId, pending.entry.draftId);
        await j.press(
          '放棄呢份錄路草稿：${h.mapName}',
          'Discard recording draft: ${h.mapName}',
        );
        await j.press('放棄呢份錄路草稿', 'Discard this recording draft');
        await j.control('開始智能錄路', 'Start guided recording');
        expect(await disk(t, h.journal.list), isEmpty);
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
        j.preview.dispose();
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
