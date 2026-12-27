import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_map.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart' show disk;
import 'g61_outdoor_manual_gap_recording_test.dart' show saveTap;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation, RecordingSpeaker;
import 'support/g15_capture.dart';

const primary = [
  OutdoorMarkKind.turnLeft,
  OutdoorMarkKind.turnRight,
  OutdoorMarkKind.junction,
  OutdoorMarkKind.pedestrianSignal,
  OutdoorMarkKind.zebraCrossing,
  OutdoorMarkKind.steps,
];
const added = [
  OutdoorMarkKind.pedestrianSignal,
  OutdoorMarkKind.zebraCrossing,
  OutdoorMarkKind.audibleCrossing,
  OutdoorMarkKind.crossingRefuge,
  OutdoorMarkKind.ramp,
  OutdoorMarkKind.lift,
  OutdoorMarkKind.escalator,
  OutdoorMarkKind.mtrExit,
];

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'H1 320x568 2x all fixed markers and secondary accessible $english',
      (t) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 568);
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final location = TestLocation();
        final speech = RecordingSpeaker();
        addTearDown(location.events.close);
        final semantics = t.ensureSemantics();
        String tr(String zh, String en) => english ? en : zh;
        try {
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              home: OutdoorRecordingPage(
                settings: AppSettings.memory(
                  language: english ? AppLanguage.english : AppLanguage.chinese,
                ),
                location: location,
                speaker: speech,
                clock: () => elapsed(0),
                wallClock: () => at(0),
              ),
            ),
          );
          await t.pumpAndSettle();
          location.events.add(fix(0, 0, 0));
          await t.pumpAndSettle();
          final fixed = <Finder>[
            for (final kind in primary)
              find.bySemanticsLabel(tr(kind.zh, kind.en)),
            find.bySemanticsLabel(tr('其他路標', 'Other landmarks')),
            find.bySemanticsLabel(tr('暫停', 'Pause')),
            find.bySemanticsLabel(tr('撤銷上個路標', 'Undo last landmark')),
            find.bySemanticsLabel(tr('完成錄製，檢查路線', 'Finish recording and review route')),
          ];
          for (final marker in fixed) {
            expect(marker.hitTestable(), findsOneWidget);
            final rect = t.getRect(marker);
            expect(rect.height, greaterThanOrEqualTo(48));
            expect(rect.width, greaterThanOrEqualTo(48));
          }
          expect(
            t.getRect(find.byType(OutdoorRecordingMap)).height,
            greaterThan(0),
          );
          await captureG15(t, 'g62-h1-fixed-${english ? 'en' : 'zh'}');
          await t.tap(find.bySemanticsLabel(tr('其他路標', 'Other landmarks')));
          await t.pumpAndSettle();
          for (final kind in OutdoorMarkKind.values.where(
            (k) => !primary.contains(k) && k != OutdoorMarkKind.audio,
          )) {
            final item = find.text(tr(kind.zh, kind.en));
            expect(item, findsOneWidget);
          }
          await t.ensureVisible(
            find.text(tr('有聲行人過路裝置', 'Audible pedestrian crossing device')),
          );
          await t.pumpAndSettle();
          await captureG15(t, 'g62-h1-secondary-${english ? 'en' : 'zh'}');
          await t.tap(
            find.text(tr('有聲行人過路裝置', 'Audible pedestrian crossing device')),
          );
          await t.pumpAndSettle();
          for (final marker in fixed) {
            expect(marker.hitTestable(), findsOneWidget);
          }
          expect(
            speech.spoken.join(),
            contains(
              tr(
                '已加路標，有聲行人過路裝置',
                'Landmark added, Audible pedestrian crossing device',
              ),
            ),
          );
          expect(t.takeException(), isNull);
        } finally {
          semantics.dispose();
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        }
      },
    );
  }

  testWidgets(
    'H1 actual eight new landmarks, fresh GPS guard, undo, encrypted save and replay warning',
    (t) async {
      final theme = await g15CaptureTheme(t);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('g62-h1-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
        await EncryptedRouteStore.open(root: root, vault: vault, outdoor: true),
      );
      final store = await disk(t, open);
      final loc = TestLocation();
      final speech = RecordingSpeaker();
      addTearDown(loc.events.close);
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      var seconds = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<void>(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => OutdoorRecordingPage(
                      settings: settings,
                      location: loc,
                      speaker: speech,
                      clock: () => elapsed(seconds),
                      wallClock: () => at(seconds),
                      openStore: () async => store,
                    ),
                  ),
                ),
                child: const Text('Record'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        expect(f.hitTestable(), findsOneWidget);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('Record');
      await tap('行人過路燈');
      expect(speech.spoken.last, contains('未能標記位置'));
      for (seconds = 0; seconds <= 15; seconds++) {
        loc.events.add(fix(seconds, seconds * 2, 0));
      }
      await t.pumpAndSettle();
      await captureG15(t, 'g62-h1-normal-fixed-zh');
      for (final k in added) {
        if (!primary.contains(k)) {
          await tap('其他路標');
          if (k == OutdoorMarkKind.audibleCrossing) {
            await captureG15(t, 'g62-h1-normal-secondary-zh');
          }
        }
        await tap(k.zh);
        expect(speech.spoken.last, contains('已加路標，${k.zh}'));
      }
      await tap('撤銷');
      expect(speech.spoken.last, contains('已撤銷上個路標，港鐵站出口'));
      await tap('其他路標');
      await tap('港鐵站出口');
      for (; seconds <= 30; seconds++) {
        loc.events.add(fix(seconds, seconds * 2, 0));
      }
      await t.pumpAndSettle();
      await tap('完成錄製，檢查路線');
      await t.enterText(find.byType(TextField), 'H1 synthetic');
      await captureG15(t, 'g62-h1-normal-review-zh');
      await saveTap(
        t,
        find.widgetWithText(FilledButton, '儲存路線'),
        find.byType(OutdoorRecordingPage),
      );
      final reopened = await disk(t, open);
      final entries = await disk(t, reopened.list);
      final snapshot = await disk(
        t,
        () => reopened.read(entries.routes.single),
      );
      final marks = snapshot.document.outdoor!.marks;
      expect(marks.map((m) => m.kind), orderedEquals(added));
      expect(marks.map((m) => m.pointIndex).toSet(), hasLength(1));
      expect(marks.every((m) => m.valid), isTrue);
      // Replay actual read-back; movement remains governed by original GPS gates.
      seconds = 60;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: OutdoorReplayPage(
            snapshot: snapshot,
            settings: settings,
            location: loc,
            speaker: speech,
            clock: () => elapsed(seconds),
            wallClock: () => at(seconds),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap('開始重行');
      loc.events.add(fix(seconds, 0, 0, speed: 0));
      await t.pumpAndSettle();
      for (final x in [6, 12, 18, 24, 30]) {
        seconds += 3;
        loc.events.add(
          fix(seconds, x, 0, speed: 2, course: 90, courseAccuracy: 6),
        );
        await t.pumpAndSettle();
      }
      expect(speech.spoken.join(), contains('唔代表而家可以過馬路'));
      expect(speech.spoken.join(), isNot(contains('綠燈')));
      await captureG15(t, 'g62-h1-normal-replay-zh');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
