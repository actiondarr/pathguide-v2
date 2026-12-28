import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/g60_guided_fixture.dart';

/// The public secure storage boundary may be slow while a location is ageing.
/// No actual map, GPS service, cloud or private credentials are used.
class _DelayedVault extends TestVault {
  final started = Completer<void>();
  final release = Completer<void>();
  bool pauseNextRead = false;

  @override
  Future<List<int>?> read() async {
    if (pauseNextRead) {
      pauseNextRead = false;
      started.complete();
      await release.future;
    }
    return super.read();
  }
}

void main() {
  testWidgets(
    'A linked entrance gets an explicit rejection if GPS expires during draft verification; fresh retry saves only the draft',
    (t) async {
      final vault = _DelayedVault()..key = List.generate(32, (i) => i + 1);
      final h = G60GuidedHost(t, vault: vault);
      await h.setup();
      const nav = MethodChannel('hk.pathguide/navigation');
      var fixes = 0;
      h.native.messenger.setMockMethodCallHandler(nav, (call) async {
        if (call.method == 'currentLocation') {
          fixes++;
          return {
            'coordinate': {'latitude': 22.31, 'longitude': 114.17},
            'accuracy': 3.0,
            'ageSeconds': 0.0,
            'sampledAtMillis': DateTime.now().toUtc().millisecondsSinceEpoch,
          };
        }
        throw PlatformException(code: 'offline_fixture');
      });
      addTearDown(() => h.native.messenger.setMockMethodCallHandler(nav, null));
      Future<void> openLink() async {
        await h.press('更多操作');
        await h.press('連接戶外入口');
        await h.wait(find.text('核實入口 南門'), busyAllowed: true);
      }

      Future<void> confirm() async {
        final target = find.widgetWithText(FilledButton, '確認連接');
        expect(target, findsOneWidget);
        await t.ensureVisible(target);
        await t.pump(const Duration(milliseconds: 350));
        expect(target.hitTestable(), findsOneWidget);
        await t.tap(target);
        await t.pump(const Duration(milliseconds: 350));
      }

      try {
        await h.begin();
        await h.startPoint();
        await h.wait(find.text('上次已核對步驟：草稿已保存，未發布'));
        final before = await h.persisted();
        final recording = t
            .widget<MallRecordPage>(find.byType(MallRecordPage))
            .recording;
        expect(recording.currentOutdoorGate, isNull);
        expect(before.snapshot.map!.gates, isEmpty);
        await openLink();
        expect(fixes, 1);
        vault.pauseNextRead = true;
        await confirm();
        for (var i = 0; i < 1500 && !vault.started.isCompleted; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(
          vault.started.isCompleted,
          isTrue,
          reason: 'The confirmed operation must be waiting for an actual secure-storage read',
        );
        await t.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 11)),
        );
        vault.release.complete();

        await h.wait(find.text('入口定位已過期，未更改入口。請企喺同一入口，再連接戶外入口。'));
        final rejected = await h.persisted();
        expect(rejected.entry.revision, before.entry.revision);
        expect(rejected.snapshot.map!.gates, isEmpty);
        expect(recording.currentOutdoorGate, isNull);
        await h.expectNoPublished();

        await openLink();
        expect(
          fixes,
          2,
          reason:
              'Retry obtains a new sample rather than reusing the expired GPS',
        );
        await confirm();
        await h.wait(find.text('已連接戶外入口。路線未儲存。'));
        await h.wait(find.text('上次已核對步驟：草稿已保存，未發布'));
        final linked = await h.persisted();
        expect(linked.entry.draftId, before.entry.draftId);
        expect(linked.entry.revision, before.entry.revision + 1);
        final gate = linked.snapshot.map!.gates.values.single;
        expect(gate.coordinate.latitude, 22.31);
        expect(gate.coordinate.longitude, 114.17);
        expect(gate.accuracy, 3);
        expect(recording.currentOutdoorGate, isNotNull);
        await h.expectNoPublished();
      } finally {
        if (!vault.release.isCompleted) vault.release.complete();
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
