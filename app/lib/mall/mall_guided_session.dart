import 'dart:convert';

import '../route_memory/route_package.dart';
import 'mall_draft_journal.dart';
import 'mall_recording.dart';
import 'mall_store.dart';

/// Journal identity is independent of the active mall version. Nothing here
/// asserts physical location or preserves a live camera lease.
class MallGuidedSession {
  MallGuidedSession._(
    this.recording,
    this.store,
    this.journal,
    this._entry, {
    this.pendingLiftWaitId,
  });

  final MallRecording recording;
  final MallStore store;
  final MallDraftJournal journal;
  MallDraftEntry _entry;
  MallDraftEntry get entry => _entry;
  String? pendingLiftWaitId;
  bool _busy = false;

  static Future<void> _checkBase(
    MallStore store,
    String id,
    String name,
    int baseVersion,
    int baseRevision,
  ) async {
    final item = (await store.list()).where((r) => r.id == id).firstOrNull;
    if (baseRevision == 0 && baseVersion == 0 && item == null) return;
    if (item == null ||
        item.problem != null ||
        item.name != name ||
        item.revision != baseRevision ||
        item.activeVersion != baseVersion) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
  }

  /// Manual capture and pose confirmations belong to exactly one saved draft.
  /// Checking both catalogs rejects replies from another copy of the recorder
  /// before changing in-memory topology. Checkpoint CAS remains authoritative.
  Future<void> verifyBase() async {
    final expected = _entry;
    await _checkBase(
      store,
      recording.id,
      recording.name,
      recording.baseVersion,
      recording.baseRevision,
    );
    final current = (await journal.list())
        .where((e) => e.mapId == expected.mapId && !e.isArchived)
        .firstOrNull;
    if (!identical(expected, _entry) ||
        current == null ||
        current.draftId != expected.draftId ||
        current.revision != expected.revision) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
  }

  static Future<MallGuidedSession> begin(
    MallRecording recording,
    MallStore store,
    MallDraftJournal journal, {
    String? draftId,
  }) async {
    await _checkBase(
      store,
      recording.id,
      recording.name,
      recording.baseVersion,
      recording.baseRevision,
    );
    final entry = await journal.save(
      recording.journalSnapshot(),
      draftId: draftId ?? MallRecording.newId(),
      expectedDraftRevision: 0,
    );
    return MallGuidedSession._(recording, store, journal, entry);
  }

  static Future<MallGuidedSession> restore(
    MallDraftEntry entry,
    MallStore store,
    MallDraftJournal journal,
  ) async {
    final record = await journal.read(
      entry.mapId,
      expectedDraftId: entry.draftId,
      expectedDraftRevision: entry.revision,
    );
    if (record == null) throw const RouteStoreFailure(RouteProblem.notFound);
    await _checkBase(
      store,
      entry.mapId,
      entry.name,
      entry.baseVersion,
      entry.baseRevision,
    );
    return MallGuidedSession._(
      MallRecording.restoreJournal(record.snapshot),
      store,
      journal,
      record.entry,
      pendingLiftWaitId: record.snapshot.pendingLiftWaitId,
    );
  }

  /// Recover an interrupted publication acknowledgement without creating a
  /// new version. Exact graph, reference identities and base successor only.
  static Future<MallSavedMap?> reconcilePublished(
    MallDraftEntry entry,
    MallStore store,
    MallDraftJournal journal,
  ) async {
    final record = await journal.read(
      entry.mapId,
      expectedDraftId: entry.draftId,
      expectedDraftRevision: entry.revision,
    );
    final snapshot = record?.snapshot;
    if (snapshot == null ||
        snapshot.map == null ||
        snapshot.pendingSigns.isNotEmpty) {
      return null;
    }
    final active = (await store.list())
        .where((r) => r.id == entry.mapId)
        .firstOrNull;
    if (active == null ||
        active.problem != null ||
        active.revision != entry.baseRevision + 1 ||
        active.activeVersion == null) {
      return null;
    }
    final saved = await store.readCurrent(entry.mapId);
    if (saved.map.name != snapshot.name ||
        jsonEncode(saved.map.toMap()) != jsonEncode(snapshot.map!.toMap()) ||
        jsonEncode(saved.views.map((v) => v.toMap()).toList()) !=
            jsonEncode(snapshot.views.map((v) => v.toMap()).toList())) {
      return null;
    }
    return saved;
  }

  Future<void> checkpoint({void Function()? onVerifying}) async {
    if (_busy) throw const RouteStoreFailure(RouteProblem.busy);
    _busy = true;
    try {
      await _checkBase(
        store,
        recording.id,
        recording.name,
        recording.baseVersion,
        recording.baseRevision,
      );
      _entry = await journal.save(
        recording.journalSnapshot(pendingLiftWaitId: pendingLiftWaitId),
        draftId: _entry.draftId,
        expectedDraftRevision: _entry.revision,
        onVerifying: onVerifying,
      );
    } finally {
      _busy = false;
    }
  }

  /// Called only after explicit full-map review and Save. Checkpoint before the
  /// CAS publication; a failed publication keeps the encrypted journal.
  Future<MallSavedMap> publish() async {
    await checkpoint();
    if (_busy) throw const RouteStoreFailure(RouteProblem.busy);
    _busy = true;
    try {
      return await store.saveRecording(recording);
    } finally {
      _busy = false;
    }
  }

  /// Separate cleanup so a post-publication failure cannot be mistaken for a
  /// failure to save the actual map. The caller reports cleanup pending.
  Future<void> discardJournal() => journal.discard(_entry);
}
