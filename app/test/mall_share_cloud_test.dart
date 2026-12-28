import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';

class _CallFailure extends FirebaseFunctionsException {
  _CallFailure(String code) : super(code: code, message: 'Test failure');
}

void main() {
  final id = 'a' * 32,
      bytes = Uint8List.fromList([1, 2, 3, 4]),
      digest = sha256.convert(bytes).toString();
  Map<String, Object?> row() => {
    'ownerUid': 'owner',
    'shareId': id,
    'label': 'Shop',
    'version': 2,
    'revision': 3,
    'digest': digest,
    'byteLength': bytes.length,
    'recipientUids': <String>[],
    'sourceId': 'local',
    'sourceRevision': 5,
  };
  MallCloudShare share() => MallCloudShare(
    ownerUid: 'owner',
    shareId: id,
    label: 'Shop',
    version: 2,
    revision: 3,
    digest: digest,
    byteLength: bytes.length,
    recipientUids: const [],
  );
  test(
    'signed out and initial construction issue no network request',
    () async {
      var calls = 0;
      final client = MallShareCloud(
        uidForTest: () => null,
        callForTest: (d) async {
          calls++;
          return {};
        },
      );
      expect(calls, 0);
      expect(
        await client.canUseSnapshot(
          ownerUid: 'owner',
          shareId: id,
          version: 2,
          digest: digest,
        ),
        isFalse,
      );
      await expectLater(client.listShares(), throwsStateError);
      expect(calls, 0);
    },
  );
  test('cannot confuse an offline/failed check, newer version or withdrawn permission with a live grant', () async {
    var reply = 'offline';
    final client = MallShareCloud(
      uidForTest: () => 'member',
      callForTest: (d) async {
        expect(d['expectedUid'], 'member');
        expect(d['op'], 'verify');
        expect(d['digest'], digest);
        if (reply == 'offline') {
          throw _CallFailure('unavailable');
        }
        if (reply == 'withdrawn') {
          throw _CallFailure('permission-denied');
        }
        return {'state': reply};
      },
    );
    Future<MallSnapshotAccess> check() => client.checkSnapshot(
      ownerUid: 'owner',
      shareId: id,
      version: 2,
      digest: digest,
    );
    expect(await check(), MallSnapshotAccess.unverified);
    reply = 'withdrawn';
    expect(await check(), MallSnapshotAccess.noAccess);
    reply = 'different';
    expect(await check(), MallSnapshotAccess.newerVersion);
    reply = 'bogus';
    expect(await check(), MallSnapshotAccess.unverified);
    reply = 'current';
    expect(await check(), MallSnapshotAccess.allowed);
  });
  testWidgets(
    'verify fails closed at its own deadline; late successful grants cannot revive the completed check',
    (tester) async {
      final pending = Completer<Map>();
      final client = MallShareCloud(
        uidForTest: () => 'member',
        callForTest: (_) => pending.future,
      );
      MallSnapshotAccess? result;
      final future = client
          .checkSnapshot(
            ownerUid: 'owner',
            shareId: id,
            version: 2,
            digest: digest,
          )
          .then((v) => result = v);
      await tester.pump(
        MallShareCloud.verifyDeadline - const Duration(milliseconds: 1),
      );
      expect(result, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(await future, MallSnapshotAccess.unverified);
      pending.complete({'state': 'current'});
      await tester.pump();
      expect(result, MallSnapshotAccess.unverified);
    },
  );
  test('account switch during a request discards its result', () async {
    var uid = 'member';
    final client = MallShareCloud(
      uidForTest: () => uid,
      callForTest: (d) async {
        uid = 'stranger';
        return {'state': 'current'};
      },
    );
    expect(
      await client.canUseSnapshot(
        ownerUid: 'owner',
        shareId: id,
        version: 2,
        digest: digest,
      ),
      isFalse,
    );
  });
  test(
    'wrong-sized or modified download never returns an importable buffer',
    () async {
      for (final bad in [
        Uint8List.fromList([2, 2, 3, 4]),
        Uint8List.fromList([1, 2, 3]),
      ]) {
        final ops = <String>[];
        final client = MallShareCloud(
          uidForTest: () => 'member',
          callForTest: (d) async {
            ops.add(d['op'] as String);
            return d['op'] == 'status' ? row() : {'data': base64Encode(bad)};
          },
        );
        await expectLater(client.download(share()), throwsFormatException);
        expect(ops, ['status', 'get']);
      }
    },
  );
  test(
    'only owner can change grants; the recipient cannot queue an ACL write',
    () async {
      var calls = 0;
      final client = MallShareCloud(
        uidForTest: () => 'member',
        callForTest: (d) async {
          calls++;
          return {};
        },
      );
      await expectLater(client.setRecipients(share(), []), throwsStateError);
      expect(calls, 0);
    },
  );
}
