import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_record_page.dart';

import 'mall_page_test.dart' show analyzeReply, photoReply;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';
import 'support/g75_guided_control_bounds.dart';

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

  for (final (en, realLayout) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'G76 guided walking quality warning is immediately visible on 320x568 2x ($en)${realLayout ? ' real font' : ''}',
      (t) async {
        final h = G60GuidedHost(t, english: en, compact: true);
        await h.setup();
        final sem = t.ensureSemantics();
        try {
          await h.begin(measureRealLayout: realLayout);
          await h.startPoint();
          final original = h.native.changeCapture!;
          var issue = 'deviation';
          h.native.changeCapture = (reply) => _health(original(reply), issue);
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
          final cases = [
            (
              'deviation',
              '手機未直放，請直放胸前。',
              'Phone tilted. Hold it upright.',
              '手機直放再影',
              'Upright.',
            ),
            (
              'shake',
              '鏡頭晃動，請企定再影。',
              'Camera moving. Stand still and try again.',
              '企定再試',
              'Stop.',
            ),
            (
              'lowLight',
              '畫面太暗。請對準光線充足嘅固定位置。',
              'The view is too dark. Aim at a well-lit fixed place.',
              '改善光線',
              'Too dark',
            ),
            (
              'lowDetail',
              '畫面細節太少。請對準清楚嘅固定地標。',
              'Too little detail. Aim at a distinct fixed landmark.',
              '對準固定地標',
              'Landmark',
            ),
            (
              'unavailable',
              '未能核對鏡頭狀態。請企定再試。',
              'Camera status could not be checked. Stand still and retry.',
              '企定再試',
              'Stop.',
            ),
          ];
          for (final (native, fullZh, fullEn, shortZh, shortEn) in cases) {
            issue = native;
            final tip = find.bySemanticsLabel(h.l(fullZh, fullEn));
            final visible = find.text(h.l(shortZh, shortEn));
            await h.wait(tip);
            expect(visible.hitTestable(), findsOneWidget);
            final rect = t.getRect(visible);
            expect(
              rect.bottom,
              lessThanOrEqualTo(
                t
                    .getRect(
                      find.byKey(const ValueKey('mall-record-action-dock')),
                    )
                    .top,
              ),
            );
            debugPrint(
              'G76_QUALITY_FIXED $native ${h.l(shortZh, shortEn)} rect=$rect realFont=$realLayout',
            );
            await captureG15(
              t,
              'g76-quality-${en ? 'en' : 'zh'}-$native-${realLayout ? 'real' : 'stress'}',
            );
            expect(
              find.textContaining(h.l('已暫存 0 張', '0 photos held')),
              findsOneWidget,
            );
          }
          final draft = t
              .widget<MallRecordPage>(find.byType(MallRecordPage))
              .recording;
          expect(draft.segmentCount, 0);
          expect(draft.hasApproach, isFalse);
          h.native.changeCapture = original;
          h.alternate = true;
          await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
          for (final (_, zh, en, _, _) in cases) {
            expect(
              find.bySemanticsLabel(h.l(zh, en)),
              findsNothing,
              reason: 'healthy new frame clears the warning',
            );
          }
          if (realLayout) {
            for (final (zh, en) in [
              ('已到分叉或固定地標', 'At the junction or landmark'),
              ('已到店門', 'At the shop entrance'),
              ('已到升降機', 'At the lift waiting point'),
              ('停止取景，揀沿路相片', 'Stop capture and choose route photos'),
              ('拍攝到達前嘅畫面', 'Photograph the view before arrival'),
            ]) {
              expectFullyVisibleGuidedControl(t, h.l(zh, en));
            }
          }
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
