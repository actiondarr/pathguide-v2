import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_record_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'route_camera_fixture.dart';
import 'g62_h2_covered_recording_test.dart' show press, waitFor, utcNow;
import 'mall_page_test.dart' show photoReply, analyzeReply;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'After photographed entrance ONLY editing the next level persists text, not a second reference nor confirmed facing',
    (t) async {
      t.view.physicalSize = const Size(430, 932);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      var seq = 0;
      final native = RouteNativeFixture()
        ..changeCapture = (r) => photoReply(r, grid, ++seq, steps: 12);
      native.attach();
      addTearDown(native.detach);
      const lm = MethodChannel('hk.pathguide/route_landmark');
      native.messenger.setMockMethodCallHandler(
        lm,
        (call) async => call.method == 'cancel'
            ? null
            : analyzeReply(
                Map<String, Object?>.from(call.arguments as Map),
                Uint8List.fromList([seq, 1, 2]),
              ),
      );
      addTearDown(() => native.messenger.setMockMethodCallHandler(lm, null));
      OutdoorCoveredRecordingResult? result;
      await t.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(t),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                child: const Text('Open'),
                onPressed: () async {
                  result = await Navigator.push<OutdoorCoveredRecordingResult>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => OutdoorCoveredRecordPage(
                        settings: AppSettings.memory(
                          language: AppLanguage.english,
                        ),
                        routeId: 'synthetic',
                        routeVersion: 1,
                        leftSegment: 0,
                        maximumAnchors: 8,
                        entryWitnesses: (_) => const [],
                        previewBuilder: (_) => Image.memory(grid),
                        heading: () async =>
                            (degrees: 90.0, sampledAt: utcNow()),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await press(t, find.text('Open'));
      await t.pumpAndSettle();
      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      final scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> locate(Finder f) async {
        final pos = t.state<ScrollableState>(scrollable).position;
        pos.jumpTo(0);
        await t.pump();
        for (var i = 0; i < 85 && f.evaluate().isEmpty; i++) {
          pos.jumpTo((pos.pixels + 120).clamp(0, pos.maxScrollExtent));
          await t.pump(const Duration(milliseconds: 25));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
        }
        expect(f, findsOneWidget);
        await t.ensureVisible(f);
        await t.pump(const Duration(milliseconds: 350));
      }

      for (final pair in [
        ('Entrance landmark', 'West Gate'),
        ('Actual level (bridge / ground etc.)', 'Ground'),
        ('Camera facing', 'East'),
      ]) {
        await locate(field(pair.$1));
        await t.enterText(field(pair.$1), pair.$2);
        await t.pump();
      }
      await locate(find.byType(Checkbox));
      await press(t, find.byType(Checkbox));
      await locate(find.text('Capture and confirm entrance'));
      await press(t, find.text('Capture and confirm entrance'));
      await locate(field('Fixed landmark / exit'));
      final level = field('Actual level (bridge / ground etc.)');
      await locate(level);
      await t.enterText(level, 'Upper bridge');
      await t.pump();
      final kept = find.text('Keep captured evidence and return');
      await locate(kept);
      await press(t, kept);
      await waitFor(t, find.text('Open'));
      await t.pumpAndSettle();
      expect(seq, 1);
      expect(result!.views, hasLength(1));
      expect(result!.passage!.anchors, hasLength(1));
      expect(result!.passage!.interrupted, true);
      expect(result!.passage!.anchors.single.level, 'Ground');
      expect(result!.form!.level, 'Upper bridge');
      expect(result!.form!.name, '');
      expect(result!.form!.facing, '');
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
