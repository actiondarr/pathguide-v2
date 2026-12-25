import 'dart:convert';
import 'dart:typed_data';

import '../route_memory/encrypted_route_store.dart';
import '../route_memory/route_package.dart';
import '../route_memory/route_token.dart';
import 'outdoor_track.dart';

class OutdoorRouteStore {
  OutdoorRouteStore(this.store);
  final EncryptedRouteStore store;

  static Future<OutdoorRouteStore> open() async =>
      OutdoorRouteStore(await EncryptedRouteStore.open(outdoor: true));

  static String newId() => newRouteToken();

  Future<RouteLibraryListing> list() => store.list();

  Future<RouteSnapshot> read(RouteLibraryEntry entry) =>
      store.read(entry.id, version: entry.draftVersion ?? entry.activeVersion);

  Future<RouteSnapshot> setReverseApproval(
    RouteLibraryEntry entry,
    RouteSnapshot snapshot,
    Set<int> verifiedSegments,
  ) => store.setOutdoorReverseApproval(
    entry.id,
    version: snapshot.version,
    manifestSha: snapshot.manifestSha,
    expectedRevision: entry.revision,
    verifiedSegments: verifiedSegments,
  );

  Future<void> rename(RouteLibraryEntry entry, String name) => store.rename(
    entry.id,
    name,
    expectedRevision: entry.revision,
    expectedName: entry.name,
  );

  Future<void> delete(RouteLibraryEntry entry) => store.delete(
    entry.id,
    expectedRevision: entry.revision,
    expectedName: entry.problem == null ? entry.name : null,
  );

  Future<Map<String, Uint8List>> readMedia(RouteSnapshot snapshot) =>
      store.readMediaBatch(snapshot.document.id, snapshot.version);

  RouteDocument _document(
    String id,
    String name,
    OutdoorTrack track,
    List<CapturedRouteView> views,
  ) => RouteDocument(
    id: id,
    name: name,
    buildingId: 'outdoor',
    nodes: const [],
    edges: const [],
    source: RouteContentSource.outdoor,
    outdoor: track,
    views: views,
    featureRevision: views.isEmpty
        ? 'p0-synthetic-v1'
        : 'vision-featureprint-v1',
    preprocessRevision: views.isEmpty ? 'none-synthetic' : 'upright-jpeg-v1',
  );

  Future<RouteSnapshot> save(
    String id,
    String name,
    OutdoorTrack track, {
    List<CapturedRouteView> views = const [],
    Map<String, List<int>> media = const {},
  }) async {
    final document = _document(id, name, track, views);
    return _save(
      document,
      expectedRevision: 0,
      media: media,
      recoverVersion: 1,
    );
  }

  // Captured media belongs to its actual routeId and must not be retagged to
  // manufacture a copy. Hybrid edits retain the original version and write
  // an explicitly reviewed new version under the same identity and CAS.
  Future<RouteSnapshot> saveRevision(
    RouteLibraryEntry entry,
    RouteSnapshot original,
    OutdoorTrack track, {
    List<CapturedRouteView>? views,
    Map<String, List<int>>? media,
    String? name,
  }) async {
    if (entry.id != original.document.id ||
        original.version != (entry.draftVersion ?? entry.activeVersion) ||
        original.document.outdoor == null ||
        entry.name != original.displayName) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final previousPassages = original.document.outdoor!.coveredPassages;
    final newPassages = {for (final p in track.coveredPassages) p.id: p};
    if (previousPassages.any(
      (p) => jsonEncode(p.toMap()) != jsonEncode(newPassages[p.id]?.toMap()),
    )) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final previousViews = original.document.views;
    final updatedViews = views ?? previousViews;
    final byId = {for (final v in updatedViews) v.viewId: v};
    if (previousViews.any(
      (v) => jsonEncode(v.toMap()) != jsonEncode(byId[v.viewId]?.toMap()),
    )) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final document = _document(
      entry.id,
      name ?? original.displayName,
      track,
      updatedViews,
    );
    return _save(
      document,
      expectedRevision: entry.revision,
      media: media ?? await readMedia(original),
      // The current selected version is always the latest saved draft or
      // active version. The store allocates the next version transactionally.
      recoverVersion: original.version + 1,
    );
  }

  Future<RouteSnapshot> _save(
    RouteDocument document, {
    required int expectedRevision,
    required int recoverVersion,
    required Map<String, List<int>> media,
  }) async {
    try {
      return await store.save(
        document,
        token: store.capture(document.id),
        expectedRevision: expectedRevision,
        activate: document.complete,
        media: media,
      );
    } on RouteStoreFailure catch (e) {
      if (e.problem != RouteProblem.outcomeUnknown &&
          e.problem != RouteProblem.conflict) {
        rethrow;
      }
      // The original v1 may have committed before its acknowledgement.
      // Initial-save retry has historically preserved the committed name
      // even if the companion typed a different display name when retrying.
      // Everything else, including track, owned visual references and
      // provenance, must match. The encrypted store already verified the
      // supplied media before reporting conflict; read verifies stored media.
      // An explicit revision edit must instead match its entire document.
      final persisted = await store.read(document.id, version: recoverVersion);
      final actual = persisted.document.toMap();
      final requested = document.toMap();
      if (expectedRevision == 0 && recoverVersion == 1) {
        actual.remove('name');
        requested.remove('name');
      }
      if (jsonEncode(actual) == jsonEncode(requested)) {
        return persisted;
      }
      rethrow;
    }
  }
}
