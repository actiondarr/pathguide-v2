import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor;
import 'mall_share_package_test.dart' show localVision;
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';
import 'route_camera_fixture.dart';

class _Vault extends TestVault {
  Completer<void>? entered, release;
  bool holdNext = false;
  int readsBeforeHold = 0;
  void arm({int after = 0}) {
    entered = Completer<void>();
    release = Completer<void>();
    holdNext = true;
    readsBeforeHold = after;
  }

  @override
  Future<List<int>?> read() async {
    if (holdNext && readsBeforeHold > 0) {
      readsBeforeHold--;
      return super.read();
    }
    if (holdNext) {
      holdNext = false;
      entered!.complete();
      await release!.future;
    }
    return super.read();
  }
}

class _Cloud extends MallShareCloud {
  _Cloud(this.vault);
  final _Vault vault;
  String? uid = 'readerA';
  int calls = 0;
  bool pauseAfterGrant = false;
  int readsAfterGrant = 0;
  MallSnapshotAccess access = MallSnapshotAccess.allowed;
  final accounts = StreamController<String?>.broadcast(sync: true);
  @override
  String? get currentUid => uid;
  @override
  Stream<String?> get accountChanges => accounts.stream;
  void swap(String? next) {
    uid = next;
    accounts.add(next);
  }

  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async {
    calls++;
    final result = uid == 'readerA' ? access : MallSnapshotAccess.noAccess;
    if (pauseAfterGrant) {
      pauseAfterGrant = false;
      vault.arm(after: readsAfterGrant);
    }
    return result;
  }
}

Future<_Bundle> _fixture() async {
  final root = await Directory.systemTemp.createTemp('pg75-account-browse-');
  final vault = _Vault(), cloud = _Cloud(vault);
  final owner = await MallStore.open(
    root: Directory('${root.path}/owner'),
    vault: TestVault(),
  );
  final b = await MallStore.open(
    root: Directory('${root.path}/reader'),
    vault: vault,
    shareCloud: cloud,
  );
  final f = MallFork();
  final rec = await owner.saveRecording(f.recording);
  final bytes = await owner.exportShared(rec.map.id);
  final digest = b.previewShared(bytes).digest;
  final shared = await b.importShared(
    bytes,
    confirmedDigest: digest,
    analyzeOnReceiver: localVision,
    cloudOwnerUid: 'publisher',
    cloudShareId: 'b' * 32,
    cloudVersion: 1,
  );
  final local = await b.importShared(
    bytes,
    confirmedDigest: digest,
    analyzeOnReceiver: localVision,
  );
  final localEntry = (await b.list()).singleWhere((r) => r.id == local.map.id);
  await b.rename(localEntry, 'Local offline map');
  return _Bundle(root, vault, cloud, b, shared.map.id, local.map.id);
}

class _Bundle {
  _Bundle(
    this.root,
    this.vault,
    this.cloud,
    this.store,
    this.sharedId,
    this.localId,
  );
  final Directory root;
  final _Vault vault;
  final _Cloud cloud;
  final MallStore store;
  final String sharedId, localId;
  Future<void> close() async {
    await cloud.accounts.close();
    await root.delete(recursive: true);
  }
}

void main() {
  for (final back in [false, true]) {
    test(
      'decrypted shared map cannot return after delayed grant bookkeeping and identity ${back ? 'A-B-A' : 'A-B'}',
      () async {
        final b = await _fixture();
        addTearDown(b.close);
        final read = await b.store.readCurrent(b.sharedId);
        expect(read.map.shops, isNotEmpty);
        b.cloud.pauseAfterGrant = true;
        final result = b.store.readCurrent(b.sharedId);
        final denied = expectLater(
          result,
          throwsA(isA<MallSharedAccessFailure>()),
        );
        for (var i = 0; i < 500 && b.vault.entered?.isCompleted != true; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(b.vault.entered?.isCompleted, true);
        b.cloud.swap('readerB');
        if (back) b.cloud.swap('readerA');
        b.vault.release!.complete();
        await denied;
        final local = await b.store.readCurrent(b.localId);
        expect(local.map.shops, isNotEmpty);
        b.cloud.swap('readerA');
        expect((await b.store.readCurrent(b.sharedId)).map.shops, isNotEmpty);
      },
    );
  }
  test('account changes in the final active-catalog read cannot return a map or authorize a trip', () async {
    final b = await _fixture();
    addTearDown(b.close);
    final saved = await b.store.readCurrent(b.sharedId);
    for (final readMap in [true, false]) {
      b.vault.entered = null;
      b.cloud.readsAfterGrant = 1; // after noteCloudAccess, block isActive
      b.cloud.pauseAfterGrant = true;
      final pending = readMap
          ? b.store.readCurrent(b.sharedId)
          : b.store.recheckSharedTrip(saved);
      final denied = expectLater(
        pending,
        throwsA(isA<MallSharedAccessFailure>()),
      );
      for (var i = 0; i < 500 && b.vault.entered?.isCompleted != true; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(b.vault.entered?.isCompleted, true);
      b.cloud.swap('readerB');
      b.cloud.swap('readerA');
      b.vault.release!.complete();
      await denied;
    }
    await b.store.recheckSharedTrip(await b.store.readCurrent(b.sharedId));
    b.cloud.swap('readerB');
    expect(await b.store.isCurrent(saved), false);
    expect(await b.store.isCurrent(await b.store.readCurrent(b.localId)), true);
  });
  testWidgets(
    'shared shop preview redacted synchronously on account change; local file still opens',
    (t) async {
      final b = (await t.runAsync(_fixture))!;
      addTearDown(b.close);
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      final cam = RouteNativeFixture()..attach();
      addTearDown(cam.detach);
      final rows = await realIoWhilePumping(t, b.store.list);
      final shared = rows.singleWhere((x) => x.id == b.sharedId),
          local = rows.singleWhere((x) => x.id == b.localId);
      Future<void> open() async {
        await t.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: MallPage(
              settings: settings,
              openStore: () async => b.store,
              management: false,
              previewBuilder: (_) => const SizedBox(),
            ),
          ),
        );
        await waitFor(t, find.text(shared.name));
      }

      try {
        await open();
        await t.enterText(find.byType(TextField).first, '書店');
        await waitFor(t, find.textContaining('書店 · ${shared.name}'));
        await waitFor(t, find.textContaining('書店 · ${local.name}'));
        b.cloud.swap('readerB');
        b.cloud.swap('readerA');
        await t.pumpAndSettle();
        expect(find.textContaining('書店 · ${shared.name}'), findsNothing);
        expect(find.textContaining('書店 · ${local.name}'), findsOneWidget);
        await open();
        await tapLabel(t, shared.name);
        await waitFor(t, find.text('搜尋店名、別名或舖號'));
        await waitFor(t, find.textContaining('書店'));
        b.cloud.swap('readerB');
        b.cloud.swap('readerA');
        await t.pumpAndSettle();
        expect(find.textContaining('書店'), findsNothing);
        expect(find.text('開始導航'), findsNothing);
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(cam.calls, isNot(contains('start')));
        await open();
        final row = find.text(shared.name);
        await t.ensureVisible(row);
        await t.longPress(row);
        await waitFor(t, find.byType(MallTopologyPage));
        b.cloud.swap('readerB');
        b.cloud.swap('readerA');
        await t.pumpAndSettle();
        expect(find.byType(MallTopologyPage), findsNothing);
        expect(find.textContaining('書店'), findsNothing);
        await open();
        b.cloud.swap('readerB');
        await t.pumpAndSettle();
        await tapLabel(t, local.name);
        await waitFor(t, find.text('搜尋店名、別名或舖號'));
        await waitFor(t, find.textContaining('書店'));
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    },
  );
}
