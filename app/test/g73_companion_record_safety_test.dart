import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g60_guided_fixture.dart';

void main() {
  test('C25 temporary key unavailability does not recreate, overwrite or replace the current draft and published map', () async {
    final root = await Directory.systemTemp.createTemp('g73-temporary-key-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault()..key = List.generate(32, (i) => i + 1);
    final store = await MallStore.open(root: root, vault: vault),
        journal = await MallDraftJournal.open(root: root, vault: vault);
    final f = MallFork(), saved = await store.saveRecording(f.recording);
    final extension = MallRecording(
      id: saved.map.id,
      name: saved.map.name,
      floor: MallFork.floor,
      existing: saved,
    );
    final session = await MallGuidedSession.begin(extension, store, journal);
    final originalEntry = session.entry,
        original = await journal.read(saved.map.id);
    final key = List<int>.of(vault.key!);
    vault.key = null;
    await expectLater(
      journal.read(saved.map.id),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'cause',
          RouteProblem.keyUnavailable,
        ),
      ),
    );
    expect(vault.key, isNull);
    vault.key = key;
    final again = await MallDraftJournal.open(root: root, vault: vault);
    final restored = await MallGuidedSession.restore(
      originalEntry,
      store,
      again,
    );
    expect(restored.entry.draftId, originalEntry.draftId);
    expect(restored.entry.revision, originalEntry.revision);
    expect(restored.recording.incomingId, isNull);
    expect(
      (await again.read(saved.map.id))!.snapshot.media,
      original!.snapshot.media,
    );
    final current = await store.readCurrent(saved.map.id);
    expect(current.revision, saved.revision);
    expect(current.media, saved.media);
  });
  test('C28 concurrent publication cannot add a second version while the confirmed draft is in flight', () async {
    final root = await Directory.systemTemp.createTemp(
      'g73-duplicate-publish-',
    );
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault(),
        store = await MallStore.open(root: root, vault: vault);
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    final f = MallFork(),
        s = await MallGuidedSession.begin(f.recording, store, journal);
    final first = s.publish();
    await expectLater(
      s.publish(),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'cause',
          RouteProblem.busy,
        ),
      ),
    );
    final saved = await first;
    expect(saved.version, 1);
    expect((await store.list()).single.versions, [saved.version]);
    final reread = await store.readCurrent(saved.map.id);
    expect(reread.media, saved.media);
    expect(
      (await MallGuidedSession.reconcilePublished(
        s.entry,
        store,
        journal,
      ))!.version,
      saved.version,
    );
  });

  testWidgets(
    'C30 cancelling then confirming discard of an unpublished extension leaves the original active map and every media byte intact',
    (t) async {
      final h = G60GuidedHost(t, mapName: '測試商場');
      await h.setup();
      try {
        final f = MallFork(),
            saved = await disk(t, () => h.store.saveRecording(f.recording));
        final work = MallRecording(
          id: saved.map.id,
          name: saved.map.name,
          floor: MallFork.floor,
          existing: saved,
        );
        final session = await disk(
          t,
          () => MallGuidedSession.begin(work, h.store, h.journal),
        );
        await h.showManagement();
        final entry = '放棄呢份錄路草稿：${saved.map.name}';
        final j = Journey(h, typeAll: true);
        await j.press(entry, 'Discard recording draft: ${saved.map.name}');
        await h.press('取消');
        expect((await h.persisted()).entry.draftId, session.entry.draftId);
        await j.press(entry, 'Discard recording draft: ${saved.map.name}');
        await h.press('放棄呢份錄路草稿');
        for (
          var i = 0;
          i < 150 && (await disk(t, h.journal.list)).isNotEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(await disk(t, h.journal.list), isEmpty);
        await h.close();
        await h.reopen();
        final current = await disk(t, () => h.store.readCurrent(saved.map.id));
        expect(current.revision, saved.revision);
        expect(current.version, saved.version);
        expect(current.map.toMap(), saved.map.toMap());
        expect(current.media, saved.media);
        expect((await disk(t, h.store.list)).single.versions, [saved.version]);
        expect(h.leases, 0);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'C29 cleanup failure after a real publish: UI reconciles once, explicit cleanup retains published bytes',
    (t) async {
      final h = G60GuidedHost(t, mapName: '清理驗收商場');
      await h.setup();
      final entered = Completer<void>(), release = Completer<void>();
      var pauseNext = false, publishCommits = 0;
      h.store = await disk(
        t,
        () => MallStore.open(
          root: h.root,
          vault: h.vault,
          checkpoint: (stage) async {
            if (pauseNext && stage == 'beforeCatalogCommit') {
              publishCommits++;
              if (!entered.isCompleted) entered.complete();
              await release.future;
            }
          },
        ),
      );
      final initialCatalog = h.store.catalogGeneration;
      var failAfterPublication = true, faults = 0;
      h.journal = await disk(
        t,
        () => MallDraftJournal.open(
          root: h.root,
          vault: h.vault,
          checkpoint: (stage) async {
            if (stage == 'beforeDraftCatalogCommit' &&
                failAfterPublication &&
                h.store.catalogGeneration > initialCatalog) {
              failAfterPublication = false;
              faults++;
              throw const RouteStoreFailure(RouteProblem.io);
            }
          },
        ),
      );
      try {
        final j = Journey(h, typeAll: true);
        await h.begin();
        await j.start('地下入口');
        await j.approach('直行', 'Straight');
        await j.door('已錄書店');
        await j.press('完成錄製，檢查路線', 'Finish recording and review route');
        await h.wait(find.byType(MallTopologyPage));
        final save = find.widgetWithText(FilledButton, '儲存路線');
        await t.ensureVisible(save);
        await t.pump(const Duration(milliseconds: 100));
        final point = t.getCenter(save);
        pauseNext = true;
        await j.press('儲存路線', 'Save route');
        try {
          for (var i = 0; i < 1000 && !entered.isCompleted; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 3)),
            );
            await t.pump(const Duration(milliseconds: 16));
          }
          expect(entered.isCompleted, isTrue);
          expect(
            save.evaluate().where(
              (e) => (e.widget as FilledButton).onPressed != null,
            ),
            isEmpty,
          );
          // Actual second touch at the same place while the first write is
          // outstanding. It must not create a second transaction.
          await t.tapAt(point);
          await t.pump(const Duration(milliseconds: 100));
          expect(publishCommits, 1);
        } finally {
          if (!release.isCompleted) release.complete();
        }
        await h.wait(find.textContaining('草稿清理未完成'), busyAllowed: true);
        expect(publishCommits, 1);
        pauseNext = false;
        expect(faults, 1);
        final id = (await disk(t, h.store.list)).single.id;
        final before = await disk(t, () => h.store.readCurrent(id)),
            draft = await h.persisted();
        expect(before.views, isNotEmpty);
        expect(before.media, isNotEmpty);
        expect(draft.entry.mapId, id);
        expect(before.version, 1);
        await j.press('知道', 'OK');
        await h.close();
        await h.reopen();
        await h.showManagement();
        await j.press(
          '繼續智能錄路草稿：${h.mapName}',
          'Resume guided recording: ${h.mapName}',
        );
        await h.wait(find.text('清理已完成草稿'));
        expect(find.byType(MallRecordPage), findsNothing);
        await j.press('保留', 'Keep');
        expect((await h.persisted()).entry.draftId, draft.entry.draftId);
        await j.press(
          '繼續智能錄路草稿：${h.mapName}',
          'Resume guided recording: ${h.mapName}',
        );
        await j.press('清理已完成草稿', 'Clear finished draft');
        for (
          var i = 0;
          i < 150 && (await disk(t, h.journal.list)).isNotEmpty;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(await disk(t, h.journal.list), isEmpty);
        final after = await disk(t, () => h.store.readCurrent(id));
        expect(after.version, before.version);
        expect(after.revision, before.revision);
        expect(after.map.toMap(), before.map.toMap());
        expect(after.media, before.media);
        expect((await disk(t, h.store.list)).single.versions, [before.version]);
        expect(h.cloud, isEmpty);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
