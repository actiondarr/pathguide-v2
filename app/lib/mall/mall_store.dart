import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../route_memory/encrypted_route_store.dart';
import '../route_memory/route_localizer.dart';
import '../route_memory/route_package.dart';
import 'mall_map.dart';
import 'mall_recording.dart';

/// A verified historical recording, deliberately not a MallSavedMap.
/// It cannot be supplied as today's navigation map.
class MallHistoricalMap {
  MallHistoricalMap._(
    this.map,
    this.version,
    Iterable<String> retired,
    this.doorHistoryIncomplete,
    this.latestPhotoAt,
  ) : retiredDoorConflicts = Set.unmodifiable(retired);
  final Set<String> retiredDoorConflicts;
  final bool doorHistoryIncomplete;
  final DateTime? latestPhotoAt; // Not a version publication timestamp.
  final MallMap map;
  final int version;

  Set<String> unrepresentableClosures(MallSavedMap current) => {
    for (final passage in current.map.segments.values)
      if (passage.blocked && !map.segments.containsKey(passage.id)) passage.id,
  };
}

class MallRollbackRetiredDoorConflict extends MallRollbackClosureConflict {
  const MallRollbackRetiredDoorConflict();
}

class MallRollbackClosureConflict extends RouteStoreFailure {
  const MallRollbackClosureConflict() : super(RouteProblem.conflict);
}

class MallStore {
  MallStore._(this._store);
  final EncryptedRouteStore _store;

  static Future<MallStore> open({
    Directory? root,
    RouteKeyVault? vault,
    Future<void> Function(String)? checkpoint,
  }) async => MallStore._(
    await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
      checkpoint: checkpoint,
    ),
  );

  Future<List<RouteLibraryEntry>> list() async => (await _store.list()).routes;

  Future<void> checkRecordingStorage() => _store.checkRecordingStorage();

  Future<List<String>> activeIds() => _store.activeMallIds();

  Future<bool> isCurrent(MallSavedMap saved) => _store.isActive(
    saved.map.id,
    saved.version,
    saved.revision,
    saved.catalogClosures,
  );

  int get catalogGeneration => _store.mallCatalogGeneration;
  Stream<void> get catalogChanges => _store.mallCatalogChanges;

  /// One-way invalidation for a running trip; never authorizes a new map.
  Stream<void> invalidations(MallSavedMap saved) => _store.mallInvalidations(
    saved.map.id,
    saved.version,
    saved.revision,
    saved.catalogClosures,
  );

  Future<MallSavedMap> read(RouteLibraryEntry entry) => readCurrent(entry.id);

  Future<void> rename(RouteLibraryEntry entry, String name) => _store.rename(
    entry.id,
    name,
    expectedRevision: entry.revision,
    expectedName: entry.name,
  );

  Future<void> delete(RouteLibraryEntry entry) => _store.delete(
    entry.id,
    expectedRevision: entry.revision,
    expectedName: entry.name,
  );

  Future<MallSavedMap> readCurrent(String id) async {
    final state = await _store.readActiveMall(id);
    final snapshot = state.snapshot;
    var map = snapshot.document.mall!;
    if (map.name != snapshot.displayName) {
      map = MallMap.fromMap(map.id, snapshot.displayName, map.toMap());
    }
    for (final passage in state.passages.entries) {
      map = map.withPassageStatus(passage.key, blocked: passage.value);
    }
    return MallSavedMap(
      map,
      snapshot.version,
      state.revision,
      snapshot.document.views,
      state.media,
      catalogClosures: state.passages,
    );
  }

  /// Only published, compatible and authenticated versions are eligible.
  Future<List<int>> historicalVersions(MallSavedMap current) async {
    final row = (await list())
        .where((row) => row.id == current.map.id)
        .firstOrNull;
    if (row == null ||
        row.activeVersion != current.version ||
        row.revision != current.revision) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return List.unmodifiable(row.rollbackVersions.reversed);
  }

  Future<MallHistoricalMap> readHistorical(
    MallSavedMap current,
    int version,
  ) async {
    if (version <= 0 || version == current.version) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
    // EncryptedRouteStore.read authenticates the manifest and every original
    // media blob, including the ones omitted from this read-only projection.
    final snapshot = await _store.read(current.map.id, version: version);
    final map = snapshot.document.mall;
    if (!snapshot.published || !snapshot.document.compatible || map == null) {
      throw const RouteStoreFailure(RouteProblem.incompatible);
    }
    final doors = await _store.inspectMallDoorRestore(
      map.id,
      version,
      expectedRevision: current.revision,
      expectedActiveVersion: current.version,
    );
    final times =
        snapshot.document.views
            .map((v) => DateTime.tryParse(v.savedAtUtc))
            .nonNulls
            .toList()
          ..sort();
    return MallHistoricalMap._(
      map,
      snapshot.version,
      doors.retired,
      doors.missingHistory,
      times.lastOrNull,
    );
  }

  /// A restore selects an existing authenticated recording; it never creates
  /// a new one. Current closures cannot be lost, even when the older graph
  /// cannot represent them. The underlying store repeats that check with the
  /// catalog revision guard inside its lock.
  Future<MallSavedMap> rollback(MallSavedMap current, int version) async {
    final latest = await readCurrent(current.map.id);
    if (latest.version != current.version ||
        latest.revision != current.revision) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final target = await readHistorical(latest, version);
    if (target.doorHistoryIncomplete) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    if (target.retiredDoorConflicts.isNotEmpty) {
      throw const MallRollbackRetiredDoorConflict();
    }
    if (target.unrepresentableClosures(latest).isNotEmpty) {
      throw const MallRollbackClosureConflict();
    }
    final expectedClosed = {
      for (final passage in latest.map.segments.values)
        if (passage.blocked) passage.id,
      for (final passage in target.map.segments.values)
        if (passage.blocked) passage.id,
    };
    try {
      await _store.rollback(
        latest.map.id,
        version,
        expectedRevision: latest.revision,
      );
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown) rethrow;
    }
    // A lost acknowledgement is not a successful restore unless the exact
    // requested version, next revision and conservative closure set are
    // independently read from the authenticated persisted current map.
    try {
      final restored = await readCurrent(latest.map.id);
      if (restored.version == version &&
          restored.revision == latest.revision + 1 &&
          restored.map.segments.keys.toSet().length ==
              target.map.segments.length &&
          restored.map.segments.keys.every(target.map.segments.containsKey) &&
          restored.map.segments.values.every(
            (passage) => passage.blocked == expectedClosed.contains(passage.id),
          )) {
        return restored;
      }
    } catch (_) {
      // Neither a read failure nor a different revision establishes success.
    }
    throw const RouteStoreFailure(RouteProblem.outcomeUnknown);
  }

  Future<MallSavedMap> saveRecording(MallRecording draft) async {
    final saved = await _save(
      draft.build(),
      draft.baseRevision,
      draft.views,
      draft.media,
    );
    draft.markCommitted();
    return saved;
  }

  Future<MallSavedMap> setPassageStatus(
    MallSavedMap saved,
    String segmentId, {
    required bool blocked,
  }) async {
    try {
      await _store.setMallPassageStatus(
        saved.map.id,
        segmentId,
        version: saved.version,
        expectedRevision: saved.revision,
        blocked: blocked,
      );
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown) rethrow;
      final latest = await readCurrent(saved.map.id);
      if (latest.version != saved.version ||
          latest.map.segments[segmentId]?.blocked != blocked) {
        rethrow;
      }
      return latest;
    }
    return readCurrent(saved.map.id);
  }

  Future<MallSavedMap> _save(
    MallMap map,
    int revision,
    Iterable<CapturedRouteView> views,
    Map<String, Uint8List> media,
  ) async {
    final document = RouteDocument(
      id: map.id,
      name: map.name,
      buildingId: map.id,
      nodes: const [],
      edges: const [],
      source: RouteContentSource.mall,
      mall: map,
      views: views.toList(),
      featureRevision: RouteLocalizer.featureRevision,
      preprocessRevision: RouteLocalizer.preprocessRevision,
    );
    try {
      final snapshot = await _store.save(
        document,
        token: _store.capture(map.id),
        expectedRevision: revision,
        activate: true,
        media: media,
      );
      final named = snapshot.displayName == map.name
          ? map
          : MallMap.fromMap(map.id, snapshot.displayName, map.toMap());
      return MallSavedMap(named, snapshot.version, revision + 1, views, media);
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown &&
          error.problem != RouteProblem.conflict) {
        rethrow;
      }
      // Retrying the same recording must not add another version if the first
      // transaction committed but its acknowledgement was interrupted.
      final current = (await list())
          .where((entry) => entry.id == map.id)
          .firstOrNull;
      if (current == null || current.revision != revision + 1) rethrow;
      final persisted = await _store.read(
        map.id,
        version: current.activeVersion,
      );
      if (jsonEncode(persisted.document.toMap()) !=
          jsonEncode(document.toMap())) {
        rethrow;
      }
      return readCurrent(map.id);
    }
  }
}
