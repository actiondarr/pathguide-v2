import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'outdoor_route_fixtures.dart';
import 'support/g15_capture.dart';

void main() {
  testWidgets('Independent gap draft before Save', (t) async {
    final theme = await g15CaptureTheme(t);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.reset);
    captureRecordingMap();
    final location = TestLocation(), speech = RecordingSpeaker();
    addTearDown(location.events.close);
    var seconds = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: OutdoorRecordingPage(
          settings: AppSettings.memory(language: AppLanguage.english),
          location: location,
          speaker: speech,
          clock: () => elapsed(seconds),
          wallClock: () => at(seconds),
        ),
      ),
    );
    await t.pump();
    for (final sec in [1, 4, 7]) {
      seconds = sec;
      location.events.add(fix(sec, (sec - 1) * 1.7, 0));
      await t.pump(const Duration(milliseconds: 350));
    }
    seconds = 40;
    await t.pump(const Duration(seconds: 33));
    await t.tap(find.text('Finish'));
    await t.pumpAndSettle();
    debugPrint(
      'AUDIT unsaved=${find.text("Not saved").evaluate().length} TTS=${speech.spoken}',
    );
    await captureG15(t, 'b66-companion-compact-en-draft-not-saved');
    expect(find.text("Not saved"), findsOneWidget);
    expect(speech.spoken.last, contains('gap'));
    expect(speech.spoken.last, isNot(contains("Recording saved.")));
    expect(speech.spoken.last, contains('Route not saved'));
  });
}
