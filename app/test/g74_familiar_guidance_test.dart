import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestStore, TestLocation, RecordingSpeaker;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'G74 familiar route: stationary user gets bounded help without walking',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final loc = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(loc.events.close);
      final store = TestStore()..writes = 1;
      final snapshot = await store.save('fixture', '熟悉測試', cornerRoute());
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      var seconds = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: OutdoorReplayPage(
            snapshot: snapshot,
            settings: settings,
            location: loc,
            speaker: speaker,
            clock: () => elapsed(seconds),
            wallClock: () => at(seconds),
            startImmediately: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      for (seconds = 1; seconds <= 62; seconds++) {
        loc.events.add(fix(seconds, 0, 0, speed: 0));
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        if (seconds == 32) {
          expect(find.textContaining('請保持原位，可以求助'), findsAtLeastNWidgets(1));
          await captureG15(t, 'g74-familiar-stationary-help');
        }
      }
      expect(
        speaker.spoken.where((s) => s.contains('請保持原位，可以求助')),
        hasLength(1),
      );
      expect(speaker.spoken.where((s) => s.contains('已對上實錄軌跡')), isEmpty);
      expect(loc.starts, 1); // No restarts during stationary waiting.
      await t.tap(find.bySemanticsLabel('重聽目前狀態'));
      await t.pumpAndSettle();
      expect(speaker.spoken.last, contains('請保持原位，可以求助'));
      // Two fresh motion measurements, not camera alignment or stationary GPS.
      seconds = 65;
      loc.events.add(fix(seconds, 4, 0, course: 90, courseAccuracy: 4));
      await t.pumpAndSettle();
      expect(speaker.spoken.last, isNot(contains('已對上實錄軌跡')));
      seconds = 68;
      loc.events.add(fix(seconds, 8, 0, course: 90, courseAccuracy: 4));
      await t.pumpAndSettle();
      expect(speaker.spoken.last, contains('已對上實錄軌跡'));
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'G74 familiar heading cannot be repeated after its evidence age expires',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final loc = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(loc.events.close);
      final store = TestStore()..writes = 1;
      final snapshot = await store.save('fixture', '熟悉測試', cornerRoute());
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      var seconds = 0;
      const channel = MethodChannel('hk.pathguide/navigation');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'checkStartHeading'
            ? {
                'degrees': 90.0,
                'sampledAtMillis': at(seconds).millisecondsSinceEpoch,
              }
            : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: OutdoorReplayPage(
            snapshot: snapshot,
            settings: settings,
            location: loc,
            speaker: speaker,
            clock: () => elapsed(seconds),
            wallClock: () => at(seconds),
            startImmediately: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      for (seconds = 1; seconds <= 2; seconds++) {
        loc.events.add(fix(seconds, 0, 0, speed: 0));
        await t.pumpAndSettle();
      }
      await t.tap(find.text('核對起步方向'));
      await t.pumpAndSettle();
      expect(speaker.spoken.last, contains('鏡頭大致對準'));
      expect(find.textContaining('鏡頭大致對準'), findsAtLeastNWidgets(1));
      // Update the monotonic sensor clock but do not service the four-second UI
      // timer first. Repeating must re-check evidence at the point of action.
      for (var i = 0; i < 5; i++) {
        seconds++;
        loc.events.add(fix(seconds, 0, 0, speed: 0));
        await t.pumpAndSettle();
      }
      await t.tap(find.bySemanticsLabel('重聽目前狀態'));
      await t.pumpAndSettle();
      expect(speaker.spoken.last, isNot(contains('鏡頭大致對準')));
      expect(find.textContaining('鏡頭大致對準'), findsNothing);
      await captureG15(t, 'g74-familiar-fresh-status');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
