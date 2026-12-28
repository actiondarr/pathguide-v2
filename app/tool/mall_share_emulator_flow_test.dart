import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_package.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_landmark_client.dart';

import '../test/captured_route_store_test.dart' show TestVault;
import '../test/support/mall_fixture.dart';

class _EmulatedFailure extends FirebaseFunctionsException {
  _EmulatedFailure(String code) : super(code: code, message: 'Local emulator');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('two independent stores: real package, Firebase handler+Firestore emulator, update and revoke', () async {
    if (!RegExp(r'^127\.0\.0\.1:\d+$')
            .hasMatch(Platform.environment['FIRESTORE_EMULATOR_HOST'] ?? '') ||
        !(Platform.environment['GCLOUD_PROJECT'] ?? '').startsWith('demo-')) {
      fail('Must use the local-only Firestore emulator and a demo project');
    }
    final root = await Directory.systemTemp.createTemp('s2-emulator-app-');
    final bridge = await Process.start(
      Platform.environment['MALL_TEST_NODE'] ?? 'node',
      ['../backend/test/mall_share_bridge.cjs'],
    );
    final lines = StreamIterator(
      bridge.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final error = bridge.stderr.transform(utf8.decoder).join();
    try {
      Future<Map> read() async {
        if (!await lines.moveNext().timeout(const Duration(seconds: 25))) {
          fail('Local test bridge ended: ${await error}');
        }
        return jsonDecode(lines.current) as Map;
      }

      final ids = ((await read())['ids'] as List).cast<String>();
      MallShareCloud client(String uid) => MallShareCloud(
        uidForTest: () => uid,
        callForTest: (data) async {
          bridge.stdin.writeln(jsonEncode(data));
          final result = await read();
          if (result.containsKey('error')) {
            throw _EmulatedFailure(result['error'] as String);
          }
          return result['value'] as Map;
        },
      );
      final first = client(ids[0]),
          second = client(ids[1]),
          third = client(ids[2]);
      final fork = MallFork(alternateRoute: true);
      final a = await MallStore.open(
        root: Directory('${root.path}/a'),
        vault: TestVault(),
      );
      final b = await MallStore.open(
        root: Directory('${root.path}/b'),
        vault: TestVault(),
      );
      var recorded = await a.saveRecording(fork.recording);
      final bytes = await a.exportShared(recorded.map.id);
      final published = await first.publish(
        bytes: bytes,
        label: 'Local emulator',
        recipientUids: [ids[1]],
      );
      expect((await second.listShares()).single.digest, published.digest);
      expect((await third.listShares()), isEmpty);
      final got = await second.download(published);
      expect(got, orderedEquals(bytes));
      final copy = await b.importShared(
        got,
        confirmedDigest: published.digest,
        analyzeOnReceiver: (image) async {
          final h = sha256.convert(image.bytes).toString();
          return LandmarkAnalysis(h, utf8.encode('local-$h'), []);
        },
      );
      expect(copy.map.id, isNot(recorded.map.id));
      expect(copy.map.shops.length, recorded.map.shops.length);
      Future<MallSnapshotAccess> check(MallCloudShare s) =>
          second.checkSnapshot(
            ownerUid: s.ownerUid,
            shareId: s.shareId,
            version: s.version,
            digest: s.digest,
          );
      expect(await check(published), MallSnapshotAccess.allowed);
      recorded = await a.setPassageStatus(
        recorded,
        fork.book.id,
        blocked: true,
      );
      final update = await first.publish(
        bytes: await a.exportShared(recorded.map.id),
        label: 'Updated mall',
        recipientUids: [ids[1]],
        previous: published,
      );
      expect(update.version, 2);
      expect(await check(published), MallSnapshotAccess.newerVersion);
      expect(
        MallShareCodec.decode(await second.download(update))
            .document
            .mall!
            .segments[fork.book.id]!
            .blocked,
        isTrue,
      );
      final revoked = await first.setRecipients(update, []);
      expect(await check(update), MallSnapshotAccess.noAccess);
      await expectLater(
        second.download(update),
        throwsA(isA<FirebaseFunctionsException>()),
      );
      expect(await second.listShares(), isEmpty);
      // Revocation cannot erase a previously received file. This is not a
      // new grant, verified current version or permission to start directions.
      expect((await b.list()).single.id, copy.map.id);
      final invite = await first.createInvite(
        revoked,
        maxApplicants: 1,
        expiresInHours: 1,
        requiresApproval: true,
        ownerLabel: 'Synthetic companion',
        allowedUid: ids[2],
      );
      await expectLater(
        second.previewInvite(invite.code),
        throwsA(isA<FirebaseFunctionsException>()),
      );
      final invitation = await third.previewInvite(invite.code);
      expect(invitation.floorCount, recorded.map.floors.length);
      expect(invitation.shopCount, recorded.map.shops.length);
      expect(invitation.state, 'available');
      expect(await third.joinInvite(invite.code, invitation), 'pending');
      await expectLater(
        third.download(invitation.share),
        throwsA(isA<FirebaseFunctionsException>()),
      );
      final approved = await first.decideInvite(
        revoked,
        invite.management.id,
        ids[2],
        allow: true,
      );
      final permitted = await third.previewInvite(invite.code);
      expect(permitted.state, 'joined');
      expect(await third.joinInvite(invite.code, permitted), 'joined');
      final imported = await third.download(permitted.share);
      final c = await MallStore.open(
        root: Directory('${root.path}/c'),
        vault: TestVault(),
        shareCloud: third,
      );
      final controlled = await c.importShared(
        imported,
        confirmedDigest: approved.digest,
        cloudOwnerUid: approved.ownerUid,
        cloudShareId: approved.shareId,
        cloudVersion: approved.version,
        analyzeOnReceiver: (image) async {
          final h = sha256.convert(image.bytes).toString();
          return LandmarkAnalysis(h, utf8.encode('local-$h'), []);
        },
      );
      expect(controlled.map.shops.length, recorded.map.shops.length);
      expect((await c.list()).single.isCloudShare, isTrue);
      await first.setRecipients(approved, []);
      await expectLater(
        third.previewInvite(invite.code),
        throwsA(isA<FirebaseFunctionsException>()),
      );
      expect(
        await third.checkSnapshot(
          ownerUid: approved.ownerUid,
          shareId: approved.shareId,
          version: approved.version,
          digest: approved.digest,
        ),
        MallSnapshotAccess.noAccess,
      );
      await expectLater(
        c.readCurrent(controlled.map.id),
        throwsA(isA<MallSharedAccessFailure>()),
      );
      final preserved = (await c.list()).single;
      expect(preserved.id, controlled.map.id);
      expect(preserved.sharedUnavailable, true);
    } finally {
      await bridge.stdin.close();
      await lines.cancel();
      bridge.kill();
      await bridge.exitCode;
      await root.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
