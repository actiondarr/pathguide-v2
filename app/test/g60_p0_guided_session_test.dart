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
  late Directory root;
  late MallStore store;
  late MallDraftJournal journal;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('g60-guided-session-');
    store = await MallStore.open(root: root, vault: TestVault());
    journal = await MallDraftJournal.open(root: root, vault: TestVault());
  });
  tearDown(() async => root.delete(recursive: true));

  test('brand-new no-start journal never publishes an active map', () async {
    final recording = MallRecording(
      id: MallRecording.newId(),
      name: 'Mall',
      floor: MallFloor(MallRecording.newId(), 'G'),
    );
    final session = await MallGuidedSession.begin(recording, store, journal);
    expect(await store.list(), isEmpty);
    final resumed = await MallGuidedSession.restore(
      session.entry,
      store,
      journal,
    );
    expect(resumed.recording.hasStart, isFalse);
    expect(resumed.recording.incomingId, isNull);
    expect(resumed.recording.direction, isNull);
    expect(resumed.recording.floor.id, recording.floor.id);
    await expectLater(
      MallGuidedSession.begin(recording, store, journal),
      throwsA(isA<RouteStoreFailure>()),
    );
    await resumed.discardJournal();
    expect(await journal.list(), isEmpty);
  });

  test(
    'completed graph survives checkpoint; incomplete passage loses old pose',
    () async {
      final f = MallFork();
      final d = f.recording;
      d.continueFrom(f.corridor.id);
      d.beginSegment(MallDirection.left);
      final session = await MallGuidedSession.begin(d, store, journal);
      final resumed = await MallGuidedSession.restore(
        session.entry,
        store,
        journal,
      );
      expect(
        d.direction,
        MallDirection.left,
      ); // checkpoint didn't mutate live task
      expect(resumed.recording.direction, isNull);
      expect(resumed.recording.incomingId, isNull);
      expect(resumed.recording.hasApproach, isFalse);
      expect(resumed.recording.unfinished[f.corridor.id], MallDirection.left);
      expect(resumed.recording.views.length, d.views.length);
      expect(resumed.recording.build().segments.length, f.map.segments.length);
      expect(await store.list(), isEmpty);
      final saved = await resumed.publish();
      expect(saved.version, 1);
      expect((await store.list()).single.versions, [1]);
      final reconciled = await MallGuidedSession.reconcilePublished(
        resumed.entry,
        store,
        journal,
      );
      expect(reconciled?.version, 1);
      await resumed.discardJournal();
      expect(await journal.list(), isEmpty);
    },
  );

  test(
    'pending sign survives encrypted journal only, not navigation',
    () async {
      final f = MallFork();
      final d = f.recording;
      d.continueFrom(f.corridor.id);
      final sign = d.recordSign(mallCapture(d.id, 21));
      d.confirmSignName(sign.id, 'Draft sign');
      final session = await MallGuidedSession.begin(d, store, journal);
      final resumed = await MallGuidedSession.restore(
        session.entry,
        store,
        journal,
      );
      expect(resumed.recording.incomingId, isNull);
      expect(resumed.recording.pendingSigns.single.confirmedName, 'Draft sign');
      expect(
        resumed.recording.previewMap().signs.containsKey(sign.id),
        isFalse,
      );
      expect(await store.list(), isEmpty);
      resumed.recording.reviewSign(sign.id, 'Draft sign');
      expect(resumed.recording.build().signs.containsKey(sign.id), isTrue);
    },
  );

  test('unfinished passage sign is not anchored by checkpoint or guided interruption', () async {
    final f = MallFork();
    final d = f.recording;
    d.continueFrom(f.corridor.id);
    d.beginSegment(MallDirection.left);
    final sign = d.recordSign(mallCapture(d.id, 23));
    d.confirmSignName(sign.id, 'Unanchored sign');
    final session = await MallGuidedSession.begin(d, store, journal);
    final resumed = await MallGuidedSession.restore(
      session.entry,
      store,
      journal,
    );
    expect(resumed.recording.pendingSigns.any((s) => s.id == sign.id), isFalse);
    expect(d.pendingSigns.single.id, sign.id);
    d.interruptCapture(discardUnanchoredSigns: true);
    expect(d.pendingSigns, isEmpty);
    expect(d.unfinished[f.corridor.id], MallDirection.left);
    expect(await store.list(), isEmpty);
  });

  test('base revision changed by another update keeps original and refuses stale resume', () async {
    final f = MallFork();
    final prior = await store.saveRecording(f.recording);
    final draft = MallRecording(
      id: prior.map.id,
      name: prior.map.name,
      floor: f.recording.floor,
      existing: prior,
    );
    final session = await MallGuidedSession.begin(draft, store, journal);
    final entry = (await store.list()).single;
    await store.rename(entry, 'Updated Mall');
    await expectLater(
      session.checkpoint(),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'problem',
          RouteProblem.conflict,
        ),
      ),
    );
    await expectLater(
      MallGuidedSession.restore(session.entry, store, journal),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'problem',
          RouteProblem.conflict,
        ),
      ),
    );
    expect((await journal.list()).single.draftId, session.entry.draftId);
    expect((await store.list()).single.name, 'Updated Mall');
    expect((await store.list()).single.versions, [1]);
  });
}
