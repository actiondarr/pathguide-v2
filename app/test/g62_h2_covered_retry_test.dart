import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g62_h2_covered_schema_test.dart' as fixture;
import 'outdoor_route_fixtures.dart' show at;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late OutdoorRouteStore store;
  late OutdoorTrack track;
  late List<CapturedRouteView> views;
  late Map<String, List<int>> media;
  late bool loseAcknowledgement;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('g62-v1-retry-');
    loseAcknowledgement = false;
    store = OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: root,
        vault: TestVault(),
        outdoor: true,
        checkpoint: (step) async {
          if (loseAcknowledgement && step == 'afterCatalogCommit') {
            loseAcknowledgement = false;
            throw StateError('Synthetic acknowledgement lost');
          }
        },
      ),
    );
    final passage = fixture.passage();
    track = fixture.trackWith([passage]);
    final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
        .readAsBytesSync();
    views = [];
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
  });

  tearDown(() async => root.delete(recursive: true));

  Matcher fails(RouteProblem problem) =>
      isA<RouteStoreFailure>().having((e) => e.problem, 'problem', problem);

  Future<RouteSnapshot> initial() => store.save(
    'route',
    'Original covered route',
    track,
    views: views,
    media: media,
  );

  test('schema11 lost initial acknowledgement and changed retry name preserve original v1 and real media', () async {
    loseAcknowledgement = true;
    final original = await initial();
    expect(loseAcknowledgement, isFalse);
    final retried = await store.save(
      'route',
      'Typed a different name',
      track,
      views: views,
      media: media,
    );
    expect(retried.document.name, 'Original covered route');
    expect(retried.version, 1);
    expect(retried.manifestSha, original.manifestSha);
    expect(retried.document.toMap(), original.document.toMap());
    expect(await store.readMedia(retried), media);
    final entry = (await store.list()).routes.single;
    expect(entry.name, 'Original covered route');
    expect(entry.versions, [1]);
    expect((await store.read(entry)).manifestSha, original.manifestSha);
  });

  test('same id retry refuses altered track, actual reference or bytes under unchanged SHA', () async {
    final original = await initial();
    final changedTrack = track.withManualGapConnection(
      0,
      connected: true,
      confirmedAt: at(100),
    );
    await expectLater(
      store.save('route', 'New name', changedTrack, views: views, media: media),
      throwsA(fails(RouteProblem.conflict)),
    );
    final replacementFeature = Uint8List.fromList([241, 2, 3]);
    final replacementSha = sha256.convert(replacementFeature).toString();
    final replacement = CapturedRouteView.fromMap({
      ...views.first.toMap(),
      'featureSha': replacementSha,
      'featureBytes': replacementFeature.length,
    });
    final replacementMedia = {...media}
      ..remove(views.first.featureSha)
      ..[replacementSha] = replacementFeature;
    // This payload is genuinely hashed and structurally valid, but is not
    // the immutable evidence of the already committed route.
    await expectLater(
      store.save(
        'route',
        'New name',
        track,
        views: [replacement, ...views.skip(1)],
        media: replacementMedia,
      ),
      throwsA(fails(RouteProblem.conflict)),
    );
    final corrupt = {
      ...media,
      views.first.featureSha!: [9, 2, 3],
    };
    // Same manifest and length, wrong bytes. The underlying encrypted store
    // must reject this before initial-save recovery can compare manifests.
    await expectLater(
      store.save('route', 'New name', track, views: views, media: corrupt),
      throwsA(fails(RouteProblem.invalid)),
    );
    // The captured provenance belongs to the original route ID.
    await expectLater(
      store.save('other-route', 'New name', track, views: views, media: media),
      throwsA(fails(RouteProblem.invalid)),
    );
    final entry = (await store.list()).routes.single;
    expect(entry.versions, [1]);
    final persisted = await store.read(entry);
    expect(persisted.manifestSha, original.manifestSha);
    expect(await store.readMedia(persisted), media);
  });

  test(
    'explicit same-id revision retries still require exact name and document',
    () async {
      final original = await initial();
      final entry = (await store.list()).routes.single;
      final edited = track.withManualGapConnection(
        0,
        connected: true,
        confirmedAt: at(100),
      );
      loseAcknowledgement = true;
      final committed = await store.saveRevision(
        entry,
        original,
        edited,
        name: 'Reviewed second version',
      );
      expect(committed.version, 2);
      expect(committed.document.name, 'Reviewed second version');
      final exact = await store.saveRevision(
        entry,
        original,
        edited,
        name: 'Reviewed second version',
      );
      expect(exact.manifestSha, committed.manifestSha);
      await expectLater(
        store.saveRevision(
          entry,
          original,
          edited,
          name: 'Different revision name',
        ),
        throwsA(fails(RouteProblem.conflict)),
      );
      final latest = (await store.list()).routes.single;
      expect(latest.versions, [1, 2]);
      expect((await store.read(latest)).manifestSha, committed.manifestSha);
      expect(
        (await store.store.read('route', version: 1)).manifestSha,
        original.manifestSha,
      );
      expect(await store.readMedia(committed), media);
    },
  );
}
