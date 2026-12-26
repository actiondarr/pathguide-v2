import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'g62_h2_covered_recording_test.dart' show press, waitFor;
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'camera unavailable: keep unverified fields on return; no route evidence ($english)',
      (t) async {
        t.view.physicalSize = const Size(430, 932);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final native = RouteNativeFixture()..startStatus = 'failed';
        native.attach();
        addTearDown(native.detach);
        captureRecordingMap();
        final loc = TestLocation();
        addTearDown(loc.events.close);
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        String l(String zh, String en) => english ? en : zh;
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            home: OutdoorRecordingPage(
              settings: settings,
              location: loc,
              speaker: RecordingSpeaker(),
              coveredPreviewBuilder: (_) => const SizedBox(),
            ),
          ),
        );
        await t.pump();
        Finder field(String label) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );
        final open = find.bySemanticsLabel(
          l('錄製有蓋路段', 'Record covered passage'),
        );
        await press(t, open);
        await waitFor(t, find.text(l('有蓋路段錄製', 'Covered passage recording')));
        await t.pumpAndSettle();
        final name = field(l('入口固定地標', 'Entrance landmark'));
        final facing = field(l('鏡頭面向', 'Camera facing'));
        await t.enterText(name, '63');
        await t.pump();
        await press(
          t,
          find.byTooltip(
            l('揀現場位置類型，或自訂', 'Choose the level you are on, or type another'),
          ),
        );
        await press(t, find.text(l('天橋上', 'On a footbridge')));
        await t.ensureVisible(facing);
        await t.enterText(facing, 'Gate 2');
        await t.pump();
        final action = find.byType(
          DropdownButtonFormField<OutdoorCoveredAction>,
        );
        await press(t, action);
        await press(t, find.text(l('右轉', 'Right')).last);
        await t.pumpAndSettle();
        await press(
          t,
          find.text(l('保留已有資料並返回', 'Keep captured evidence and return')),
        );
        await press(t, open);
        await waitFor(t, find.text(l('有蓋路段錄製', 'Covered passage recording')));
        await t.pumpAndSettle();
        expect(t.widget<TextField>(name).controller!.text, '63');
        expect(
          t
              .widget<TextField>(
                field(l('實際層級（橋上／地面等）', 'Actual level (bridge / ground etc.)')),
              )
              .controller!
              .text,
          l('天橋上', 'On a footbridge'),
        );
        await captureG15(t, 'g64-d1-covered-restored-${english ? 'en' : 'zh'}');
        await t.ensureVisible(facing);
        expect(t.widget<TextField>(facing).controller!.text, 'Gate 2');
        expect(
          t.state<FormFieldState<OutdoorCoveredAction>>(action).value,
          OutdoorCoveredAction.right,
        );
        await t.ensureVisible(find.byType(Checkbox));
        expect(t.widget<Checkbox>(find.byType(Checkbox)).value, false);
        await t.drag(find.byType(ListView), const Offset(0, -400));
        await t.pumpAndSettle();
        expect(
          t
              .widget<FilledButton>(
                find.widgetWithText(
                  FilledButton,
                  l('拍攝並確認入口', 'Capture and confirm entrance'),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(native.calls.where((v) => v == 'captureKeyframe'), isEmpty);
        await t.pumpWidget(const SizedBox());
        await t.pump();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
