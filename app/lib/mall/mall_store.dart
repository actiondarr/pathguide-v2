import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier, compute;

import '../route_memory/encrypted_route_store.dart';
import '../route_memory/route_localizer.dart';
import '../route_memory/route_package.dart';
import '../route_memory/route_landmark_client.dart';
import 'mall_map.dart';
import 'mall_share_package.dart';
import 'mall_share_cloud.dart';
import 'mall_share_origin.dart';
export 'mall_share_package.dart' show MallSharePreview;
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

/// A short-lived account generation for one read, import or browsing
/// presentation. A -> B -> A is a new generation, not the original grant.
class MallCloudAccountScope extends ChangeNotifier {
  MallCloudAccountScope._(this._cloud) : uid = _cloud.currentUid {
    _subscription = _cloud.accountChanges.listen((value) {
      if (value != uid || _cloud.currentUid != uid) _invalidate();
    }, onError: (Object _) => _invalidate());
  }
  final MallShareCloud _cloud;
  final String? uid;
  StreamSubscription<String?>? _subscription;
  bool _invalidated = false, _closed = false;
  bool get valid =>
      !_closed && !_invalidated && uid != null && uid == _cloud.currentUid;
  void _invalidate() {
    if (_closed || _invalidated) return;
    _invalidated = true;
    notifyListeners();
  }

  void require() {
    if (!valid) {
      throw const MallSharedAccessFailure(MallSnapshotAccess.unverified);
    }
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

class MallStore {
  MallStore._(this._store, this._cloud);
  final MallShareCloud _cloud;
  String? get cloudUserId => _cloud.currentUid;
  MallCloudAccountScope cloudAccountScope() => MallCloudAccountScope._(_cloud);
  bool sameCloudReader(MallSavedMap saved) =>
      saved.shareOrigin?.isCloud != true ||
      (saved.cloudReaderUid != null && saved.cloudReaderUid == cloudUserId);
  final _grantEpoch = <String, int>{};
  final EncryptedRouteStore _store;

  static Future<MallStore> open({
    Directory? root,
    RouteKeyVault? vault,
    Future<void> Function(String)? checkpoint,
    MallShareCloud? shareCloud,
  }) async => MallStore._(
    await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
      checkpoint: checkpoint,
    ),
    shareCloud ?? MallShareCloud(),
  );

  Future<List<RouteLibraryEntry>> list() async => (await _store.list()).routes;

  Future<void> checkRecordingStorage() => _store.checkRecordingStorage();

  Future<List<String>> activeIds() => _store.activeMallIds();

  Future<bool> isCurrent(MallSavedMap saved) async =>
      sameCloudReader(saved) &&
      await _store.isActive(
        saved.map.id,
        saved.version,
        saved.revision,
        saved.catalogClosures,
      ) &&
      sameCloudReader(saved);

  int get catalogGeneration => _store.mallCatalogGeneration;
  Stream<void> get catalogChanges => _store.mallCatalogChanges;

  /// One-way invalidation for a running trip; never authorizes a new map.
  Stream<void> invalidations(MallSavedMap saved) => _store.mallInvalidations(
    saved.map.id,
    saved.version,
    saved.revision,
    saved.catalogClosures,
  );

  Future<MallSavedMap> read(
    RouteLibraryEntry entry, {
    MallCloudAccountScope? accountScope,
  }) => readCurrent(entry.id, accountScope: accountScope);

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

  Future<MallSavedMap> readCurrent(
    String id, {
    MallCloudAccountScope? accountScope,
  }) async {
    final scope = accountScope ?? cloudAccountScope();
    try {
      final state = await _store.readActiveMall(id);
      final origin = state.shareOrigin;
      void Function()? requireReceipt;
      if (origin != null && origin.isCloud) {
        requireReceipt = await _requireCloudAccess(
          origin,
          scope: scope,
          remember: true,
        );
        if (!await _store.isActive(
          id,
          state.snapshot.version,
          state.revision,
          state.passages,
        )) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        requireReceipt();
      }
      final snapshot = state.snapshot;
      var map = snapshot.document.mall!;
      if (map.name != snapshot.displayName) {
        map = MallMap.fromMap(map.id, snapshot.displayName, map.toMap());
      }
      for (final passage in state.passages.entries) {
        map = map.withPassageStatus(passage.key, blocked: passage.value);
      }
      requireReceipt?.call();
      return MallSavedMap(
        map,
        snapshot.version,
        state.revision,
        snapshot.document.views,
        state.media,
        catalogClosures: state.passages,
        shareOrigin: origin,
        cloudReaderUid: origin?.isCloud == true ? scope.uid : null,
      );
    } finally {
      if (accountScope == null) scope.dispose();
    }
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

  Future<void Function()> _requireCloudAccess(
    MallShareOrigin origin, {
    required MallCloudAccountScope scope,
    bool remember = false,
    bool Function()? stillCurrent,
  }) async {
    if (!identical(scope._cloud, _cloud)) {
      throw const MallSharedAccessFailure(MallSnapshotAccess.unverified);
    }
    scope.require();
    final ticket = (_grantEpoch[origin.localId] ?? 0) + 1;
    _grantEpoch[origin.localId] = ticket;
    void requireReceipt() {
      scope.require();
      if (stillCurrent?.call() == false ||
          _grantEpoch[origin.localId] != ticket) {
        throw const MallSharedAccessFailure(MallSnapshotAccess.unverified);
      }
    }

    final result = await _cloud.checkSnapshot(
      ownerUid: origin.ownerUid!,
      shareId: origin.shareId!,
      version: origin.cloudVersion!,
      digest: origin.digest,
    );
    requireReceipt();
    if (remember && result != MallSnapshotAccess.unverified) {
      await _store.noteCloudAccess(
        origin.localId,
        origin,
        result == MallSnapshotAccess.allowed,
      );
      requireReceipt();
    }
    if (result != MallSnapshotAccess.allowed) {
      throw MallSharedAccessFailure(result);
    }
    return requireReceipt;
  }

  Stream<MallSnapshotAccess> watchSharedTrip(MallSavedMap saved) {
    final origin = saved.shareOrigin!;
    return _cloud
        .watchSnapshot(
          ownerUid: origin.ownerUid!,
          shareId: origin.shareId!,
          version: origin.cloudVersion!,
        )
        .map((access) {
          if (access == MallSnapshotAccess.noAccess ||
              access == MallSnapshotAccess.newerVersion) {
            // Fence older in-flight verifications before forwarding the denial.
            // Do not delay stopping directions for a catalogue write. Only an
            // independent, fresh callable result can make this copy active again.
            _grantEpoch[origin.localId] =
                (_grantEpoch[origin.localId] ?? 0) + 1;
            unawaited(_rememberDenied(origin));
          }
          return access;
        });
  }

  Future<void> _rememberDenied(MallShareOrigin origin) async {
    try {
      await _store.noteCloudAccess(origin.localId, origin, false);
    } catch (_) {
      // Cache only. A failed write never grants access on the next read.
    }
  }

  /// Called once when beginning/resuming a cloud-copy navigation session,
  /// not for each camera frame. A map fetched while browsing is not a grant.
  Future<void> recheckSharedTrip(
    MallSavedMap saved, {
    bool Function()? stillCurrent,
  }) async {
    final origin = saved.shareOrigin;
    if (origin == null || !origin.isCloud) return;
    final scope = cloudAccountScope();
    try {
      if (!sameCloudReader(saved)) {
        throw const MallSharedAccessFailure(MallSnapshotAccess.unverified);
      }
      final requireReceipt = await _requireCloudAccess(
        origin,
        scope: scope,
        remember: true,
        stillCurrent: stillCurrent,
      );
      if (!await isCurrent(saved)) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      requireReceipt();
    } finally {
      scope.dispose();
    }
  }

  /// Export only the authenticated current snapshot, including its active
  /// closure overlay. Never export a draft or a selected historical version.
  Future<Uint8List> exportShared(String id) async {
    final current = await readCurrent(id);
    if (current.shareOrigin?.isCloud == true) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final bytes =
        current.media.values.fold<int>(0, (n, b) => n + b.length) <
            2 * 1024 * 1024
        ? MallShareCodec.encode(current)
        : await compute(MallShareCodec.encode, current);
    if (!await isCurrent(current)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return bytes;
  }

  static MallSharePreview _previewOffThread(Uint8List bytes) =>
      MallShareCodec.decode(bytes).preview;

  Future<MallSharePreview> previewSharedAsync(Uint8List bytes) =>
      bytes.length < 2 * 1024 * 1024
      ? Future.value(previewShared(bytes))
      : compute(_previewOffThread, bytes);

  MallSharePreview previewShared(Uint8List bytes) =>
      MallShareCodec.decode(bytes).preview;

  /// User explicitly approves the exact bytes previewed. A changed file,
  /// unsupported fingerprint, or interrupted rebuild cannot create a partial
  /// navigable map. Existing maps and their revision numbers are never touched.
  Future<MallSavedMap> importShared(
    Uint8List input, {
    required String confirmedDigest,
    MallShareAnalyzer? analyzeOnReceiver,
    String? cloudOwnerUid,
    String? cloudShareId,
    int? cloudVersion,
  }) async {
    if (input.length > MallShareCodec.maxBytes) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
    final scope = cloudAccountScope();
    try {
      final owned = Uint8List.fromList(input);
      final package = owned.length < 2 * 1024 * 1024
          ? MallShareCodec.decode(owned)
          : await compute(MallShareCodec.decode, owned);
      final preview = package.preview;
      if (preview.digest != confirmedDigest) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final origin = MallShareOrigin(
        preview.sourceId,
        preview.version,
        preview.revision,
        preview.digest,
        ownerUid: cloudOwnerUid,
        shareId: cloudShareId,
        cloudVersion: cloudVersion,
      );
      final id = origin.localId;
      if (origin.isCloud) await _requireCloudAccess(origin, scope: scope);
      if ((await activeIds()).contains(id)) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final analyzer = analyzeOnReceiver == null ? RouteLandmarkClient() : null;
      try {
        final copy = await package.localCopy(
          id,
          analyzeOnReceiver ??
              (frame) => analyzer!.analyze(frame, includeText: false),
        );
        // Keep the source name visible while distinguishing explicit snapshots
        // in a destination/recording list, including two independently sent maps.
        final suffix =
            ' · v${preview.version}.r${preview.revision} · ${preview.digest.substring(0, 6)}';
        var prefix = '';
        for (final r in preview.name.runes) {
          final ch = String.fromCharCode(r);
          if (prefix.length + ch.length + suffix.length > 120) break;
          prefix += ch;
        }
        final named = MallMap.fromMap(
          id,
          '${prefix.trimRight()}$suffix',
          copy.map.toMap(),
        );
        final requireReceipt = origin.isCloud
            ? await _requireCloudAccess(origin, scope: scope)
            : null;
        final saved = await _save(
          named,
          0,
          copy.views,
          copy.media,
          shareOrigin: origin,
          cloudReaderUid: origin.isCloud ? scope.uid : null,
        );
        requireReceipt?.call();
        return saved;
      } finally {
        analyzer?.dispose();
      }
    } finally {
      scope.dispose();
    }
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
    Map<String, Uint8List> media, {
    MallShareOrigin? shareOrigin,
    String? cloudReaderUid,
  }) async {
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
        shareOrigin: shareOrigin,
      );
      final named = snapshot.displayName == map.name
          ? map
          : MallMap.fromMap(map.id, snapshot.displayName, map.toMap());
      return MallSavedMap(
        named,
        snapshot.version,
        revision + 1,
        views,
        media,
        shareOrigin: shareOrigin,
        cloudReaderUid: cloudReaderUid,
      );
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

class MallSharedAccessFailure extends RouteStoreFailure {
  const MallSharedAccessFailure(this.access) : super(RouteProblem.conflict);
  final MallSnapshotAccess access;
}
