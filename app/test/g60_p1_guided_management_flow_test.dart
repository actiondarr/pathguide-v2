import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

void main() {
  testWidgets(
    'P1 real management guidance checkpoints approved route and resumes only after physical selection',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        await h.begin();
        await h.startPoint();
        final started = await h.persisted();
        expect(started.snapshot.map!.starts, hasLength(1));
        expect(started.snapshot.map!.segments, isEmpty);

        h.alternate = true;
        await h.press('直行');
        await h.wait(find.textContaining('已暫存 2 張'));
        // Direction started the bounded original camera capture automatically.
        expect(find.text('開始沿路自動取景'), findsNothing);
        await captureG15(t, 'g60-p1-guided-auto-candidates');
        await h.press('停止取景，揀沿路相片');
        await h.wait(find.text('揀沿路相片'));
        expect(find.text('已選到達前相片'), findsOneWidget);
        expect(
          t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue,
        );
        // The recommendation is editable: uncheck then recheck the earlier photo.
        await h.press('加入途中參考相片 1');
        expect(
          t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isFalse,
        );
        await h.press('加入途中參考相片 1');
        expect(
          t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue,
        );
        await h.press('使用所選相片');
        await h.wait(find.text('拍攝固定位置／分叉'));
        expect((await h.persisted()).snapshot.map!.segments, isEmpty);
        await h.expectNoPublished();
        h.alternate = false;
        await h.fork('中庭分叉');
        final completed = await h.persisted();
        expect(completed.entry.draftId, started.entry.draftId);
        expect(completed.snapshot.map!.segments, hasLength(1));
        expect(
          completed.snapshot.map!.segments.values.single.intermediateViewIds,
          hasLength(1),
        );
        expect(completed.snapshot.views, hasLength(4));
        await captureG15(t, 'g60-p1-guided-confirmed-fork');
        await h.keepAndLeave();
        expect(h.stops, greaterThanOrEqualTo(1));
        final captureCount = h.sequence;
        final leases = h.leases;
        await h.close();
        await h.reopen();
        await h.showManagement();
        await h.press('繼續智能錄路草稿：P1 synthetic mall');
        await h.wait(find.text('開啟錄路相機'));
        final resumed = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(resumed.recording.incomingId, isNull);
        expect(resumed.recording.direction, isNull);
        expect(resumed.recording.hasApproach, isFalse);
        expect(h.leases, leases);
        expect(h.sequence, captureCount);
        await h.press('開啟錄路相機');
        await h.wait(find.text('到達已錄位置後繼續'));
        expect(h.leases, leases + 1);
        expect(find.text('直行'), findsNothing);
        await h.press('到達已錄位置後繼續');
        await h.wait(find.text('揀要返回嘅已錄位置'));
        expect(find.textContaining('選擇位置唔會自動定位'), findsOneWidget);
        await captureG15(t, 'g60-p1-guided-explicit-resume');
        await h.press('中庭分叉，由南門行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('直行'));
        expect(
          h.sequence,
          captureCount + 1,
          reason: 'Return check takes one clear current frame; it is not stored as a route reference.',
        );
        // This next passage deliberately selects the retained manual fallback,
        // while automatic collection is enabled. Actual endpoint is separate.
        await h.press('直行');
        await h.wait(find.text('拍攝到達前嘅畫面'));
        await h.press('拍攝到達前嘅畫面');
        await h.wait(find.text('拍攝固定位置／分叉'));
        await h.fork('第二分叉');
        final finalDraft = await h.persisted();
        expect(finalDraft.entry.draftId, completed.entry.draftId);
        expect(finalDraft.snapshot.map!.segments, hasLength(2));
        expect(
          finalDraft.snapshot.map!.segments.values.where(
            (e) => e.intermediateViewIds.isNotEmpty,
          ),
          hasLength(1),
        );
        await h.keepAndLeave();
        await h.expectNoPublished();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'P1 failed progress checkpoint stops camera and requires explicit retry without publishing',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        await h.begin();
        final initial = await h.persisted();
        h.failNextCommit = true;
        await h.startPoint(expectRecorded: false);
        await h.wait(find.text('重試保存錄路進度'));
        final failed = await h.persisted();
        expect(failed.entry.revision, initial.entry.revision);
        expect(failed.snapshot.map, isNull);
        expect(h.stops, greaterThanOrEqualTo(1));
        expect(find.text('直行'), findsNothing);
        await h.expectNoPublished();
        await captureG15(t, 'g60-p1-guided-checkpoint-retry');
        final leases = h.leases;
        await h.press('重試保存錄路進度');
        await h.wait(find.text('開啟錄路相機'));
        expect(h.leases, leases);
        final recovered = await h.persisted();
        expect(recovered.entry.draftId, initial.entry.draftId);
        expect(recovered.entry.revision, greaterThan(initial.entry.revision));
        expect(recovered.snapshot.map!.starts, hasLength(1));
        expect(recovered.snapshot.map!.segments, isEmpty);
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
