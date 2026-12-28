import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';

import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

void main() {
  test('C02/03/04/07/08/09/11/18/20: named branches and actual direction identities never merge', () {
    final r = MallRecording(
      id: 'C-matrix',
      name: '商場',
      floor: const MallFloor('g', '地下'),
    );
    int seq = 0;
    MallCapture next({String owner = 'a'}) =>
        mallCapture(r.id, ++seq, session: owner);
    final start = r.recordStart(name: '大堂', facing: '向前', capture: next());
    r.beginSegment(MallDirection.left);
    r.recordApproach(next());
    r.cancelSegment();
    expect(r.segmentCount, 0);
    expect(r.views, hasLength(1));
    expect(r.incomingId, start.id);
    MallSegment branch(
      MallDirection dir,
      String name, {
      MallDoorDetails? door,
    }) {
      r.beginSegment(dir);
      r.recordApproach(next());
      return r.finishSegment(name: name, capture: next(), door: door);
    }

    final a = branch(MallDirection.straight, '相似分叉');
    final b = branch(MallDirection.left, '相似分叉');
    expect(a.id, isNot(b.id));
    expect(a.toId, isNot(b.toId));
    expect(r.returnReference(a.id), isNot(equals(r.returnReference(b.id))));
    final first = branch(
      MallDirection.right,
      '茶店門A',
      door: const MallDoorDetails(
        name: '茶店',
        side: MallSide.left,
        detail: '101',
      ),
    );
    expect(
      () => r.finishSegment(name: '重複確認', capture: next()),
      throwsFormatException,
    );
    expect(r.shopCount, 1);
    r.continueFrom(b.id);
    final second = branch(
      MallDirection.straight,
      '另一間茶店門',
      door: const MallDoorDetails(
        name: '茶店',
        side: MallSide.right,
        detail: '102',
      ),
    );
    final map = r.build(), shops = map.search('茶店');
    expect(shops, hasLength(2));
    expect(shops.first.id, isNot(shops.last.id));
    final s1 = shops.singleWhere((s) => s.detail == '101'),
        s2 = shops.singleWhere((s) => s.detail == '102');
    expect(map.route(start.id, s1.id)!.last.id, first.id);
    expect(map.route(start.id, s2.id)!.last.id, second.id);
    expect(
      map.route(first.id, s2.id),
      isNull,
      reason: 'No invented departure or reverse edge',
    );
    r.continueFrom(b.id);
    final alternate = branch(
      MallDirection.left,
      '茶店另一個店門',
      door: MallDoorDetails(
        name: '茶店',
        detail: '101',
        side: MallSide.left,
        existingShopId: s1.id,
        reviewedOldDoors: {first.id: true},
      ),
    );
    expect(
      r.build().shops[s1.id]!.entrances.keys,
      unorderedEquals([first.id, alternate.id]),
    );
    r.beginSegment(MallDirection.straight);
    r.recordApproach(next(owner: 'old'));
    final n = r.segmentCount;
    expect(
      () => r.finishSegment(
        name: '唔應該加入',
        capture: next(owner: 'new'),
      ),
      throwsFormatException,
    );
    expect(r.segmentCount, n);
  });

  test('C06/C10/C17: identical lift-group labels never bind the other wait, floor mismatch is rejected without mutation', () {
    final r = MallRecording(
      id: 'same-lifts',
      name: '商場',
      floor: const MallFloor('g', 'G/F'),
    );
    int seq = 0;
    MallCapture next() => mallCapture(r.id, ++seq);
    final start = r.recordStart(name: '入口', facing: '大堂', capture: next());
    MallSegment wait(MallDirection dir) {
      r.beginSegment(dir);
      r.recordApproach(next());
      final w = r.finishSegment(name: '同名候梯點', capture: next());
      r.recordLiftWait('A組');
      return w;
    }

    final a = wait(MallDirection.right);
    r.continueFrom(start.id);
    final b = wait(MallDirection.left);
    expect(a.id, isNot(b.id));
    r.selectLiftFloor(b.id, 'B1');
    expect(r.incomingId, isNull);
    expect(() => r.pairLift(b.id, 'B1'), throwsFormatException);
    final exit = r.recordStart(name: '地庫出口', facing: '向內', capture: next());
    expect(() => r.pairLift(b.id, 'L1'), throwsFormatException);
    expect(r.previewMap().lifts.values.every((v) => v.exitId == null), isTrue);
    r.pairLift(b.id, 'B1');
    expect(r.previewMap().lifts[b.id]!.exitId, exit.id);
    expect(r.previewMap().lifts[a.id]!.exitId, isNull);
    expect(r.lifts.map((v) => v.group), ['A組', 'A組']);
  });
  testWidgets(
    'At the shop shortcut reviews historical approach; cancelling or duplicate tap never creates an endpoint',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        await h.begin();
        await h.startPoint();
        h.alternate = true;
        await h.press('直行');
        await h.wait(find.textContaining('已暫存 2 張'));
        await h.press('已到店門');
        await h.wait(find.text('揀沿路相片'));
        expect((await h.persisted()).snapshot.map!.segments, isEmpty);
        await h.press('取消，手動補拍');
        expect(
          t
              .widget<MallRecordPage>(find.byType(MallRecordPage))
              .recording
              .hasApproach,
          isFalse,
        );
        await h.press('開始沿路自動取景');
        await h.wait(find.textContaining('已暫存 2 張'));
        await h.press('已到店門');
        await h.wait(find.text('揀沿路相片'));
        final seq = h.sequence;
        h.alternate = false;
        h.ocr = ['新店'];
        await h.press('使用所選相片');
        await h.wait(find.text('確認目的地資料'));
        expect(
          h.sequence,
          greaterThan(seq),
          reason: 'Endpoint is a separately acquired frame.',
        );
        expect((await h.persisted()).snapshot.map!.shops, isEmpty);
        final action = find.widgetWithText(OutlinedButton, '確認：右邊');
        await t.ensureVisible(action);
        final point = t.getCenter(action);
        await t.tapAt(point);
        await t.tapAt(point);
        await h.wait(find.text('已記錄目的地：新店'));
        final journal = (await h.persisted()).snapshot;
        expect(journal.map!.segments, hasLength(1));
        expect(journal.map!.shops, hasLength(1));
        expect(h.leases, 1);
        expect(h.cloud, isEmpty);
        await h.expectNoPublished();
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
