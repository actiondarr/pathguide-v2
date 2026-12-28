import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import 'mall_share_package.dart';
import 'mall_share_invite.dart';

class MallCloudShare {
  const MallCloudShare({
    required this.ownerUid,
    required this.shareId,
    required this.label,
    required this.version,
    required this.revision,
    required this.digest,
    required this.byteLength,
    required this.recipientUids,
    this.sourceId = '',
    this.sourceRevision = 0,
  });
  final String ownerUid, shareId, label, digest, sourceId;
  final int version, revision, byteLength, sourceRevision;
  final List<String> recipientUids;
  static MallCloudShare _read(Map value) {
    final id = value['shareId'],
        digest = value['digest'],
        size = value['byteLength'];
    if (id is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        size is! int ||
        size <= 0 ||
        size > MallShareCloud.maxBytes ||
        value['version'] is! int ||
        value['version'] < 1 ||
        value['revision'] is! int ||
        value['revision'] < 1 ||
        value['sourceRevision'] is! int ||
        value['sourceRevision'] < 1) {
      throw const FormatException('Invalid shared map metadata');
    }
    return MallCloudShare(
      ownerUid: value['ownerUid'] as String,
      shareId: id,
      label: value['label'] as String,
      version: value['version'] as int,
      revision: value['revision'] as int,
      digest: digest,
      byteLength: size,
      sourceId: value['sourceId'] as String,
      sourceRevision: value['sourceRevision'] as int,
      recipientUids: List.unmodifiable(
        (value['recipientUids'] as List).cast<String>(),
      ),
    );
  }
}

class MallInvitePreview {
  const MallInvitePreview(
    this.share,
    this.ownerLabel,
    this.floorCount,
    this.shopCount,
    this.entranceCount,
    this.shopNames,
    this.state,
    this.requiresApproval,
  );
  final MallCloudShare share;
  final String ownerLabel, state;
  final int floorCount, shopCount, entranceCount;
  final List<String> shopNames;
  final bool requiresApproval;
}

class MallInviteManagement {
  const MallInviteManagement(
    this.id,
    this.open,
    this.expiresAt,
    this.maxApplicants,
    this.requiresApproval,
    this.applications,
    this.allowedUid,
  );
  final String id;
  final bool open, requiresApproval;
  final DateTime? expiresAt;
  final int maxApplicants;
  final List<({String uid, String state})> applications;
  final String? allowedUid;
  static MallInviteManagement read(Map value) {
    final id = value['inviteId'];
    if (id is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw const FormatException('Invalid invite management');
    }
    return MallInviteManagement(
      id,
      value['open'] as bool,
      value['expiresAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(value['expiresAt'] as int),
      value['maxApplicants'] as int,
      value['requiresApproval'] as bool,
      List.unmodifiable(
        (value['applications'] as List).cast<Map>().map(
          (a) => (uid: a['uid'] as String, state: a['state'] as String),
        ),
      ),
      value['allowedUid'] as String?,
    );
  }
}

enum MallSnapshotAccess { allowed, noAccess, newerVersion, unverified }

class MallShareCloud {
  MallShareCloud({
    String? Function()? uidForTest,
    Future<Map> Function(Map<String, Object?>)? callForTest,
    this.accountChangesForTest,
  }) : _usesFirebaseAccount = uidForTest == null,
       _readUid = uidForTest ?? _firebaseUid,
       _invoke = callForTest ?? _firebaseCall;
  static const maxBytes = 32 * 1024 * 1024, _chunk = 384 * 1024;
  final String? Function() _readUid;
  final Future<Map> Function(Map<String, Object?>) _invoke;
  static const verifyDeadline = Duration(seconds: 8);
  String? get currentUid => _readUid();
  final Stream<String?>? accountChangesForTest;
  final bool _usesFirebaseAccount;

  /// Identity invalidation is separate from a successful server reply. Listen
  /// to the emitted user, not the latest UID, so A -> B -> A is not collapsed.
  Stream<String?> get accountChanges {
    if (accountChangesForTest case final stream?) return stream;
    if (!_usesFirebaseAccount ||
        !const bool.fromEnvironment('MALL_SHARE_CLOUD_ENABLED') ||
        Firebase.apps.isEmpty) {
      return const Stream.empty();
    }
    return FirebaseAuth.instance.userChanges().map(_googleUid);
  }

  static String? _googleUid(User? user) =>
      user != null && user.providerData.any((p) => p.providerId == 'google.com')
      ? user.uid
      : null;
  static String? _firebaseUid() {
    if (!const bool.fromEnvironment('MALL_SHARE_CLOUD_ENABLED') ||
        Firebase.apps.isEmpty) {
      return null;
    }
    return _googleUid(FirebaseAuth.instance.currentUser);
  }

  static Future<Map> _firebaseCall(Map<String, Object?> data) async {
    final result = await FirebaseFunctions.instanceFor(region: 'asia-east2')
        .httpsCallable(
          'mallShare',
          options: HttpsCallableOptions(
            timeout: switch (data['op']) {
              'verify' || 'status' => const Duration(seconds: 10),
              'publish' => const Duration(minutes: 3),
              _ => const Duration(seconds: 30),
            },
          ),
        )
        .call(data);
    return result.data as Map;
  }

  String _who() =>
      currentUid ?? (throw StateError('Sign in to a Google account first'));
  Future<Map> _send(String who, String op, Map<String, Object?> values) async {
    if (currentUid != who) throw StateError('Account changed');
    // Callable requests are online-only. Do not queue a Firestore write or use
    // cached ACLs after connection loss, account deletion, or sign-out.
    final out = await _invoke({...values, 'op': op, 'expectedUid': who});
    if (currentUid != who) throw StateError('Account changed');
    return out;
  }

  /// A signal can withdraw permission but cannot grant a trip on its own.
  /// The callable separately verifies owner, digest, version and identity.
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) {
    final uid = currentUid;
    if (uid == null || Firebase.apps.isEmpty) {
      return Stream.value(MallSnapshotAccess.unverified);
    }
    StreamSubscription<User?>? auth;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? marker;
    late final StreamController<MallSnapshotAccess> events;
    bool seenServer = false;
    void unavailable([Object? error]) {
      if (!events.isClosed) events.add(MallSnapshotAccess.unverified);
    }

    events = StreamController<MallSnapshotAccess>(
      onListen: () {
        try {
          auth = FirebaseAuth.instance.authStateChanges().listen(
            (user) {
              if (user?.uid != uid || currentUid != uid) unavailable();
            },
            onError: unavailable,
            onDone: unavailable,
          );
          marker = FirebaseFirestore.instance
              .collection('mallShareSignals')
              .doc(shareId)
              .snapshots(includeMetadataChanges: true)
              .listen(
                (doc) {
                  if (currentUid != uid || doc.metadata.hasPendingWrites) {
                    unavailable();
                    return;
                  }
                  // An initial offline cache hit is not proof of anything. Once
                  // live, a transition back to cache immediately stops this trip.
                  if (doc.metadata.isFromCache) {
                    if (seenServer) unavailable();
                    return;
                  }
                  seenServer = true;
                  final data = doc.data();
                  if (data == null ||
                      data['version'] is! int ||
                      data['revision'] is! int ||
                      (data['revision'] as int) < 1) {
                    unavailable();
                    return;
                  }
                  events.add(
                    data['version'] == version
                        ? MallSnapshotAccess.allowed
                        : MallSnapshotAccess.newerVersion,
                  );
                },
                onError: (Object e) {
                  events.add(
                    e is FirebaseException && e.code == 'permission-denied'
                        ? MallSnapshotAccess.noAccess
                        : MallSnapshotAccess.unverified,
                  );
                },
                onDone: unavailable,
              );
        } catch (_) {
          unavailable();
        }
      },
      onCancel: () async {
        await Future.wait([
          if (auth != null) auth!.cancel(),
          if (marker != null) marker!.cancel(),
        ]);
      },
    );
    return events.stream;
  }

  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async {
    final who = currentUid;
    if (who == null) return MallSnapshotAccess.unverified;
    try {
      final result = await _send(who, 'verify', {
        'shareId': shareId,
        'ownerUid': ownerUid,
        'version': version,
        'digest': digest,
      }).timeout(verifyDeadline);
      return switch (result['state']) {
        'current' => MallSnapshotAccess.allowed,
        'different' => MallSnapshotAccess.newerVersion,
        _ => MallSnapshotAccess.unverified,
      };
    } on FirebaseFunctionsException catch (e) {
      return e.code == 'permission-denied'
          ? MallSnapshotAccess.noAccess
          : MallSnapshotAccess.unverified;
    } catch (_) {
      return MallSnapshotAccess.unverified;
    }
  }

  Future<bool> canUseSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async =>
      await checkSnapshot(
        ownerUid: ownerUid,
        shareId: shareId,
        version: version,
        digest: digest,
      ) ==
      MallSnapshotAccess.allowed;
  Future<List<MallCloudShare>> listShares() async {
    final who = _who();
    final entries = <String, MallCloudShare>{};
    for (final kind in ['owned', 'received']) {
      String? after;
      do {
        final page = await _send(who, 'list', {'kind': kind, 'after': after});
        for (final row in (page['shares'] as List).cast<Map>()) {
          final share = MallCloudShare._read(row);
          entries[share.shareId] = share;
        }
        final next = page['after'] as String?;
        if (next != null &&
            (after != null && next.compareTo(after) <= 0 ||
                !RegExp(r'^[a-f0-9]{32}$').hasMatch(next))) {
          throw const FormatException('Invalid page');
        }
        after = next;
      } while (after != null);
    }
    return List.unmodifiable(entries.values);
  }

  Future<MallCloudShare> publish({
    required Uint8List bytes,
    required String label,
    required List<String> recipientUids,
    MallCloudShare? previous,
  }) async {
    final who = _who();
    if (bytes.length > maxBytes) {
      throw RangeError(
        'Cloud share supports up to 32 MiB. Use local export for larger maps.',
      );
    }
    // Freeze caller-owned memory before the first await.
    final payload = Uint8List.fromList(bytes);
    final preview = MallShareCodec.decode(payload).preview;
    final id = sha256
        .convert(
          utf8.encode('PathGuide mall share v1|$who|${preview.sourceId}'),
        )
        .toString()
        .substring(0, 32);
    if (previous != null &&
        (previous.ownerUid != who ||
            previous.shareId != id ||
            previous.sourceId != preview.sourceId ||
            preview.revision <= previous.sourceRevision)) {
      throw StateError('Choose a newer recording of the same map');
    }
    final data = <String, Object?>{
      'shareId': id,
      'digest': preview.digest,
      'byteLength': payload.length,
      'expectedRevision': previous?.revision ?? 0,
      'recipientUids': List<String>.of(recipientUids),
      'label': label.trim(),
    };
    final start = await _send(who, 'begin', data);
    if (start['ready'] != true) {
      for (var off = 0; off < payload.length; off += _chunk) {
        final piece = Uint8List.sublistView(
          payload,
          off,
          math.min(payload.length, off + _chunk),
        );
        await _send(who, 'put', {
          'shareId': id,
          'digest': preview.digest,
          'byteLength': payload.length,
          'expectedRevision': previous?.revision ?? 0,
          'index': off ~/ _chunk,
          'data': base64Encode(piece),
        });
      }
    }
    final row = MallCloudShare._read(await _send(who, 'publish', data));
    if (row.ownerUid != who ||
        row.shareId != id ||
        row.digest != preview.digest ||
        row.sourceRevision != preview.revision ||
        row.sourceId != preview.sourceId) {
      throw const FormatException('Unexpected published map');
    }
    return row;
  }

  Future<MallCloudShare> setRecipients(
    MallCloudShare share,
    List<String> recipientUids,
  ) async {
    final who = _who();
    if (share.ownerUid != who) {
      throw StateError('Only the owner can change sharing');
    }
    return MallCloudShare._read(
      await _send(who, 'members', {
        'shareId': share.shareId,
        'expectedRevision': share.revision,
        'recipientUids': List<String>.of(recipientUids),
      }),
    );
  }

  Future<({MallInviteManagement management, String code})> createInvite(
    MallCloudShare share, {
    required int maxApplicants,
    required int? expiresInHours,
    required bool requiresApproval,
    required String ownerLabel,
    String? allowedUid,
  }) async {
    final who = _who();
    if (share.ownerUid != who) throw StateError('Only the owner can invite');
    final out = await _send(who, 'invite-create', {
      'shareId': share.shareId,
      'expectedRevision': share.revision,
      'maxApplicants': maxApplicants,
      'expiresInHours': expiresInHours,
      'requiresApproval': requiresApproval,
      'ownerLabel': ownerLabel.trim(),
      'allowedUid': allowedUid,
    });
    final code = out['token'];
    if (code is! String || !MallInviteLinkCodec.validCode(code)) {
      throw const FormatException('Invalid invite response');
    }
    return (management: MallInviteManagement.read(out), code: code);
  }

  Future<MallInviteManagement?> manageInvite(MallCloudShare share) async {
    final who = _who();
    if (share.ownerUid != who) {
      throw StateError('Only the owner can manage invitations');
    }
    final out = await _send(who, 'invite-manage', {'shareId': share.shareId});
    return out['inviteId'] == null ? null : MallInviteManagement.read(out);
  }

  Future<void> closeInvite(MallCloudShare share, String id) async {
    final who = _who();
    if (share.ownerUid != who) {
      throw StateError('Only the owner can close invitations');
    }
    await _send(who, 'invite-close', {
      'shareId': share.shareId,
      'inviteId': id,
    });
  }

  Future<MallCloudShare> decideInvite(
    MallCloudShare share,
    String id,
    String applicant, {
    required bool allow,
  }) async {
    final who = _who();
    if (share.ownerUid != who) {
      throw StateError('Only the owner can approve invitations');
    }
    return MallCloudShare._read(
      await _send(who, 'invite-decide', {
        'shareId': share.shareId,
        'inviteId': id,
        'applicantUid': applicant,
        'expectedRevision': share.revision,
        'allow': allow,
      }),
    );
  }

  Future<MallInvitePreview> previewInvite(String code) async {
    if (!MallInviteLinkCodec.validCode(code)) {
      throw const FormatException('Invalid invitation');
    }
    final who = _who(),
        out = await _send(who, 'invite-preview', {'token': code});
    final share = MallCloudShare._read(out);
    final counts = [out['floorCount'], out['shopCount'], out['entranceCount']];
    final names = out['shopNames'], state = out['state'];
    if (share.ownerUid == who ||
        counts.any((c) => c is! int || c < 0 || c > 32768) ||
        names is! List ||
        names.length > 32 ||
        names.any((n) => n is! String || n.length > 120) ||
        !['available', 'pending', 'joined'].contains(state)) {
      throw const FormatException('Invalid invitation preview');
    }
    return MallInvitePreview(
      share,
      out['ownerLabel'] as String,
      counts[0] as int,
      counts[1] as int,
      counts[2] as int,
      List.unmodifiable(names.cast<String>()),
      state as String,
      out['requiresApproval'] as bool,
    );
  }

  Future<String> joinInvite(String code, MallInvitePreview preview) async {
    if (!MallInviteLinkCodec.validCode(code)) {
      throw const FormatException('Invalid invitation');
    }
    final result = await _send(_who(), 'invite-join', {
      'token': code,
      'version': preview.share.version,
      'digest': preview.share.digest,
    });
    final state = result['state'];
    if (state != 'pending' && state != 'joined') {
      throw const FormatException('Invalid invitation result');
    }
    return state as String;
  }

  Future<Uint8List> download(MallCloudShare share) async {
    final who = _who();
    final key = <String, Object?>{
      'shareId': share.shareId,
      'version': share.version,
      'revision': share.revision,
      'digest': share.digest,
    };
    Future<void> check() async {
      final actual = MallCloudShare._read(await _send(who, 'status', key));
      if (actual.digest != share.digest ||
          actual.byteLength != share.byteLength ||
          actual.ownerUid != share.ownerUid ||
          actual.shareId != share.shareId ||
          actual.version != share.version ||
          actual.revision != share.revision) {
        throw const FormatException('The selected copy changed');
      }
    }

    await check();
    final bytes = Uint8List(share.byteLength);
    for (var off = 0; off < bytes.length; off += _chunk) {
      final result = await _send(who, 'get', {...key, 'index': off ~/ _chunk});
      final expected = math.min(_chunk, bytes.length - off);
      final encoded = result['data'];
      if (encoded is! String || encoded.length != (expected + 2) ~/ 3 * 4) {
        throw const FormatException('Incomplete download');
      }
      final b = base64Decode(encoded);
      if (b.length != expected) {
        throw const FormatException('Incomplete download');
      }
      bytes.setRange(off, off + b.length, b);
    }
    if (sha256.convert(bytes).toString() != share.digest) {
      throw const FormatException('Corrupt shared map');
    }
    // Check the package structure as well as the binding, then online access
    // again before handing even a complete buffer to the local import flow.
    final preview = MallShareCodec.decode(bytes).preview;
    if (preview.sourceId != share.sourceId ||
        preview.revision != share.sourceRevision) {
      throw const FormatException('Unexpected shared map');
    }
    await check();
    return bytes;
  }
}
