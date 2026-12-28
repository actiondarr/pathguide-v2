import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'mall_page_test.dart' show analyzeReply, photoReply;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

Map<String, Object?> _health(Map<String, Object?> reply, String issue) => {
  ...reply,
  'header': {...reply['header'] as Map, 'cameraHealth': issue},
};

void main() {
  for (final (issue, expected) in [
    ('deviation', 'deviation'),
    ('shake', 'shake'),
    ('lowLight', 'dark'),
    ('lowDetail', 'lowDetail'),
    ('unavailable', 'unavailable'),
  ]) {
    testWidgets(
      'G76 existing native $issue gives specific recording feedback, never saved or analyzed',
      (t) async {
        final h = G60GuidedHost(t);
        await h.setup();
        var analyzed = 0;
        final channel = const MethodChannel('hk.pathguide/route_landmark');
        h.native.messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'cancel') return null;
          analyzed++;
          return analyzeReply(
            Map<String, Object?>.from(call.arguments as Map),
            Uint8List.fromList([1, 2, 3]),
          );
        });
        final camera = MallCamera();
        h.native.changeCapture = (result) =>
            _health(photoReply(result, h.grid, ++h.sequence), issue);
        try {
          await t.runAsync(() async {
            await camera.start('g76-quality', 1, monitorHealth: true);
            expect(await camera.captureCandidate(), isNull);
            expect(
              analyzed,
              0,
              reason: 'bad evidence already rejected before feature analysis',
            );
            // Names are asserted as strings so the baseline compiles with no
            // new enum members. Original source returns the generic changed.
            expect(camera.recordingImageIssue?.name, expected);
          });
        } finally {
          await t.runAsync(camera.stop);
          camera.dispose();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final en in [false, true]) {
    testWidgets(
      'G76 guided walking quality warning is immediately visible on 320x568 2x ($en)',
      (t) async {
        final h = G60GuidedHost(t, english: en, compact: true);
        await h.setup();
        final sem = t.ensureSemantics();
        try {
          await h.begin();
          await h.startPoint();
          final original = h.native.changeCapture!;
          h.native.changeCapture = (reply) =>
              _health(original(reply), 'deviation');
          final prior = h.native.calls
              .where((e) => e == 'captureKeyframe')
              .length;
          await h.press(h.l('直行', 'Straight'));
          await h.wait(find.textContaining(h.l('已暫存 0 張', '0 photos held')));
          // Ensure a real candidate capture completed before measuring visible
          // feedback. No user tap or private recording is simulated afterward.
          for (
            var i = 0;
            i < 150 &&
                h.native.calls.where((e) => e == 'captureKeyframe').length <=
                    prior;
            i++
          ) {
            await t.pump(const Duration(milliseconds: 16));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
          }
          await t.pump(const Duration(milliseconds: 350));
          await captureG15(t, 'g76-quality-${en ? 'en' : 'zh'}-deviation');
          final tip = find.bySemanticsLabel(
            h.l('手機未直放，請直放胸前。', 'Phone tilted. Hold it upright.'),
          );
          final visible = find.text(h.l('手機直放再影', 'Hold upright.'));
          expect(tip, findsOneWidget);
          expect(visible.hitTestable(), findsOneWidget);
          expect(
            t.getRect(visible).bottom,
            lessThanOrEqualTo(
              t
                  .getRect(
                    find.byKey(const ValueKey('mall-record-action-dock')),
                  )
                  .top,
            ),
          );
          final draft = t
              .widget<MallRecordPage>(find.byType(MallRecordPage))
              .recording;
          expect(draft.segmentCount, 0);
          expect(draft.hasApproach, isFalse);
          h.native.changeCapture = original;
          h.alternate = true;
          await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
          expect(
            tip,
            findsNothing,
            reason: 'healthy new frame clears the warning',
          );
          expect(draft.segmentCount, 0);
          await h.expectNoPublished();
        } finally {
          sem.dispose();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
