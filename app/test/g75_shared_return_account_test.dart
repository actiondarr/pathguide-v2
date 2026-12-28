import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_start_action.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'mall_page_test.dart' show waitFor, tapLabel;
import 'mall_share_package_test.dart' show localVision;
import 'navigation_test.dart' show MemoryStore;
import 'outdoor_route_fixtures.dart' show at, elapsed;
import 'route_camera_fixture.dart';
import 'support/pump_real_io.dart';

class _Accounts extends MallShareCloud {
  String? uid = 'readerA';
  final changes = StreamController<String?>.broadcast(sync: true);
  final signals = StreamController<MallSnapshotAccess>.broadcast(sync: true);
  @override
  String? get currentUid => uid;
  @override
  Stream<String?> get accountChanges => changes.stream;
  void swap() {
    uid = 'readerB';
    changes.add(uid);
    uid = 'readerA';
    changes.add(uid);
  }

  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async => uid == 'readerA'
      ? MallSnapshotAccess.allowed
      : MallSnapshotAccess.noAccess;
  @override
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) async* {
    yield MallSnapshotAccess.allowed;
    yield* signals.stream;
  }
}

class _HeldVault extends TestVault {
  bool hold = false;
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<List<int>?> read() async {
    if (hold) {
      hold = false;
      entered.complete();
      await release.future;
    }
    return super.read();
  }
}

void main() {
  for (final mode in [
    'open-picker',
    'loading-targets',
    'expired-parent',
    'recorded-refresh',
    'background-refresh',
    'valid-shared',
    'valid-local',
  ]) {
    testWidgets('G75 shared return $mode', (t) async {
      final f = ReturnFixture(),
          cloud = _Accounts(),
          outdoorVault = _HeldVault();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      addTearDown(settings.dispose);
      final (root, receiver, copy, outdoor) = (await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp(
          'pg75-return-account-',
        );
        final sender = await MallStore.open(
          root: Directory('${dir.path}/sender'),
          vault: TestVault(),
        );
        final receiver = await MallStore.open(
          root: Directory('${dir.path}/receiver'),
          vault: TestVault(),
          shareCloud: cloud,
        );
        final recorded = await sender.saveRecording(f.fork.recording);
        final bytes = await sender.exportShared(recorded.map.id);
        final local = mode == 'valid-local';
        final copy = await receiver.importShared(
          bytes,
          confirmedDigest: receiver.previewShared(bytes).digest,
          analyzeOnReceiver: localVision,
          cloudOwnerUid: local ? null : 'publisher',
          cloudShareId: local ? null : 'c' * 32,
          cloudVersion: local ? null : 1,
        );
        final outdoor = OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: Directory('${dir.path}/outdoor'),
            vault: outdoorVault,
            outdoor: true,
          ),
        );
        final route = OutdoorTrack(
          segments: [
            [
              for (var i = 0; i <= 6; i++)
                OutdoorPoint(
                  Coordinate(22.3, 114.1 + (60 - i * 10) / 102870),
                  at(i * 5),
                  3,
                  1.4,
                ),
            ],
          ],
          marks: const [],
          speeds: const [],
          elapsed: elapsed(40),
          hasGap: false,
          atCapacity: false,
        );
        await outdoor.save('validreturn', '測試返屋企', route);
        final entry = (await outdoor.list()).routes.single;
        await outdoor.setReverseApproval(entry, await outdoor.read(entry), {0});
        return (dir, receiver, copy, outdoor);
      }))!;
      final parent = (mode == 'expired-parent' || mode == 'valid-shared')
          ? receiver.cloudAccountScope()
          : null;
      if (mode == 'expired-parent') cloud.swap();
      final held = Completer<OutdoorRouteStore>();
      final camera = RouteNativeFixture()..attach();
      addTearDown(camera.detach);
      addTearDown(() => root.delete(recursive: true));
      addTearDown(cloud.signals.close);
      addTearDown(cloud.changes.close);
      try {
        await t.pumpWidget(
          MaterialApp(
            home: MallReturnPage(
              settings: settings,
              store: receiver,
              saved: copy,
              parentAccountScope: parent,
              initialShopId: f.fork.bookShop.id,
              destinationStore: MemoryStore(),
              openOutdoorStore: () => mode == 'loading-targets'
                  ? held.future
                  : Future.value(outdoor),
              previewBuilder: (_) => const SizedBox(),
            ),
          ),
        );
        if (mode == 'expired-parent') {
          expect(parent!.valid, false);
          await t.pumpAndSettle();
        } else if (mode == 'loading-targets') {
          await waitFor(t, find.text('讀取已儲存的目的地…'));
          cloud.swap();
          held.complete(outdoor);
          await t.pumpAndSettle();
        } else {
          await waitFor(t, find.text('測試返屋企'));
          await tapLabel(t, '測試返屋企');
          expect(find.text('開始離開商場'), findsOneWidget);
          if (mode == 'open-picker' || mode == 'valid-local') {
            cloud.swap();
            await t.pumpAndSettle();
          }
          if (mode == 'recorded-refresh' || mode == 'background-refresh') {
            outdoorVault.hold = true;
            await tapLabel(t, '開始離開商場');
            await waitForRealIo(
              t,
              () => outdoorVault.entered.isCompleted,
              description: 'actual approved outdoor return refresh pending',
            );
            if (mode == 'recorded-refresh') {
              cloud.swap();
            } else {
              t.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.paused,
              );
              t.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.resumed,
              );
            }
            outdoorVault.release.complete();
            final start = find.byKey(const ValueKey('indoor-return-start'));
            await waitForRealIo(
              t,
              () =>
                  find.byType(MallGuidancePage).evaluate().isNotEmpty ||
                  start.evaluate().isEmpty ||
                  t.widget<GuideStartAction>(start).onPressed != null,
              description: 'late recorded-return verification has resolved',
            );
            await t.pumpAndSettle();
            debugPrint(
              'G75-RETURN $mode guidance=${find.byType(MallGuidancePage).evaluate().length} nativeStart=${camera.calls.contains('start')}',
            );
            expect(find.byType(MallGuidancePage), findsNothing);
          } else if (mode.startsWith('valid-')) {
            await tapLabel(t, '開始離開商場');
            await waitFor(t, find.byType(MallGuidancePage));
            expect(find.byType(MallGuidancePage), findsOneWidget);
            return;
          }
        }
        expect(find.textContaining('書店'), findsNothing);
        expect(find.textContaining('測試返屋企'), findsNothing);
        expect(find.text('開始離開商場'), findsNothing);
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(camera.calls, isNot(contains('start')));
        expect(t.takeException(), isNull);
      } finally {
        if (!held.isCompleted) held.complete(outdoor);
        if (!outdoorVault.release.isCompleted) outdoorVault.release.complete();
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        if (parent != null) {
          // Borrowed scope must remain owned by the original presentation
          // even when the picker has been disposed.
          expect(cloud.changes.hasListener, true);
          expect(parent.valid, mode == 'valid-shared');
          parent.dispose();
        }
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}
