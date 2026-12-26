import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g62_h2_covered_schema_test.dart' as fixture;
import 'outdoor_route_fixtures.dart' show at;
import 'support/g15_capture.dart';

class HistoryFixture {
  late final Directory root;
  late final OutdoorRouteStore store;
  late final RouteSnapshot v1, v2;
  late final RouteLibraryEntry v2Entry;
  late final Map<String, List<int>> media;
  bool loseAcknowledgement = false;

  Future<RouteLibraryEntry> get entry async =>
      (await store.list()).routes.single;

  Future<void> prepare() async {
    root = await Directory.systemTemp.createTemp('g64-outdoor-history-');
    store = OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: root,
        vault: TestVault(),
        outdoor: true,
        checkpoint: (step) async {
          if (loseAcknowledgement && step == 'afterCatalogCommit') {
            loseAcknowledgement = false;
            throw StateError('Lost synthetic acknowledgement');
          }
        },
      ),
    );
    final passage = fixture.passage();
    final track = fixture.trackWith([passage]);
    final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
        .readAsBytesSync();
    final views = <CapturedRouteView>[];
    media = {};
    for (final (i, anchor) in passage.anchors.indexed) {
      final jpeg = Uint8List.fromList([
        ...grid.take(2),
        255,
        254,
        0,
        3,
        i + 1,
        ...grid.skip(2),
      ]);
      final feature = Uint8List.fromList([i + 1, 2, 3]);
      final imageSha = sha256.convert(jpeg).toString();
      final featureSha = sha256.convert(feature).toString();
      media[imageSha] = jpeg;
      media[featureSha] = feature;
      views.add(
        CapturedRouteView.fromMap({
          ...fixture.view(anchor, i + 1).toMap(),
          'imageSha': imageSha,
          'imageBytes': jpeg.length,
          'featureSha': featureSha,
          'featureBytes': feature.length,
        }),
      );
    }
    final saved = await store.save(
      'route',
      'Synthetic covered walk',
      track,
      views: views,
      media: media,
    );
    v1 = await store.setReverseApproval(await entry, saved, {0});
    v2 = await store.saveRevision(
      await entry,
      v1,
      track.withManualGapConnection(0, connected: true, confirmedAt: at(100)),
    );
    v2Entry = await entry;
  }

  Future<void> dispose() => root.delete(recursive: true);
}

Matcher conflict() => isA<RouteStoreFailure>().having(
  (e) => e.problem,
  'problem',
  RouteProblem.conflict,
);

Future<void> visible(WidgetTester t, Finder finder) async {
  for (var i = 0; i < 1200; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await t.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) {
      await t.pumpAndSettle();
      return;
    }
  }
  expect(finder, findsOneWidget);
}

Future<void> realTap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await t.runAsync(() async {
    await t.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 25));
  });
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('encrypted history restoration is exact, partial remains partial; next version after rollback is v3 and only current matching receipt is recoverable', () async {
    final f = HistoryFixture();
    await f.prepare();
    addTearDown(f.dispose);
    final v1 = f.v1, v2 = f.v2, store = f.store;
    expect(v1.canReplayReverse, isTrue);
    expect(v1.document.outdoor!.partiallyReplayable, isTrue);
    expect(v2.document.outdoor!.manualGapConnections, isNotEmpty);
    final prior = await store.readHistorical(f.v2Entry, 1);
    expect(prior.manifestSha, v1.manifestSha);
    expect(prior.canReplayReverse, isTrue);
    expect((await store.read(await f.entry)).version, 2);
    final counterfeit = RouteSnapshot(prior.document, 1, false, '0' * 64);
    await expectLater(
      store.restoreVersion(f.v2Entry, v2, counterfeit),
      throwsA(conflict()),
    );
    f.loseAcknowledgement = true;
    final restored = await store.restoreVersion(f.v2Entry, v2, prior);
    expect(f.loseAcknowledgement, isFalse);
    final restoredEntry = await f.entry;
    expect(restoredEntry.draftVersion, 1);
    expect(restoredEntry.activeVersion, isNull);
    expect(restoredEntry.versions, [1, 2]);
    expect(restored.published, isFalse);
    expect(restored.document.outdoor!.partiallyReplayable, isTrue);
    expect(restored.manifestSha, v1.manifestSha);
    expect(restored.document.toMap(), v1.document.toMap());
    expect(restored.reverseApproval, isNull);
    expect((await store.read(restoredEntry)).canReplayReverse, isFalse);
    expect(await store.readMedia(restored), f.media);
    final persisted2 = await store.readHistorical(restoredEntry, 2);
    expect(persisted2.manifestSha, v2.manifestSha);
    expect(await store.readMedia(persisted2), f.media);
    await expectLater(
      store.restoreVersion(f.v2Entry, v2, prior),
      throwsA(conflict()),
    );

    // Repeated exact revision after acknowledgement loss must be v3,
    // not historical v2. Old version's camera identity and hashes survive.
    final nextTrack = restored.document.outdoor!.withManualGapConnection(
      0,
      connected: true,
      confirmedAt: at(200),
    );
    f.loseAcknowledgement = true;
    final v3 = await store.saveRevision(restoredEntry, restored, nextTrack);
    expect(v3.version, 3);
    expect(f.loseAcknowledgement, isFalse);
    final retry = await store.saveRevision(restoredEntry, restored, nextTrack);
    expect(retry.manifestSha, v3.manifestSha);
    expect((await f.entry).versions, [1, 2, 3]);
    await expectLater(
      store.saveRevision(
        restoredEntry,
        restored,
        restored.document.outdoor!.withManualGapConnection(
          0,
          connected: true,
          confirmedAt: at(300),
        ),
      ),
      throwsA(conflict()),
    );
    final head = await f.entry;
    final selected1 = await store.readHistorical(head, 1);
    await store.restoreVersion(head, v3, selected1);
    // A previous successful v3 is no longer current. Do NOT return it as a
    // successful retry just because its historical manifest matches.
    await expectLater(
      store.saveRevision(restoredEntry, restored, nextTrack),
      throwsA(conflict()),
    );
    expect((await f.entry).versions, [1, 2, 3]);
    expect((await store.read(await f.entry)).version, 1);
    for (var version = 1; version <= 3; version++) {
      final historical = await store.store.read('route', version: version);
      expect(await store.readMedia(historical), f.media);
    }
    // Explicit maintenance in this synthetic store retains v1 but deletes
    // intervening versions. The late receipt must recover v4, not assume v2.
    await store.store.pruneHistory();
    final pruned = await f.entry;
    expect(pruned.versions, [1]);
    final base = await store.read(pruned);
    f.loseAcknowledgement = true;
    final v4 = await store.saveRevision(pruned, base, nextTrack);
    expect(v4.version, 4);
    expect(f.loseAcknowledgement, isFalse);
    expect((await f.entry).versions, [1, 4]);
    final afterPruneRetry = await store.saveRevision(pruned, base, nextTrack);
    expect(afterPruneRetry.manifestSha, v4.manifestSha);
    await expectLater(
      store.saveRevision(pruned, base, nextTrack, name: 'Changed'),
      throwsA(conflict()),
    );
  });

  testWidgets(
    'actual list to history preview, cancel, confirm restore, then list without navigation or historical return approval',
    (t) async {
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final f = HistoryFixture();
      await t.runAsync(f.prepare);
      addTearDown(f.dispose);
      var opened = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Scaffold(
            body: OutdoorRouteList(
              settings: AppSettings.memory(language: AppLanguage.english),
              mode: OutdoorRouteListMode.ready,
              openStore: () async => f.store,
              replayBuilder: (_, _) {
                opened++;
                return const Scaffold(body: Text('Replay'));
              },
            ),
          ),
        ),
      );
      final name = find.text('Synthetic covered walk');
      await visible(t, name);
      await realTap(
        t,
        find.byTooltip('Preview outdoor route "Synthetic covered walk"'),
      );
      await visible(t, find.byType(OutdoorRoutePreviewPage));
      await realTap(t, find.byKey(const ValueKey('outdoor-history')));
      await realTap(t, find.byKey(const ValueKey('outdoor-history-version-1')));
      await visible(t, find.byType(OutdoorRecordingHistoryPage));
      expect(find.textContaining('Historical review only.'), findsOneWidget);
      expect(find.byKey(const ValueKey('outdoor-manual-gap-0')), findsNothing);
      expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
      await realTap(t, find.byKey(const ValueKey('outdoor-history-restore')));
      await realTap(t, find.byKey(const ValueKey('outdoor-history-cancel')));
      expect(find.byType(OutdoorRecordingHistoryPage), findsOneWidget);
      expect((await t.runAsync(() async => await f.entry))!.draftVersion, 2);
      await realTap(t, find.byKey(const ValueKey('outdoor-history-restore')));
      expect(
        find.textContaining('Return directions need a new review'),
        findsOneWidget,
      );
      await captureG15(t, 'g64-outdoor-history-confirm');
      await realTap(t, find.byKey(const ValueKey('outdoor-history-confirm')));
      await visible(t, name);
      expect(find.byType(OutdoorRecordingHistoryPage), findsNothing);
      expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
      expect(opened, 0);
      final selected = (await t.runAsync(
        () async => f.store.read(await f.entry),
      ))!;
      expect(selected.version, 1);
      expect(selected.reverseApproval, isNull);
      expect(selected.document.outdoor!.partiallyReplayable, isTrue);
      expect((await t.runAsync(() async => await f.entry))!.versions, [1, 2]);
      await captureG15(t, 'g64-outdoor-history-restored-list');
      expect(t.takeException(), isNull);
    },
  );
}
