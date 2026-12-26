import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_guided_session.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'captured_route_store_test.dart' show TestVault;

void main() {
  test('same guided setup after catalog acknowledgement loss retains one matching draft, rejects changed input, never publishes', () async {
    final root = await Directory.systemTemp.createTemp('d64-same-setup-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault(), draftVault = TestVault();
    final store = await MallStore.open(root: root, vault: vault);
    var lost = false;
    final journal = await MallDraftJournal.open(
      root: root,
      vault: draftVault,
      checkpoint: (s) async {
        if (!lost && s == 'afterDraftCatalogCommit') {
          lost = true;
          throw StateError('synthetic lost acknowledgement');
        }
      },
    );
    final recording = MallRecording(
      id: 'test-mall',
      name: 'D1 test mall',
      floor: const MallFloor('g', 'G'),
    );
    final id = MallRecording.newId();
    final first = await MallGuidedSession.begin(
      recording,
      store,
      journal,
      draftId: id,
    );
    expect(lost, true);
    expect(first.entry.revision, 1);
    final fresh = await MallDraftJournal.open(root: root, vault: draftVault);
    final retry = await MallGuidedSession.begin(
      recording,
      store,
      fresh,
      draftId: id,
    );
    expect((await fresh.list()).single.draftId, id);
    expect(retry.entry.revision, first.entry.revision);
    final other = MallRecording(
      id: 'test-mall',
      name: 'Different input',
      floor: const MallFloor('g', 'G'),
    );
    await expectLater(
      MallGuidedSession.begin(other, store, fresh, draftId: id),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'exact content conflict',
          RouteProblem.conflict,
        ),
      ),
    );
    expect((await fresh.list()).single.revision, 1);
    expect(await store.activeIds(), isEmpty);
  });
}
