import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('guided existing extension retries failed active write then reconciles lost ack exactly once', () async {
    final root = await Directory.systemTemp.createTemp(
      'g60-publication-retry-',
    );
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final originalStore = await MallStore.open(root: root, vault: vault);
    final seed = MallFork();
    final old = await originalStore.saveRecording(seed.recording);
    var faultBefore = true, faultAfter = false;
    final stages = <String>[];
    final store = await MallStore.open(
      root: root,
      vault: vault,
      checkpoint: (stage) async {
        stages.add(stage);
        if (stage == 'beforeCatalogCommit' && faultBefore) {
          faultBefore = false;
          throw const RouteStoreFailure(RouteProblem.io);
        }
        if (stage == 'afterCatalogCommit' && faultAfter) {
          faultAfter = false;
          throw StateError('synthetic lost acknowledgement');
        }
      },
    );
    final journal = await MallDraftJournal.open(root: root, vault: TestVault());
    final draft = MallRecording(
      id: old.map.id,
      name: old.map.name,
      floor: seed.recording.floor,
      existing: old,
    );
    final session = await MallGuidedSession.begin(draft, store, journal);
    draft.continueFrom(seed.corridor.id);
    draft.beginSegment(MallDirection.left);
    draft.recordApproach(mallCapture(draft.id, 21));
    draft.finishSegment(
      name: 'New store',
      capture: mallCapture(draft.id, 22),
      door: const MallDoorDetails(name: 'New store', side: MallSide.left),
    );
    draft.beginSegment(MallDirection.straight);
    draft.recordApproach(mallCapture(draft.id, 23));
    final wait = draft.finishSegment(
      name: 'Wait',
      capture: mallCapture(draft.id, 24),
    );
    draft.recordLiftWait('A');
    session.pendingLiftWaitId = wait.id;
    await session.checkpoint();
    await expectLater(
      session.publish(),
      throwsA(
        isA<RouteStoreFailure>().having(
          (f) => f.problem,
          'problem',
          RouteProblem.io,
        ),
      ),
    );
    expect((await store.list()).single.activeVersion, 1);
    expect(
      await MallGuidedSession.reconcilePublished(session.entry, store, journal),
      isNull,
    );
    await session.checkpoint();
    faultAfter = true;
    final saved = await session.publish().timeout(const Duration(seconds: 10));
    expect(saved.version, 2);
    expect((await store.list()).single.versions, [1, 2]);
    expect(stages.where((s) => s == 'beforeCatalogCommit').length, 2);
    expect(stages.where((s) => s == 'afterCatalogCommit').length, 1);
    expect(saved.map.lifts[wait.id]!.exitId, isNull);
    expect(
      saved.map.route(seed.start.id, saved.map.search('New store').single.id),
      isNotNull,
    );
    expect(
      (await MallGuidedSession.reconcilePublished(
        session.entry,
        store,
        journal,
      ))?.version,
      2,
    );
    await session.discardJournal();
    expect(await journal.list(), isEmpty);
  });
}
