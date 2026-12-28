import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../mall/mall_map.dart';
import '../mall/mall_share_origin.dart';
import '../outdoor_routes/outdoor_track.dart';
import '../serial_queue.dart';
import 'route_package.dart';
import 'route_file_policy.dart';
import 'route_store_files.dart';
import 'route_token.dart';

abstract interface class RouteKeyVault {
  Future<List<int>?> read();
  Future<void> write(List<int> bytes);
}

class DeviceRouteKeyVault implements RouteKeyVault {
  static const keyName = 'pathguide.route_memory.library.aes.v1';
  static const _probeKey = 'pathguide.route_memory.probe.aes.v1';
  DeviceRouteKeyVault() : _key = keyName;
  DeviceRouteKeyVault.probe() : _key = _probeKey;
  DeviceRouteKeyVault.learning() : _key = 'pathguide.route_learning.aes.v1';
  DeviceRouteKeyVault.outdoor() : _key = 'pathguide.outdoor_routes.aes.v1';
  DeviceRouteKeyVault.feedback() : _key = 'pathguide.feedback.aes.v1';
  DeviceRouteKeyVault.mall() : _key = 'pathguide.mall_routes.aes.v1';
  DeviceRouteKeyVault.mallDraft() : _key = 'pathguide.mall_drafts.aes.v1';
  final String _key;
  Future<void> deleteProbeKey() async {
    if (_key != _probeKey) throw StateError('Not a probe vault');
    await _storage.delete(key: _key);
  }

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
  );
  @override
  Future<List<int>?> read() async {
    final value = await _storage.read(key: _key);
    return value == null ? null : base64Decode(value);
  }

  @override
  Future<void> write(List<int> bytes) =>
      _storage.write(key: _key, value: base64Encode(bytes));
}

class RouteStoreLimits {
  const RouteStoreLimits({
    this.libraryBytes = 256 * 1024 * 1024,
    this.routeBytes = 64 * 1024 * 1024,
    this.viewsPerNode = RouteMediaBounds.viewsPerNode,
    this.viewsPerRoute = RouteMediaBounds.viewsPerRoute,
    this.documentBytes = 256 * 1024,
    this.versionsPerRoute = 8,
  });
  final int libraryBytes,
      routeBytes,
      documentBytes,
      versionsPerRoute,
      viewsPerNode,
      viewsPerRoute;
}

/// Mall published storage and independent draft journal share this support-root
/// serial budget gate; the journal also acquires the existing active OS lock.
class MallStorageBudgetGate {
  static final _queues = <String, SerialQueue>{};
  static Future<T> run<T>(Directory support, Future<T> Function() action) =>
      _queues.putIfAbsent(support.path, SerialQueue.new).run(action);
}

class _RouteActor extends SerialQueue {
  final Map<String, int> routeEpoch = {};
  // Path-scoped and shared by every store on this isolate. A notice revokes
  // an old navigation lease; it does not assert a successful commit.
  int mallCatalogGeneration = 0;
  final mallPublishing = StreamController<Map<String, dynamic>>.broadcast(
    sync: true,
  );
}

/// In-memory capability for one fully authenticated immutable outdoor version.
/// It is not a route archive or a reusable credential. Only the store creates it
/// after authenticating the exact selected manifest and every referenced blob.
class BoundOutdoorMedia {
  BoundOutdoorMedia._(
    this._directory,
    this._id,
    this._version,
    this._manifestSha,
    this._revision,
    this._versionInfoSha,
    this.media,
  );
  final String _directory, _id, _manifestSha, _versionInfoSha;
  final int _version, _revision;
  final Map<String, Uint8List> media;
}

class RouteWriteToken {
  RouteWriteToken._(this._owner, this.id, this._epoch, this._routeEpoch);
  final EncryptedRouteStore _owner;
  final String id;
  final int _epoch, _routeEpoch;
}

/// One route-library owner on the main isolate. Instances on that isolate share
/// a path-scoped actor; an advisory OS lock rejects another process. Do not use
/// independent writers in other isolates (POSIX locks are process-scoped).
class EncryptedRouteStore {
  EncryptedRouteStore._(
    this.directory,
    this._vault,
    this.limits,
    this._hook,
    this._files,
    this._mall,
  ) : _actor = _actors.putIfAbsent(directory.path, _RouteActor.new);
  static final Map<String, _RouteActor> _actors = {};
  final Directory directory;
  final RouteKeyVault _vault;
  final RouteStoreFiles _files;
  final bool _mall;
  final RouteStoreLimits limits;
  final Future<void> Function(String)? _hook;
  final _RouteActor _actor;
  int _epoch = 0;
  final _cipher = AesGcm.with256bits();
  static const _scope = 'pathguide/device-local/routes/v1';
  static const _versionEnvelopeLimit = 8 * 1024 * 1024;

  static Future<EncryptedRouteStore> open({
    Directory? root,
    RouteKeyVault? vault,
    RouteFilePolicy? filePolicy,
    bool outdoor = false,
    bool mall = false,
    RouteStoreLimits? limits,
    Future<void> Function(String)? checkpoint,
  }) async {
    try {
      if (outdoor && mall) throw ArgumentError('Conflicting route stores');
      final policy =
          filePolicy ??
          (root == null && Platform.isIOS
              ? await RouteFilePolicy.open(outdoor: outdoor, mall: mall)
              : null);
      final base =
          root ??
          (policy == null
              ? await getApplicationSupportDirectory()
              : policy.directory.parent);
      final dir =
          policy?.directory ??
          await Directory(
            '${base.path}/${mall
                ? 'mall_routes_v1'
                : outdoor
                ? 'outdoor_routes_v1'
                : 'route_memory_v1'}',
          ).create(recursive: true);
      return EncryptedRouteStore._(
        Directory(await dir.resolveSymbolicLinks()),
        vault ??
            (mall
                ? DeviceRouteKeyVault.mall()
                : outdoor
                ? DeviceRouteKeyVault.outdoor()
                : DeviceRouteKeyVault()),
        limits ??
            (mall
                ? const RouteStoreLimits(viewsPerRoute: MallMap.maxReferences)
                : outdoor
                ? const RouteStoreLimits(documentBytes: 512 * 1024)
                : const RouteStoreLimits()),
        checkpoint,
        RouteStoreFiles(policy),
        mall,
      );
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.io);
    }
  }

  RouteWriteToken capture(String id) =>
      RouteWriteToken._(this, id, _epoch, _actor.routeEpoch[id] ?? 0);
  void cancelPending() => _epoch++;
  void _guard(RouteWriteToken token) {
    if (!identical(token._owner, this) ||
        token._epoch != _epoch ||
        token._routeEpoch != (_actor.routeEpoch[token.id] ?? 0)) {
      throw const RouteStoreFailure(RouteProblem.cancelled);
    }
  }

  Future<void> _step(String name) async {
    await _hook?.call(name);
  }

  Directory _routeDir(String id) =>
      Directory('${directory.path}/${routeSha256(utf8.encode(id))}');
  File get _catalogFile => File('${directory.path}/catalog.enc');

  Future<T> _locked<T>(Future<T> Function(SecretKey) action) => _mall
      ? MallStorageBudgetGate.run(directory.parent, () => _lockedInner(action))
      : _lockedInner(action);

  Future<T> _lockedInner<T>(Future<T> Function(SecretKey) action) =>
      _actor.run(() async {
        RandomAccessFile? lock;
        try {
          lock = await File('${directory.path}/.lock')
              .open(mode: FileMode.append);
          try {
            await lock.lock(FileLock.exclusive);
          } on FileSystemException {
            throw const RouteStoreFailure(RouteProblem.busy);
          }
          return await action(await _key());
        } on RouteStoreFailure {
          rethrow;
        } catch (_) {
          throw const RouteStoreFailure(RouteProblem.io);
        } finally {
          await lock?.close();
        }
      });

  Future<SecretKey> _key() async {
    try {
      var bytes = await _vault.read();
      if (bytes == null) {
        await for (final f in directory.list(
          recursive: true,
          followLinks: false,
        )) {
          if (f is File && !f.path.endsWith('/.lock')) {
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

  Future<List<int>> _seal(
    Map<String, dynamic> value,
    SecretKey key,
    String aad,
  ) async {
    return _sealBytes(utf8.encode(jsonEncode(value)), key, aad);
  }

  Future<List<int>> _sealBytes(
    List<int> value,
    SecretKey key,
    String aad,
  ) async {
    final box = await _cipher.encrypt(
      value,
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

  Future<List<int>> _unsealBytes(
    File file,
    SecretKey key,
    String aad, {
    int limit = 2 * 1024 * 1024,
    String? expectedSha,
  }) async {
    try {
      final bytes = await _files.read(
        file,
        limit: limit,
        expectedSha: expectedSha,
      );
      final sealed = _decodeMap(bytes);
      return await _cipher.decrypt(
        SecretBox(
          base64Decode(sealed['data'] as String),
          nonce: base64Decode(sealed['nonce'] as String),
          mac: Mac(base64Decode(sealed['mac'] as String)),
        ),
        secretKey: key,
        aad: utf8.encode('$_scope/$aad'),
      );
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  Map<String, dynamic> _decodeMap(List<int> bytes) =>
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

  Map<String, dynamic> _empty() => {
    'schema': 1,
    'owner': 'device-local',
    'routes': <String, dynamic>{},
    'deleted': <String, dynamic>{},
  };
  Future<Map<String, dynamic>> _catalog(SecretKey key) async {
    if (!await _catalogFile.exists()) return _empty();
    try {
      final cat = _decodeMap(await _unsealBytes(_catalogFile, key, 'catalog'));
      if ((cat['schema'] != 1 && !(_mall && cat['schema'] == 2)) ||
          cat['owner'] != 'device-local') {
        throw const RouteStoreFailure(RouteProblem.incompatible);
      }
      for (final id in (cat['deleted'] as Map).keys) {
        if (!RouteDocument.validId(id as String) ||
            (cat['routes'] as Map).containsKey(id)) {
          throw const FormatException();
        }
      }
      final heads = cat['mallShareHeads'];
      if (heads != null &&
          (!_mall ||
              heads is! Map ||
              heads.length > 2048 ||
              heads.entries.any(
                (e) =>
                    !CapturedRouteView.validSha(e.key as String) ||
                    e.value is! int ||
                    (e.value as int) <= 0,
              ))) {
        throw const FormatException();
      }
      for (final e in (cat['routes'] as Map).entries) {
        final v = e.value as Map;
        final rawOrigin = v['mallShareOrigin'];
        if (rawOrigin != null) {
          final origin = MallShareOrigin.fromMap(rawOrigin as Map);
          if (!_mall ||
              origin.localId != e.key ||
              heads is! Map ||
              heads[origin.series] is! int ||
              (heads[origin.series] as int) < origin.order) {
            throw const FormatException();
          }
        }
        if (!RouteDocument.validId(e.key as String) ||
            (v['revision'] as int) < 1 ||
            (v['next'] as int) < 2 ||
            (v['versions'] as Map).isEmpty) {
          throw const FormatException();
        }
        for (final p in ['active', 'draft']) {
          if (v[p] != null && !(v['versions'] as Map).containsKey('${v[p]}')) {
            throw const FormatException();
          }
        }
        final displayName = v['displayName'];
        if (displayName != null &&
            (displayName is! String ||
                displayName.isEmpty ||
                displayName.length > 120 ||
                displayName.trim() != displayName)) {
          throw const FormatException();
        }
        final passages = v['mallPassageStatus'];
        if (passages != null &&
            (passages is! Map ||
                passages.entries.any(
                  (e) =>
                      e.key is! String ||
                      !RouteDocument.validId(e.key as String) ||
                      e.value is! bool,
                ))) {
          throw const FormatException();
        }
        for (final info in (v['versions'] as Map).entries) {
          if (int.parse(info.key as String) <= 0 ||
              int.parse(info.key as String) >= v['next'] ||
              !RegExp(r'^[a-f0-9]{32}\.enc$')
                  .hasMatch(info.value['file'] as String) ||
              !RegExp(r'^[a-f0-9]{64}$')
                  .hasMatch(info.value['sha'] as String)) {
            throw const FormatException();
          }
          final media = info.value['media'];
          if (media != null) {
            if (media is! Map ||
                media.length >
                    2 *
                        (_mall
                            ? MallMap.maxReferences
                            : RouteMediaBounds.viewsPerRoute)) {
              throw const FormatException();
            }
            for (final blob in media.entries) {
              final metadata = blob.value as Map;
              final maxBytes = metadata['kind'] == 'jpeg'
                  ? RouteMediaBounds.imageBytes
                  : RouteMediaBounds.featureBytes;
              if (!CapturedRouteView.validSha(blob.key as String) ||
                  !RegExp(r'^[a-f0-9]{32}\.enc$')
                      .hasMatch(metadata['file'] as String) ||
                  !CapturedRouteView.validSha(metadata['sha'] as String) ||
                  !['jpeg', 'feature'].contains(metadata['kind']) ||
                  metadata['bytes'] is! int ||
                  metadata['bytes'] <= 0 ||
                  metadata['bytes'] > maxBytes) {
                throw const FormatException();
              }
            }
          }
        }
      }
      return cat;
    } on RouteStoreFailure {
      rethrow;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  Future<int> _diskBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var bytes = 0;
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is File) bytes += await f.length();
    }
    return bytes;
  }

  Future<void> _budget(
    int additional, {
    String? routeId,
    int routeAdditional = 0,
    bool maintenance = false,
  }) async {
    // Reserve one maximum-sized catalog transaction so explicit deletion/pruning
    // remains possible when the normal data budget has been reached.
    final reserve = min(2 * 1024 * 1024, limits.libraryBytes ~/ 4);
    final draftBytes = _mall
        ? await _diskBytes(Directory('${directory.parent.path}/mall_drafts_v1'))
        : 0;
    if (await _diskBytes(directory) + draftBytes + additional >
            limits.libraryBytes - (maintenance ? 0 : reserve) ||
        (routeId != null &&
            await _diskBytes(_routeDir(routeId)) + routeAdditional >
                limits.routeBytes)) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
  }

  Future<void> _commit(
    Map<String, dynamic> cat,
    SecretKey key, {
    RouteWriteToken? token,
    bool maintenance = false,
  }) async {
    final bytes = await _seal(cat, key, 'catalog');
    if (bytes.length > 2 * 1024 * 1024) {
      throw const RouteStoreFailure(RouteProblem.capacity);
    }
    await _budget(bytes.length, maintenance: maintenance);
    final temp = File('${directory.path}/${newRouteToken()}.tmp');
    await _files.write(temp, bytes);
    await _step('beforeCatalogCommit');
    if (token != null) _guard(token);
    try {
      // Do not allow another async navigation decision between replacing
      // this route's catalog and notifying its old readers. On an uncertain
      // write a conservative stop is intentional. Other routes are filtered.
      if (_mall) {
        _actor.mallCatalogGeneration++;
        if (_actor.mallPublishing.hasListener) _actor.mallPublishing.add(cat);
      }
      await _files.rename(temp, _catalogFile.path);
      await _step('afterCatalogCommit');
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.outcomeUnknown);
    }
  }

  Future<RouteSnapshot> _read(
    String id,
    int version,
    Map entry,
    SecretKey key, {
    Set<String>? collect,
    Map<String, Uint8List>? into,
  }) async {
    final info = entry['versions']['$version'];
    if (info == null) throw const RouteStoreFailure(RouteProblem.notFound);
    final file = File('${_routeDir(id).path}/${info['file']}');
    try {
      final v = _decodeMap(
        await _unsealBytes(
          file,
          key,
          '$id/$version',
          limit: _versionEnvelopeLimit,
          expectedSha: info['sha'] as String,
        ),
      );
      final document = RouteDocument.fromMap(
        v['document'] as Map<String, dynamic>,
      );
      final published = v['published'] as bool;
      if (v['version'] != version ||
          document.id != id ||
          (document.outdoor?.coveredPassages.isNotEmpty == true &&
              document.views.any(
                (v) => (v.observation['routeVersion'] as int) > version,
              )) ||
          routeSha256(utf8.encode(jsonEncode(v['document']))) !=
              v['manifestSha'] ||
          (published && !document.complete)) {
        throw const FormatException();
      }
      final references = _references(document);
      final index = (info['media'] ?? const <String, dynamic>{}) as Map;
      if (index.length != references.length ||
          references.keys.any((sha) => !index.containsKey(sha))) {
        throw const RouteStoreFailure(RouteProblem.corrupt);
      }
      for (final ref in references.entries) {
        final payload = await _readBlob(
          id,
          version,
          ref.key,
          ref.value,
          index[ref.key] as Map,
          key,
        );
        if (into != null && (collect == null || collect.contains(ref.key))) {
          into[ref.key] = Uint8List.fromList(payload).asUnmodifiableView();
        }
      }
      final approval = OutdoorReverseApproval.tryParse(info['reverseApproval']);
      final track = document.outdoor;
      return RouteSnapshot(
        document,
        version,
        published,
        v['manifestSha'] as String,
        catalogName: entry['displayName'] as String?,
        reverseApproval:
            track != null &&
                approval?.validFor(
                      track,
                      version,
                      v['manifestSha'] as String,
                    ) ==
                    true
            ? approval
            : null,
      );
    } on RouteStoreFailure {
      rethrow;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  List<int> _versions(Map entry) =>
      (entry['versions'] as Map).keys.cast<String>().map(int.parse).toList()
        ..sort();

  /// Search only published maps. Library management separately checks
  /// historical versions and recovery options.
  Future<List<String>> activeMallIds() => _locked((key) async {
    if (!_mall) throw const RouteStoreFailure(RouteProblem.incompatible);
    final catalog = await _catalog(key);
    return [
      for (final entry in (catalog['routes'] as Map).entries)
        if (entry.value['active'] is int &&
            _sharedCurrent(catalog, entry.value as Map))
          entry.key as String,
    ];
  });

  // Revokes a cross-map uniqueness observation; never authorizes a location.
  int get mallCatalogGeneration => _actor.mallCatalogGeneration;
  Stream<void> get mallCatalogChanges =>
      _actor.mallPublishing.stream.map<void>((_) {});

  /// In-process invalidation only. A listener must still read the authenticated
  /// catalog at each decision and on resume (disk failure or outside writer).
  Stream<void> mallInvalidations(
    String id,
    int version,
    int revision,
    Map<String, bool> closures,
  ) => _actor.mallPublishing.stream
      .where((cat) => !_matchesActive(cat, id, version, revision, closures))
      .map<void>((_) {});

  static bool _sharedCurrent(Map cat, Map entry, {bool includeDenied = true}) {
    final raw = entry['mallShareOrigin'];
    if (raw == null) return true;
    final origin = MallShareOrigin.fromMap(raw as Map);
    return (cat['mallShareHeads'] as Map? ?? const {})[origin.series] ==
            origin.order &&
        (!includeDenied || entry['sharedUnavailable'] != true);
  }

  /// Remember only an observed negative server result, never delete its map.
  /// A transient offline failure does not constitute a server revocation.
  Future<void> noteCloudAccess(
    String id,
    MallShareOrigin expected,
    bool allowed,
  ) => _locked((key) async {
    final cat = await _catalog(key);
    final entry = cat['routes'][id] as Map?;
    if (entry == null ||
        !expected.isCloud ||
        expected.localId != id ||
        !_sharedCurrent(cat, entry, includeDenied: false)) {
      return;
    }
    if ((entry['sharedUnavailable'] == true) == !allowed) return;
    if (allowed) {
      entry.remove('sharedUnavailable');
    } else {
      entry['sharedUnavailable'] = true;
    }
    await _commit(cat, key, maintenance: true);
  });

  static bool _matchesActive(
    Map cat,
    String id,
    int version,
    int revision,
    Map<String, bool> closures,
  ) {
    final entry = (cat['routes'] as Map)[id] as Map?;
    if (entry == null ||
        !_sharedCurrent(cat, entry) ||
        entry['active'] != version ||
        entry['revision'] != revision) {
      return false;
    }
    final live = entry['mallPassageStatus'] as Map? ?? const {};
    return live.length == closures.length &&
        closures.entries.every((e) => live[e.key] == e.value);
  }

  /// Authenticated catalog check, without decrypting every map/photo again.
  Future<bool> isActive(
    String id,
    int version,
    int revision, [
    Map<String, bool> closures = const {},
  ]) => _locked(
    (key) async =>
        _matchesActive(await _catalog(key), id, version, revision, closures),
  );

  /// A bounded scratch transaction, under the very same lock, vault and
  /// file policy as the real save. No route, version or catalog is created.
  /// Passing says storage works now, not that a long recording will fit later.
  Future<void> checkRecordingStorage() => _locked((key) async {
    final persisted = await _vault.read();
    if (persisted == null || persisted.length != 32) {
      throw const RouteStoreFailure(RouteProblem.keyUnavailable);
    }
    await _catalog(key);
    final id = newRouteToken(), aad = 'record-preflight/$id';
    final data = utf8.encode('PathGuide storage check');
    final envelope = await _sealBytes(data, key, aad);
    await _budget(envelope.length);
    // The iOS file policy accepts a 32-hex temporary filename. Never
    // rename it to catalog.enc or create a route version merely to probe.
    final pending = File('${directory.path}/$id.tmp');
    if (await pending.exists()) {
      throw const RouteStoreFailure(RouteProblem.busy);
    }
    try {
      await _files.write(pending, envelope);
      await _step('recordingPreflightRead');
      final check = await _unsealBytes(pending, SecretKey(persisted), aad);
      if (utf8.decode(check) != 'PathGuide storage check') {
        throw const RouteStoreFailure(RouteProblem.io);
      }
    } finally {
      if (await pending.exists()) await pending.delete();
    }
  });

  Future<RouteLibraryListing> list() => _locked((key) async {
    final cat = await _catalog(key);
    final routes = <RouteLibraryEntry>[];
    for (final e in (cat['routes'] as Map).entries) {
      final v = e.value as Map;
      final versions = _versions(v);
      final recover = <int>[];
      var name = '';
      RouteProblem? problem;
      for (final version in versions) {
        try {
          final snapshot = await _read(e.key as String, version, v, key);
          if (snapshot.published &&
              snapshot.document.compatible &&
              version != v['active']) {
            recover.add(version);
          }
          if (version == (v['draft'] ?? v['active'])) {
            name = snapshot.displayName;
          }
          if ((version == v['active'] || version == v['draft']) &&
              !snapshot.document.compatible) {
            problem = RouteProblem.incompatible;
          }
        } on RouteStoreFailure catch (error) {
          if (version == v['active'] || version == v['draft']) {
            problem = error.problem;
          }
        }
      }
      routes.add(
        RouteLibraryEntry(
          id: e.key as String,
          name: name,
          revision: v['revision'] as int,
          versions: versions,
          rollbackVersions: recover,
          isCloudShare:
              v['mallShareOrigin'] is Map &&
              v['mallShareOrigin']['shareId'] != null,
          sharedUnavailable: !_sharedCurrent(cat, v),
          activeVersion: v['active'] as int?,
          draftVersion: v['draft'] as int?,
          problem: problem,
        ),
      );
    }
    var pending = 0;
    for (final id in (cat['deleted'] as Map).keys) {
      if (await _routeDir(id as String).exists()) pending++;
    }
    return RouteLibraryListing(routes, pending);
  });

  Future<RouteSnapshot> read(String id, {int? version}) => _locked((key) async {
    final cat = await _catalog(key);
    final entry = cat['routes'][id] as Map?;
    if (entry == null) throw const RouteStoreFailure(RouteProblem.notFound);
    final selected = version ?? entry['active'] ?? entry['draft'];
    return _read(id, selected as int, entry, key);
  });

  /// Companion-reviewed reverse traversal is version-local metadata. It is
  /// never inherited by a new route version or a repaired copy, and opening
  /// a stale review cannot overwrite a later approval/revocation.
  Future<RouteSnapshot> setOutdoorReverseApproval(
    String id, {
    required int version,
    required String manifestSha,
    required int expectedRevision,
    required Set<int> verifiedSegments,
  }) {
    final sections = Set<int>.of(verifiedSegments);
    final token = capture(id);
    return _locked((key) async {
      _guard(token);
      final cat = await _catalog(key);
      final entry = cat['routes'][id] as Map?;
      if (entry == null) throw const RouteStoreFailure(RouteProblem.notFound);
      if (entry['revision'] != expectedRevision ||
          (entry['active'] != version && entry['draft'] != version)) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final snapshot = await _read(id, version, entry, key);
      if (snapshot.manifestSha != manifestSha) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final track = snapshot.document.outdoor;
      if (track == null) throw const RouteStoreFailure(RouteProblem.invalid);
      final info = entry['versions']['$version'] as Map;
      if (sections.isEmpty) {
        if (!info.containsKey('reverseApproval')) return snapshot;
        info.remove('reverseApproval');
      } else {
        final approval = OutdoorReverseApproval(
          version: version,
          manifestSha: manifestSha,
          verifiedSegments: sections,
          confirmedAt: DateTime.now().toUtc(),
        );
        if (!((snapshot.published && track.draftReason == null) ||
                track.partiallyReplayable) ||
            !approval.validFor(track, version, manifestSha)) {
          throw const RouteStoreFailure(RouteProblem.invalid);
        }
        info['reverseApproval'] = approval.toMap();
      }
      entry['revision'] = expectedRevision + 1;
      await _commit(cat, key, token: token, maintenance: true);
      return _read(id, version, entry, key);
    });
  }

  /// Read geometry, media and current passage closures from the same commit.
  Future<
    ({
      RouteSnapshot snapshot,
      int revision,
      Map<String, bool> passages,
      Map<String, Uint8List> media,
      MallShareOrigin? shareOrigin,
    })
  >
  readActiveMall(String id) => _locked((key) async {
    final cat = await _catalog(key);
    final entry = cat['routes'][id] as Map?;
    final version = entry?['active'];
    if (entry == null || version is! int) {
      throw const RouteStoreFailure(RouteProblem.notFound);
    }
    if (!_sharedCurrent(cat, entry, includeDenied: false)) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final media = <String, Uint8List>{};
    final snapshot = await _read(id, version, entry, key, into: media);
    final map = snapshot.document.mall;
    if (map == null || !snapshot.document.compatible) {
      throw const RouteStoreFailure(RouteProblem.incompatible);
    }
    final passages = Map<String, bool>.from(
      entry['mallPassageStatus'] as Map? ?? {},
    );
    if (passages.keys.any((id) => !map.segments.containsKey(id))) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
    return (
      snapshot: snapshot,
      revision: entry['revision'] as int,
      passages: passages,
      media: media,
      shareOrigin: entry['mallShareOrigin'] == null
          ? null
          : MallShareOrigin.fromMap(entry['mallShareOrigin'] as Map),
    );
  });

  /// A closure is current operational state. Its small catalog transaction
  /// also works when all recording-version slots are occupied.
  Future<void> setMallPassageStatus(
    String id,
    String segmentId, {
    required int version,
    required int expectedRevision,
    required bool blocked,
  }) {
    final token = capture(id);
    return _locked((key) async {
      _guard(token);
      final cat = await _catalog(key);
      final entry = cat['routes'][id] as Map?;
      if (entry == null) throw const RouteStoreFailure(RouteProblem.notFound);
      if (entry['active'] != version) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final snapshot = await _read(id, version, entry, key);
      final edge = snapshot.document.mall?.segments[segmentId];
      if (edge == null) throw const RouteStoreFailure(RouteProblem.invalid);
      final overrides = Map<String, bool>.from(
        entry['mallPassageStatus'] as Map? ?? {},
      );
      if ((overrides[segmentId] ?? edge.blocked) == blocked) return;
      // Independent closure reports can merge on unchanged geometry. Reopening
      // requires a current revision and an explicit on-site confirmation.
      if (entry['revision'] != expectedRevision && !blocked) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (edge.blocked == blocked) {
        overrides.remove(segmentId);
      } else {
        overrides[segmentId] = blocked;
      }
      if (!_mall) throw const RouteStoreFailure(RouteProblem.incompatible);
      // Older readers must not ignore a newly recorded closure on downgrade.
      cat['schema'] = 2;
      entry['mallPassageStatus'] = overrides;
      entry['revision'] = (entry['revision'] as int) + 1;
      await _commit(cat, key, token: token, maintenance: true);
    });
  }

  Map<String, ({int bytes, int? width, int? height})> _references(
    RouteDocument document,
  ) {
    final refs = <String, ({int bytes, int? width, int? height})>{};
    void add(String sha, int bytes, int? width, int? height) {
      final ref = (bytes: bytes, width: width, height: height);
      if (refs.containsKey(sha) && refs[sha] != ref) {
        throw const RouteStoreFailure(RouteProblem.invalid);
      }
      refs[sha] = ref;
    }

    for (final v in document.views) {
      add(v.imageSha, v.imageBytes, v.width, v.height);
      if (v.featureSha != null) add(v.featureSha!, v.featureBytes!, null, null);
    }
    return refs;
  }

  Future<List<int>> _readBlob(
    String id,
    int version,
    String sha,
    ({int bytes, int? width, int? height}) ref,
    Map info,
    SecretKey key,
  ) async {
    try {
      if (!RegExp(r'^[a-f0-9]{32}\.enc$').hasMatch(info['file'] as String) ||
          info['bytes'] != ref.bytes ||
          info['kind'] != (ref.width == null ? 'feature' : 'jpeg')) {
        throw const FormatException();
      }
      final f = File('${_routeDir(id).path}/${info['file']}');
      final value = await _unsealBytes(
        f,
        key,
        '$id/$version/media/$sha',
        expectedSha: info['sha'] as String,
      );
      if (value.length != ref.bytes || routeSha256(value) != sha) {
        throw const FormatException();
      }
      return value;
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.corrupt);
    }
  }

  /// Atomically bind the selected outdoor version and fully authenticate its
  /// manifest/media. No history or unrelated route is decrypted.
  Future<BoundOutdoorMedia> readBoundOutdoorMedia(
    RouteSnapshot expected, {
    bool requireReverse = false,
  }) => _locked((key) async {
    if (expected.document.outdoor == null || _mall) {
      throw const RouteStoreFailure(RouteProblem.incompatible);
    }
    final id = expected.document.id, version = expected.version;
    final cat = await _catalog(key);
    final entry = cat['routes'][id] as Map?;
    if (entry == null || (entry['draft'] ?? entry['active']) != version) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final values = <String, Uint8List>{};
    final actual = await _read(id, version, entry, key, into: values);
    if (actual.manifestSha != expected.manifestSha ||
        actual.document.outdoor == null ||
        (requireReverse &&
            (!actual.canReplayReverse ||
                jsonEncode(actual.reverseApproval?.toMap()) !=
                    jsonEncode(expected.reverseApproval?.toMap())))) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final info = (entry['versions'] as Map)['$version'] as Map;
    return BoundOutdoorMedia._(
      directory.path,
      id,
      version,
      actual.manifestSha,
      entry['revision'] as int,
      routeSha256(utf8.encode(jsonEncode(info))),
      Map.unmodifiable(values),
    );
  });

  /// Revocation/selection guard for live replay. The loaded bytes remain
  /// immutable and fully authenticated; rechecking their entire file library
  /// inside a short-lived camera observation would exhaust its freshness.
  /// Verify the authenticated catalog, exact version record (including all
  /// media indices and reverse approval) and exact selected version envelope.
  Future<bool> isBoundOutdoorCurrent(BoundOutdoorMedia binding) async {
    try {
      return await _locked((key) async {
        if (_mall || directory.path != binding._directory) return false;
        try {
          final cat = await _catalog(key),
              id = binding._id,
              version = binding._version;
          final entry = cat['routes'][id] as Map?;
          if (entry == null ||
              (entry['draft'] ?? entry['active']) != version ||
              entry['revision'] != binding._revision) {
            return false;
          }
          final info = (entry['versions'] as Map)['$version'] as Map?;
          if (info == null ||
              routeSha256(utf8.encode(jsonEncode(info))) !=
                  binding._versionInfoSha) {
            return false;
          }
          final v = _decodeMap(
            await _unsealBytes(
              File('${_routeDir(id).path}/${info['file']}'),
              key,
              '$id/$version',
              limit: _versionEnvelopeLimit,
              expectedSha: info['sha'] as String,
            ),
          );
          final document = v['document'] as Map;
          return v['version'] == version &&
              document['id'] == id &&
              v['manifestSha'] == binding._manifestSha &&
              routeSha256(utf8.encode(jsonEncode(document))) ==
                  binding._manifestSha;
        } catch (_) {
          return false;
        }
      });
    } catch (_) {
      return false;
    }
  }

  /// Verify the version once and retain only requested immutable blobs. This
  /// prevents N individual feature reads from repeating full-image verification.
  Future<Map<String, Uint8List>> readMediaBatch(
    String id,
    int version, {
    Set<String>? hashes,
  }) => _locked((key) async {
    final cat = await _catalog(key), entry = cat['routes'][id] as Map?;
    if (entry == null) throw const RouteStoreFailure(RouteProblem.notFound);
    final values = <String, Uint8List>{};
    await _read(id, version, entry, key, collect: hashes, into: values);
    if (hashes != null && hashes.any((hash) => !values.containsKey(hash))) {
      throw const RouteStoreFailure(RouteProblem.notFound);
    }
    return Map.unmodifiable(values);
  });

  /// Replay is read-only: it never archives a newly observed camera frame.
  Future<List<int>> readMedia(String id, int version, String sha) async {
    final media = await readMediaBatch(id, version, hashes: {sha});
    return Uint8List.fromList(media[sha]!);
  }

  Future<void> _validateImage(List<int> bytes, int width, int height) async {
    if (bytes.length < 4 ||
        bytes[0] != 255 ||
        bytes[1] != 216 ||
        bytes[bytes.length - 2] != 255 ||
        bytes.last != 217) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        Uint8List.fromList(bytes),
      );
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (descriptor.width != width || descriptor.height != height) {
            throw const FormatException();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (_) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
  }

  /// Explicit recording/update only. Caller supplies all referenced payloads;
  /// no capture, automatic replay archiving, or cloud spillover occurs here.
  Future<RouteSnapshot> save(
    RouteDocument document, {
    required RouteWriteToken token,
    required int expectedRevision,
    required bool activate,
    Map<String, List<int>> media = const {},
    MallShareOrigin? shareOrigin,
  }) async {
    document.validate();
    final refs = _references(document);
    if (media.length != refs.length ||
        media.keys.any((sha) => !refs.containsKey(sha))) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
    final inputs = <String, Uint8List>{};
    for (final e in media.entries) {
      if (e.value.length != refs[e.key]!.bytes ||
          e.value.any((b) => b < 0 || b > 255)) {
        throw const RouteStoreFailure(RouteProblem.invalid);
      }
      inputs[e.key] = Uint8List.fromList(e.value);
    }
    return _locked((key) async {
      _guard(token);
      if (token.id != document.id || (activate && !document.complete)) {
        throw const RouteStoreFailure(RouteProblem.invalid);
      }
      if (activate && !document.compatible) {
        throw const RouteStoreFailure(RouteProblem.incompatible);
      }
      final perNode = <String, int>{};
      for (final v in document.views) {
        perNode[v.nodeId] = (perNode[v.nodeId] ?? 0) + 1;
      }
      final maxViews = _mall && document.source == RouteContentSource.mall
          ? MallMap.maxReferences
          : RouteMediaBounds.viewsPerRoute;
      if (document.views.length > min(limits.viewsPerRoute, maxViews) ||
          perNode.values.any((n) => n > limits.viewsPerNode)) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      for (final e in refs.entries) {
        if (routeSha256(inputs[e.key]!) != e.key) {
          throw const RouteStoreFailure(RouteProblem.invalid);
        }
        if (e.value.width != null) {
          await _validateImage(inputs[e.key]!, e.value.width!, e.value.height!);
        }
      }
      final cat = await _catalog(key);
      if ((cat['deleted'] as Map).containsKey(document.id)) {
        throw const RouteStoreFailure(RouteProblem.deleted);
      }
      final previous = cat['routes'][document.id] as Map?;
      if ((previous?['revision'] ?? 0) != expectedRevision) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (previous != null) {
        final old = await _read(
          document.id,
          (previous['active'] ?? previous['draft']) as int,
          previous,
          key,
        );
        if (old.document.source != document.source) {
          throw const RouteStoreFailure(RouteProblem.incompatible);
        }
      }
      if (shareOrigin != null) {
        if (!_mall ||
            document.mall == null ||
            !activate ||
            expectedRevision != 0 ||
            previous != null ||
            document.id != shareOrigin.localId) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        final heads = (cat['mallShareHeads'] ??= <String, dynamic>{}) as Map;
        final prior = (heads[shareOrigin.series] as int?) ?? 0;
        if (shareOrigin.order <= prior ||
            (prior == 0 && heads.length >= 2048)) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        heads[shareOrigin.series] = shareOrigin.order;
      }
      if (previous != null &&
          (previous['mallShareOrigin'] != null &&
              (!_sharedCurrent(cat, previous) ||
                  MallShareOrigin.fromMap(previous['mallShareOrigin'] as Map)
                      .isCloud))) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (((previous?['versions'] as Map?)?.length ?? 0) >=
          limits.versionsPerRoute) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final version = previous?['next'] as int? ?? 1;
      if (document.outdoor?.coveredPassages.isNotEmpty == true &&
          document.views.any(
            (v) => (v.observation['routeVersion'] as int) > version,
          )) {
        throw const RouteStoreFailure(RouteProblem.invalid);
      }
      final doc = document.toMap();
      final docBytes = utf8.encode(jsonEncode(doc));
      if (docBytes.length - document.encodedAudioNoteLength >
          limits.documentBytes) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final hash = routeSha256(docBytes);
      final bytes = await _seal(
        {
          'document': doc,
          'version': version,
          'published': activate,
          'manifestSha': hash,
        },
        key,
        '${document.id}/$version',
      );
      if (bytes.length > _versionEnvelopeLimit) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      final filename = '${newRouteToken()}.enc';
      final index = <String, Map<String, Object>>{
        for (final e in refs.entries)
          e.key: {
            'file': '${newRouteToken()}.enc',
            'bytes': e.value.bytes,
            'kind': e.value.width == null ? 'feature' : 'jpeg',
          },
      };
      // GCM envelope adds nonce/MAC and base64. Reserve its upper bound before
      // any payload write, including the old catalog plus the replacement temp.
      final mediaBudget = inputs.values.fold<int>(
        0,
        (sum, b) => sum + ((b.length + 2) ~/ 3) * 4 + 128,
      );
      cat['routes'][document.id] = {
        'revision': expectedRevision + 1,
        if (shareOrigin != null) 'mallShareOrigin': shareOrigin.toMap(),
        if (previous?['mallShareOrigin'] != null)
          'mallShareOrigin': previous!['mallShareOrigin'],
        if (previous?['displayName'] != null)
          'displayName': previous!['displayName'],
        'next': version + 1,
        'active': activate ? version : previous?['active'],
        'draft': activate ? null : version,
        'versions': {
          ...?previous?['versions'] as Map?,
          '$version': {
            'file': filename,
            'sha': routeSha256(bytes),
            'media': index,
          },
        },
      };
      // Fill cipher SHA values before reserving the exact catalog length. Media
      // SHA strings are fixed width; payloads are sealed one at a time below.
      for (final value in index.values) {
        value['sha'] = '0' * 64;
      }
      final catalogBytes = await _seal(cat, key, 'catalog');
      if (catalogBytes.length > 2 * 1024 * 1024) {
        throw const RouteStoreFailure(RouteProblem.capacity);
      }
      await _budget(
        bytes.length + mediaBudget + catalogBytes.length,
        routeId: document.id,
        routeAdditional: bytes.length + mediaBudget,
      );
      _guard(token);
      final folder = await _files.createDirectory(_routeDir(document.id));
      for (final e in inputs.entries) {
        final sealed = await _sealBytes(
          e.value,
          key,
          '${document.id}/$version/media/${e.key}',
        );
        index[e.key]!['sha'] = routeSha256(sealed);
        final temp = File('${folder.path}/${index[e.key]!['file']}.tmp');
        await _files.write(temp, sealed);
        await _step('afterMediaWrite');
        _guard(token);
        await _files.rename(temp, '${folder.path}/${index[e.key]!['file']}');
      }
      final temp = File('${folder.path}/$filename.tmp');
      await _files.write(temp, bytes, routeVersion: true);
      await _step('afterVersionWrite');
      _guard(token);
      await _files.rename(temp, '${folder.path}/$filename');
      await _commit(cat, key, token: token);
      return RouteSnapshot(
        document,
        version,
        activate,
        hash,
        catalogName: previous?['displayName'] as String?,
      );
    });
  }

  /// Read current and historical recorded shop entrances. Existing catalogue
  /// version 'next' survives history cleanup; no new data format or guessed
  /// closure is needed. Returning to the same map never proves a new doorway.
  Future<({Set<String> retired, bool missingHistory})> inspectMallDoorRestore(
    String id,
    int version, {
    required int expectedRevision,
    required int expectedActiveVersion,
  }) => _locked((key) async {
    final e = (await _catalog(key))['routes'][id] as Map?;
    if (!_mall ||
        e == null ||
        e['revision'] != expectedRevision ||
        e['active'] != expectedActiveVersion) {
      throw const RouteStoreFailure(RouteProblem.conflict);
    }
    final current = (await _read(id, e['active'] as int, e, key)).document.mall;
    final target = (await _read(id, version, e, key)).document.mall;
    if (current == null || target == null) {
      throw const RouteStoreFailure(RouteProblem.incompatible);
    }
    return _mallDoorRestore(id, version, e, key, current, target);
  });

  Future<({Set<String> retired, bool missingHistory})> _mallDoorRestore(
    String id,
    int version,
    Map e,
    SecretKey key,
    MallMap current,
    MallMap target,
  ) async {
    final versions = _versions(e).where((v) => v > version).toList();
    var retained = versions.length == ((e['next'] as int) - 1 - version);
    final newlyIntroduced = target.shops.values.any(
      (shop) => shop.entrances.keys.any(
        (door) =>
            !(current.shops[shop.id]?.entrances.containsKey(door) ?? false),
      ),
    );
    final retired = <String>{};
    void compare(MallMap known) {
      for (final shop in known.shops.values) {
        for (final oldDoor
            in target.shops[shop.id]?.entrances.keys ?? const <String>[]) {
          if (known.segments.containsKey(oldDoor) &&
              !shop.entrances.containsKey(oldDoor)) {
            retired.add(oldDoor);
          }
        }
      }
    }

    compare(current);
    for (final v in versions.where((v) => v != e['active'])) {
      try {
        final s = await _read(id, v, e, key);
        if (!s.published) continue;
        final known = s.document.mall;
        if (!s.document.compatible || known == null) {
          retained = false;
          continue;
        }
        compare(known);
      } on RouteStoreFailure {
        // The selected original can still be reviewed, but an unreadable
        // newer record cannot confirm a previously missing shop entrance.
        retained = false;
      }
    }
    return (
      retired: Set<String>.unmodifiable(retired),
      missingHistory: newlyIntroduced && !retained,
    );
  }

  Future<void> rollback(
    String id,
    int version, {
    required int expectedRevision,
  }) {
    final token = capture(id);
    return _locked((key) async {
      _guard(token);
      final cat = await _catalog(key);
      final e = cat['routes'][id] as Map?;
      if (e == null) throw const RouteStoreFailure(RouteProblem.notFound);
      if (e['revision'] != expectedRevision) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final snapshot = await _read(id, version, e, key);
      if (!snapshot.published || !snapshot.document.compatible) {
        throw const RouteStoreFailure(RouteProblem.incompatible);
      }
      if (_mall) {
        // Closures are current operational safety information, not just
        // historical graph geometry. A rollback must never silently reopen
        // a passage that was closed after the target version was recorded.
        final target = snapshot.document.mall;
        final activeVersion = e['active'];
        if (target == null || activeVersion is! int) {
          throw const RouteStoreFailure(RouteProblem.incompatible);
        }
        final current = (await _read(id, activeVersion, e, key)).document.mall;
        if (current == null) {
          throw const RouteStoreFailure(RouteProblem.incompatible);
        }
        final doors = await _mallDoorRestore(
          id,
          version,
          e,
          key,
          current,
          target,
        );
        if (doors.retired.isNotEmpty || doors.missingHistory) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        final overrides = Map<String, bool>.from(
          e['mallPassageStatus'] as Map? ?? {},
        );
        if (overrides.keys.any((seg) => !current.segments.containsKey(seg))) {
          throw const RouteStoreFailure(RouteProblem.corrupt);
        }
        final closed = {
          for (final edge in current.segments.values)
            if (overrides[edge.id] ?? edge.blocked) edge.id,
        };
        // Existing schema keeps closure overrides for the selected graph.
        // A historical graph missing any current closure cannot safely
        // represent that state. Refuse the restore without changing either
        // history or active version instead of dropping the closure.
        if (closed.any((seg) => !target.segments.containsKey(seg))) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
        // Keep both target historically blocked edges and current closures.
        // No false override can reopen a closed target; only the existing
        // deliberate on-site reopening transaction can do so afterwards.
        e['mallPassageStatus'] = {
          for (final seg in closed)
            if (!target.segments[seg]!.blocked) seg: true,
        };
        cat['schema'] = 2;
      }
      e['active'] = version;
      e['revision'] = expectedRevision + 1;
      await _commit(cat, key, token: token);
    });
  }

  /// Restore a previously recorded outdoor route, without fabricating a
  /// complete path from a partial document or reviving any return approval.
  /// Unavailable/unpublished non-replayable content remains history only.
  Future<RouteSnapshot> restoreOutdoorRecording(
    String id,
    int version, {
    required int expectedRevision,
  }) {
    final token = capture(id);
    return _locked((key) async {
      _guard(token);
      final cat = await _catalog(key);
      final row = cat['routes'][id] as Map?;
      if (row == null) throw const RouteStoreFailure(RouteProblem.notFound);
      if (row['revision'] != expectedRevision) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final source = await _read(id, version, row, key);
      final track = source.document.outdoor;
      if (track == null ||
          !source.document.compatible ||
          !track.replayable ||
          (!source.published && !track.partiallyReplayable)) {
        throw const RouteStoreFailure(RouteProblem.incompatible);
      }
      // Authenticated references and complete original media were validated
      // by _read. Partial stays a draft pointer (still explicitly replayable).
      if (source.published) {
        row['active'] = version;
        row['draft'] = null;
      } else {
        row['active'] = null;
        row['draft'] = version;
      }
      (row['versions']['$version'] as Map).remove('reverseApproval');
      row['revision'] = expectedRevision + 1;
      await _commit(cat, key, token: token);
      return RouteSnapshot(
        source.document,
        version,
        source.published,
        source.manifestSha,
        catalogName: source.displayName,
      );
    });
  }

  /// Update only the encrypted catalog label. Keep immutable recording bytes,
  /// version, revision, IDs and existing navigation references unchanged.
  Future<void> rename(
    String id,
    String name, {
    required int expectedRevision,
    required String expectedName,
  }) {
    if (name.isEmpty || name.length > 120 || name.trim() != name) {
      throw const RouteStoreFailure(RouteProblem.invalid);
    }
    final token = capture(id);
    return _locked((key) async {
      _guard(token);
      final cat = await _catalog(key);
      final entry = cat['routes'][id] as Map?;
      if (entry == null) throw const RouteStoreFailure(RouteProblem.notFound);
      if (entry['revision'] != expectedRevision) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      final snapshot = await _read(
        id,
        (entry['draft'] ?? entry['active']) as int,
        entry,
        key,
      );
      if (snapshot.displayName != expectedName) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (name == expectedName) return;
      entry['displayName'] = name;
      await _commit(cat, key, token: token, maintenance: true);
    });
  }

  Future<void> delete(
    String id, {
    required int expectedRevision,
    Future<void> Function()? beforeDelete,
    String? expectedName,
  }) {
    _actor.routeEpoch[id] = (_actor.routeEpoch[id] ?? 0) + 1;
    return _locked((key) async {
      final cat = await _catalog(key);
      final e = cat['routes'][id] as Map?;
      if (e == null && !(cat['deleted'] as Map).containsKey(id)) {
        throw const RouteStoreFailure(RouteProblem.notFound);
      }
      if (e != null && e['revision'] != expectedRevision) {
        throw const RouteStoreFailure(RouteProblem.conflict);
      }
      if (e != null && expectedName != null) {
        final snapshot = await _read(
          id,
          (e['draft'] ?? e['active']) as int,
          e,
          key,
        );
        if (snapshot.displayName != expectedName) {
          throw const RouteStoreFailure(RouteProblem.conflict);
        }
      }
      await beforeDelete?.call();
      cat['routes'].remove(id);
      cat['deleted'][id] = true;
      await _commit(cat, key, maintenance: true);
      try {
        await _step('beforeDeleteCleanup');
        await _removeDir(id);
      } catch (_) {
        throw const RouteStoreFailure(RouteProblem.cleanupPending);
      }
    });
  }

  Future<void> _removeDir(String id) async {
    final dir = _routeDir(id);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> cleanupDeleted() => _locked((key) async {
    final cat = await _catalog(key);
    for (final id in (cat['deleted'] as Map).keys) {
      await _removeDir(id as String);
    }
  });

  /// User-requested history pruning: retain active, current draft and one
  /// verified compatible published fallback. Never reuses version numbers.
  Future<void> pruneHistory() => _locked((key) async {
    final cat = await _catalog(key);
    var changed = false;
    for (final e in (cat['routes'] as Map).entries) {
      final entry = e.value as Map;
      final keep = <int>{
        if (entry['active'] != null) entry['active'] as int,
        if (entry['draft'] != null) entry['draft'] as int,
      };
      for (final version in _versions(entry).reversed) {
        if (version == entry['active']) continue;
        try {
          final s = await _read(e.key as String, version, entry, key);
          if (s.published && s.document.compatible) {
            keep.add(version);
            break;
          }
        } on RouteStoreFailure {
          /* Preserve active separately; reject corrupt fallback. */
        }
      }
      final old = entry['versions'] as Map;
      if (old.length != keep.length) {
        entry['versions'] = {for (final v in keep) '$v': old['$v']};
        entry['revision'] = (entry['revision'] as int) + 1;
        changed = true;
      }
    }
    if (changed) await _commit(cat, key, maintenance: true);
  });

  /// Explicit maintenance only. Never deletes a referenced corrupt revision.
  Future<void> cleanupUnreferenced() => _locked((key) async {
    final cat = await _catalog(key);
    final keep = <String>{_catalogFile.path, '${directory.path}/.lock'};
    for (final e in (cat['routes'] as Map).entries) {
      for (final info in (e.value['versions'] as Map).values) {
        keep.add('${_routeDir(e.key as String).path}/${info['file']}');
        for (final blob in ((info['media'] ?? const {}) as Map).values) {
          keep.add('${_routeDir(e.key as String).path}/${blob['file']}');
        }
      }
    }
    await for (final f in directory.list(recursive: true, followLinks: false)) {
      if (f is File && !keep.contains(f.path)) await f.delete();
    }
    for (final id in (cat['deleted'] as Map).keys) {
      await _removeDir(id as String);
    }
  });
}
