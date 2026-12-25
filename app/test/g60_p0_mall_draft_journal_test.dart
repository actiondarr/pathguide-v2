import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/route_memory/route_store_files.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

const floor = MallFloor('g', '地下');
Matcher problem(RouteProblem code) =>
    throwsA(isA<RouteStoreFailure>().having((e) => e.problem, 'problem', code));

MallDraftSnapshot empty(String id, {String name = 'Synthetic empty draft'}) =>
    MallDraftSnapshot(
      mapId: id,
      name: name,
      floor: floor,
      baseVersion: 0,
      baseRevision: 0,
      map: null,
      views: [],
      media: {},
    );

MallDraftSnapshot snapshot(MallRecording recording) => MallDraftSnapshot(
  mapId: recording.id,
  name: recording.name,
  floor: recording.floor,
  baseVersion: recording.baseVersion,
  baseRevision: recording.baseRevision,
  map: recording.hasStart ? recording.previewMap() : null,
  views: recording.views,
  media: recording.media,
  committedSegmentIds: recording.baseVersion == 0
      ? []
      : recording.previewMap().segments.keys,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late TestVault vault;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('mall-journal-test-');
    vault = TestVault();
  });
  tearDown(() async => root.delete(recursive: true));

  test('new form-only draft roundtrips encrypted without fabricated map or active route', () async {
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    final initial = await journal.save(
      empty('map-one'),
      draftId: 'draft-one',
      expectedDraftRevision: 0,
    );
    expect(initial.revision, 1);
    expect(initial.baseVersion, 0);
    expect(initial.baseRevision, 0);
    final reopened = await MallDraftJournal.open(root: root, vault: vault);
    expect((await reopened.list()).single.name, 'Synthetic empty draft');
    final restored = (await reopened.read(
      'map-one',
      expectedDraftId: 'draft-one',
      expectedDraftRevision: 1,
    ))!;
    expect(restored.snapshot.map, isNull);
    expect(restored.snapshot.views, isEmpty);
    expect(restored.snapshot.media, isEmpty);
    expect(restored.snapshot.floor.id, floor.id);
    final active = await MallStore.open(root: root, vault: TestVault());
    expect(await active.list(), isEmpty);
    expect(await active.activeIds(), isEmpty);
    final catalog = File('${journal.directory.path}/catalog.enc');
    expect(
      await catalog.readAsString(),
      isNot(contains('Synthetic empty draft')),
    );
    expect(await catalog.readAsString(), isNot(contains('map-one')));
    expect(await catalog.readAsString(), isNot(contains('draft-one')));
  });

  test('one current draft per map; exact retry is idempotent, stale different content conflicts', () async {
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    final initial = await journal.save(
      empty('m'),
      draftId: 'one',
      expectedDraftRevision: 0,
    );
    final retry = await journal.save(
      empty('m'),
      draftId: 'one',
      expectedDraftRevision: 0,
    );
    expect(retry.revision, initial.revision);
    expect(retry.updatedAtUtc, initial.updatedAtUtc);
    await expectLater(
      journal.save(empty('m'), draftId: 'other', expectedDraftRevision: 0),
      problem(RouteProblem.conflict),
    );
    await expectLater(
      journal.save(
        empty('other-map'),
        draftId: 'one',
        expectedDraftRevision: 0,
      ),
      problem(RouteProblem.conflict),
    );
    final next = await journal.save(
      empty('m', name: 'New synthetic name'),
      draftId: 'one',
      expectedDraftRevision: 1,
    );
    expect(next.revision, 2);
    await expectLater(
      journal.save(
        empty('m', name: 'Different stale content'),
        draftId: 'one',
        expectedDraftRevision: 1,
      ),
      problem(RouteProblem.conflict),
    );
    await expectLater(journal.discard(initial), problem(RouteProblem.conflict));
    expect((await journal.list()).single.name, 'New synthetic name');
    await journal.discard(next);
    await journal.discard(next);
    expect(await journal.read('m'), isNull);
    await expectLater(
      journal.save(empty('m'), draftId: 'one', expectedDraftRevision: 0),
      problem(RouteProblem.conflict),
    );
    expect(
      (await journal.save(
        empty('m'),
        draftId: 'new',
        expectedDraftRevision: 0,
      )).revision,
      1,
    );
  });

  test('completed graph media roundtrip and checkpoint does not alter active catalog or version', () async {
    final fork = MallFork();
    final active = await MallStore.open(root: root, vault: TestVault());
    final original = await active.saveRecording(fork.recording);
    final activeFile = File('${root.path}/mall_routes_v1/catalog.enc');
    final before = await activeFile.readAsBytes();
    final editor = MallRecording(
      id: original.map.id,
      name: original.map.name,
      floor: floor,
      existing: original,
    );
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    final entry = await journal.save(
      snapshot(editor),
      draftId: 'editing',
      expectedDraftRevision: 0,
    );
    final saved = await journal.read(original.map.id);
    expect(saved!.snapshot.map!.toMap(), original.map.toMap());
    expect(
      saved.snapshot.views.map((v) => v.toMap()),
      original.views.map((v) => v.toMap()),
    );
    expect(saved.snapshot.media, original.media);
    expect(saved.entry.baseRevision, original.revision);
    expect(saved.entry.baseVersion, original.version);
    final next = await journal.save(
      snapshot(editor),
      draftId: 'editing',
      expectedDraftRevision: entry.revision,
    );
    expect(next.revision, 2);
    // Reused authenticated immutable blobs and replaced only journal manifest.
    final folder = Directory(
      '${journal.directory.path}/${routeSha256(utf8.encode('editing'))}',
    );
    expect(
      (await folder.list().where((e) => e is File).length),
      original.media.length + 1,
    );
    expect(await activeFile.readAsBytes(), before);
    expect(
      (await active.readCurrent(original.map.id)).version,
      original.version,
    );
    await journal.discard(next);
    expect(await activeFile.readAsBytes(), before);
    expect(
      (await active.readCurrent(original.map.id)).revision,
      original.revision,
    );
  });

  test('atomic pre-commit interruption keeps previous draft; unknown committed save reconciles and discard is idempotent', () async {
    String? failAt;
    final journal = await MallDraftJournal.open(
      root: root,
      vault: vault,
      checkpoint: (step) async {
        if (step == failAt) {
          throw StateError('synthetic interrupted checkpoint');
        }
      },
    );
    final first = await journal.save(
      empty('m'),
      draftId: 'one',
      expectedDraftRevision: 0,
    );
    failAt = 'beforeDraftCatalogCommit';
    await expectLater(
      journal.save(
        empty('m', name: 'Not committed'),
        draftId: 'one',
        expectedDraftRevision: first.revision,
      ),
      problem(RouteProblem.io),
    );
    expect((await journal.read('m'))!.snapshot.name, first.name);
    failAt = 'afterDraftCatalogCommit';
    final committed = await journal.save(
      empty('m', name: 'Committed but no ack'),
      draftId: 'one',
      expectedDraftRevision: first.revision,
    );
    expect(committed.revision, 2);
    final repeat = await journal.save(
      empty('m', name: 'Committed but no ack'),
      draftId: 'one',
      expectedDraftRevision: first.revision,
    );
    expect(repeat.revision, 2);
    expect((await journal.read('m'))!.snapshot.name, committed.name);
    await journal.discard(committed);
    await journal.discard(committed);
    expect(await journal.list(), isEmpty);
  });

  test(
    'capacity refusal preserves old draft and unrelated active storage',
    () async {
      final journal = await MallDraftJournal.open(
        root: root,
        vault: vault,
        limits: const MallDraftLimits(maxDrafts: 1, libraryBytes: 128 * 1024),
      );
      final old = await journal.save(
        empty('m'),
        draftId: 'one',
        expectedDraftRevision: 0,
      );
      await expectLater(
        journal.save(empty('other'), draftId: 'two', expectedDraftRevision: 0),
        problem(RouteProblem.capacity),
      );
      // Synthetic physical-budget pressure in the sibling active store.
      final pressure = File('${root.path}/mall_routes_v1/fixture-pressure');
      await pressure.writeAsBytes(Uint8List(127 * 1024));
      await expectLater(
        journal.save(
          empty('m', name: 'Rejected update'),
          draftId: 'one',
          expectedDraftRevision: 1,
        ),
        problem(RouteProblem.capacity),
      );
      expect((await journal.read('m'))!.entry.revision, old.revision);
      expect(await pressure.length(), 127 * 1024);
    },
  );

  test('corrupt encrypted payload and unavailable key fail closed, no key recreation', () async {
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    await journal.save(empty('m'), draftId: 'one', expectedDraftRevision: 0);
    final folder = Directory(
      '${journal.directory.path}/${routeSha256(utf8.encode('one'))}',
    );
    final manifest =
        (await folder.list().where((e) => e is File).toList()).single as File;
    await manifest.writeAsBytes([1, 2, 3]);
    await expectLater(journal.read('m'), problem(RouteProblem.corrupt));
    vault.key = null;
    await expectLater(journal.list(), problem(RouteProblem.keyUnavailable));
    expect(vault.key, isNull);
  });

  test(
    'pending reviewed sign and unpaired lift are draft-only, not a live pose',
    () async {
      final fork = MallFork();
      fork.recording.continueFrom(fork.corridor.id);
      final sign = fork.recording.recordSign(mallCapture(MallFork.id, 42));
      fork.recording.confirmSignName(sign.id, 'Synthetic sign');
      fork.recording.recordLiftWait('Lift A');
      final source = fork.recording.journalSnapshot(
        pendingLiftWaitId: fork.corridor.id,
      );
      final journal = await MallDraftJournal.open(root: root, vault: vault);
      await journal.save(source, draftId: 'pending', expectedDraftRevision: 0);
      final record = (await journal.read(MallFork.id))!;
      expect(record.snapshot.pendingLiftWaitId, fork.corridor.id);
      expect(
        record.snapshot.pendingSigns.single.confirmedName,
        'Synthetic sign',
      );
      expect(record.snapshot.pendingSigns.single.recognizedLabels, ['OCR 42']);
      expect(record.snapshot.map!.signs.containsKey(sign.id), isFalse);
      final restored = MallRecording.restoreJournal(record.snapshot);
      expect(restored.incomingId, isNull);
      expect(restored.direction, isNull);
      expect(restored.hasApproach, isFalse);
      expect(restored.pendingSigns.single.confirmedName, 'Synthetic sign');
      expect(
        restored.lifts.singleWhere((l) => l.waitId == fork.corridor.id).exitId,
        isNull,
      );
    },
  );

  test('symlink catalog/folder cannot redirect reads or writes', () async {
    final journal = await MallDraftJournal.open(root: root, vault: vault);
    expect(await journal.list(), isEmpty); // establish test-only key first
    final target = File('${root.path}/outside')
      ..writeAsStringSync('synthetic sentinel');
    final catalog = Link('${journal.directory.path}/catalog.enc');
    await catalog.create(target.path);
    expect(
      await FileSystemEntity.type(catalog.path, followLinks: false),
      FileSystemEntityType.link,
    );
    await expectLater(journal.list(), problem(RouteProblem.corrupt));
    expect(await target.readAsString(), 'synthetic sentinel');
    await catalog.delete();
    final outside = Directory('${root.path}/outside-dir')..createSync();
    final folder = Link(
      '${journal.directory.path}/${routeSha256(utf8.encode('one'))}',
    );
    await folder.create(outside.path);
    await expectLater(
      journal.save(empty('m'), draftId: 'one', expectedDraftRevision: 0),
      problem(RouteProblem.corrupt),
    );
    expect(await outside.list().isEmpty, true);
  });
}
