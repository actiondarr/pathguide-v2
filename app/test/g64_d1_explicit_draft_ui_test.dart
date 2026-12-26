import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_recording_test.dart' show saveTap;
import 'g61_outdoor_manual_gap_test.dart' show disk;
import 'g62_h2_covered_recording_test.dart' show press, waitFor;
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'outdoor_route_fixtures.dart';
import 'route_camera_fixture.dart';

void main() {
  testWidgets(
    'keep via review, cold open same encrypted draft, prove actual end GPS before reusing non-guiding fields',
    (t) async {
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final root = await disk(
        t,
        () => Directory.systemTemp.createTemp('d64-companion-draft-ui-'),
      );
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
        await EncryptedRouteStore.open(root: root, outdoor: true, vault: vault),
      );
      final store = await disk(t, open);
      final native = RouteNativeFixture()..startStatus = 'failed';
      native.attach();
      addTearDown(native.detach);
      final loc = TestLocation();
      addTearDown(loc.events.close);
      captureRecordingMap();
      var seconds = 0;
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      Widget page({OutdoorTrack? resume}) => MaterialApp(
        key: UniqueKey(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (_) => OutdoorRecordingPage(
                    settings: settings,
                    location: loc,
                    speaker: RecordingSpeaker(),
                    clock: () => elapsed(seconds),
                    wallClock: () => at(seconds),
                    openStore: open,
                    resumeDraft: resume,
                    resumeName: resume == null ? null : 'D1 test',
                  ),
                ),
              ),
              child: const Text('Open recorder'),
            ),
          ),
        ),
      );
      final openCover = find.bySemanticsLabel('錄製有蓋路段');
      final name = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '入口固定地標',
      );
      Future<void> fixAt(int n) async {
        seconds = n;
        loc.events.add(fix(n, 0, 0, speed: 0));
        await t.pump(const Duration(milliseconds: 350));
      }

      await t.pumpWidget(page());
      await press(t, find.text('Open recorder'));
      await waitFor(t, openCover);
      await t.pumpAndSettle();
      await fixAt(1);
      await press(t, openCover);
      await waitFor(t, name);
      await t.enterText(name, 'Reopen 63');
      await t.pump();
      await press(t, find.text('保留已有資料並返回'));
      await waitFor(t, openCover);
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await press(t, find.text('檢查並儲存'));
      final routeName = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '路線名稱',
      );
      await waitFor(t, routeName);
      expect(find.textContaining('儲存草稿會保留'), findsOneWidget);
      await t.enterText(routeName, 'D1 test');
      await t.pump();
      await saveTap(
        t,
        find.widgetWithText(FilledButton, '儲存路線'),
        find.byType(OutdoorRecordingPage),
      );
      await t.pumpWidget(const SizedBox());
      await t.pump();
      final fresh = await disk(t, open);
      final entry = (await disk(t, fresh.list)).routes.single;
      final snap = await disk(t, () => fresh.read(entry));
      expect(snap.published, false);
      expect(snap.document.views, isEmpty);
      final track = snap.document.outdoor!;
      expect(track.coveredPassages, isEmpty);
      expect(track.coveredFormDraft!.name, 'Reopen 63');
      seconds = 11;
      await t.pumpWidget(page(resume: track));
      await press(t, find.text('Open recorder'));
      final resume = find.bySemanticsLabel('原地繼續');
      await waitFor(t, resume);
      await press(t, resume);
      await fixAt(12);
      await fixAt(14);
      await press(t, openCover);
      await waitFor(t, name);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(name).controller!.text, 'Reopen 63');
      expect(t.widget<Checkbox>(find.byType(Checkbox)).value, false);
      expect(native.calls.where((s) => s == 'captureKeyframe'), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(store.store.directory.path, fresh.store.directory.path);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
