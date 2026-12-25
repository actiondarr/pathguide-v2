import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g62_h2_covered_schema_test.dart' as fixture;
import 'outdoor_route_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late OutdoorRouteStore store;
  late RouteSnapshot snapshot;
  late Map<String, List<int>> media;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('g62-binding-');
    store = OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: root,
        vault: TestVault(),
        outdoor: true,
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
      final imageSha = sha256.convert(jpeg).toString(),
          featureSha = sha256.convert(feature).toString();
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
    snapshot = await store.save(
      'route',
      'Bound outdoor',
      track,
      views: views,
      media: media,
    );
  });
  tearDown(() async => root.delete(recursive: true));
  test('exact selected binding, unrelated route safe, changed version rejects old binding', () async {
    final bound = await store.store.readBoundOutdoorMedia(snapshot);
    expect(bound.media, media);
    expect(await store.store.isBoundOutdoorCurrent(bound), true);
    expect(() => bound.media.values.first[0] = 10, throwsUnsupportedError);
    await store.save(
      'other',
      'Other route',
      routeWith([(0, 0), (15, 0), (30, 0)]),
    );
    expect(await store.store.isBoundOutdoorCurrent(bound), true);
    final entry = (await store.list()).routes.singleWhere(
      (e) => e.id == 'route',
    );
    final changed = snapshot.document.outdoor!.withManualGapConnection(
      0,
      connected: true,
      confirmedAt: at(100),
    );
    final next = await store.saveRevision(entry, snapshot, changed);
    expect(await store.store.isBoundOutdoorCurrent(bound), false);
    await expectLater(
      store.store.readBoundOutdoorMedia(snapshot),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(
      (await store.store.read('route', version: 1)).manifestSha,
      snapshot.manifestSha,
    );
    final boundNext = await store.store.readBoundOutdoorMedia(next);
    expect(boundNext.media, media);
    expect(await store.store.isBoundOutdoorCurrent(boundNext), true);
  });
  test('reverse approval change revokes current immutable binding', () async {
    await expectLater(
      store.store.readBoundOutdoorMedia(snapshot, requireReverse: true),
      throwsA(isA<RouteStoreFailure>()),
    );
    final entry = (await store.list()).routes.single;
    final approved = await store.setReverseApproval(entry, snapshot, {0, 1});
    expect(approved.canReplayReverse, true);
    final bound = await store.store.readBoundOutdoorMedia(
      approved,
      requireReverse: true,
    );
    expect(await store.store.isBoundOutdoorCurrent(bound), true);
    final current = (await store.list()).routes.single;
    await store.setReverseApproval(current, approved, {});
    expect(await store.store.isBoundOutdoorCurrent(bound), false);
    await expectLater(
      store.store.readBoundOutdoorMedia(approved, requireReverse: true),
      throwsA(isA<RouteStoreFailure>()),
    );
  });
  test('initial binding refuses corrupt media and live envelope/catalog authentication fails closed', () async {
    final bound = await store.store.readBoundOutdoorMedia(snapshot);
    final files = await store.store.directory
        .list(recursive: true)
        .where(
          (f) =>
              f is File &&
              f.path.endsWith('.enc') &&
              !f.path.endsWith('/catalog.enc'),
        )
        .cast<File>()
        .toList();
    expect(files, hasLength(5));
    var envelopeRejected = 0;
    for (final f in files) {
      final bytes = await f.readAsBytes();
      await f.writeAsBytes([...bytes, 32]);
      await expectLater(
        store.store.readBoundOutdoorMedia(snapshot),
        throwsA(isA<RouteStoreFailure>()),
      );
      if (!await store.store.isBoundOutdoorCurrent(bound)) envelopeRejected++;
      await f.writeAsBytes(bytes);
    }
    // The live binding authenticates the version envelope and its media index;
    // actual media bytes were already authenticated into immutable memory.
    expect(envelopeRejected, 1);
    expect(await store.store.isBoundOutdoorCurrent(bound), true);
    final cat = File('${store.store.directory.path}/catalog.enc');
    await cat.writeAsString('broken');
    expect(await store.store.isBoundOutdoorCurrent(bound), false);
  });
}
