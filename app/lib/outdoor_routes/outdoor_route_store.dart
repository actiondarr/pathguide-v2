import 'dart:convert';
import 'dart:typed_data';

import '../route_memory/encrypted_route_store.dart';
import '../route_memory/route_package.dart';
import '../route_memory/route_token.dart';
import 'outdoor_track.dart';

class OutdoorVersionLimit extends RouteStoreFailure {
  const OutdoorVersionLimit(this.limit) : super(RouteProblem.capacity);
  final int limit;
}

class OutdoorRouteStore {
  OutdoorRouteStore(this.store);
  final EncryptedRouteStore store;

  static Future<OutdoorRouteStore> open() async =>
      OutdoorRouteStore(await EncryptedRouteStore.open(outdoor: true));

  static String newId() => newRouteToken();

  Future<RouteLibraryListing> list() => store.list();

  Future<RouteSnapshot> read(RouteLibraryEntry entry) =>
      store.read(entry.id, version: entry.draftVersion ?? entry.activeVersion);

  Future<RouteLibraryEntry> _entry(String id) async {
    final matches = (await list()).routes.where((item) => item.id == id);
    if (matches.length != 1) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return matches.single;
  }

  bool _sameEntry(RouteLibraryEntry a, RouteLibraryEntry b) =>
      a.id == b.id &&
      a.revision == b.revision &&
      a.problem == null &&
      b.problem == null &&
      a.name == b.name &&
      a.activeVersion == b.activeVersion &&
      a.draftVersion == b.draftVersion &&
      jsonEncode(a.versions) == jsonEncode(b.versions);

  /// Checks the currently selected version and its authenticated contents.
  /// Historical files can still be read separately but do not qualify here.
  Future<RouteSnapshot> readCurrentSelection(
    RouteLibraryEntry expected, {
    required int version,
    String? manifestSha,
  }) async {
    final latest = await _entry(expected.id);
    if (!_sameEntry(expected, latest) ||
        (latest.activeVersion != version && latest.draftVersion != version)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final snapshot = await store.read(expected.id, version: version);
    if ((manifestSha != null && manifestSha != snapshot.manifestSha) ||
        !_sameEntry(latest, await _entry(expected.id))) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return snapshot;
  }

  Future<void> checkRevisionRoom(
    RouteLibraryEntry expected,
    RouteSnapshot source,
  ) async {
    await readCurrentSelection(
      expected,
      version: source.version,
      manifestSha: source.manifestSha,
    );
    if (expected.versions.length >= store.limits.versionsPerRoute) {
      throw OutdoorVersionLimit(store.limits.versionsPerRoute);
    }
  }

  /// History pruning retains monotonic allocation, so the next number may
  /// exceed max(known versions) + 1. A lost write receipt instead requires
  /// one new current version, all prior versions, and the exact next catalog
  /// revision. It must not recover an older matching historical file.
  int? _recordedSuccessor(
    RouteLibraryEntry latest,
    int expectedRevision,
    List<int> previousVersions,
  ) {
    final selected = latest.draftVersion ?? latest.activeVersion;
    if (previousVersions.isEmpty ||
        selected == null ||
        latest.problem != null ||
        latest.revision != expectedRevision + 1 ||
        selected <= previousVersions.reduce((a, b) => a > b ? a : b) ||
        latest.versions.length != previousVersions.length + 1 ||
        !latest.versions.contains(selected) ||
        !latest.versions.toSet().containsAll(previousVersions)) {
      return null;
    }
    return selected;
  }

  bool _sameSnapshot(RouteSnapshot actual, RouteSnapshot expected) =>
      actual.document.id == expected.document.id &&
      actual.version == expected.version &&
      actual.manifestSha == expected.manifestSha &&
      actual.published == expected.published &&
      actual.displayName == expected.displayName &&
      jsonEncode(actual.document.toMap()) ==
          jsonEncode(expected.document.toMap());

  /// Historical media is authenticated by the existing encrypted read. This
  /// method neither changes the selected version nor uses history to navigate.
  Future<RouteSnapshot> readHistorical(
    RouteLibraryEntry entry,
    int version,
  ) async {
    if (!entry.versions.contains(version) ||
        !_sameEntry(await _entry(entry.id), entry)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final historical = await store.read(entry.id, version: version);
    if (historical.document.outdoor == null ||
        !_sameEntry(await _entry(entry.id), entry)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return historical;
  }

  static bool canRestore(RouteSnapshot target) {
    final track = target.document.outdoor;
    return track != null &&
        target.document.compatible &&
        track.replayable &&
        (target.published || track.partiallyReplayable);
  }

  /// Deliberate companion selection, never an automatic rollback. Require the
  /// exact catalog revision, both immutable manifests, and a readback receipt.
  Future<RouteSnapshot> restoreVersion(
    RouteLibraryEntry entry,
    RouteSnapshot source,
    RouteSnapshot target,
  ) async {
    if (!entry.versions.contains(target.version) ||
        source.document.id != entry.id ||
        target.document.id != entry.id ||
        source.version != (entry.draftVersion ?? entry.activeVersion) ||
        source.version == target.version ||
        !canRestore(target)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    if (!_sameEntry(await _entry(entry.id), entry) ||
        !_sameSnapshot(await read(entry), source) ||
        !_sameSnapshot(await readHistorical(entry, target.version), target)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    try {
      await store.restoreOutdoorRecording(
        entry.id,
        target.version,
        expectedRevision: entry.revision,
      );
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown) rethrow;
      // An interrupted acknowledgement still needs the exact readback below.
    }
    final latest = await _entry(entry.id);
    final actual = await read(latest);
    if (latest.problem != null ||
        latest.revision != entry.revision + 1 ||
        latest.name != target.displayName ||
        jsonEncode(latest.versions) != jsonEncode(entry.versions) ||
        latest.activeVersion != (target.published ? target.version : null) ||
        latest.draftVersion != (target.published ? null : target.version) ||
        !_sameSnapshot(actual, target) ||
        actual.reverseApproval != null) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return actual;
  }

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
    if (!entry.versions.contains(original.version) ||
        !_sameSnapshot(
          await store.read(entry.id, version: original.version),
          original,
        )) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final latest = await _entry(entry.id);
    if (!_sameEntry(latest, entry) &&
        _recordedSuccessor(latest, entry.revision, entry.versions) == null) {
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
      // Restoring old history must not reuse an existing version number.
      recoverVersion: 1,
      previousVersions: entry.versions,
    );
  }

  Future<RouteSnapshot> _save(
    RouteDocument document, {
    required int expectedRevision,
    required int recoverVersion,
    List<int> previousVersions = const [],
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
      // The successor must be the CURRENT committed result of this exact
      // revision. A matching historical document is insufficient after any
      // intervening catalog update or rollback.
      var persistedVersion = recoverVersion;
      if (expectedRevision > 0) {
        final successor = _recordedSuccessor(
          await _entry(document.id),
          expectedRevision,
          previousVersions,
        );
        if (successor == null) rethrow;
        persistedVersion = successor;
      }
      bool initialSelection(RouteLibraryEntry e) =>
          e.revision == 1 &&
          e.problem == null &&
          e.versions.length == 1 &&
          e.versions.single == recoverVersion &&
          (e.draftVersion ?? e.activeVersion) == recoverVersion;
      if (expectedRevision == 0 && !initialSelection(await _entry(document.id))) {
        rethrow;
      }
      final persisted = await store.read(
        document.id,
        version: persistedVersion,
      );
      // Recheck selection after the authenticated historical read.
      if (expectedRevision > 0 &&
          _recordedSuccessor(
                await _entry(document.id),
                expectedRevision,
                previousVersions,
              ) !=
              persistedVersion) {
        rethrow;
      }
      if (expectedRevision == 0 && !initialSelection(await _entry(document.id))) {
        rethrow;
      }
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
