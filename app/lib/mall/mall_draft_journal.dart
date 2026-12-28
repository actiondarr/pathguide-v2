import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import '../route_memory/encrypted_route_store.dart';
import '../route_memory/route_file_policy.dart';
import '../route_memory/route_localizer.dart';
import '../route_memory/route_package.dart';
import '../route_memory/route_store_files.dart';
import '../route_memory/route_token.dart';
import 'mall_map.dart';

class MallDraftLimits {
  const MallDraftLimits({
    this.maxDrafts = 8,
    this.draftBytes = 64 * 1024 * 1024,
    this.libraryBytes = 256 * 1024 * 1024,
  });
  final int maxDrafts, draftBytes, libraryBytes;
}

/// Companion-reviewed sign metadata; never a navigation reference until the
/// existing manual review flow commits it to the completed graph.
class MallDraftPendingSign {
  MallDraftPendingSign({
    required this.id,
    required this.nodeId,
    required this.reference,
    this.segmentId,
    this.order,
    this.confirmedName,
    List<String> recognizedLabels = const [],
  }) : recognizedLabels = List.unmodifiable(recognizedLabels);
  final String id, nodeId;
  final CapturedRouteView reference;
  final String? segmentId, confirmedName;
  final int? order;
  final List<String> recognizedLabels;

  Map<String, Object?> toMap() => {
    'id': id,
    'nodeId': nodeId,
    'reference': reference.toMap(),
    'segmentId': segmentId,
    'order': order,
    'confirmedName': confirmedName,
    'recognizedLabels': recognizedLabels,
  };
  factory MallDraftPendingSign.fromMap(Map<String, dynamic> map) =>
      MallDraftPendingSign(
        id: map['id'] as String,
        nodeId: map['nodeId'] as String,
        reference: CapturedRouteView.fromMap(
          Map<String, dynamic>.from(map['reference'] as Map),
        ),
        segmentId: map['segmentId'] as String?,
        order: map['order'] as int?,
        confirmedName: map['confirmedName'] as String?,
        recognizedLabels: (map['recognizedLabels'] as List).cast<String>(),
      );
}

/// Data only. No active camera/session state, unselected candidates or live
/// pose may be restored. The recorder must re-confirm a physical position.
class MallDraftSnapshot {
  MallDraftSnapshot({
    required this.mapId,
    required this.name,
    required this.floor,
    required this.baseVersion,
    required this.baseRevision,
    required this.map,
    required Iterable<CapturedRouteView> views,
    required Map<String, Uint8List> media,
    Iterable<String> committedSegmentIds = const [],
    Iterable<MallDraftPendingSign> pendingSigns = const [],
    this.pendingLiftWaitId,
    this.lastRecordedAnchorId,
    this.repairSegmentId,
    Iterable<String> repairShopIds = const [],
  }) : repairShopIds = Set.unmodifiable(repairShopIds),
       views = List.unmodifiable(views),
       media = Map.unmodifiable({
         for (final e in media.entries)
           e.key: Uint8List.fromList(e.value).asUnmodifiableView(),
       }),
       committedSegmentIds = Set.unmodifiable(committedSegmentIds),
       pendingSigns = List.unmodifiable(pendingSigns);

  final String mapId, name;
  final MallFloor floor;
  final int baseVersion, baseRevision;
  final MallMap? map;
  final List<CapturedRouteView> views;
  final Map<String, Uint8List> media;
  final Set<String> committedSegmentIds;
  final List<MallDraftPendingSign> pendingSigns;
  final String? pendingLiftWaitId;
  // A historical label only. Never a restored physical location.
  final String? lastRecordedAnchorId, repairSegmentId;
  final Set<String> repairShopIds;

  Map<String, Object?> _state() => {
    'schema': 1,
    'mapId': mapId,
    'name': name,
    'floor': {'id': floor.id, 'label': floor.label},
    'baseVersion': baseVersion,
    'baseRevision': baseRevision,
    'map': map?.toMap(),
    'views': views.map((v) => v.toMap()).toList(),
    'committedSegmentIds': committedSegmentIds.toList()..sort(),
    'pendingSigns': pendingSigns.map((s) => s.toMap()).toList(),
    'pendingLiftWaitId': pendingLiftWaitId,
    if (lastRecordedAnchorId != null)
      'lastRecordedAnchorId': lastRecordedAnchorId,
    if (repairSegmentId != null) 'repairSegmentId': repairSegmentId,
    if (repairShopIds.isNotEmpty)
      'repairShopIds': repairShopIds.toList()..sort(),
  };

  factory MallDraftSnapshot._decode(
    Map<String, dynamic> value,
    Map<String, Uint8List> media,
  ) {
    if (value['schema'] != 1) {
      throw const RouteStoreFailure(RouteProblem.incompatible);
    }
    final id = value['mapId'] as String, name = value['name'] as String;
    final f = value['floor'] as Map;
    return MallDraftSnapshot(
      mapId: id,
      name: name,
      floor: MallFloor(f['id'] as String, f['label'] as String),
      baseVersion: value['baseVersion'] as int,
      baseRevision: value['baseRevision'] as int,
      map: value['map'] == null
          ? null
          : MallMap.fromMap(
              id,
              name,
              Map<String, dynamic>.from(value['map'] as Map),
            ),
      views: (value['views'] as List).map(
        (v) => CapturedRouteView.fromMap(Map<String, dynamic>.from(v as Map)),
      ),
      media: media,
      committedSegmentIds: (value['committedSegmentIds'] as List)
          .cast<String>(),
      pendingLiftWaitId: value['pendingLiftWaitId'] as String?,
      lastRecordedAnchorId: value['lastRecordedAnchorId'] as String?,
      repairSegmentId: value['repairSegmentId'] as String?,
      repairShopIds: (value['repairShopIds'] as List? ?? const [])
          .cast<String>(),
      pendingSigns: (value['pendingSigns'] as List).map(
        (s) =>
            MallDraftPendingSign.fromMap(Map<String, dynamic>.from(s as Map)),
      ),
    );
  }
}

class MallDraftEntry {
  const MallDraftEntry({
    required this.draftId,
    required this.mapId,
    required this.name,
    required this.baseVersion,
    required this.baseRevision,
    required this.revision,
    required this.updatedAtUtc,
  });
  final String draftId, mapId, name;
  final int baseVersion, baseRevision, revision;
  final DateTime updatedAtUtc;
  // Where it is indexed, not part of the immutable recording payload.
  bool get isArchived => this is _ArchivedMallDraftEntry;

  Map<String, Object?> _map() => {
    'draftId': draftId,
    'mapId': mapId,
    'name': name,
    'baseVersion': baseVersion,
    'baseRevision': baseRevision,
    'revision': revision,
    'updatedAtUtc': updatedAtUtc.toIso8601String(),
  };
  factory MallDraftEntry._decode(Map value) {
    final entry = MallDraftEntry(
      draftId: value['draftId'] as String,
      mapId: value['mapId'] as String,
      name: value['name'] as String,
      baseVersion: value['baseVersion'] as int,
      baseRevision: value['baseRevision'] as int,
      revision: value['revision'] as int,
      updatedAtUtc: DateTime.parse(value['updatedAtUtc'] as String),
    );
    if (!RouteDocument.validId(entry.draftId) ||
        !RouteDocument.validId(entry.mapId) ||
        !MallMap.validLabel(entry.name) ||
        entry.revision <= 0 ||
        !_validBase(entry.baseVersion, entry.baseRevision) ||
        !entry.updatedAtUtc.isUtc) {
      throw const FormatException();
    }
    return entry;
  }
}

class _ArchivedMallDraftEntry extends MallDraftEntry {
  _ArchivedMallDraftEntry(MallDraftEntry source)
    : super(
        draftId: source.draftId,
        mapId: source.mapId,
        name: source.name,
        baseVersion: source.baseVersion,
        baseRevision: source.baseRevision,
        revision: source.revision,
        updatedAtUtc: source.updatedAtUtc,
      );
}

class MallDraftRecord {
  const MallDraftRecord(this.entry, this.snapshot);
  final MallDraftEntry entry;
  final MallDraftSnapshot snapshot;
}

bool _validBase(int version, int revision) =>
    version >= 0 && revision >= 0 && ((version == 0) == (revision == 0));

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

String _digest(Map<String, Object?> state) =>
    routeSha256(utf8.encode(jsonEncode(_canonical(state))));

/// Independent protected journal. Shared mall storage gate and active OS lock
/// serialize aggregate budget checks with published versions without ever
/// publishing this journal or adding an active catalog version.
class MallDraftJournal {
  MallDraftJournal._(
    this.directory,
    this._active,
    this._vault,
    this._files,
    this.limits,
    this._checkpoint,
  );
  final Directory directory, _active;
  final RouteKeyVault _vault;
  final RouteStoreFiles _files;
  final MallDraftLimits limits;
  final Future<void> Function(String)? _checkpoint;
  final _cipher = AesGcm.with256bits();
  static const _scope = 'pathguide/device-local/mall-drafts/v1';
  static const _catalogLimit = 2 * 1024 * 1024;
  static const _manifestLimit = 8 * 1024 * 1024;
  static const _maxTombstones = 1024;
  static final _fileName = RegExp(r'^[a-f0-9]{32}\.enc$');
  File get _catalogFile => File('${directory.path}/catalog.enc');

  static Future<MallDraftJournal> open({
    Directory? root,
    RouteKeyVault? vault,
    Future<void> Function(String)? checkpoint,
    MallDraftLimits? limits,
  }) async {
    try {
      final policy = root == null && Platform.isIOS
          ? await RouteFilePolicy.open(mallDraft: true)
          : null;
      final activePolicy = policy == null
          ? null
          : await RouteFilePolicy.open(mall: true);
      final support =
          root ??
          (policy == null
              ? await getApplicationSupportDirectory()
              : policy.directory.parent);
      final journal =
          policy?.directory ?? Directory('${support.path}/mall_drafts_v1');
      final active =
          activePolicy?.directory ??
          Directory('${support.path}/mall_routes_v1');
      for (final dir in [journal, active]) {
        final type = await FileSystemEntity.type(dir.path, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          await dir.create(recursive: true);
        } else if (type != FileSystemEntityType.directory) {
          throw const FormatException();
        }
      }
      return MallDraftJournal._(
        Directory(await journal.resolveSymbolicLinks()),
        Directory(await active.resolveSymbolicLinks()),
        vault ?? DeviceRouteKeyVault.mallDraft(),
        RouteStoreFiles(policy),
        limits ?? const MallDraftLimits(),
        checkpoint,
      );
    } on RouteStoreFailure {
      rethrow;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.io);
    }
  }

  Directory _folder(String draftId) =>
      Directory('${directory.path}/${routeSha256(utf8.encode(draftId))}');

  Future<T> _locked<T>(Future<T> Function(SecretKey) action) =>
      MallStorageBudgetGate.run(_active.parent, () async {
        RandomAccessFile? activeLock, journalLock;
        try {
          for (final dir in [_active, directory]) {
            final type = await FileSystemEntity.type(
              '${dir.path}/.lock',
              followLinks: false,
            );
            if (type != FileSystemEntityType.file &&
                type != FileSystemEntityType.notFound) {
              throw const RouteStoreFailure(RouteProblem.corrupt);
            }
          }
          activeLock = await File('${_active.path}/.lock')
              .open(mode: FileMode.append);
          journalLock = await File('${directory.path}/.lock')
              .open(mode: FileMode.append);
          try {
            await activeLock.lock(FileLock.exclusive);
            await journalLock.lock(FileLock.exclusive);
          } on FileSystemException {
            throw const RouteStoreFailure(RouteProblem.busy);
          }
          return await action(await _key());
        } on RouteStoreFailure {
          rethrow;
        } catch (_) {
          throw const RouteStoreFailure(RouteProblem.io);
        } finally {
          await journalLock?.close();
          await activeLock?.close();
        }
      });

  Future<SecretKey> _key() async {
    try {
      var bytes = await _vault.read();
      if (bytes == null) {
        await for (final file in directory.list(
          recursive: true,
          followLinks: false,
        )) {
          if (file is Link || (file is File && !file.path.endsWith('/.lock'))) {
            throw const RouteStoreFailure(RouteProblem.keyUnavailable);
          }
        }
        bytes = [for (var i = 0; i < 32; i++) Random.secure().nextInt(256)];
        await _vault.write(bytes);
      }
      if (bytes.length != 32) {
        throw const RouteStoreFailure(RouteProblem.keyUnavailable);
      }
      return SecretKey(bytes);
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.keyUnavailable);
    }
  }

  Future<List<int>> _seal(List<int> bytes, SecretKey key, String aad) async {
    final box = await _cipher.encrypt(
      bytes,
      secretKey: key,
      aad: utf8.encode('$_scope/$aad'),
    );
    return utf8.encode(
      jsonEncode({
        'nonce': base64Encode(box.nonce),
        'data': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      }),
    );
  }

  Future<List<int>> _unseal(
    File file,
    SecretKey key,
    String aad, {
    required int limit,
    String? sha,
  }) async {
    try {
      final envelope = jsonDecode(
        utf8.decode(await _files.read(file, limit: limit, expectedSha: sha)),
      ) as Map;
      return await _cipher.decrypt(
        SecretBox(
          base64Decode(envelope['data'] as String),
          nonce: base64Decode(envelope['nonce'] as String),
          mac: Mac(base64Decode(envelope['mac'] as String)),
        ),
        secretKey: key,
        aad: utf8.encode('$_scope/$aad'),
      );
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  Map<String, dynamic> _empty() => {
    'schema': 1,
    'owner': 'device-local-mall-drafts',
    'drafts': <String, dynamic>{},
    'discarded': <String, dynamic>{},
  };

  Future<Map<String, dynamic>> _catalog(SecretKey key) async {
    final type = await FileSystemEntity.type(
      _catalogFile.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      // A new journal may have empty folders after a pre-commit failure.
      // Immutable payloads without their authenticated catalog are not a new
      // empty journal; preserve them and refuse a silent replacement.
      await for (final file in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (file is Link || (file is File && file.path.endsWith('.enc'))) {
          throw const RouteStoreFailure(RouteProblem.corrupt);
        }
      }
      return _empty();
    }
    if (type != FileSystemEntityType.file) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
    try {
      final cat = jsonDecode(
        utf8.decode(
          await _unseal(_catalogFile, key, 'catalog', limit: _catalogLimit),
        ),
      ) as Map<String, dynamic>;
      if (cat['schema'] != 1 || cat['owner'] != 'device-local-mall-drafts') {
        throw const RouteStoreFailure(RouteProblem.incompatible);
      }
      final drafts = cat['drafts'] as Map;
      final discarded = cat['discarded'] as Map;
      if (drafts.length > 8 || discarded.length > _maxTombstones) {
        throw const FormatException();
      }
      final archived = (cat['archives'] ??= <String, dynamic>{}) as Map;
      if (archived.length > 8) throw const FormatException();
      final ids = <String>{};
      for (final (isArchive, row) in [
        for (final row in drafts.entries) (false, row),
        for (final row in archived.entries) (true, row),
      ]) {
        final info = row.value as Map;
        final entry = MallDraftEntry._decode(info['entry'] as Map);
        if ((isArchive ? entry.draftId : entry.mapId) != row.key ||
            !ids.add(entry.draftId) ||
            discarded.containsKey(entry.draftId) ||
            !_fileName.hasMatch(info['file'] as String) ||
            !CapturedRouteView.validSha(info['sha'] as String) ||
            !CapturedRouteView.validSha(info['digest'] as String)) {
          throw const FormatException();
        }
        final media = info['media'] as Map;
        if (media.length > 2 * MallMap.maxReferences) {
          throw const FormatException();
        }
        final files = <String>{info['file'] as String};
        for (final blob in media.entries) {
          final value = blob.value as Map;
          if (!CapturedRouteView.validSha(blob.key as String) ||
              !_fileName.hasMatch(value['file'] as String) ||
              !files.add(value['file'] as String) ||
              !CapturedRouteView.validSha(value['sha'] as String)) {
            throw const FormatException();
          }
        }
      }
      for (final row in discarded.entries) {
        if (!RouteDocument.validId(row.key as String) || row.value != true) {
          throw const FormatException();
        }
      }
      return cat;
    } on RouteStoreFailure {
      rethrow;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  Future<void> _step(String step) async => _checkpoint?.call(step);
  Future<int> _bytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var sum = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) sum += await entity.length();
      if (entity is Link) throw const RouteStoreFailure(RouteProblem.corrupt);
    }
    return sum;
  }

  Future<void> _budget(
    int add, {
    Directory? folder,
    int draftAdd = 0,
    bool maintenance = false,
  }) async {
    final reserve = min(_catalogLimit, limits.libraryBytes ~/ 4);
    final journalBytes = await _bytes(directory),
        activeBytes = await _bytes(_active);
    if (journalBytes + activeBytes + add >
            limits.libraryBytes - (maintenance ? 0 : reserve) ||
        (folder != null &&
            await _bytes(folder) + draftAdd > limits.draftBytes)) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
  }

  Future<void> _commit(
    Map<String, dynamic> cat,
    SecretKey key, {
    bool maintenance = false,
  }) async {
    final bytes = await _seal(utf8.encode(jsonEncode(cat)), key, 'catalog');
    if (bytes.length > _catalogLimit) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
    await _budget(bytes.length, maintenance: maintenance);
    final temp = File('${directory.path}/${newRouteToken()}.tmp');
    try {
      await _files.write(temp, bytes);
      await _step('beforeDraftCatalogCommit');
    } catch (_) {
      await _remove(temp);
      rethrow;
    }
    try {
      await _files.rename(temp, _catalogFile.path);
      await _step('afterDraftCatalogCommit');
    } catch (_) {
      await _remove(temp);
      throw const RouteStoreFailure(RouteProblem.outcomeUnknown);
    }
  }

  Future<void> _remove(File file) async {
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    } catch (_) {
      /* Protected orphan remains counted, never deletes active data. */
    }
  }

  Future<void> _cleanup(Map? info, {Map? keep}) async {
    if (info == null) return;
    final entry = MallDraftEntry._decode(info['entry'] as Map);
    final folder = _folder(entry.draftId);
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    final retained = <String>{
      if (keep != null) keep['file'] as String,
      if (keep != null)
        for (final b in (keep['media'] as Map).values) b['file'] as String,
    };
    final files = <String>{
      info['file'] as String,
      for (final b in (info['media'] as Map).values) b['file'] as String,
    }..removeAll(retained);
    for (final name in files) {
      await _remove(File('${folder.path}/$name'));
    }
  }

  Future<List<MallDraftEntry>> list() => _locked((key) async {
    final cat = await _catalog(key);
    return (cat['drafts'] as Map).values
        .map((v) => MallDraftEntry._decode(v['entry'] as Map))
        .toList(growable: false);
  });

  /// One catalog snapshot; a concurrent archive can never appear both active
  /// and read-only (or disappear from both parts of this list).
  Future<List<MallDraftEntry>> listForReview() => _locked((key) async {
    final cat = await _catalog(key);
    return [
      for (final info in (cat['drafts'] as Map).values)
        MallDraftEntry._decode(info['entry'] as Map),
      for (final info in ((cat['archives'] as Map?) ?? {}).values)
        _ArchivedMallDraftEntry(MallDraftEntry._decode(info['entry'] as Map)),
    ];
  });
  Future<List<MallDraftEntry>> listReviewCopies() => _locked((key) async {
    final cat = await _catalog(key);
    return ((cat['archives'] as Map?) ?? {}).values
        .map(
          (info) => _ArchivedMallDraftEntry(
            MallDraftEntry._decode(info['entry'] as Map),
          ),
        )
        .toList();
  });

  /// Only move the authenticated pointer. Keep the same manifest and all
  /// original recorded media. A review copy cannot be resumed or published.
  Future<void> keepForReview(MallDraftEntry e) => _locked((key) async {
    final cat = await _catalog(key), drafts = cat['drafts'] as Map;
    final archived = (cat['archives'] ??= <String, dynamic>{}) as Map;
    final info = drafts[e.mapId] as Map?;
    bool exact(Map? info) =>
        info != null &&
        info['entry']['mapId'] == e.mapId &&
        info['entry']['draftId'] == e.draftId &&
        info['entry']['revision'] == e.revision;
    if (exact(archived[e.draftId] as Map?)) {
      await _readRecord(e, archived[e.draftId] as Map, key);
      return;
    }
    if (!exact(info)) throw const RouteStoreFailure(RouteProblem.conflict);
    if (archived.length >= min(limits.maxDrafts, 8)) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
    await _readRecord(e, info!, key);
    drafts.remove(e.mapId);
    archived[e.draftId] = info;
    try {
      await _commit(cat, key);
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown) rethrow;
      final readback = await _catalog(key);
      if (!exact((readback['archives'] as Map? ?? {})[e.draftId] as Map?) ||
          exact(readback['drafts'][e.mapId] as Map?)) {
        rethrow;
      }
    }
  });

  Future<MallDraftRecord> readReviewCopy(MallDraftEntry e) =>
      _locked((key) async {
        final cat = await _catalog(key);
        final info = ((cat['archives'] as Map?) ?? {})[e.draftId] as Map?;
        if (info == null ||
            info['entry']['mapId'] != e.mapId ||
            info['entry']['revision'] != e.revision) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        return _readRecord(
          _ArchivedMallDraftEntry(MallDraftEntry._decode(info['entry'] as Map)),
          info,
          key,
        );
      });

  Future<MallDraftRecord?> read(
    String mapId, {
    String? expectedDraftId,
    int? expectedDraftRevision,
  }) => _locked((key) async {
    final cat = await _catalog(key);
    final info = cat['drafts'][mapId] as Map?;
    if (info == null) {
      if (expectedDraftId != null || expectedDraftRevision != null) {
        throw const RouteStoreFailure(RouteProblem.notFound);
      }
      return null;
    }
    final entry = MallDraftEntry._decode(info['entry'] as Map);
    if ((expectedDraftId != null && entry.draftId != expectedDraftId) ||
        (expectedDraftRevision != null &&
            entry.revision != expectedDraftRevision)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    return _readRecord(entry, info, key);
  });

  Future<MallDraftRecord> _readRecord(
    MallDraftEntry entry,
    Map info,
    SecretKey key,
  ) async {
    try {
      final folder = _folder(entry.draftId);
      if (await FileSystemEntity.type(folder.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const RouteStoreFailure(RouteProblem.corrupt);
      }
      final state = jsonDecode(
        utf8.decode(
          await _unseal(
            File('${folder.path}/${info['file']}'),
            key,
            '${entry.draftId}/${entry.revision}/manifest',
            limit: _manifestLimit,
            sha: info['sha'] as String,
          ),
        ),
      ) as Map<String, dynamic>;
      if (_digest(state) != info['digest']) throw const FormatException();
      final media = <String, Uint8List>{};
      for (final blob in (info['media'] as Map).entries) {
        final sha = blob.key as String, item = blob.value as Map;
        media[sha] = Uint8List.fromList(
          await _unseal(
            File('${folder.path}/${item['file']}'),
            key,
            '${entry.draftId}/media/$sha',
            limit: _catalogLimit,
            sha: item['sha'] as String,
          ),
        );
      }
      final snapshot = MallDraftSnapshot._decode(state, media);
      if (snapshot.mapId != entry.mapId ||
          snapshot.name != entry.name ||
          snapshot.baseRevision != entry.baseRevision ||
          snapshot.baseVersion != entry.baseVersion) {
        throw const FormatException();
      }
      await _validate(snapshot);
      return MallDraftRecord(entry, snapshot);
    } on RouteStoreFailure catch (error) {
      if (error.problem == RouteProblem.incompatible) rethrow;
      throw const RouteStoreFailure(RouteProblem.corrupt);
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  /// Retry same content with the old revision only recovers that exact
  /// transaction; never substitutes another recording or increments twice.
  Future<MallDraftEntry> save(
    MallDraftSnapshot snapshot, {
    required String draftId,
    required int expectedDraftRevision,
    void Function()? onVerifying,
  }) async {
    if (!RouteDocument.validId(draftId) || expectedDraftRevision < 0) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
    await _validate(snapshot);
    final state = snapshot._state(), digest = _digest(state);
    final raw = utf8.encode(jsonEncode(state));
    if (raw.length > 256 * 1024) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
    return _locked((key) async {
      final cat = await _catalog(key), drafts = cat['drafts'] as Map;
      final previous = drafts[snapshot.mapId] as Map?;
      final old = previous == null
          ? null
          : MallDraftEntry._decode(previous['entry'] as Map);
      if (((cat['archives'] as Map?) ?? {}).containsKey(draftId) ||
          (cat['discarded'] as Map).containsKey(draftId) ||
          (old != null && old.draftId != draftId) ||
          drafts.values.any(
            (row) =>
                row['entry']['draftId'] == draftId &&
                row['entry']['mapId'] != snapshot.mapId,
          )) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (old != null &&
          old.revision == expectedDraftRevision + 1 &&
          previous!['digest'] == digest) {
        onVerifying?.call();
        await _readRecord(old, previous, key);
        return old;
      }
      if ((old?.revision ?? 0) != expectedDraftRevision ||
          (old != null &&
              (old.baseVersion != snapshot.baseVersion ||
                  old.baseRevision != snapshot.baseRevision))) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (old == null &&
          (drafts.length >= min(limits.maxDrafts, 8) ||
              (cat['discarded'] as Map).length >= _maxTombstones - 8)) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final entry = MallDraftEntry(
        draftId: draftId,
        mapId: snapshot.mapId,
        name: snapshot.name,
        baseVersion: snapshot.baseVersion,
        baseRevision: snapshot.baseRevision,
        revision: expectedDraftRevision + 1,
        updatedAtUtc: DateTime.now().toUtc(),
      );
      final folder = _folder(draftId);
      final folderType = await FileSystemEntity.type(
        folder.path,
        followLinks: false,
      );
      if (folderType != FileSystemEntityType.notFound &&
          folderType != FileSystemEntityType.directory) {
        throw const RouteStoreFailure(RouteProblem.corrupt);
      }
      final manifest = await _seal(
        raw,
        key,
        '$draftId/${entry.revision}/manifest',
      );
      if (manifest.length > _manifestLimit) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final manifestName = '${newRouteToken()}.enc';
      final oldMedia = previous?['media'] as Map? ?? const {};
      final index = <String, Map<String, Object?>>{};
      final fresh = <String, Uint8List>{};
      for (final m in snapshot.media.entries) {
        final existing = oldMedia[m.key] as Map?;
        if (existing != null) {
          // Existing encrypted blob can be reused only if its authenticated
          // index hash and ciphertext are intact.
          try {
            await _files.read(
              File('${folder.path}/${existing['file']}'),
              limit: _catalogLimit,
              expectedSha: existing['sha'] as String,
            );
            index[m.key] = Map<String, Object?>.from(existing);
            continue;
          } catch (_) {}
        }
        fresh[m.key] = m.value;
        index[m.key] = {'file': '${newRouteToken()}.enc', 'sha': '0' * 64};
      }
      final info = <String, Object?>{
        'entry': entry._map(),
        'digest': digest,
        'file': manifestName,
        'sha': routeSha256(manifest),
        'media': index,
      };
      drafts[snapshot.mapId] = info;
      final catalogBudget = (await _seal(
        utf8.encode(jsonEncode(cat)),
        key,
        'catalog',
      )).length;
      if (catalogBudget > _catalogLimit) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final payloadBudget =
          manifest.length +
          fresh.values.fold<int>(
            0,
            (sum, b) => sum + ((b.length + 2) ~/ 3) * 4 + 128,
          );
      await _budget(
        payloadBudget + catalogBudget,
        folder: folder,
        draftAdd: payloadBudget,
      );
      await _files.createDirectory(folder);
      final staged = <File>[];
      Future<void> writeBlob(
        String name,
        List<int> bytes, {
        bool version = false,
      }) async {
        final file = File('${folder.path}/$name'),
            temp = File('${file.path}.tmp');
        staged.add(temp);
        await _files.write(temp, bytes, routeVersion: version);
        staged.add(file);
        await _files.rename(temp, file.path);
      }

      try {
        for (final m in fresh.entries) {
          final encrypted = await _seal(
            m.value,
            key,
            '$draftId/media/${m.key}',
          );
          index[m.key]!['sha'] = routeSha256(encrypted);
          await writeBlob(index[m.key]!['file'] as String, encrypted);
          await _step('afterDraftMediaWrite');
        }
        await writeBlob(manifestName, manifest, version: true);
        await _step('afterDraftManifestWrite');
        await _commit(cat, key);
      } on RouteStoreFailure catch (error) {
        if (error.problem == RouteProblem.outcomeUnknown) {
          // Re-read authenticated pointer, never blindly delete staged files.
          onVerifying?.call();
          final latest = await _catalog(key);
          final confirmed = latest['drafts'][snapshot.mapId] as Map?;
          if (confirmed != null &&
              confirmed['digest'] == digest &&
              (confirmed['entry'] as Map)['draftId'] == draftId &&
              (confirmed['entry'] as Map)['revision'] == entry.revision) {
            await _readRecord(entry, confirmed, key);
            await _cleanup(previous, keep: confirmed);
            return entry;
          }
          // The old pointer is authoritative only if exact unchanged;
          // otherwise keep staged data for recovery, fail closed.
          if (jsonEncode(_canonical(confirmed)) ==
              jsonEncode(_canonical(previous))) {
            for (final f in staged) {
              await _remove(f);
            }
          }
          rethrow;
        }
        for (final f in staged) {
          await _remove(f);
        }
        rethrow;
      } catch (_) {
        for (final f in staged) {
          await _remove(f);
        }
        rethrow;
      }
      await _cleanup(previous, keep: info);
      return entry;
    });
  }

  Future<void> discard(MallDraftEntry entry) => _locked((key) async {
    final cat = await _catalog(key),
        drafts = cat['drafts'] as Map,
        discarded = cat['discarded'] as Map;
    final info = drafts[entry.mapId] as Map?;
    if (info == null && discarded[entry.draftId] == true) return;
    if (info == null) throw const RouteStoreFailure(RouteProblem.notFound);
    final current = MallDraftEntry._decode(info['entry'] as Map);
    if (current.draftId != entry.draftId ||
        current.revision != entry.revision) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    drafts.remove(entry.mapId);
    discarded[entry.draftId] = true;
    try {
      await _commit(cat, key, maintenance: true);
    } on RouteStoreFailure catch (error) {
      if (error.problem != RouteProblem.outcomeUnknown) rethrow;
      final latest = await _catalog(key);
      if (latest['drafts'][entry.mapId] != null ||
          latest['discarded'][entry.draftId] != true) {
        rethrow;
      }
    }
    await _cleanup(info);
  });

  Future<void> _validate(MallDraftSnapshot snapshot) async {
    try {
      if (!RouteDocument.validId(snapshot.mapId) ||
          !RouteDocument.validId(snapshot.floor.id) ||
          !MallMap.validLabel(snapshot.name) ||
          !MallMap.validLabel(snapshot.floor.label) ||
          !_validBase(snapshot.baseVersion, snapshot.baseRevision)) {
        throw const FormatException();
      }
      final map = snapshot.map;
      if (map == null) {
        if (snapshot.baseVersion != 0 ||
            snapshot.views.isNotEmpty ||
            snapshot.media.isNotEmpty ||
            snapshot.pendingSigns.isNotEmpty ||
            snapshot.pendingLiftWaitId != null ||
            snapshot.lastRecordedAnchorId != null ||
            snapshot.repairSegmentId != null ||
            snapshot.repairShopIds.isNotEmpty ||
            snapshot.committedSegmentIds.isNotEmpty) {
          throw const FormatException();
        }
        return;
      }
      if (map.id != snapshot.mapId ||
          map.name != snapshot.name ||
          map.floors[snapshot.floor.id]?.label != snapshot.floor.label ||
          !map.segments.keys.toSet().containsAll(
            snapshot.committedSegmentIds,
          ) ||
          (snapshot.baseVersion == 0 &&
              snapshot.committedSegmentIds.isNotEmpty)) {
        throw const FormatException();
      }
      if (snapshot.repairSegmentId != null &&
          (snapshot.baseVersion == 0 ||
              !snapshot.committedSegmentIds.contains(
                snapshot.repairSegmentId,
              ) ||
              !map.segments.containsKey(snapshot.repairSegmentId))) {
        throw const FormatException();
      }
      if (snapshot.repairShopIds.isNotEmpty &&
          (snapshot.baseVersion == 0 ||
              !map.shops.keys.toSet().containsAll(snapshot.repairShopIds))) {
        throw const FormatException();
      }
      if (snapshot.lastRecordedAnchorId != null &&
          map.anchorNode(snapshot.lastRecordedAnchorId!) == null) {
        throw const FormatException();
      }
      if (snapshot.pendingLiftWaitId != null) {
        final lift = map.lifts[snapshot.pendingLiftWaitId];
        if (lift == null || lift.exitId != null) throw const FormatException();
      }
      RouteDocument(
        id: map.id,
        name: map.name,
        buildingId: map.id,
        nodes: const [],
        edges: const [],
        source: RouteContentSource.mall,
        mall: map,
        views: snapshot.views,
        featureRevision: RouteLocalizer.featureRevision,
        preprocessRevision: RouteLocalizer.preprocessRevision,
      ).validate();
      final ids = {
        ...map.viewOwners.keys,
        ...map.viewOwners.values,
        ...map.nodes.keys,
        ...map.shops.keys,
        ...map.floors.keys,
        ...map.segments.keys,
        ...map.exits.keys,
      };
      final slots = <(String, int)>{};
      for (final sign in snapshot.pendingSigns) {
        if (!RouteDocument.validId(sign.id) ||
            !ids.add(sign.id) ||
            sign.reference.nodeId != sign.id ||
            !ids.add(sign.reference.viewId) ||
            !map.nodes.containsKey(sign.nodeId) ||
            sign.reference.featureSha == null ||
            (sign.confirmedName != null &&
                !MallMap.validLabel(sign.confirmedName!)) ||
            sign.recognizedLabels.length > 32 ||
            sign.recognizedLabels.any((v) => !MallMap.validLabel(v)) ||
            (sign.segmentId == null) != (sign.order == null) ||
            (sign.segmentId != null &&
                (map.segments[sign.segmentId]?.fromId != sign.nodeId ||
                    sign.order! < 0 ||
                    !slots.add((sign.segmentId!, sign.order!))))) {
          throw const FormatException();
        }
        sign.reference.validate(snapshot.mapId);
      }
      if (snapshot.views.length + snapshot.pendingSigns.length >
          MallMap.maxReferences) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      for (final floor in map.floors.keys) {
        if (map.localizationViews(floor).length +
                snapshot.pendingSigns
                    .where((s) => map.nodes[s.nodeId]?.floorId == floor)
                    .length >
            MallMap.maxFloorReferences) {
          throw const RouteStoreFailure(RouteProblem.capacity);
        }
      }
      final refs = <String, int>{};
      for (final view in [
        ...snapshot.views,
        ...snapshot.pendingSigns.map((s) => s.reference),
      ]) {
        void add(String sha, int bytes) {
          if (refs[sha] != null && refs[sha] != bytes) {
            throw const FormatException();
          }
          refs[sha] = bytes;
        }

        add(view.imageSha, view.imageBytes);
        if (view.featureSha != null) add(view.featureSha!, view.featureBytes!);
        final image = snapshot.media[view.imageSha];
        if (image == null ||
            image.length != view.imageBytes ||
            image.length < 4 ||
            image[0] != 255 ||
            image[1] != 216 ||
            image[image.length - 2] != 255 ||
            image.last != 217) {
          throw const FormatException();
        }
        final buffer = await ui.ImmutableBuffer.fromUint8List(image);
        try {
          final descriptor = await ui.ImageDescriptor.encoded(buffer);
          try {
            if (descriptor.width != view.width ||
                descriptor.height != view.height) {
              throw const FormatException();
            }
          } finally {
            descriptor.dispose();
          }
        } finally {
          buffer.dispose();
        }
      }
      if (snapshot.media.length != refs.length) throw const FormatException();
      for (final ref in refs.entries) {
        final bytes = snapshot.media[ref.key];
        if (bytes == null ||
            bytes.length != ref.value ||
            routeSha256(bytes) != ref.key) {
          throw const FormatException();
        }
      }
    } on RouteStoreFailure {
      rethrow;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
  }
}
