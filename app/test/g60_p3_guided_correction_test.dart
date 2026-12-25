import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'g60_p2_guided_lift_flow_test.dart'
    show recordWait, chooseFloor, fillExit;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

void main() {
  testWidgets(
    'P3 actual wrong target correction retains the same wait and pre-fills only the freshly read correct sign',
    (t) async {
      final h = G60GuidedHost(t, mapName: 'P3 target correction synthetic');
      await h.setup();
      try {
        final waiting = await recordWait(h);
        final photos = h.sequence;
        await chooseFloor(h, 'L2');
        await h.wait(find.text('拍攝升降機出口'));
        final wrong = await h.persisted();
        expect(wrong.snapshot.floor.label, 'L2');
        expect(
          wrong.snapshot.pendingLiftWaitId,
          waiting.snapshot.pendingLiftWaitId,
        );
        expect(h.leases, 2);
        await h.press('更改實際到達樓層');
        await h.wait(find.text('確認已到達另一樓層'));
        expect(h.stops, greaterThanOrEqualTo(2));
        expect(h.sequence, photos);
        await h.enter('樓層名稱', 'L1');
        await h.press('已到達此樓層，繼續錄製');
        await h.wait(find.text('拍攝升降機出口'));
        final corrected = await h.persisted();
        expect(corrected.entry.draftId, waiting.entry.draftId);
        expect(
          corrected.snapshot.pendingLiftWaitId,
          waiting.snapshot.pendingLiftWaitId,
        );
        expect(
          corrected.snapshot.map!.floors.values.map((f) => f.label),
          unorderedEquals(['地下', 'L1']),
        );
        expect(corrected.snapshot.map!.lifts.values.single.exitId, isNull);
        expect(h.leases, 3);
        expect(h.sequence, photos);
        await fillExit(h, ['L1', 'A出口']);
        final sign = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == '現場樓層牌文字',
        );
        await h.wait(sign);
        expect(find.text('確認記低'), findsNothing);
        expect(find.text('確認出口樓層及面向'), findsOneWidget);
        expect(t.widget<TextField>(sign).controller!.text, 'L1');
        expect(find.text('我已親眼核實相片內固定樓層牌及面向'), findsNothing);
        await captureG15(t, 'g60-p3-corrected-prefill-confirm');
        final typed = h.inputs;
        await h.press('確認出口樓層及面向');
        await h.wait(find.textContaining('已配對 A組'));
        final paired = await h.persisted();
        expect(h.inputs, typed);
        expect(paired.snapshot.pendingLiftWaitId, isNull);
        expect(paired.snapshot.map!.lifts.values.single.floorSign, 'L1');
        expect(paired.snapshot.map!.lifts.values.single.exitId, isNotNull);
        expect(h.sequence, photos + 1);
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
