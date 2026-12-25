import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'navigation_destination_input_test.dart' as c;
import 'navigation_test.dart' as f;

Place gapPlace(double east) => Place(
  provider: MapProvider.apple,
  id: 'coordinate/gap/1',
  name: 'Next recorded section start',
  address: 'Independent map route',
  coordinate: f.point(east),
);

void main() {
  test(
    'gap route rejects provider endpoint near but not at recorded section',
    () async {
      final s = c.CandidateService()..candidates = [c.candidate('bad')];
      final nav = c.controller(s);
      addTearDown(nav.dispose);
      await nav.select(gapPlace(220));
      expect(nav.route, isNull);
      expect(nav.hasTask, isFalse);
      expect(s.starts, 0);
    },
  );

  testWidgets(
    'independent map preview initially selects exact section, never starts automatically',
    (tester) async {
      final s = c.CandidateService()..candidates = [c.candidate('preview')];
      final nav = c.controller(s);
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              controller: nav,
              settings: settings,
              initialDestination: gapPlace(200),
              speaker: f.RecordingNavigationSpeaker(),
              speech: f.SilentSpeech(),
              mapBuilder: (route, _) => Text('map ${route?.id}'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(nav.destination?.id, 'coordinate/gap/1');
      expect(nav.state, NavigationState.preview);
      expect(nav.hasTask, isFalse);
      expect(s.starts, 0);
      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    },
  );
}
