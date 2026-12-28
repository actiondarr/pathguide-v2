import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_landmark_client.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

Future<LandmarkAnalysis> localVision(RouteKeyframe f) async {
  final hash = sha256.convert(f.bytes).toString();
  return LandmarkAnalysis(hash, utf8.encode('receiver-generated:$hash'), []);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late MallStore source, receiver;
  late Uint8List package;
  late MallFork f;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pg-mall-transfer-');
    source = await MallStore.open(
      root: Directory('${tmp.path}/a'),
      vault: TestVault(),
    );
    receiver = await MallStore.open(
      root: Directory('${tmp.path}/b'),
      vault: TestVault(),
    );
    f = MallFork(alternateRoute: true);
    final first = await source.saveRecording(f.recording);
    await source.setPassageStatus(first, f.book.id, blocked: true);
    package = await source.exportShared(first.map.id);
  });
  tearDown(() => tmp.delete(recursive: true));

  test(
    'preview is read-only, binds source version and digest to exact bytes',
    () async {
      final p = receiver.previewShared(package);
      expect(p.sourceId, f.map.id);
      expect(p.name, f.map.name);
      expect(p.floorCount, 1);
      expect(p.shopCount, 2);
      expect(p.viewCount, f.recording.views.length);
      expect(p.digest, sha256.convert(package).toString());
      expect((await receiver.list()), isEmpty);
      expect(await source.exportShared(f.map.id), package);
      expect(String.fromCharCodes(package).contains('feature 1'), isFalse);
    },
  );
  test('copy on second device preserves closures, directed paths, doorway and encrypted source unchanged', () async {
    final before = await source.readCurrent(f.map.id);
    final old = await receiver.saveRecording(MallFork().recording);
    final copy = await receiver.importShared(
      package,
      confirmedDigest: sha256.convert(package).toString(),
      analyzeOnReceiver: localVision,
    );
    expect(copy.map.id, isNot(old.map.id));
    expect(copy.map.segments[f.book.id]!.blocked, isTrue);
    expect(copy.map.route(f.start.id, f.bookShop.id)!.map((s) => s.id), [
      f.corridor.id,
      f.glasses.id,
      f.detour!.id,
    ]);
    expect(copy.map.route(f.book.id, f.glassesShopIdForTest), isNull);
    expect(
      copy.views.every((v) => v.observation['routeId'] == copy.map.id),
      isTrue,
    );
    expect(copy.views.first.featureSha, isNot(before.views.first.featureSha));
    final untouched = await receiver.readCurrent(old.map.id);
    expect(untouched.version, old.version);
    expect(untouched.revision, old.revision);
    expect(untouched.map.toMap(), old.map.toMap());
    expect(await source.isCurrent(before), isTrue);
  });
  test('later publication retires old snapshot for navigation without overwriting or reviving it on deletion', () async {
    final old = await receiver.importShared(
      package,
      confirmedDigest: receiver.previewShared(package).digest,
      analyzeOnReceiver: localVision,
    );
    final origin = old.shareOrigin!;
    expect(origin.sourceId, f.map.id);
    expect(origin.digest, receiver.previewShared(package).digest);
    expect(
      (await receiver.readCurrent(old.map.id)).shareOrigin!.sourceRevision,
      origin.sourceRevision,
    );
    final previously = await source.readCurrent(f.map.id);
    await source.setPassageStatus(previously, f.glasses.id, blocked: true);
    final update = await source.exportShared(f.map.id);
    final noticed = receiver.invalidations(old).first;
    final current = await receiver.importShared(
      update,
      confirmedDigest: receiver.previewShared(update).digest,
      analyzeOnReceiver: localVision,
    );
    await noticed.timeout(const Duration(seconds: 3));
    expect(current.map.id, isNot(old.map.id));
    expect(await receiver.list(), hasLength(2));
    expect(await receiver.isCurrent(old), isFalse);
    expect(await receiver.activeIds(), [current.map.id]);
    expect(current.map.route(f.start.id, f.bookShop.id), isNull);
    await expectLater(
      receiver.readCurrent(old.map.id),
      throwsA(isA<RouteStoreFailure>()),
    );
    final currentEntry = (await receiver.list()).singleWhere(
      (e) => e.id == current.map.id,
    );
    await receiver.delete(currentEntry);
    expect(await receiver.activeIds(), isEmpty); // no automatic rollback
  });
  test('controlled snapshot refuses offline or revoked starts, and retains local data', () async {
    String state = 'current';
    var checks = 0;
    final cloud = MallShareCloud(
      uidForTest: () => 'recipient',
      callForTest: (req) async {
        expect(req['op'], 'verify');
        checks++;
        if (state == 'offline') throw const SocketException('offline');
        return {'state': state};
      },
    );
    final controlled = await MallStore.open(
      root: Directory('${tmp.path}/c'),
      vault: TestVault(),
      shareCloud: cloud,
    );
    final p = controlled.previewShared(package);
    final copy = await controlled.importShared(
      package,
      confirmedDigest: p.digest,
      analyzeOnReceiver: localVision,
      cloudOwnerUid: 'issuer',
      cloudShareId: 'a' * 32,
      cloudVersion: 1,
    );
    expect(checks, 2);
    expect(copy.shareOrigin!.isCloud, isTrue);
    await controlled.recheckSharedTrip(copy);
    await controlled.readCurrent(copy.map.id);
    await expectLater(
      controlled.exportShared(copy.map.id),
      throwsA(isA<RouteStoreFailure>()),
    );
    state = 'offline';
    await expectLater(
      controlled.recheckSharedTrip(copy),
      throwsA(
        isA<MallSharedAccessFailure>().having(
          (e) => e.access,
          'access',
          MallSnapshotAccess.unverified,
        ),
      ),
    );
    state = 'different';
    await expectLater(
      controlled.readCurrent(copy.map.id),
      throwsA(
        isA<MallSharedAccessFailure>().having(
          (e) => e.access,
          'access',
          MallSnapshotAccess.newerVersion,
        ),
      ),
    );
    expect(await controlled.activeIds(), isEmpty);
    expect((await controlled.list()).single.id, copy.map.id);
    expect(await controlled.isCurrent(copy), isFalse);
  });
  test(
    'non-upright historical images require the original verified mount marker',
    () async {
      Uint8List withPose(bool verified) {
        final n = ByteData.sublistView(package).getUint32(8, Endian.big);
        final manifest =
            jsonDecode(utf8.decode(package.sublist(44, 44 + n))) as Map;
        final obs = manifest['document']['views'][0]['observation'] as Map;
        obs['rotationDegrees'] = 270;
        if (verified) obs['mountPoseVerified'] = true;
        final raw = utf8.encode(jsonEncode(manifest));
        final out = Uint8List(44 + raw.length + package.length - 44 - n);
        out.setAll(0, package.sublist(0, 8));
        ByteData.sublistView(out).setUint32(8, raw.length, Endian.big);
        out.setAll(12, sha256.convert(raw).bytes);
        out.setAll(44, raw);
        out.setAll(44 + raw.length, package.sublist(44 + n));
        return out;
      }

      expect(
        () => receiver.previewShared(withPose(false)),
        throwsFormatException,
      );
      final compatible = withPose(true);
      final copied = await receiver.importShared(
        compatible,
        confirmedDigest: receiver.previewShared(compatible).digest,
        analyzeOnReceiver: localVision,
      );
      expect(copied.views.first.observation['mountPoseVerified'], isTrue);
      expect(copied.views.first.observation['rotationDegrees'], 270);
      expect(
        copied.views.last.observation.containsKey('mountPoseVerified'),
        isFalse,
      );
    },
  );
  test('wrong preview, corrupt, truncated, appended or unsupported file never writes', () async {
    for (final bad in [
      Uint8List.fromList(package)..[0] = 1,
      Uint8List.fromList(package)..[12] ^= 1,
      Uint8List.fromList(package)..[package.length - 3] ^= 1,
      Uint8List.sublistView(package, 0, package.length - 1),
      Uint8List.fromList([...package, 1]),
    ]) {
      expect(() => receiver.previewShared(bad), throwsFormatException);
    }
    await expectLater(
      receiver.importShared(
        package,
        confirmedDigest: '0' * 64,
        analyzeOnReceiver: localVision,
      ),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(await receiver.list(), isEmpty);
  });
  test('failed local fingerprint after earlier images leaves receiver catalog untouched', () async {
    var n = 0;
    await expectLater(
      receiver.importShared(
        package,
        confirmedDigest: receiver.previewShared(package).digest,
        analyzeOnReceiver: (f) async {
          if (++n == 2) throw const LandmarkFailure('unsupported');
          return localVision(f);
        },
      ),
      throwsA(isA<LandmarkFailure>()),
    );
    expect(n, 2);
    expect(await receiver.list(), isEmpty);
  });
  test(
    'duplicate exact import is not a new version and leaves one copy',
    () async {
      final digest = receiver.previewShared(package).digest;
      await receiver.importShared(
        package,
        confirmedDigest: digest,
        analyzeOnReceiver: localVision,
      );
      await expectLater(
        receiver.importShared(
          package,
          confirmedDigest: digest,
          analyzeOnReceiver: localVision,
        ),
        throwsA(isA<RouteStoreFailure>()),
      );
      expect((await receiver.list()).single.versions, [1]);
    },
  );
}

extension on MallFork {
  String get glassesShopIdForTest => map.search('眼鏡舖').single.id;
}
