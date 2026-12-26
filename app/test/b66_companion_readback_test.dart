import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart' show gapTrack, disk;
import 'g64_d3_outdoor_history_test.dart' show conflict;
import 'b66_companion_lifecycle_test.dart' show boundedPress, waitOn;
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';

class ReadUnavailable extends TestVault {
  bool unavailable = false;
  @override
  Future<List<int>?> read() async {
    if (unavailable) {
      throw StateError('Synthetic store temporarily unavailable');
    }
    return super.read();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Write committed, acknowledgment lost and immediate read unavailable; only exact selected successor qualifies', () async {
    final dir = await Directory.systemTemp.createTemp('b66-ack-');
    addTearDown(() => dir.delete(recursive: true));
    final vault = ReadUnavailable();
    var interrupt = false;
    final owner = OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: dir,
        outdoor: true,
        vault: vault,
        checkpoint: (s) async {
          if (s == 'afterCatalogCommit' && interrupt) {
            interrupt = false;
            vault.unavailable = true;
            throw StateError('Synthetic acknowledgement lost');
          }
        },
      ),
    );
    final v1 = await owner.save('synthetic', 'Synthetic', gapTrack());
    final old = (await owner.list()).routes.single;
    final next = v1.document.outdoor!.withManualGapConnection(
      0,
      connected: true,
      confirmedAt: at(10),
    );
    interrupt = true;
    await expectLater(
      owner.saveRevision(old, v1, next),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(vault.unavailable, true);
    vault.unavailable = false;
    final receipt = await owner.saveRevision(old, v1, next);
    final current = (await owner.list()).routes.single;
    expect(current.versions, [1, 2]);
    expect(receipt.version, 2);
    expect((await owner.read(current)).manifestSha, receipt.manifestSha);
    final changed = next.withManualGapConnection(0, connected: false);
    await expectLater(
      owner.saveRevision(old, v1, changed),
      throwsA(conflict()),
    );
    await owner.restoreVersion(current, receipt, v1);
    await expectLater(owner.saveRevision(old, v1, next), throwsA(conflict()));
    expect((await owner.list()).routes.single.versions, [1, 2]);
  });
  testWidgets(
    'Uncertain initial save: heading, speech and leave dialog remain honest and identical retry does not duplicate',
    (t) async {
      final vault = ReadUnavailable();
      var interrupt = false;
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('b66-ui-ack-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final owner = (await t.runAsync(
        () async => OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: dir,
            outdoor: true,
            vault: vault,
            checkpoint: (s) async {
              if (s == 'afterCatalogCommit' && interrupt) {
                interrupt = false;
                vault.unavailable = true;
                throw StateError('Synthetic acknowledgement lost');
              }
            },
          ),
        ),
      ))!;
      captureRecordingMap();
      final gps = TestLocation(), speech = RecordingSpeaker();
      addTearDown(gps.events.close);
      var seconds = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                child: const Text('Open'),
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => OutdoorRecordingPage(
                      settings: AppSettings.memory(
                        language: AppLanguage.english,
                      ),
                      openStore: () async => owner,
                      checkStorage: () async {},
                      location: gps,
                      speaker: speech,
                      clock: () => elapsed(seconds),
                      wallClock: () => at(seconds),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await boundedPress(t, find.text('Open'));
      for (final sec in [1, 4, 7]) {
        seconds = sec;
        gps.events.add(fix(sec, (sec - 1) * 1.7, 0));
        await t.pump(const Duration(milliseconds: 350));
      }
      seconds = 40;
      await t.pump(const Duration(seconds: 33));
      await boundedPress(
        t,
        find.bySemanticsLabel('Finish recording and review route'),
      );
      final name = find.byType(TextField);
      await t.enterText(name, 'Synthetic');
      await t.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save route');
      interrupt = true;
      await boundedPress(t, save);
      await waitOn(t, find.text('Save not confirmed'));
      expect(find.text('Route not saved'), findsNothing);
      expect(speech.spoken.last, contains('not confirmed'));
      await captureG15(t, 'b66-companion-normal-en-store-readback-unknown');
      await boundedPress(t, find.byType(BackButton));
      expect(find.text('Leave and check the route list?'), findsOneWidget);
      await boundedPress(t, find.text('Keep recording'));
      vault.unavailable = false;
      await boundedPress(t, find.widgetWithText(FilledButton, 'Retry save'));
      await waitOn(t, find.text('Open'));
      final result = await disk(t, owner.list);
      expect(result.routes, hasLength(1));
      expect(result.routes.single.versions, [1]);
      expect(t.takeException(), isNull);
    },
  );
}
