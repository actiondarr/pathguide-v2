import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'g60_p3_guided_extension_test.dart' show disk, reveal;
import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

void main() {
  testWidgets(
    'G73 returning to a fork: selecting is not physical verification',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final seed = MallFork();
        await disk(t, () => h.store.saveRecording(seed.recording));
        await h.showManagement();
        await h.press('測試商場');
        await h.wait(find.byType(TextField));
        await reveal(h, '智能補錄本商場');
        await h.press('開始錄製');
        final recorder = find.byType(MallRecordPage);
        await h.wait(recorder);
        final draft = t.widget<MallRecordPage>(recorder).recording;
        Future<void> select() async {
          await h.press('到達已錄位置後繼續');
          await h.press('KFC 分叉，由萬寧行過嚟嘅方向');
          expect(
            draft.incomingId,
            isNull,
            reason: 'Choosing a goal from a list must not change the recording position.',
          );
        }

        await select();
        await h.press('選擇其他位置');
        expect(draft.incomingId, isNull);
        await h.press('KFC 分叉，由萬寧行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        expect(draft.incomingId, isNull);
        // The companion can decline after looking; the origin is still unset.
        await h.press('未能確定');
        expect(draft.incomingId, isNull);
        await select();
        await h.press('我已到達，開始核對');
        await h.press('位置及面向相同，繼續');
        await h.wait(find.text('左轉'));
        expect(draft.incomingId, seed.corridor.id);
        expect(draft.direction, isNull);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final reason in ['background', 'changed map', 'changed draft']) {
    testWidgets('G73 pending physical verification is invalidated by $reason', (
      t,
    ) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final seed = MallFork();
        await disk(t, () => h.store.saveRecording(seed.recording));
        await h.showManagement();
        await h.press('測試商場');
        await h.wait(find.byType(TextField));
        await reveal(h, '智能補錄本商場');
        await h.press('開始錄製');
        await h.wait(find.byType(MallRecordPage));
        final draft = t
            .widget<MallRecordPage>(find.byType(MallRecordPage))
            .recording;
        await h.press('到達已錄位置後繼續');
        await h.press('KFC 分叉，由萬寧行過嚟嘅方向');
        await h.press('我已到達，開始核對');
        if (reason == 'background') {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            t.binding.handleAppLifecycleStateChanged(state);
            await t.pump();
          }
        } else if (reason == 'changed draft') {
          final saved = await h.persisted();
          await disk(
            t,
            () => h.journal.save(
              saved.snapshot,
              draftId: saved.entry.draftId,
              expectedDraftRevision: saved.entry.revision,
            ),
          );
        } else {
          await disk(t, () async {
            final entry = (await h.store.list()).single;
            await h.store.rename(entry, '已更新嘅商場');
            return true;
          });
        }
        await h.press('位置及面向相同，繼續');
        await h.wait(find.textContaining('未有接駁新路段'));
        expect(draft.incomingId, isNull);
        expect(draft.direction, isNull);
        expect(draft.segmentCount, seed.map.segments.length);
      } finally {
        await h.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
