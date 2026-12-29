import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'outdoor_route_page_test.dart'
    show TestLocation, TestStore, RecordingSpeaker;
import 'outdoor_route_fixtures.dart';
import 'recognition_session_test.dart' as camera_fixture;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'end and system back share confirmation, continue starts fresh capture',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final loc = TestLocation(), speaker = RecordingSpeaker();
      addTearDown(loc.events.close);
      final store = TestStore()..writes = 1;
      final snapshot = await store.save(
        'test',
        'Familiar fixture',
        cornerRoute(),
      );
      final settings = AppSettings.memory();
      var seconds = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OutdoorReplayPage(
                    snapshot: snapshot,
                    settings: settings,
                    location: loc,
                    speaker: speaker,
                    clock: () => elapsed(seconds),
                    wallClock: () => at(seconds),
                    visionFactory: () => camera_fixture.Camera()
                      ..ready.complete(
                        const VisionSourceStatus(
                          ok: false,
                          message: 'Camera fixture',
                        ),
                      ),
                  ),
                ),
              ),
              child: const Text('Open route'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open route'));
      await t.pumpAndSettle();
      await t.tap(find.text('開始重行'));
      await t.pumpAndSettle();
      seconds = 1;
      loc.events.add(fix(1, 0, 0));
      await t.pumpAndSettle();
      seconds = 5;
      loc.events.add(fix(5, 8, 0, course: 90));
      await t.pumpAndSettle();
      expect(loc.starts, 1);
      expect(settings.outdoorRouteRecent, isEmpty);
      final semantics = t.ensureSemantics();
      await t.tap(find.byTooltip('AI 助手'));
      await t.pumpAndSettle();
      expect(find.text('暫停並開啟 AI 助手'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-camera')), findsNothing);
      await t.tap(find.bySemanticsLabel('結束重行'));
      await t.pumpAndSettle();
      expect(find.text('結束重行？'), findsOneWidget);
      expect(loc.stops, 1);
      await captureG15(t, 'r2-replay-exit-confirm');
      seconds = 15;
      loc.events.add(fix(15, 24, 0, course: 90));
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('繼續重行'),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(OutdoorReplayPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(loc.starts, 2);
      expect(find.textContaining('等緊精確定位'), findsOneWidget);
      // An old buffered sample is rejected after re-start.
      loc.events.add(fix(5, 8, 0, course: 90));
      await t.pumpAndSettle();
      expect(find.textContaining('等緊精確定位'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('結束重行？'), findsOneWidget);
      await t.tap(find.text('確認結束'));
      await t.pumpAndSettle();
      expect(find.text('Open route'), findsOneWidget);
      expect(loc.stops, 2);
      expect(store.snapshot!.document.id, 'test');
      semantics.dispose();
    },
  );
}
