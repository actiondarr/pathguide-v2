import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_share_package_test.dart' show localVision;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';

void main() {
  for (final scenario in [
    'revoked-current-session',
    'signed-out',
    'offline-foreground',
    'revoke-before-check-returns',
    'revoked-while-paused',
    'no-live-signal',
  ]) {
    testWidgets(
      'controlled route: $scenario stops guidance and retains original data',
      (t) async {
        var access = MallSnapshotAccess.allowed;
        final cloud = _Grant(() => access);
        final f = MallFork();
        final (dir, store, copy) = (await t.runAsync(() async {
          final d = await Directory.systemTemp.createTemp('pg-cloud-session-');
          final a = await MallStore.open(
            root: Directory('${d.path}/publisher'),
            vault: TestVault(),
          );
          await a.saveRecording(f.recording);
          final b = await MallStore.open(
            root: Directory('${d.path}/reader'),
            vault: TestVault(),
            shareCloud: cloud,
          );
          final bytes = await a.exportShared(f.map.id);
          final imported = await b.importShared(
            bytes,
            confirmedDigest: b.previewShared(bytes).digest,
            analyzeOnReceiver: localVision,
            cloudOwnerUid: 'sender',
            cloudShareId: 'b' * 32,
            cloudVersion: 1,
          );
          return (d, b, imported);
        }))!;
        addTearDown(() => dir.delete(recursive: true));
        final cam = RouteNativeFixture()..attach();
        addTearDown(cam.detach);
        final prefs = AppSettings.memory();
        await prefs.setNavigationRecognition(false);
        addTearDown(prefs.dispose);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        final pre = cloud.checks;
        final lateGrant = Completer<MallSnapshotAccess>();
        addTearDown(cloud.signals.close);
        final pending = scenario == 'revoke-before-check-returns';
        if (pending) cloud.delayed = lateGrant.future;
        if (scenario == 'no-live-signal') cloud.silent = true;
        await t.pumpWidget(
          MaterialApp(
            home: MallGuidancePage(
              settings: prefs,
              store: store,
              saved: copy,
              startId: f.start.id,
              shopId: f.bookShop.id,
              recognize: false,
              previewBuilder: (_) => const SizedBox(),
            ),
          ),
        );
        if (pending || scenario == 'no-live-signal') {
          await waitForRealIo(
            t,
            () => cloud.signals.hasListener && cloud.checks == pre + 1,
            description: 'started both independent checks',
          );
          if (pending) {
            cloud.signals.add(MallSnapshotAccess.noAccess);
            await t.pump();
            lateGrant.complete(MallSnapshotAccess.allowed);
          } else {
            await t.pump(const Duration(seconds: 13));
          }
          await t.pump(const Duration(milliseconds: 100));
          expect(cam.calls, isNot(contains('start')));
        } else {
          await waitForRealIo(
            t,
            () => cam.calls.contains('start'),
            description: 'fresh grant before acquiring the camera',
          );
          expect(cloud.checks, pre + 1);
          if (scenario == 'revoked-current-session') {
            access = MallSnapshotAccess.noAccess;
            await t.pump(const Duration(seconds: 61));
            expect(cloud.checks, pre + 2); // not one remote request per frame
          } else if (scenario == 'signed-out') {
            cloud.uid = null;
            await t.pump(const Duration(seconds: 1));
          } else {
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
            await t.pump(const Duration(minutes: 3));
            expect(cloud.checks, pre + 1); // no background requests
            expect(cloud.signals.hasListener, isFalse);
            if (scenario == 'revoked-while-paused') {
              cloud.delayed = lateGrant.future;
              cloud.silent = true;
            } else {
              access = MallSnapshotAccess.unverified;
            }
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await t.pump();
            if (scenario == 'revoked-while-paused') {
              expect(cloud.signals.hasListener, isTrue);
              cloud.signals.add(MallSnapshotAccess.noAccess);
              await t.pump();
              lateGrant.complete(MallSnapshotAccess.allowed);
              await t.pump(const Duration(milliseconds: 200));
              expect(cam.calls.where((c) => c == 'start'), hasLength(1));
            }
          }
        }
        await waitForRealIo(
          t,
          () =>
              find.textContaining('方向已停止').evaluate().isNotEmpty ||
              find.textContaining('方向已停').evaluate().isNotEmpty,
          description: 'source access stop visible; old directions are no longer actionable',
        );
        expect(cloud.signals.hasListener, isFalse);
        if (pending || scenario == 'revoked-while-paused') {
          expect(find.textContaining('共享權限已失效'), findsWidgets);
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(milliseconds: 200));
        final rows = await realIoWhilePumping(t, store.list);
        expect(rows.single.id, copy.map.id);
        final denied =
            pending ||
            scenario == 'revoked-while-paused' ||
            scenario == 'revoked-current-session';
        expect(rows.single.sharedUnavailable, denied);
        final active = await realIoWhilePumping(t, store.activeIds);
        expect(active, denied ? isEmpty : contains(copy.map.id));
        expect(t.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}

class _Grant extends MallShareCloud {
  _Grant(this.answer);
  final MallSnapshotAccess Function() answer;
  Future<MallSnapshotAccess>? delayed;
  bool silent = false;
  final signals = StreamController<MallSnapshotAccess>.broadcast(sync: true);
  @override
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) async* {
    if (!silent) yield answer();
    yield* signals.stream;
  }

  int checks = 0;
  String? uid = 'recipient';
  @override
  String? get currentUid => uid;
  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async {
    checks++;
    if (delayed != null) return await delayed!;
    return uid == null ? MallSnapshotAccess.unverified : answer();
  }
}
