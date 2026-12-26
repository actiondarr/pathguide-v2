import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_repair_history.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g60_p3_guided_extension_test.dart' show disk;
import 'support/g15_capture.dart';
import 'support/mall_fixture.dart';

Future<({MallSavedMap old, MallSavedMap next, String addedId, String bookId})>
seed(MallStore store) async {
  final fork = MallFork();
  final first = await store.saveRecording(fork.recording);
  final extension = MallRecording(
    id: first.map.id,
    name: first.map.name,
    floor: MallFork.floor,
    existing: first,
  );
  extension.continueFrom(fork.glasses.id);
  extension.beginSegment(MallDirection.left);
  extension.recordApproach(
    mallCapture(first.map.id, 25, session: 'D3-extension'),
  );
  final added = extension.finishSegment(
    name: '茶餐廳門外',
    capture: mallCapture(first.map.id, 26, session: 'D3-extension'),
    door: const MallDoorDetails(name: '茶餐廳', side: MallSide.left),
  );
  final second = await store.saveRecording(extension);
  return (old: first, next: second, addedId: added.id, bookId: fork.book.id);
}

Map<String, String> mediaHashes(Map<String, List<int>> media) => {
  for (final entry in media.entries)
    entry.key: sha256.convert(entry.value).toString(),
};

Future<void> waitFor(WidgetTester t, Finder f) async {
  for (var i = 0; i < 1200 && f.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(f, findsOneWidget);
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder finder) async {
  await waitFor(t, finder);
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await t.tap(finder);
  await t.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('real encrypted history: exact acknowledgement recovery preserves all media, revisions and newly reported closures', () async {
    final root = await Directory.systemTemp.createTemp('g64-mall-history-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    var loseAck = false, wasLost = false;
    final store = await MallStore.open(
      root: root,
      vault: vault,
      checkpoint: (step) async {
        if (loseAck && step == 'afterCatalogCommit') {
          loseAck = false;
          wasLost = true;
          throw StateError('SIMULATED acknowledgement loss');
        }
      },
    );
    final versions = await seed(store);
    final closed = await store.setPassageStatus(
      versions.next,
      versions.bookId,
      blocked: true,
    );
    final old = await store.readHistorical(closed, versions.old.version);
    expect(old.map.segments[versions.bookId]!.blocked, isFalse);
    expect(old.unrepresentableClosures(closed), isEmpty);
    expect(await store.historicalVersions(closed), [versions.old.version]);
    loseAck = true;
    final rolled = await store.rollback(closed, old.version);
    expect(wasLost, isTrue);
    expect(rolled.version, old.version);
    expect(rolled.revision, closed.revision + 1);
    expect(rolled.map.segments[versions.bookId]!.blocked, isTrue);
    expect(rolled.map.segments.containsKey(versions.addedId), isFalse);
    final reopen = await MallStore.open(root: root, vault: vault);
    final reopened = await reopen.readCurrent(rolled.map.id);
    expect(reopened.version, rolled.version);
    expect(reopened.revision, rolled.revision);
    expect(reopened.map.segments[versions.bookId]!.blocked, isTrue);
    expect(await reopen.historicalVersions(reopened), [versions.next.version]);
    final raw = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
    );
    for (final version in [versions.old, versions.next]) {
      final snapshot = await raw.read(version.map.id, version: version.version);
      expect(snapshot.published, isTrue);
      expect(
        snapshot.document.mall!.segments.keys,
        unorderedEquals(version.map.segments.keys),
      );
      expect(
        mediaHashes(await raw.readMediaBatch(version.map.id, version.version)),
        mediaHashes(version.media),
      );
    }
    expect((await reopen.list()).single.versions, [
      versions.old.version,
      versions.next.version,
    ]);
  });

  test('closed newly added segment prevents old restore, stale revisions cannot restore and active record remains exactly unchanged', () async {
    final root = await Directory.systemTemp.createTemp(
      'g64-mall-history-blocked-',
    );
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final store = await MallStore.open(root: root, vault: vault);
    final versions = await seed(store);
    final closed = await store.setPassageStatus(
      versions.next,
      versions.addedId,
      blocked: true,
    );
    final old = await store.readHistorical(closed, versions.old.version);
    expect(old.unrepresentableClosures(closed), {versions.addedId});
    // Even a caller attempting the wrapper without inspecting the warning
    // cannot reopen a closed passage by selecting a previous version.
    await expectLater(
      store.rollback(closed, old.version),
      throwsA(isA<MallRollbackClosureConflict>()),
    );
    // Regression-check the low-level storage entry point independently.
    final raw = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
    );
    await expectLater(
      raw.rollback(
        closed.map.id,
        old.version,
        expectedRevision: closed.revision,
      ),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'reason',
          RouteProblem.conflict,
        ),
      ),
    );
    await expectLater(
      store.rollback(versions.next, old.version),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'reason',
          RouteProblem.conflict,
        ),
      ),
    );
    final latest = await store.readCurrent(closed.map.id);
    expect(latest.version, closed.version);
    expect(latest.revision, closed.revision);
    expect(latest.map.segments[versions.addedId]!.blocked, isTrue);
    expect(mediaHashes(latest.media), mediaHashes(closed.media));
    expect((await store.list()).single.versions, [
      versions.old.version,
      versions.next.version,
    ]);
  });

  for (final blocked in [false, true]) {
    testWidgets(
      blocked
          ? 'English history UI: missing current closure prevents confirmation and preserves current route'
          : 'Chinese history UI: view-only topology, cancel, explicit restore confirmation and preserved closure',
      (t) async {
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('g64-mall-history-ui-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final vault = TestVault();
        final store = await disk(
          t,
          () => MallStore.open(root: root, vault: vault),
        );
        final versions = await disk(t, () => seed(store));
        final before = await disk(
          t,
          () => store.setPassageStatus(
            versions.next,
            blocked ? versions.addedId : versions.bookId,
            blocked: true,
          ),
        );
        final settings = AppSettings.memory(
          language: blocked ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final semantics = t.ensureSemantics();
        try {
          var current = before;
          var updates = 0;
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, setState) => ListView(
                    children: [
                      MallHistoryPanel(
                        current: current,
                        settings: settings,
                        store: store,
                        onChanged: (changed) {
                          setState(() {
                            current = changed;
                            updates++;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await press(t, find.byKey(const ValueKey('mall-history-open')));
          final view = find.byKey(
            ValueKey('mall-history-view-${versions.old.version}'),
          );
          await press(t, view);
          await waitFor(t, find.byType(MallTopologyPage));
          final page = t.widget<MallTopologyPage>(
            find.byType(MallTopologyPage),
          );
          expect(page.unsaved, isFalse);
          expect(page.canSave, isFalse);
          expect(page.historicalVersion, versions.old.version);
          expect(page.onRepairTarget, isNull);
          expect(
            find.textContaining(blocked ? 'historical only' : '只供查看舊記錄'),
            findsOneWidget,
          );
          expect(
            (await disk(t, () => store.readCurrent(before.map.id))).revision,
            before.revision,
          );
          await t.pageBack();
          await t.pumpAndSettle();
          final restore = find.byKey(
            ValueKey('mall-history-restore-${versions.old.version}'),
          );
          await waitFor(t, restore);
          if (blocked) {
            expect(t.widget<FilledButton>(restore).onPressed, isNull);
            expect(find.textContaining('cannot be restored'), findsOneWidget);
            await captureG15(t, 'd3-mall-history-blocked-normal-en');
            expect(updates, 0);
            expect(
              (await disk(t, () => store.readCurrent(before.map.id))).revision,
              before.revision,
            );
            return;
          }
          expect(t.widget<FilledButton>(restore).onPressed, isNotNull);
          await press(t, restore);
          await waitFor(t, find.byType(AlertDialog));
          await captureG15(t, 'd3-mall-history-confirm-normal-zh');
          await press(t, find.text('取消'));
          expect(updates, 0);
          expect(
            (await disk(t, () => store.readCurrent(before.map.id))).revision,
            before.revision,
          );
          await press(t, restore);
          await press(t, find.byKey(const ValueKey('mall-history-confirm')));
          await waitFor(t, find.text('目前使用版本 ${versions.old.version}'));
          expect(updates, 1);
          expect(current.version, versions.old.version);
          expect(current.revision, before.revision + 1);
          expect(current.map.segments[versions.bookId]!.blocked, isTrue);
          final reopening = await disk(t, () async {
            final fresh = await MallStore.open(root: root, vault: vault);
            return fresh.readCurrent(before.map.id);
          });
          expect(reopening.revision, current.revision);
          expect(reopening.map.segments[versions.bookId]!.blocked, isTrue);
          expect((await disk(t, store.list)).single.versions, [
            versions.old.version,
            versions.next.version,
          ]);
          await captureG15(t, 'd3-mall-history-returned-normal-zh');
        } finally {
          semantics.dispose();
        }
      },
    );
  }
}
