import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Stored inside the authenticated device-local catalogue, never taken from
/// package metadata as evidence of cloud ownership or permission.
class MallShareOrigin {
  MallShareOrigin(
    this.sourceId,
    this.sourceVersion,
    this.sourceRevision,
    this.digest, {
    this.ownerUid,
    this.shareId,
    this.cloudVersion,
  }) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(sourceId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        sourceVersion <= 0 ||
        sourceRevision <= 0 ||
        (shareId == null) != (ownerUid == null) ||
        (shareId == null) != (cloudVersion == null) ||
        (isCloud &&
            (!RegExp(r'^[a-f0-9]{32}$').hasMatch(shareId!) ||
                ownerUid!.isEmpty ||
                ownerUid!.length > 128 ||
                cloudVersion! < 1))) {
      throw const FormatException('Invalid map origin');
    }
  }
  final String sourceId, digest;
  final int sourceVersion, sourceRevision;
  final String? ownerUid, shareId;
  final int? cloudVersion;
  bool get isCloud => shareId != null;
  String get series => sha256
      .convert(utf8.encode(jsonEncode([ownerUid, shareId, sourceId])))
      .toString();
  String get localId =>
      'shared_${sha256.convert(utf8.encode('$series:$digest'))}';
  int get order => cloudVersion ?? sourceRevision;
  Map<String, Object?> toMap() => {
    'sourceId': sourceId,
    'sourceVersion': sourceVersion,
    'sourceRevision': sourceRevision,
    'digest': digest,
    if (isCloud) ...{
      'ownerUid': ownerUid,
      'shareId': shareId,
      'cloudVersion': cloudVersion,
    },
  };
  factory MallShareOrigin.fromMap(Map v) => MallShareOrigin(
    v['sourceId'] as String,
    v['sourceVersion'] as int,
    v['sourceRevision'] as int,
    v['digest'] as String,
    ownerUid: v['ownerUid'] as String?,
    shareId: v['shareId'] as String?,
    cloudVersion: v['cloudVersion'] as int?,
  );
}
