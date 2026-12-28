import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g60_guided_fixture.dart';
import 'support/mall_fixture.dart';

void main() {
  testWidgets(
    'Choosing to record opens the original form once; cancellation never opens a camera, creates a draft or loses existing maps',
    (t) async {
      final h = G60GuidedHost(t);
      await h.setup();
      try {
        final old = await disk(
          t,
          () => h.store.saveRecording(MallFork().recording),
        );
        await t.pumpWidget(
          MaterialApp(
            home: MallPage(
              settings: h.settings,
              management: true,
              managementHeading: MallManagementHeading.record,
              offerNewRecording: true,
              openStore: () async => h.store,
              openJournal: () async => h.journal,
              previewBuilder: (_) => Image.memory(h.grid),
            ),
          ),
        );
        await h.wait(find.text('商場同樓層'));
        expect(h.native.calls, isEmpty);
        await h.press('取消');
        await h.wait(find.text('開始智能錄路'));
        for (var n = 0; n < 4; n++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('商場同樓層'), findsNothing);
        expect(h.native.calls, isEmpty);
        expect(await disk(t, h.journal.list), isEmpty);
        final entries = await disk(t, h.store.list);
        expect(entries.single.id, old.map.id);
        expect(entries.single.versions, [1]);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'existing mall: select, verify fork, record a third shop, preserve old map and publish once',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      final semantics = t.ensureSemantics();
      final j = Journey(h, typeAll: false);
      try {
        final seed = MallFork();
        final saved = await disk(
          t,
          () => h.store.saveRecording(seed.recording),
        );
        final oldId = saved.map.id;
        h.sequence = 35;
        await t.pumpWidget(
          MaterialApp(
            home: MallPage(
              settings: h.settings,
              management: true,
              companionTask: MallCompanionTask.extend,
              openStore: () async => h.store,
              openJournal: () async => h.journal,
              previewBuilder: (_) => Image.memory(h.grid),
            ),
          ),
        );
        await h.wait(find.text(saved.map.name));
        await j.press(saved.map.name, saved.map.name);
        await j.press('開始錄製', 'Start recording');
        await h.wait(find.byType(MallRecordPage));
        final page = t.widget<MallRecordPage>(find.byType(MallRecordPage));
        expect(page.recording.incomingId, isNull);
        await j.press(
          '到達已錄位置後繼續',
          'Continue after reaching a recorded position',
        );
        await j.press(
          'KFC 分叉，由萬寧行過嚟嘅方向',
          'KFC 分叉, facing as you approach from 萬寧',
        );
        expect(page.recording.incomingId, isNull);
        await j.press('我已到達，開始核對', 'I’m here, check position');
        await j.press('位置及面向相同，繼續', 'Same position and facing, continue');
        await j.control(
          '左轉',
          'Turn left',
        ); // Wait for the actual verification / disk read to finish.
        expect(page.recording.incomingId, seed.corridor.id);
        await j.approach('左轉', 'Turn left');
        await j.door('新店');
        await j.press('完成錄製，檢查路線', 'Finish recording and review route');
        await h.wait(find.byType(MallTopologyPage));
        expect((await disk(t, () => h.store.readCurrent(oldId))).version, 1);
        await j.press('儲存路線', 'Save route');
        for (
          var i = 0;
          i < 1000 && find.byType(MallRecordPage).evaluate().isNotEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(find.byType(MallRecordPage), findsNothing);
        final published = await disk(t, () => h.store.readCurrent(oldId));
        expect(published.version, 2);
        expect(published.map.shops.length, seed.map.shops.length + 1);
        expect(
          published.map.route(
            seed.start.id,
            published.map.search('新店').single.id,
          ),
          isNotNull,
        );
        expect(h.cloud, isEmpty);
        debugPrintSynchronously(
          'G73_0B taps=${h.taps}, textInputs=${h.inputs}, routePhotosAdded=${published.views.length - saved.views.length}, versions=1->2, originalShops=${seed.map.shops.length}, finalShops=${published.map.shops.length}, cloud=${h.cloud.length}',
        );
      } finally {
        semantics.dispose();
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
