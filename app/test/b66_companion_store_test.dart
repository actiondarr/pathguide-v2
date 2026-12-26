import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/route_memory/route_repair_analysis.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';

import 'g64_d3_mall_history_test.dart' show seed;
import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

Future<Directory> temp() async {
  final d = await Directory.systemTemp.createTemp('audit65-synthetic-');
  addTearDown(() => d.delete(recursive: true));
  return d;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Cleanup retains current plus fallback but cannot authorize an unverified historical door', () async {
    final dir = await temp(), vault = TestVault();
    final store = await MallStore.open(root: dir, vault: vault),
        raw = await EncryptedRouteStore.open(
          root: dir,
          vault: vault,
          mall: true,
        );
    final v = await seed(store),
        baseline = await store.rollback(v.next, v.old.version);
    final recorded = await raw.read(baseline.map.id, version: baseline.version);
    var rev = baseline.revision;
    for (var i = 0; i < 2; i++) {
      await raw.save(
        recorded.document,
        token: raw.capture(baseline.map.id),
        expectedRevision: rev++,
        activate: false,
        media: baseline.media,
      );
    }
    await raw.pruneHistory();
    final current = await store.readCurrent(baseline.map.id);
    expect((await store.list()).single.versions, [1, 2, 4]);
    final candidate = await store.readHistorical(current, v.next.version);
    expect(candidate.map.shops.length, v.next.map.shops.length);
    expect(
      candidate.doorHistoryIncomplete,
      true,
      reason: 'version 3 cannot prove the historic door was not retired',
    );
    await expectLater(
      store.rollback(current, v.next.version),
      throwsA(isA<RouteStoreFailure>()),
    );
    await expectLater(
      raw.rollback(
        current.map.id,
        v.next.version,
        expectedRevision: current.revision,
      ),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(
      (await store.readCurrent(current.map.id)).revision,
      current.revision,
    );
  });
  test('Routing via a pre-shop version must not resurrect a retired door in an intermediate version', () async {
    final store = await MallStore.open(root: await temp(), vault: TestVault());
    final v = await seed(store);
    final shop = v.next.map.shops.values.singleWhere(
      (s) => s.entrances.containsKey(v.addedId),
    );
    expect(v.old.map.shops.containsKey(shop.id), false);
    final rec = MallRecording(
      id: v.next.map.id,
      name: v.next.map.name,
      existing: v.next,
      floor: MallFork.floor,
    );
    rec.continueFrom(v.addedId);
    rec.beginSegment(MallDirection.straight);
    rec.recordApproach(mallCapture(rec.id, 45));
    final moved = rec.finishSegment(
      name: 'New shop doorstep',
      capture: mallCapture(rec.id, 46),
      door: MallDoorDetails(
        name: shop.name,
        side: MallSide.left,
        existingShopId: shop.id,
        reviewedOldDoors: {v.addedId: false},
        detail: 'New unit',
      ),
    );
    final v3 = await store.saveRecording(rec);
    expect(v3.map.shops[shop.id]!.entrances.keys, [moved.id]);
    final previous = await store.rollback(v3, v.old.version);
    expect(previous.map.shops.containsKey(shop.id), false);
    final history = await store.readHistorical(previous, v.next.version);
    expect(history.map.shops[shop.id]!.entrances.keys, [v.addedId]);
    expect(history.retiredDoorConflicts, contains(v.addedId));
    await expectLater(
      store.rollback(previous, v.next.version),
      throwsA(isA<MallRollbackRetiredDoorConflict>()),
    );
    expect(
      (await store.readCurrent(previous.map.id)).version,
      previous.version,
    );
    expect(
      (await store.readHistorical(previous, v3.version)).retiredDoorConflicts,
      isEmpty,
    );
  });
  test('D3 reported move, old and new doors and shortest route after real save', () async {
    final store = await MallStore.open(root: await temp(), vault: TestVault());
    final f = MallFork();
    final v1 = await store.saveRecording(f.recording);
    final shop = f.bookShop;
    final report = RouteRepairAnalysis.mall(v1.map, reportedShopIds: {shop.id});
    expect(
      report.items.any((i) => i.kind == RepairIssueKind.reportedShop),
      true,
    );
    final rec = MallRecording(
      id: v1.map.id,
      name: v1.map.name,
      existing: v1,
      floor: MallFork.floor,
    );
    rec.continueFrom(f.glasses.id);
    rec.beginSegment(MallDirection.left);
    rec.recordApproach(mallCapture(rec.id, 31));
    expect(
      () => rec.finishSegment(
        name: 'New location',
        capture: mallCapture(rec.id, 32),
        door: MallDoorDetails(
          name: shop.name,
          existingShopId: shop.id,
          detail: 'NEW 108',
          side: MallSide.left,
        ),
      ),
      throwsFormatException,
      reason: 'A new physical door cannot implicitly keep/drop the old one',
    );
    final added = rec.finishSegment(
      name: 'New location',
      capture: mallCapture(rec.id, 32),
      door: MallDoorDetails(
        name: shop.name,
        aliases: shop.aliases,
        existingShopId: shop.id,
        reviewedOldDoors: {f.book.id: false},
        detail: 'NEW 108',
        side: MallSide.left,
      ),
    );
    await store.saveRecording(rec);
    final m = (await store.readCurrent(f.map.id)).map;
    final chosen = m.route(f.start.id, shop.id)?.last;
    debugPrint(
      'AUDIT old chosen=${chosen?.id == f.book.id} new chosen=${chosen?.id == added.id} detail=${m.shops[shop.id]!.detail} doors=${m.shops[shop.id]!.entrances.length}',
    );
    expect(m.route(f.glasses.id, shop.id)!.last.id, added.id);
    final active = await store.readCurrent(f.map.id);
    expect(active.media.keys, containsAll(v1.media.keys));
    final old = await store.readHistorical(active, v1.version);
    expect(old.map.shops[shop.id]!.entrances, contains(f.book.id));
    expect(m.shops[shop.id]!.entrances, isNot(contains(f.book.id)));
    expect(
      m.segments[f.book.id]!.blocked,
      false,
      reason: 'The old corridor is not automatically closed',
    );
    await expectLater(
      store.rollback(active, v1.version),
      throwsA(isA<MallRollbackClosureConflict>()),
    );
    expect(
      chosen?.id == f.book.id,
      false,
      reason: 'Relocation interpretation only. A second valid entrance is a distinct use case.',
    );
  });
  test('D3 rollback + restore active version strands guided draft', () async {
    final root = await temp(), vault = TestVault();
    final store = await MallStore.open(root: root, vault: vault);
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    final v = await seed(store);
    MallRecording extension(MallSavedMap map) => MallRecording(
      id: map.map.id,
      name: map.map.name,
      existing: map,
      floor: MallFork.floor,
    );
    final rec = extension(v.next);
    rec.continueFrom(v.addedId);
    rec.beginSegment(MallDirection.left);
    rec.recordApproach(mallCapture(rec.id, 35));
    rec.finishSegment(name: 'New passage', capture: mallCapture(rec.id, 36));
    final s = await MallGuidedSession.begin(rec, store, journal);
    await MallGuidedSession.restore(s.entry, store, journal);
    final old = await store.rollback(v.next, v.old.version);
    final current = await store.rollback(old, v.next.version);
    debugPrint(
      'AUDIT draft base=${s.entry.baseVersion}/${s.entry.baseRevision} now=${current.version}/${current.revision}',
    );
    for (final op in [
      () => MallGuidedSession.restore(s.entry, store, journal),
      () => MallGuidedSession.begin(extension(current), store, journal),
    ]) {
      await expectLater(
        op(),
        throwsA(
          isA<RouteStoreFailure>().having(
            (e) => e.problem,
            'conflict',
            RouteProblem.conflict,
          ),
        ),
      );
    }
    final original = (await journal.read(rec.id))!;
    await journal.keepForReview(s.entry);
    final archived = (await journal.listReviewCopies()).single;
    expect(archived.isArchived, true);
    final copy = await journal.readReviewCopy(archived);
    expect(copy.snapshot.map!.toMap(), original.snapshot.map!.toMap());
    expect(copy.snapshot.media, equals(original.snapshot.media));
    expect((await journal.list()), isEmpty);
    final fresh = await MallGuidedSession.begin(
      extension(current),
      store,
      journal,
    );
    expect(fresh.entry.baseRevision, current.revision);
    expect(fresh.entry.draftId, isNot(archived.draftId));
    expect(await journal.listReviewCopies(), hasLength(1));
    expect((await journal.list()).length, 1);
    expect((await store.readCurrent(rec.id)).version, 2);
    await expectLater(
      MallGuidedSession.restore(s.entry, store, journal),
      throwsA(isA<RouteStoreFailure>()),
    );
  });
}
